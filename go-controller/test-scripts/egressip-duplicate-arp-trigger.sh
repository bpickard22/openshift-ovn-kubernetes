#!/bin/bash
# Egress IP Duplicate ARP Testing - Trigger Script
# This script simulates node upgrades to trigger egress IP migration

set -euo pipefail

# Configuration
EGRESS_IP="${EGRESS_IP:-192.168.1.100}"
TRIGGER_METHOD="${TRIGGER_METHOD:-pod-delete}"  # pod-delete, node-drain, node-reboot
WAIT_TIME="${WAIT_TIME:-60}"  # Wait time to observe effects

echo "=== Egress IP Duplicate ARP Trigger ==="
echo "Egress IP: ${EGRESS_IP}"
echo "Trigger method: ${TRIGGER_METHOD}"
echo ""

# Function to check if egress IP is assigned
get_assigned_node() {
    oc get egressip test-egressip -o jsonpath='{.status.items[0].node}' 2>/dev/null || echo ""
}

# Function to get egress IP object
get_egressip_obj() {
    oc get egressip test-egressip -o jsonpath='{.status.items[0].egressIP}' 2>/dev/null || echo ""
}

# Check current assignment
echo "[1/5] Checking current egress IP assignment..."
CURRENT_NODE=$(get_assigned_node)
CURRENT_IP=$(get_egressip_obj)

if [ -z "${CURRENT_NODE}" ]; then
    echo "ERROR: Egress IP not assigned. Run setup script first."
    exit 1
fi

echo "Current assignment:"
echo "  Egress IP: ${CURRENT_IP}"
echo "  Node: ${CURRENT_NODE}"
echo ""

# Record start time
START_TIME=$(date +%s)
echo "Test started at: $(date)"
echo ""

# Trigger based on method
case "${TRIGGER_METHOD}" in
    pod-delete)
        echo "[2/5] Triggering egress IP migration via pod deletion (Issue A test)..."
        echo "This simulates ovnkube-node pod restart"

        # Get ovnkube-node pod on the assigned node
        POD=$(oc -n openshift-ovn-kubernetes get pod --field-selector=spec.nodeName="${CURRENT_NODE}" -l app=ovnkube-node --no-headers -o custom-columns=NAME:.metadata.name | head -n 1)

        if [ -z "${POD}" ]; then
            echo "ERROR: Could not find ovnkube-node pod on node ${CURRENT_NODE}"
            exit 1
        fi

        echo "Deleting ovnkube-node pod: ${POD}"
        oc -n openshift-ovn-kubernetes delete pod "${POD}"

        echo "✓ Pod deleted. Egress IP will be reassigned."
        ;;

    node-drain)
        echo "[2/5] Triggering egress IP migration via node drain (Issue B test)..."
        echo "This simulates graceful node upgrade"

        echo "Cordoning node: ${CURRENT_NODE}"
        oc adm cordon "${CURRENT_NODE}"

        echo "Draining node: ${CURRENT_NODE}"
        oc adm drain "${CURRENT_NODE}" --ignore-daemonsets --delete-emptydir-data --force

        echo "✓ Node drained. Egress IP should be reassigned."
        ;;

    node-reboot)
        echo "[2/5] Triggering egress IP migration via node reboot (Issue B test)..."
        echo "⚠️  WARNING: This will actually reboot the node!"
        echo "Press Ctrl+C within 10 seconds to cancel..."
        sleep 10

        echo "Initiating node reboot: ${CURRENT_NODE}"
        oc debug node/"${CURRENT_NODE}" -- chroot /host systemctl reboot

        echo "✓ Node reboot initiated. Egress IP should be reassigned."
        ;;

    *)
        echo "ERROR: Unknown trigger method: ${TRIGGER_METHOD}"
        echo "Valid methods: pod-delete, node-drain, node-reboot"
        exit 1
        ;;
esac

echo ""

# Watch for egress IP reassignment
echo "[3/5] Watching for egress IP reassignment..."
echo "Waiting for egress IP to move to a different node..."

NEW_NODE=""
for i in {1..60}; do
    ASSIGNED_NODE=$(get_assigned_node)

    if [ "${ASSIGNED_NODE}" != "${CURRENT_NODE}" ] && [ -n "${ASSIGNED_NODE}" ]; then
        NEW_NODE="${ASSIGNED_NODE}"
        REASSIGN_TIME=$(date +%s)
        REASSIGN_DURATION=$((REASSIGN_TIME - START_TIME))
        echo "✓ Egress IP reassigned to node: ${NEW_NODE} (after ${REASSIGN_DURATION} seconds)"
        break
    fi

    echo "  Still on ${CURRENT_NODE}... (${i}/60)"
    sleep 2
done

if [ -z "${NEW_NODE}" ]; then
    echo "WARNING: Egress IP not reassigned after 120 seconds"
    echo "Current status:"
    oc get egressip test-egressip -o yaml
    exit 1
fi

echo ""

# Monitor for duplicate MACs
echo "[4/5] Monitoring for duplicate MAC addresses..."
echo "This will take ${WAIT_TIME} seconds..."
echo ""

# Get MACs from both old and new nodes (if accessible)
echo "Checking MAC addresses:"

# Check if br-ex still has egress IP on old node (Issue B indicator)
if [ "${TRIGGER_METHOD}" != "pod-delete" ]; then
    echo "  Old node (${CURRENT_NODE}):"
    OLD_NODE_BREX=$(oc debug node/"${CURRENT_NODE}" -- chroot /host ip a s br-ex 2>/dev/null || echo "Node not accessible")
    if echo "${OLD_NODE_BREX}" | grep -q "${CURRENT_IP}"; then
        echo "    ⚠️  WARNING: Egress IP still configured on br-ex of old node!"
        echo "    This is Issue B (MAC duplicates during shutdown)"
        echo "${OLD_NODE_BREX}" | grep "${CURRENT_IP}"
    else
        echo "    ✓ Egress IP removed from old node"
    fi
fi

echo "  New node (${NEW_NODE}):"
NEW_NODE_BREX=$(oc debug node/"${NEW_NODE}" -- chroot /host ip a s br-ex 2>/dev/null || echo "Node not accessible")
if echo "${NEW_NODE_BREX}" | grep -q "${CURRENT_IP}"; then
    echo "    ✓ Egress IP configured on br-ex"
    echo "${NEW_NODE_BREX}" | grep "${CURRENT_IP}"
else
    echo "    ⚠️  WARNING: Egress IP not yet configured on new node"
fi

echo ""
sleep "${WAIT_TIME}"

# Cleanup (for drain method)
if [ "${TRIGGER_METHOD}" = "node-drain" ]; then
    echo "[5/5] Uncordoning node ${CURRENT_NODE}..."
    oc adm uncordon "${CURRENT_NODE}"
    echo "✓ Node uncordoned"
else
    echo "[5/5] No cleanup needed for ${TRIGGER_METHOD} method"
fi

echo ""
echo "=== Test Complete ==="
END_TIME=$(date +%s)
TOTAL_DURATION=$((END_TIME - START_TIME))
echo "Total test duration: ${TOTAL_DURATION} seconds"
echo ""
echo "Summary:"
echo "  Trigger method: ${TRIGGER_METHOD}"
echo "  Old node: ${CURRENT_NODE}"
echo "  New node: ${NEW_NODE}"
echo "  Reassignment time: ${REASSIGN_DURATION} seconds"
echo ""
echo "Check monitoring script output for duplicate ARP analysis"
echo ""
echo "To view egress IP status:"
echo "  oc get egressip test-egressip -o yaml"
