#!/bin/bash
# Cleans up test resources

set -e

export KUBECONFIG=${KUBECONFIG:-/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig}

NAMESPACE=${NAMESPACE:-egressip-test}

echo "Cleaning up test resources..."

echo "Deleting EgressIP objects..."
oc delete egressip test-egressip-1 test-egressip-2 --ignore-not-found=true

echo "Deleting test namespace..."
oc delete namespace $NAMESPACE --ignore-not-found=true

echo "Removing any leftover node-needs-eiplabel labels..."
for node in $(oc get nodes -l node-needs-eiplabel="true" -o name 2>/dev/null); do
  echo "  Removing label from $node"
  oc label $node node-needs-eiplabel- --overwrite
done

echo "Cleanup complete!"
