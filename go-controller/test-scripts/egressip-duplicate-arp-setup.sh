#!/bin/bash
# Egress IP Duplicate ARP Testing - Setup Script
# This script sets up the test environment for reproducing both Issue A and Issue B

set -euo pipefail

# Configuration
EGRESS_IP="${EGRESS_IP:-192.168.1.100}"  # Change to match your network
NAMESPACE="${NAMESPACE:-eip-test}"
WORKER_NODES="${WORKER_NODES:-3}"  # Number of worker nodes to label

echo "=== Egress IP Duplicate ARP Test Setup ==="
echo "Egress IP: ${EGRESS_IP}"
echo "Namespace: ${NAMESPACE}"
echo "Worker nodes to label: ${WORKER_NODES}"
echo ""

# Function to check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Check prerequisites
echo "[1/6] Checking prerequisites..."
if ! command_exists oc; then
    echo "ERROR: oc command not found. Please install OpenShift CLI."
    exit 1
fi

if ! oc whoami &>/dev/null; then
    echo "ERROR: Not logged into OpenShift cluster. Please run 'oc login' first."
    exit 1
fi

echo "✓ Prerequisites met"
echo ""

# Get worker nodes
echo "[2/6] Getting worker nodes..."
NODES=$(oc get nodes -l node-role.kubernetes.io/worker --no-headers -o custom-columns=NAME:.metadata.name | head -n ${WORKER_NODES})
NODE_COUNT=$(echo "${NODES}" | wc -l)

if [ "${NODE_COUNT}" -lt 2 ]; then
    echo "ERROR: Need at least 2 worker nodes, found ${NODE_COUNT}"
    exit 1
fi

echo "Found ${NODE_COUNT} worker nodes:"
echo "${NODES}"
echo ""

# Label nodes for egress IP
echo "[3/6] Labeling nodes for egress IP assignment..."
for node in ${NODES}; do
    echo "  Labeling node: ${node}"
    oc label node "${node}" k8s.ovn.org/egress-assignable="" --overwrite
done
echo "✓ Nodes labeled"
echo ""

# Create test namespace
echo "[4/6] Creating test namespace..."
oc create namespace "${NAMESPACE}" --dry-run=client -o yaml | oc apply -f -
oc label namespace "${NAMESPACE}" env=test --overwrite
echo "✓ Namespace created and labeled"
echo ""

# Create egress IP object
echo "[5/6] Creating Egress IP object..."
cat <<EOF | oc apply -f -
apiVersion: v1
kind: EgressIP
metadata:
  name: test-egressip
spec:
  egressIPs:
  - ${EGRESS_IP}
  namespaceSelector:
    matchLabels:
      env: test
EOF
echo "✓ Egress IP object created"
echo ""

# Wait for egress IP assignment
echo "[6/6] Waiting for egress IP assignment..."
for i in {1..30}; do
    ASSIGNED_NODE=$(oc get egressip test-egressip -o jsonpath='{.status.items[0].node}' 2>/dev/null || echo "")
    if [ -n "${ASSIGNED_NODE}" ]; then
        echo "✓ Egress IP ${EGRESS_IP} assigned to node: ${ASSIGNED_NODE}"
        break
    fi
    echo "  Waiting for assignment... (${i}/30)"
    sleep 2
done

if [ -z "${ASSIGNED_NODE}" ]; then
    echo "WARNING: Egress IP not assigned after 60 seconds. Check egress IP status:"
    echo "  oc get egressip test-egressip -o yaml"
    exit 1
fi

echo ""
echo "=== Setup Complete ==="
echo ""
echo "Egress IP Status:"
oc get egressip test-egressip -o yaml

echo ""
echo "Next steps:"
echo "1. Run monitoring script: ./egressip-duplicate-arp-monitor.sh"
echo "2. Run trigger script to simulate node upgrade: ./egressip-duplicate-arp-trigger.sh"
echo "3. Analyze results"
