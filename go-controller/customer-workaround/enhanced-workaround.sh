#!/bin/bash
# Enhanced Egress IP Migration Workaround
# Based on customer's original script with improvements for:
#   - Better error handling
#   - More robust timing
#   - Detailed logging
#   - Support for both Issue A and Issue B
#
# Addresses:
#   - Issue A (GARP Duplicates): For OpenShift 4.17 or earlier
#   - Issue B (MAC Duplicates): For all versions (including 4.18+)

set -euo pipefail

# Configuration
LOG_FILE="${LOG_FILE:-/var/log/egressip-migration-workaround.log}"
CHECK_INTERVAL="${CHECK_INTERVAL:-10}"  # Seconds between checks
MIGRATION_WAIT="${MIGRATION_WAIT:-30}"  # Seconds to wait for migration to complete
DRY_RUN="${DRY_RUN:-false}"  # Set to true to test without deleting pods

# Logging function
log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[${timestamp}] [${level}] ${message}" | tee -a "${LOG_FILE}"
}

log_info() { log "INFO" "$@"; }
log_warn() { log "WARN" "$@"; }
log_error() { log "ERROR" "$@"; }

# Error handling
handle_error() {
    log_error "Script failed at line $1"
    exit 1
}
trap 'handle_error $LINENO' ERR

# Validate prerequisites
validate_prerequisites() {
    log_info "Validating prerequisites..."

    if ! command -v oc &>/dev/null; then
        log_error "oc command not found. Please install OpenShift CLI."
        exit 1
    fi

    if ! oc whoami &>/dev/null; then
        log_error "Not logged into OpenShift cluster."
        exit 1
    fi

    log_info "Prerequisites validated"
}

# Get MachineConfigPool name
get_mcp_name() {
    local mcp_name=""

    # Try to auto-detect MCP with egress-assignable nodes
    local candidate_mcps=$(oc get mcp --no-headers -o custom-columns=NAME:.metadata.name)

    for mcp in ${candidate_mcps}; do
        # Check if any nodes in this MCP have egress-assignable label
        local node_count=$(oc get nodes -l "k8s.ovn.org/egress-assignable=,node-role.kubernetes.io/${mcp}=" --no-headers 2>/dev/null | wc -l || echo 0)
        if [ "${node_count}" -gt 0 ]; then
            mcp_name="${mcp}"
            log_info "Auto-detected MCP with egress-assignable nodes: ${mcp_name}"
            break
        fi
    done

    # If auto-detection failed, prompt user
    if [ -z "${mcp_name}" ]; then
        echo "Available MachineConfigPools:"
        oc get mcp --no-headers -o custom-columns=NAME:.metadata.name
        echo ""
        echo "Enter the name of the MachineConfigPool where egressIP nodes belong:"
        read mcp_name

        if [ -z "${mcp_name}" ]; then
            log_error "No MCP name provided"
            exit 1
        fi
    fi

    echo "${mcp_name}"
}

# Check if node has egress IPs assigned
has_egress_ips() {
    local node="$1"

    # More robust query - get all egress IPs and their assigned nodes
    local eip_count=$(oc get egressip -o json | \
        jq -r --arg NODE "${node}" '.items[].status.items[]? | select(.node == $NODE) | .node' | \
        wc -l)

    [ "${eip_count}" -gt 0 ]
}

# Get list of egress IPs on a node
get_node_egress_ips() {
    local node="$1"

    oc get egressip -o json | \
        jq -r --arg NODE "${node}" '.items[] | select(.status.items[]? | select(.node == $NODE)) | .metadata.name'
}

# Delete ovnkube-node pod on a node
delete_ovnkube_node_pod() {
    local node="$1"

    # Get ovnkube-node pod on this node
    local pod=$(oc -n openshift-ovn-kubernetes get pod \
        --field-selector=spec.nodeName="${node}" \
        -l app=ovnkube-node \
        --no-headers \
        -o custom-columns=NAME:.metadata.name | head -n 1)

    if [ -z "${pod}" ]; then
        log_warn "No ovnkube-node pod found on node ${node}"
        return 1
    fi

    log_info "Found ovnkube-node pod: ${pod} on node ${node}"

    if [ "${DRY_RUN}" = "true" ]; then
        log_info "[DRY RUN] Would delete pod: ${pod}"
        return 0
    fi

    log_info "Deleting ovnkube-node pod: ${pod}"
    if ! oc -n openshift-ovn-kubernetes delete pod "${pod}" --wait=false; then
        log_error "Failed to delete pod ${pod}"
        return 1
    fi

    log_info "Successfully deleted pod ${pod}"
    return 0
}

# Wait for egress IP migration from a node
wait_for_migration() {
    local node="$1"
    local timeout="${MIGRATION_WAIT}"
    local elapsed=0

    log_info "Waiting for egress IPs to migrate away from node ${node} (timeout: ${timeout}s)"

    while [ "${elapsed}" -lt "${timeout}" ]; do
        if ! has_egress_ips "${node}"; then
            log_info "All egress IPs migrated from node ${node} (took ${elapsed}s)"
            return 0
        fi

        sleep 2
        elapsed=$((elapsed + 2))

        if [ $((elapsed % 10)) -eq 0 ]; then
            log_info "Still waiting for migration from ${node}... (${elapsed}/${timeout}s)"
        fi
    done

    log_warn "Egress IPs did not fully migrate from ${node} within ${timeout}s"
    log_warn "Remaining egress IPs: $(get_node_egress_ips "${node}" | tr '\n' ' ')"
    return 1
}

# Process a single node
process_node() {
    local node="$1"

    # Check node schedulability
    local unschedulable=$(oc get node "${node}" -o jsonpath='{.spec.unschedulable}')
    if [ "${unschedulable}" != "true" ]; then
        return 0  # Node not cordoned, skip
    fi

    # Check MCO state
    local mco_state=$(oc get node "${node}" -o jsonpath='{.metadata.annotations.machineconfiguration\.openshift\.io\/state}')
    if [ "${mco_state}" != "Working" ]; then
        return 0  # MCO not working on this node yet, skip
    fi

    log_info "Node ${node}: cordoned=true, mco_state=${mco_state}"

    # Check if node has egress IPs
    if ! has_egress_ips "${node}"; then
        log_info "Node ${node} has no egress IPs assigned, skipping"
        return 0
    fi

    local eip_list=$(get_node_egress_ips "${node}")
    log_info "Node ${node} has egress IPs: ${eip_list}"

    # Delete ovnkube-node pod to force migration
    if delete_ovnkube_node_pod "${node}"; then
        # Wait for migration to complete
        if wait_for_migration "${node}"; then
            log_info "Successfully migrated egress IPs from node ${node}"
        else
            log_warn "Migration from node ${node} incomplete, but continuing"
        fi
    else
        log_error "Failed to delete ovnkube-node pod on node ${node}"
    fi
}

# Main monitoring loop
main() {
    log_info "=== Egress IP Migration Workaround Starting ==="
    log_info "Configuration:"
    log_info "  Log file: ${LOG_FILE}"
    log_info "  Check interval: ${CHECK_INTERVAL}s"
    log_info "  Migration wait: ${MIGRATION_WAIT}s"
    log_info "  Dry run: ${DRY_RUN}"
    log_info ""

    validate_prerequisites

    # Get MachineConfigPool name
    local mcp_name=$(get_mcp_name)
    log_info "Monitoring MachineConfigPool: ${mcp_name}"
    log_info ""

    # Get list of egress-assignable nodes
    local egress_nodes=$(oc get nodes -l k8s.ovn.org/egress-assignable="" --no-headers -o custom-columns=NAME:.metadata.name)
    local node_count=$(echo "${egress_nodes}" | wc -l)
    log_info "Found ${node_count} egress-assignable nodes:"
    echo "${egress_nodes}" | sed 's/^/  /' | tee -a "${LOG_FILE}"
    log_info ""

    # Monitor MCP status
    log_info "Entering monitoring loop..."

    while true; do
        # Get MCP status
        local mcp_updating=$(oc get mcp "${mcp_name}" -o jsonpath='{.status.conditions[?(@.type=="Updating")].status}' 2>/dev/null || echo "Unknown")

        if [ "${mcp_updating}" != "True" ]; then
            log_info "MachineConfigPool ${mcp_name} is not updating (status: ${mcp_updating})"
            sleep "${CHECK_INTERVAL}"
            continue
        fi

        log_info "MachineConfigPool ${mcp_name} is updating, checking nodes..."

        # Process each egress-assignable node
        for node in ${egress_nodes}; do
            process_node "${node}"
        done

        log_info "Completed node check cycle, waiting ${CHECK_INTERVAL}s..."
        sleep "${CHECK_INTERVAL}"
    done
}

# Run main function
main
