#!/bin/bash
# Initial cluster setup for EgressIP workaround testing
# This script labels worker nodes and verifies the cluster is ready

set -e

export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig

echo "==================================================================="
echo "Cluster Setup for EgressIP Workaround Testing"
echo "==================================================================="
echo ""

echo "### Step 1: Label worker nodes with egress-assignable ###"
echo "Labeling all worker nodes..."
for node in $(oc get nodes -l node-role.kubernetes.io/worker="" -o name); do
  echo "  Labeling $node"
  oc label $node k8s.ovn.org/egress-assignable="" --overwrite
done

echo ""
echo "### Step 2: Verify egress-assignable nodes ###"
oc get nodes -l k8s.ovn.org/egress-assignable="" -o custom-columns=\
NAME:.metadata.name,\
STATUS:.status.conditions[?\(@.type==\"Ready\"\)].status,\
INTERNAL-IP:.status.addresses[?\(@.type==\"InternalIP\"\)].address

echo ""
echo "### Step 3: Verify GARP drop flows (4.18+ fix) ###"
echo "Checking for GARP drop flows on worker nodes..."
WORKER_PODS=$(oc get pod -n openshift-ovn-kubernetes -l app=ovnkube-node -o json | \
  jq -r '.items[] | select(.spec.nodeName | test("worker")) | .metadata.name' | head -3)

for pod in $WORKER_PODS; do
  echo ""
  echo "=== $pod ==="
  oc -n openshift-ovn-kubernetes exec $pod -- \
    ovs-ofctl dump-flows br-ex 2>/dev/null | grep "arp_op=1.*actions=drop" || \
    echo "  WARNING: No GARP drop flow found on this pod"
done

echo ""
echo "### Step 4: Check worker node IP addresses ###"
echo "Worker nodes and their IP addresses:"
echo ""
for node in $(oc get nodes -l k8s.ovn.org/egress-assignable="" -o jsonpath='{.items[*].metadata.name}'); do
  echo "=== $node ==="
  oc debug node/$node -- chroot /host ip -4 addr show 2>/dev/null | \
    grep -E "inet " | grep -v "127.0.0.1" | head -5 || echo "  (could not retrieve IPs)"
  echo ""
done

echo "==================================================================="
echo "Setup Complete!"
echo "==================================================================="
echo ""
echo "Next Steps:"
echo "1. Review the IP addresses shown above for each worker node"
echo "2. You'll need to identify available secondary IPs for EgressIP testing"
echo "3. Run: ./test-setup-egressips.sh to create test EgressIP objects"
echo ""
echo "Note: If nodes don't have secondary IPs, you may need to:"
echo "  - Use the node's primary IP (will work for testing label changes)"
echo "  - Or configure secondary IPs on the AWS instances"
