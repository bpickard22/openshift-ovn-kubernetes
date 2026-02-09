#!/bin/bash
## When node is cordoned and being worked by MCO for upgrade and reboot, restart the ovnkube-node to force EgressIPs to move
## This will ensure the node is clean by the time it actually start shutting down
set -eu -o pipefail

echo "Insert the name of the MachineConfigPool where egressIP nodes belong to"
read -r MCPNAME

relabel_node() {
  for NODE_NEED_RELABEL in $(oc get node -l node-needs-eiplabel="true" -o custom-columns=NAME:.metadata.name --no-headers); do
    NODETORELABEL_MCOSTATE=$(oc get node "$NODE_NEED_RELABEL" -o jsonpath='{.metadata.annotations.machineconfiguration\.openshift\.io\/state}{"\n"}') ;
    until [[ "$NODETORELABEL_MCOSTATE" == "Done" ]]; do
      echo "Node $NODE_NEED_RELABEL has not come back yet, so can't be relabled yet" ; sleep 10;
    done;
    echo "Node $NODE_NEED_RELABEL is back so will be relabled to accept egressIPs again" ;
    oc label node/"$NODE_NEED_RELABEL" k8s.ovn.org/egress-assignable="" node-needs-eiplabel- ;
  done
  return
}

MCP_STATUS=$(oc get mcp "$MCPNAME" -o jsonpath='{.status.conditions[?(@.type=="Updating")].status}{"\n"}')

while [[ "$MCP_STATUS" == 'True' ]]; do
  for NODE in $(oc get nodes -l k8s.ovn.org/egress-assignable="" -o custom-columns=NAME:.metadata.name --no-headers); do
    NODE_AVAIL=$(oc get node "$NODE" -o jsonpath='{.spec.unschedulable}{"\n"}') ;
    NODE_MCOSTATE=$(oc get node "$NODE" -o jsonpath='{.metadata.annotations.machineconfiguration\.openshift\.io\/state}{"\n"}') ;
    if [[ "$NODE_AVAIL" == 'true' && "$NODE_MCOSTATE" == 'Working' ]]; then
      echo "Restarting OVN on node $NODE if egressIPs are assigned" && \
      EIP_ON_NODE=$(oc get eip -o jsonpath='{range .items[*]}{.status.items[0].node}{"\n"}' | grep -c "$NODE") && \
      echo "${EIP_ON_NODE}" ; \
      if [[ "${EIP_ON_NODE}" -ge "1" ]]; then
        oc label node/"$NODE" k8s.ovn.org/egress-assignable- node-needs-eiplabel="true" && \
        relabel_node ; sleep 5
      else
        echo "Nothing needed to do on node $NODE"
        continue
      fi
    else
      echo "Node $NODE is not updating or in maintenance mode, so no action will be taken" ;
      if [[ "$MCP_STATUS" != 'True' ]]; then
        echo "Update is done, so everything will be stopped now"
        break
      else
        echo "Upgrade is still going on or MCO is still doing some operations. Will continue"
        continue
      fi ;
      sleep 10
    fi;
  done;
done

exit 0