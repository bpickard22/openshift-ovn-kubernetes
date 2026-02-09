#!/bin/bash
# Test the workaround script's logic without requiring actual EgressIP migration
# This tests label removal/addition logic by using mock EgressIPs

set -e

export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig

echo "==================================================================="
echo "Testing Workaround Script Logic (No Secondary IPs Required)"
echo "==================================================================="
echo ""

# Create a test namespace
NAMESPACE="egressip-test"
echo "Creating test namespace: $NAMESPACE"
oc create namespace $NAMESPACE 2>/dev/null || echo "Namespace already exists"
oc label namespace $NAMESPACE egressip-test=true --overwrite

# Create a simple test app
echo "Creating test application..."
cat <<EOF | oc apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: egress-test-app
  namespace: $NAMESPACE
spec:
  replicas: 1
  selector:
    matchLabels:
      app: egress-test
  template:
    metadata:
      labels:
        app: egress-test
    spec:
      containers:
      - name: test
        image: registry.access.redhat.com/ubi9/ubi-minimal:latest
        command: ["sh", "-c", "while true; do sleep 3600; done"]
EOF

echo "Waiting for pod to be ready..."
oc wait --for=condition=Ready pod -l app=egress-test -n $NAMESPACE --timeout=120s

# Create test EgressIP objects using IPs from the same subnet as the nodes
# These IPs don't need to be assigned to the instances - they just need to be valid for the subnet
echo ""
echo "Creating test EgressIP objects..."
echo "Note: These use IPs from the node subnet that aren't currently assigned"
echo "The EgressIPs may not fully assign, but that's OK - we're testing the script logic"
echo ""

cat <<EOF | oc apply -f -
apiVersion: k8s.ovn.org/v1
kind: EgressIP
metadata:
  name: test-egressip-1
spec:
  egressIPs:
  - 10.0.122.100
  namespaceSelector:
    matchLabels:
      egressip-test: "true"
---
apiVersion: k8s.ovn.org/v1
kind: EgressIP
metadata:
  name: test-egressip-2
spec:
  egressIPs:
  - 10.0.43.100
  namespaceSelector:
    matchLabels:
      egressip-test: "true"
EOF

echo "Waiting for EgressIP controller to process..."
sleep 10

echo ""
echo "Checking EgressIP status:"
oc get egressip -o wide

echo ""
echo "==================================================================="
echo "Test Setup Complete"
echo "==================================================================="
echo ""
echo "Now you can test the workaround script:"
echo ""
echo "1. Test DRY_RUN mode:"
echo "   In one terminal: ./test-monitor.sh"
echo "   In another terminal: DRY_RUN=true ./workaroundModified.sh"
echo "   When prompted, enter: worker"
echo "   Then manually cordon a node: oc adm cordon ip-10-0-122-34.us-west-1.compute.internal"
echo "   Watch the script detect it and show what it would do"
echo "   Uncordon: oc adm uncordon ip-10-0-122-34.us-west-1.compute.internal"
echo ""
echo "2. Test with actual MCP update:"
echo "   ./workaroundModified.sh (in background terminal)"
echo "   Create a dummy MachineConfig to trigger update (see test plan)"
echo ""
echo "Cleanup: ./test-cleanup.sh"
