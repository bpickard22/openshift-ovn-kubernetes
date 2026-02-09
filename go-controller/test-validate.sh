#!/bin/bash
# Validates script behavior and checks for success criteria

set -e

export KUBECONFIG=${KUBECONFIG:-/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig}

echo "==================================================================="
echo "EgressIP Workaround Script - Validation Checks"
echo "==================================================================="
echo ""

PASS=0
FAIL=0

check_pass() {
  echo "✅ PASS: $1"
  ((PASS++))
}

check_fail() {
  echo "❌ FAIL: $1"
  ((FAIL++))
}

echo "### Checking for duplicate ARP issues ###"
echo "Checking if any duplicate IP warnings exist in OVN logs from last 10 minutes..."
DUP_COUNT=$(oc logs -n openshift-ovn-kubernetes -l app=ovnkube-node --since=10m 2>/dev/null | \
  grep -i "duplicate.*arp\|duplicate.*mac" | wc -l)

if [[ $DUP_COUNT -eq 0 ]]; then
  check_pass "No duplicate ARP/MAC warnings in logs"
else
  check_fail "Found $DUP_COUNT duplicate ARP/MAC warnings in logs"
  echo "  Run this to see details:"
  echo "  oc logs -n openshift-ovn-kubernetes -l app=ovnkube-node --since=10m | grep -i 'duplicate.*arp\|duplicate.*mac'"
fi

echo ""
echo "### Checking EgressIP distribution ###"
NODES_WITH_LABEL=$(oc get nodes -l k8s.ovn.org/egress-assignable="" --no-headers | wc -l)
NODES_WITH_EIPS=$(oc get egressip -o json | jq -r '[.items[].status.items[]?.node] | unique | length')

echo "Nodes with egress-assignable label: $NODES_WITH_LABEL"
echo "Nodes with EgressIPs assigned: $NODES_WITH_EIPS"

if [[ $NODES_WITH_EIPS -gt 0 && $NODES_WITH_EIPS -le $NODES_WITH_LABEL ]]; then
  check_pass "EgressIPs are distributed to available nodes ($NODES_WITH_EIPS/$NODES_WITH_LABEL)"
else
  check_fail "EgressIP distribution issue: $NODES_WITH_EIPS EgressIPs on $NODES_WITH_LABEL nodes"
fi

echo ""
echo "### Checking node label consistency ###"
NODES_NEEDING_RELABEL=$(oc get nodes -l node-needs-eiplabel="true" --no-headers 2>/dev/null | wc -l)

if [[ $NODES_NEEDING_RELABEL -eq 0 ]]; then
  check_pass "No nodes stuck with node-needs-eiplabel (all relabeled successfully)"
else
  echo "Found $NODES_NEEDING_RELABEL nodes with node-needs-eiplabel=true:"
  oc get nodes -l node-needs-eiplabel="true" -o custom-columns=\
NAME:.metadata.name,\
MCO_STATE:.metadata.annotations.machineconfiguration\\.openshift\\.io/state

  # Check if they're still updating
  STILL_UPDATING=$(oc get nodes -l node-needs-eiplabel="true" -o json | \
    jq -r '.items[] | select(.metadata.annotations."machineconfiguration.openshift.io/state" != "Done") | .metadata.name' | wc -l)

  if [[ $STILL_UPDATING -gt 0 ]]; then
    check_pass "Nodes with node-needs-eiplabel are still updating (expected)"
  else
    check_fail "Nodes finished updating but still have node-needs-eiplabel (should have been relabeled)"
  fi
fi

echo ""
echo "### Checking MCP status ###"
MCP_UPDATING=$(oc get mcp -o json | jq -r '.items[] | select(.status.conditions[] | select(.type=="Updating" and .status=="True")) | .metadata.name')

if [[ -z "$MCP_UPDATING" ]]; then
  check_pass "No MCPs currently updating"
else
  echo "ℹ️  INFO: MCP still updating: $MCP_UPDATING (test in progress)"
fi

echo ""
echo "### Checking all nodes are Ready ###"
NOT_READY=$(oc get nodes -l k8s.ovn.org/egress-assignable="" --no-headers | grep -v " Ready" | wc -l)

if [[ $NOT_READY -eq 0 ]]; then
  check_pass "All egress-assignable nodes are Ready"
else
  check_fail "$NOT_READY egress-assignable nodes are not Ready"
  oc get nodes -l k8s.ovn.org/egress-assignable="" | grep -v " Ready"
fi

echo ""
echo "### Checking EgressIP status ###"
EIPS_NOT_ASSIGNED=$(oc get egressip -o json | jq -r '.items[] | select(.status.items | length == 0) | .metadata.name')

if [[ -z "$EIPS_NOT_ASSIGNED" ]]; then
  check_pass "All EgressIPs are assigned to nodes"
else
  check_fail "Some EgressIPs are not assigned:"
  echo "$EIPS_NOT_ASSIGNED"
fi

echo ""
echo "==================================================================="
echo "Validation Summary: $PASS passed, $FAIL failed"
echo "==================================================================="

if [[ $FAIL -eq 0 ]]; then
  echo "✅ All validation checks passed!"
  exit 0
else
  echo "❌ Some validation checks failed - review above for details"
  exit 1
fi
