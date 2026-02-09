#!/bin/bash
# Monitors EgressIP assignments and node labels during testing

export KUBECONFIG=${KUBECONFIG:-/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig}

WATCH_INTERVAL=${WATCH_INTERVAL:-5}

echo "Starting monitoring (press Ctrl+C to stop)..."
echo "Watching EgressIP assignments and node labels every ${WATCH_INTERVAL}s"
echo ""

while true; do
  clear
  echo "==================================================================="
  echo "$(date '+%Y-%m-%d %H:%M:%S') - EgressIP Workaround Script Monitor"
  echo "==================================================================="
  echo ""

  echo "### MCP Status ###"
  oc get mcp -o custom-columns=\
NAME:.metadata.name,\
UPDATING:.status.conditions[?\(@.type==\"Updating\"\)].status,\
UPDATED:.status.updatedMachineCount,\
TOTAL:.status.machineCount
  echo ""

  echo "### Egress-Assignable Nodes ###"
  oc get nodes -l k8s.ovn.org/egress-assignable="" -o custom-columns=\
NAME:.metadata.name,\
STATUS:.status.conditions[?\(@.type==\"Ready\"\)].status,\
SCHEDULABLE:.spec.unschedulable,\
MCO_STATE:.metadata.annotations.machineconfiguration\\.openshift\\.io/state 2>/dev/null || echo "No egress-assignable nodes"
  echo ""

  echo "### Nodes Needing Relabel ###"
  oc get nodes -l node-needs-eiplabel="true" -o custom-columns=\
NAME:.metadata.name,\
MCO_STATE:.metadata.annotations.machineconfiguration\\.openshift\\.io/state 2>/dev/null || echo "No nodes need relabeling"
  echo ""

  echo "### EgressIP Assignments ###"
  oc get egressip -o json | jq -r '
    .items[] |
    . as $eip |
    .status.items[]? |
    "\($eip.metadata.name)\t\(.egressIP)\t\(.node)"
  ' | column -t -s$'\t' -N "EGRESSIP_NAME,IP,ASSIGNED_NODE" || echo "No EgressIP assignments"
  echo ""

  echo "### Recent Events (last 2 minutes) ###"
  oc get events --all-namespaces --sort-by='.lastTimestamp' \
    --field-selector involvedObject.kind=Node \
    -o custom-columns=\
TIME:.lastTimestamp,\
TYPE:.type,\
REASON:.reason,\
OBJECT:.involvedObject.name,\
MESSAGE:.message \
    | grep -E "(Cordon|Drain|Taint|Label)" | tail -10 || echo "No recent node events"

  sleep $WATCH_INTERVAL
done
