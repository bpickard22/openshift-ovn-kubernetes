# EgressIP Workaround Script - Comprehensive Test Plan

## Overview

This test plan validates the workaround script that proactively migrates EgressIPs during node upgrades to prevent MAC duplicate issues during shutdown.

**Script Purpose**: Remove `egress-assignable` label from nodes when they're cordoned for MCO updates, forcing EgressIPs to migrate before shutdown.

## Prerequisites

### Cluster Requirements

- OpenShift 4.18+ cluster (for GARP fix verification)
- At least 3 worker nodes with `k8s.ovn.org/egress-assignable=""` label
- MachineConfigPool with upgradeable nodes (e.g., `worker`)
- Network access for external connectivity testing

### Tools Required

- `oc` CLI authenticated to cluster
- `jq` installed on machine running the script
- `tcpdump` or similar for ARP monitoring (optional but recommended)
- Terminal multiplexer (`tmux` or `screen`) recommended for monitoring

### Test Environment Setup

```bash
# Verify cluster version
oc version

# Verify egress-assignable nodes
oc get nodes -l k8s.ovn.org/egress-assignable="" -o wide

# Verify MCP status
oc get mcp

# Verify jq is installed
jq --version
```

## Pre-Flight Checks

Run these checks before starting any tests:

```bash
# 1. Verify no ongoing MCP updates
oc get mcp -o json | jq -r '.items[] | select(.status.conditions[] | select(.type=="Updating" and .status=="True")) | .metadata.name'
# Should return empty

# 2. Verify all nodes are Ready
oc get nodes -l k8s.ovn.org/egress-assignable="" --no-headers | grep -v " Ready"
# Should return empty

# 3. Check existing EgressIPs
oc get egressip -o wide

# 4. Verify GARP drop flows exist (4.18+)
for pod in $(oc get pod -n openshift-ovn-kubernetes -l app=ovnkube-node -o name | head -3); do
  echo "=== $pod ==="
  oc -n openshift-ovn-kubernetes exec -it $pod -c ovnkube-controller -- ovs-ofctl dump-flows br-ex | grep "arp_op=1.*actions=drop"
done

# 5. Verify script has execute permissions
chmod +x workaroundModified.sh
```

## Test Setup Scripts

### 1. Create Test EgressIPs

Create a setup script to deploy test EgressIPs:

**File: `test-setup-egressips.sh`**

```bash
#!/bin/bash
# Creates test EgressIP objects and test applications

set -e

NAMESPACE=${NAMESPACE:-egressip-test}

echo "Creating test namespace..."
oc create namespace $NAMESPACE 2>/dev/null || echo "Namespace already exists"

echo "Labeling namespace for EgressIP..."
oc label namespace $NAMESPACE egressip-test=true --overwrite

echo "Creating test application..."
cat <<EOF | oc apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: egress-test-app
  namespace: $NAMESPACE
spec:
  replicas: 3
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

echo "Waiting for pods to be ready..."
oc wait --for=condition=Ready pod -l app=egress-test -n $NAMESPACE --timeout=120s

echo "Getting available egress nodes and their secondary IPs..."
EGRESS_NODES=$(oc get nodes -l k8s.ovn.org/egress-assignable="" -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
echo "Available egress nodes:"
echo "$EGRESS_NODES"

echo ""
echo "Getting secondary IPs from egress nodes..."
echo "You'll need to identify available secondary IPs on your nodes."
echo "Run this on each node to see configured IPs:"
echo "  for node in \$(oc get nodes -l k8s.ovn.org/egress-assignable="" -o name); do"
echo "    echo \"=== \$node ===\""
echo "    oc debug \$node -- chroot /host ip addr show"
echo "  done"
echo ""
read -p "Enter a secondary IP available on egress nodes (e.g., 192.168.1.50): " EGRESS_IP1
read -p "Enter another secondary IP (e.g., 192.168.1.51): " EGRESS_IP2

echo "Creating EgressIP objects..."
cat <<EOF | oc apply -f -
apiVersion: v1
kind: EgressIP
metadata:
  name: test-egressip-1
spec:
  egressIPs:
  - $EGRESS_IP1
  namespaceSelector:
    matchLabels:
      egressip-test: "true"
---
apiVersion: v1
kind: EgressIP
metadata:
  name: test-egressip-2
spec:
  egressIPs:
  - $EGRESS_IP2
  namespaceSelector:
    matchLabels:
      egressip-test: "true"
EOF

echo "Waiting for EgressIPs to be assigned..."
sleep 10

echo "Verifying EgressIP assignments:"
oc get egressip -o wide

echo ""
echo "Test setup complete!"
echo "To verify egress traffic is working, exec into a pod and curl an external service that shows your IP:"
echo "  oc exec -n $NAMESPACE -it \$(oc get pod -n $NAMESPACE -l app=egress-test -o name | head -1) -- curl -s ifconfig.me"
echo "Expected IPs: $EGRESS_IP1 or $EGRESS_IP2"
```

### 2. Monitoring Script

Create a script to monitor events during testing:

**File: `test-monitor.sh`**

```bash
#!/bin/bash
# Monitors EgressIP assignments and node labels during testing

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
```

### 3. Validation Script

Create a script to validate the script's behavior:

**File: `test-validate.sh`**

```bash
#!/bin/bash
# Validates script behavior and checks for success criteria

set -e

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
```

### 4. Cleanup Script

**File: `test-cleanup.sh`**

```bash
#!/bin/bash
# Cleans up test resources

set -e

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
```

## Test Scenarios

### Test 1: DRY_RUN Mode Validation

**Objective**: Verify script runs without making any changes

**Steps**:
```bash
# 1. Set up test EgressIPs
./test-setup-egressips.sh

# 2. Identify a node with EgressIP
NODE_WITH_EIP=$(oc get egressip -o json | jq -r '.items[0].status.items[0].node')
echo "Node with EgressIP: $NODE_WITH_EIP"

# 3. Cordon the node manually
oc adm cordon $NODE_WITH_EIP

# 4. Run script in DRY_RUN mode
DRY_RUN=true ./workaroundModified.sh <<EOF
worker
EOF

# 5. Verify no labels were changed
oc get node $NODE_WITH_EIP --show-labels | grep egress-assignable
# Should still have egress-assignable label

# 6. Verify EgressIP didn't move
oc get egressip -o wide
# Should still be on the same node

# 7. Cleanup
oc adm uncordon $NODE_WITH_EIP
```

**Expected Results**:
- Script outputs "DRY_RUN: Would remove egress-assignable label from..."
- Node labels unchanged
- EgressIPs remain on original node
- Script continues monitoring until Ctrl+C

**Success Criteria**: ✅ No changes made, informational output only

---

### Test 2: Happy Path - Single Node Upgrade

**Objective**: Verify script correctly handles a single node upgrade

**Setup**:
```bash
# 1. Create test EgressIPs
./test-setup-egressips.sh

# 2. Start monitoring in separate terminal
./test-monitor.sh

# 3. Start script in separate terminal (wait for this step)
./workaroundModified.sh
# Enter "worker" when prompted
```

**Steps**:
```bash
# 4. Trigger a single node update by creating a dummy MachineConfig
cat <<EOF | oc apply -f -
apiVersion: machineconfiguration.openshift.io/v1
kind: MachineConfig
metadata:
  labels:
    machineconfiguration.openshift.io/role: worker
  name: 99-worker-test-$(date +%s)
spec:
  config:
    ignition:
      version: 3.2.0
    storage:
      files:
      - contents:
          source: data:text/plain;charset=utf-8;base64,dGVzdAo=
        mode: 0644
        path: /etc/workaround-test-$(date +%s)
        overwrite: true
EOF

# 5. Watch the monitoring terminal - you should see:
#    - MCP goes to Updating=True
#    - First node gets cordoned (unschedulable=true)
#    - Script removes egress-assignable label
#    - EgressIP migrates to another node
#    - Node goes through Working -> Done states
#    - Script re-adds egress-assignable label
#    - Process repeats for next node

# 6. Wait for MCP update to complete (can take 10-30 min per node)

# 7. Run validation
./test-validate.sh
```

**Expected Behavior**:
1. Script detects node cordoned
2. Script removes `egress-assignable` label
3. Script waits for EgressIP migration (should complete in <30s)
4. Node updates and reboots
5. Node comes back with MCO state=Done
6. Script re-adds `egress-assignable` label
7. EgressIPs redistribute
8. Script continues until all nodes updated
9. Script exits when MCP Updating=False

**Success Criteria**:
- ✅ No duplicate ARP warnings in logs
- ✅ EgressIPs migrate before node shutdown
- ✅ All nodes get egress-assignable label back
- ✅ Script exits cleanly when MCP update completes
- ✅ All validation checks pass

---

### Test 3: Multiple Nodes with Multiple EgressIPs

**Objective**: Verify script handles multiple concurrent node updates

**Setup**:
```bash
# 1. Create multiple EgressIP objects (4-6)
for i in {1..4}; do
  read -p "Enter secondary IP #$i: " IP
  cat <<EOF | oc apply -f -
apiVersion: v1
kind: EgressIP
metadata:
  name: test-egressip-multi-$i
spec:
  egressIPs:
  - $IP
  namespaceSelector:
    matchLabels:
      egressip-test: "true"
EOF
done

# 2. Verify distribution
oc get egressip -o wide

# 3. Adjust MCP maxUnavailable to allow 2 nodes at once
oc patch mcp worker --type merge -p '{"spec":{"maxUnavailable":2}}'

# 4. Start monitoring and script
# (same as Test 2)
```

**Steps**: Same as Test 2, but observe 2 nodes updating simultaneously

**Success Criteria**:
- ✅ Script handles multiple nodes in same iteration
- ✅ All EgressIPs migrate successfully
- ✅ No blocking/serialization (both nodes processed in parallel)
- ✅ All validation checks pass

---

### Test 4: Edge Case - Slow Migration

**Objective**: Test behavior when EgressIP migration takes >30 seconds

**Setup**:
```bash
# Create a scenario with many EgressIPs to slow down migration
# This is hard to test artificially - may need to simulate by:
# 1. Creating 20+ EgressIP objects
# 2. Temporarily blocking ovnkube-master (not recommended)
# 3. Observing natural slow migration in large cluster
```

**Expected Behavior**:
- Script waits 30 seconds for migration
- Logs warning: "WARNING: X EgressIP(s) still on node after 30 seconds"
- Script continues (doesn't block forever)

**Success Criteria**:
- ✅ Script doesn't hang indefinitely
- ✅ Warning message logged
- ✅ Script continues to next iteration

---

### Test 5: Error Handling - API Failures

**Objective**: Verify script handles transient API failures gracefully

**Setup**:
```bash
# Simulate API errors by introducing network latency or
# temporarily making API server slow
# This is difficult to test safely in production

# Alternative: Review code to ensure error handling is present
```

**What to verify in code review**:
- All `oc` commands have `2>/dev/null` or error handling
- Script uses `set -u` not `set -e` (doesn't exit on single command failure)
- Critical operations have `if !` checks with error messages

**Success Criteria**:
- ✅ Script logs errors but continues
- ✅ Script doesn't exit on single failed command

---

### Test 6: Edge Case - Script Starts Mid-Update

**Objective**: Verify script handles case where MCP update already in progress

**Steps**:
```bash
# 1. Trigger MCP update (Test 2)
# 2. Wait for first node to be cordoned
# 3. Start the script
# 4. Verify it picks up the already-cordoned node
```

**Expected Behavior**:
- Script processes the already-cordoned node on first iteration
- Removes label if node has EgressIPs
- Continues normally

**Success Criteria**:
- ✅ Script handles in-progress updates
- ✅ No nodes are missed
- ✅ All validation checks pass

---

### Test 7: Edge Case - No EgressIPs on Node

**Objective**: Verify script skips nodes without EgressIPs

**Steps**:
```bash
# 1. Create EgressIPs that only target 2 out of 3 nodes (using nodeSelector)
# 2. Trigger MCP update
# 3. Observe behavior when node without EgressIPs is cordoned
```

**Expected Behavior**:
- Script logs: "Node X is cordoned but has no EgressIPs assigned, no action needed"
- No label changes made
- Script continues

**Success Criteria**:
- ✅ Nodes without EgressIPs are skipped
- ✅ No unnecessary label changes

---

### Test 8: Verify GARP Fix Still Works

**Objective**: Confirm script doesn't interfere with 4.18+ GARP drop flows

**Steps**:
```bash
# Before test
for pod in $(oc get pod -n openshift-ovn-kubernetes -l app=ovnkube-node -o name | head -3); do
  echo "=== $pod ==="
  oc -n openshift-ovn-kubernetes exec -it $pod -- \
    ovs-ofctl dump-flows br-ex | grep "arp_op=1.*actions=drop"
done

# Run Test 2 (full upgrade)

# After test - verify flows still exist
for pod in $(oc get pod -n openshift-ovn-kubernetes -l app=ovnkube-node -o name | head -3); do
  echo "=== $pod ==="
  oc -n openshift-ovn-kubernetes exec -it $pod -- \
    ovs-ofctl dump-flows br-ex | grep "arp_op=1.*actions=drop"
done
```

**Success Criteria**:
- ✅ GARP drop flows exist before and after
- ✅ No GARP duplicate warnings in logs

---

## Test Execution Checklist

### Pre-Test
- [ ] Run pre-flight checks
- [ ] Create test EgressIPs with `test-setup-egressips.sh`
- [ ] Verify test app can reach external network with egress IP
- [ ] Start `test-monitor.sh` in separate terminal
- [ ] Take snapshot of cluster state

### During Test
- [ ] Start `workaroundModified.sh` in separate terminal
- [ ] Trigger MCP update
- [ ] Monitor both terminals
- [ ] Watch for errors or warnings
- [ ] Capture any unexpected behavior

### Post-Test
- [ ] Run `test-validate.sh`
- [ ] Check for duplicate ARP warnings: `oc logs -n openshift-ovn-kubernetes -l app=ovnkube-node --since=1h | grep -i duplicate`
- [ ] Verify all nodes have egress-assignable label back
- [ ] Verify no nodes stuck with node-needs-eiplabel
- [ ] Test egress connectivity still works
- [ ] Run `test-cleanup.sh`

### Documentation
- [ ] Record script output
- [ ] Note any warnings or errors
- [ ] Capture timing (how long migration took)
- [ ] Document any deviations from expected behavior

## Success Metrics

The script is considered **production-ready** if:

1. ✅ All EgressIPs migrate away from nodes before shutdown (0 failures)
2. ✅ No duplicate ARP/MAC warnings in OVN logs during entire test
3. ✅ All nodes regain egress-assignable label after update
4. ✅ Script exits cleanly when MCP update completes
5. ✅ No hanging or infinite loops observed
6. ✅ DRY_RUN mode works correctly
7. ✅ Script handles multiple nodes concurrently
8. ✅ Migration completes in <30s for typical configurations
9. ✅ Script logs are clear and helpful for troubleshooting
10. ✅ All validation checks pass

## Known Limitations & Notes

- Script requires `jq` to be installed
- Script assumes MCP name is provided correctly
- 30-second migration timeout may need adjustment for very large deployments (>20 EgressIPs)
- Script doesn't handle paused MCP updates
- Script should be run in a persistent session (tmux/screen) for long upgrades

## Troubleshooting

### Script doesn't detect cordoned node
- Check: `oc get mcp` - Is MCP actually updating?
- Check: `oc get nodes -l k8s.ovn.org/egress-assignable="" -o wide` - Is node cordoned?
- Verify script is using correct MCPNAME

### EgressIPs don't migrate
- Check ovnkube-master logs: `oc logs -n openshift-ovn-kubernetes -l app=ovnkube-master`
- Verify other nodes have egress-assignable label
- Check if EgressIP has nodeSelector that limits placement

### Script hangs
- Check if MCP_STATUS is being updated (add debug output)
- Verify oc commands are succeeding
- Check for network issues

### Node label not restored
- Check node MCO state: should be "Done"
- Check script logs for errors during label operation
- Manually restore: `oc label node/<node> k8s.ovn.org/egress-assignable="" node-needs-eiplabel-`

## Test Report Template

```
## EgressIP Workaround Script - Test Report

**Date**: YYYY-MM-DD
**Cluster Version**: X.Y.Z
**Node Count**: N
**EgressIP Count**: M

### Test Results

| Test Scenario | Result | Duration | Notes |
|---------------|--------|----------|-------|
| DRY_RUN Mode | PASS/FAIL | - | |
| Single Node Upgrade | PASS/FAIL | Xm | |
| Multiple Nodes | PASS/FAIL | Xm | |
| Slow Migration | PASS/FAIL | Xm | |
| Script Mid-Update | PASS/FAIL | Xm | |

### Validation Results

- Duplicate ARP Count: X
- Migration Success Rate: X/X (100%)
- Average Migration Time: Xs
- Script Exit Status: Clean/Error

### Issues Found

1. (if any)

### Recommendation

[ ] APPROVED for customer use
[ ] NEEDS REVISION

**Tested By**: Your Name
```
