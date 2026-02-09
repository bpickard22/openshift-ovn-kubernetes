#!/bin/bash
## When node is cordoned and being worked by MCO for upgrade and reboot, proactively remove egress-assignable label
## This ensures EgressIPs migrate away before the node actually starts shutting down, preventing MAC duplicate issues
set -u -o pipefail

export KUBECONFIG=${KUBECONFIG:-/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig}

echo "Insert the name of the MachineConfigPool where egressIP nodes belong to"
read -r MCPNAME

# Optional: Set DRY_RUN=true to test without making changes
DRY_RUN=${DRY_RUN:-false}

if [[ "$DRY_RUN" == "true" ]]; then
  echo "DRY_RUN mode enabled - no changes will be made"
fi

while true; do
  # Get current MCP status (updated each iteration to prevent infinite loop)
  MCP_STATUS=$(oc get mcp "$MCPNAME" -o jsonpath='{.status.conditions[?(@.type=="Updating")].status}')

  # First pass: Re-add egress-assignable label to nodes that have finished updating
  for NODE in $(oc get node -l node-needs-eiplabel="true" -o custom-columns=NAME:.metadata.name --no-headers 2>/dev/null); do
    MCO_STATE=$(oc get node "$NODE" -o jsonpath='{.metadata.annotations.machineconfiguration\.openshift\.io\/state}')
    if [[ "$MCO_STATE" == "Done" ]]; then
      echo "Node $NODE has finished updating (state=Done), re-adding egress-assignable label"
      if [[ "$DRY_RUN" == "false" ]]; then
        if ! oc label node/"$NODE" k8s.ovn.org/egress-assignable="" node-needs-eiplabel-; then
          echo "WARNING: Failed to re-add egress-assignable label to $NODE"
        fi
      else
        echo "DRY_RUN: Would re-add egress-assignable label to $NODE"
      fi
    fi
  done

  # Check if MCP update is complete
  if [[ "$MCP_STATUS" != "True" ]]; then
    echo "MCP $MCPNAME update complete, exiting"
    break
  fi

  # Second pass: Remove egress-assignable label from nodes that are being updated
  for NODE in $(oc get nodes -l k8s.ovn.org/egress-assignable="" -o custom-columns=NAME:.metadata.name --no-headers 2>/dev/null); do
    # Get node state atomically to avoid race conditions
    read NODE_UNSCHEDULABLE MCO_STATE < <(oc get node "$NODE" -o jsonpath='{.spec.unschedulable}{" "}{.metadata.annotations.machineconfiguration\.openshift\.io\/state}')

    # Remove label when node is cordoned (provides maximum time for migration before shutdown)
    if [[ "$NODE_UNSCHEDULABLE" == "true" ]]; then
      # Check if node has EgressIPs assigned using correct JSONPath that checks ALL items
      EIP_COUNT=$(oc get eip -o json 2>/dev/null | jq -r --arg NODE "$NODE" '[.items[].status.items[]? | select(.node==$NODE)] | length')

      if [[ "$EIP_COUNT" -gt 0 ]]; then
        echo "Node $NODE is cordoned with $EIP_COUNT EgressIP(s) assigned, removing egress-assignable label"

        # Log which EgressIPs are affected
        echo "EgressIPs on node $NODE before removal:"
        oc get eip -o json 2>/dev/null | jq -r --arg NODE "$NODE" '.items[] | select(.status.items[]?.node==$NODE) | "  - " + .metadata.name'

        if [[ "$DRY_RUN" == "false" ]]; then
          if ! oc label node/"$NODE" k8s.ovn.org/egress-assignable- node-needs-eiplabel="true"; then
            echo "ERROR: Failed to remove egress-assignable label from $NODE"
            continue
          fi

          # Wait for EgressIPs to migrate away (recommended to ensure clean migration)
          echo "Waiting for EgressIPs to migrate away from $NODE..."
          for i in {1..30}; do
            REMAINING=$(oc get eip -o json 2>/dev/null | jq -r --arg NODE "$NODE" '[.items[].status.items[]? | select(.node==$NODE)] | length')
            if [[ "$REMAINING" -eq 0 ]]; then
              echo "All EgressIPs migrated away from $NODE after $i seconds"
              break
            fi
            sleep 1
          done

          if [[ "$REMAINING" -ne 0 ]]; then
            echo "WARNING: $REMAINING EgressIP(s) still on $NODE after 30 seconds - migration may still be in progress"
            # Log which EgressIPs are still assigned
            oc get eip -o json 2>/dev/null | jq -r --arg NODE "$NODE" '.items[] | select(.status.items[]?.node==$NODE) | "  - " + .metadata.name + " (still assigned)"'
          fi
        else
          echo "DRY_RUN: Would remove egress-assignable label from $NODE and wait for migration"
        fi
      else
        echo "Node $NODE is cordoned but has no EgressIPs assigned, no action needed"
      fi
    fi
  done

  # Sleep before next iteration to avoid excessive API calls
  sleep 10
done

echo "Script complete - MCP update finished"
exit 0
