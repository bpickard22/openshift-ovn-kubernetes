#!/bin/bash
# Customer's Original Workaround Script
# Source: Case comment a0aHn00000a9RQMIA2
#
# Purpose: Proactively restart ovnkube-node pods on cordoned nodes during MCO upgrades
#          to force egress IP migration BEFORE node shutdown.
#
# What it addresses:
#   - Issue A (GARP Duplicates): Forces migration while node is healthy (for customers on 4.17 or earlier)
#   - Issue B (MAC Duplicates): Removes egress IP from br-ex before actual shutdown (all versions)

set -eu -o pipefail

echo "Insert the name of the MachineConfigPool where egressIP nodes belong to"
read MCPNAME

MCP_STATUS=$(oc get mcp $MCPNAME -o jsonpath='{.status.conditions[?(@.type=="Updating")].status}{"\n"}')

while [[ "$MCP_STATUS" == 'True' ]]; do
  for NODE in $(oc get nodes -l k8s.ovn.org/egress-assignable="" -o custom-columns=NAME:.metadata.name --no-headers); do
    NODE_AVAIL=$(oc get node $NODE -o jsonpath='{.spec.unschedulable}{"\n"}')
    NODE_MCOSTATE=$(oc get node $NODE -o jsonpath='{.metadata.annotations.machineconfiguration\.openshift\.io\/state}{"\n"}')

    if [[ "$NODE_AVAIL" == 'true' && "$NODE_MCOSTATE" == 'Working' ]]; then
      echo "Restarting OVN on node $NODE if egressIPs are assigned"
      EIP_ON_NODE=$(oc get eip -o jsonpath='{range .items[*]}{.status.items[0].node}{"\n"}' | grep "$NODE" | wc -l)
      echo ${EIP_ON_NODE}

      if [[ "${EIP_ON_NODE}" -ge "1" ]]; then
        oc -n openshift-ovn-kubernetes delete $(oc -n openshift-ovn-kubernetes get pod --field-selector=spec.host="$NODE" --no-headers -o name)
        sleep 2
      else
        echo "Nothing needed to do on node $NODE"
        continue
      fi
    else
      echo "Node $NODE is not updating or in maintenance mode, so no action will be taken"
      sleep 10
    fi
  done
done
