# EgressIP Workaround Script - Live Cluster Testing Guide

## Cluster Status ✅

Your cluster is **ready for testing**:

- **Cluster**: OpenShift 4.21.0-nightly
- **Nodes**: 3 workers labeled with `k8s.ovn.org/egress-assignable`
- **EgressIPs Created**:
  - `test-egressip-1` (10.0.122.100) on `ip-10-0-122-34`
  - `test-egressip-2` (10.0.43.100) on `ip-10-0-43-72`
- **Test App**: Deployed in `egressip-test` namespace
- **Scripts**: All configured with correct KUBECONFIG

## Files Created

### Setup Scripts
- `00-cluster-setup.sh` - Initial cluster labeling (already run ✅)
- `01-add-secondary-ips-aws.sh` - Add AWS secondary IPs (optional)
- `02-test-script-logic-only.sh` - Quick test setup (already run ✅)

### Test Scripts
- `test-dryrun.sh` - Quick DRY_RUN test (already verified ✅)
- `test-monitor.sh` - Real-time monitoring dashboard
- `test-validate.sh` - Post-test validation
- `test-cleanup.sh` - Cleanup test resources

### Main Scripts
- `workaroundModified.sh` - The workaround script to test
- `WORKAROUND_TEST_PLAN.md` - Comprehensive test plan

## Quick Test Scenarios

### Test 1: DRY_RUN Verification (Already Passed ✅)

Verified the script correctly detects cordoned nodes and would remove labels.

### Test 2: Manual Node Cordon Test

**Purpose**: Test the script handles manual node operations

**Terminal 1 - Start Monitor:**
```bash
./test-monitor.sh
```

**Terminal 2 - Start Script:**
```bash
./workaroundModified.sh
# When prompted, enter: worker
# Script will loop, waiting for MCP updates
```

**Terminal 3 - Manual Test:**
```bash
export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig

# Cordon a node with EgressIP
oc adm cordon ip-10-0-122-34.us-west-1.compute.internal

# Wait 10-15 seconds - watch Terminal 1 (monitor)
# You should see:
# - Script detects node is cordoned
# - Script removes egress-assignable label
# - EgressIP migrates to ip-10-0-43-72 or ip-10-0-6-217
# - Script waits for migration (up to 30s)

# Uncordon the node
oc adm uncordon ip-10-0-122-34.us-west-1.compute.internal

# Stop the script in Terminal 2 (Ctrl+C)
```

**Expected Results:**
- ✅ Script detects cordoned node immediately
- ✅ Script removes `egress-assignable` label
- ✅ EgressIP migrates to another node
- ✅ Migration completes in <30 seconds
- ✅ No errors in script output

### Test 3: Full MCP Update Test (Most Realistic)

**Purpose**: Test with actual MCP rolling update

**Terminal 1 - Start Monitor:**
```bash
./test-monitor.sh
```

**Terminal 2 - Start Script:**
```bash
./workaroundModified.sh
# When prompted, enter: worker
```

**Terminal 3 - Trigger Update:**
```bash
export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig

# Create a dummy MachineConfig to trigger rolling update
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

# Watch the monitor - you should see:
# 1. MCP goes to Updating=True
# 2. First worker gets cordoned
# 3. Script removes egress-assignable label
# 4. EgressIP migrates away
# 5. Node updates and reboots
# 6. Node comes back with state=Done
# 7. Script re-adds egress-assignable label
# 8. Process repeats for next 2 workers
# 9. Script exits when MCP Updating=False

# This will take 30-60 minutes (10-20 min per node)
```

**Monitor in Terminal 1 - Watch For:**
```
### MCP Status ###
NAME     UPDATING   UPDATED   TOTAL
worker   True       0         3      ← Update in progress

### Egress-Assignable Nodes ###
NAME                                    SCHEDULABLE   MCO_STATE
ip-10-0-122-34...                      true          Working   ← Being updated
ip-10-0-43-72...                       false         <none>    ← Label removed
ip-10-0-6-217...                       false         <none>    ← Available

### EgressIP Assignments ###
EGRESSIP_NAME     IP            ASSIGNED_NODE
test-egressip-1   10.0.122.100  ip-10-0-43-72...    ← Migrated!
test-egressip-2   10.0.43.100   ip-10-0-6-217...    ← On different node
```

**After Update Completes:**
```bash
# Run validation
./test-validate.sh

# Check for duplicate ARP warnings
oc logs -n openshift-ovn-kubernetes -l app=ovnkube-node --since=1h | grep -i duplicate
# Should return empty or very few results
```

**Expected Results:**
- ✅ All 3 workers update successfully
- ✅ EgressIPs migrate before each node shutdown
- ✅ All nodes regain `egress-assignable` label after update
- ✅ Script exits cleanly when MCP update completes
- ✅ No duplicate ARP/MAC warnings in logs
- ✅ All validation checks pass

### Test 4: Verify GARP Flows (Post-EgressIP Creation)

```bash
export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig

# Check for GARP drop flows on nodes with EgressIPs
for node in ip-10-0-122-34 ip-10-0-43-72; do
  pod=$(oc get pod -n openshift-ovn-kubernetes -l app=ovnkube-node \
    --field-selector spec.nodeName=$node.us-west-1.compute.internal \
    -o jsonpath='{.items[0].metadata.name}')
  echo "=== $node ==="
  oc -n openshift-ovn-kubernetes exec $pod -- \
    ovs-ofctl dump-flows br-ex | grep "arp_op=1.*actions=drop"
done
```

**Expected**: Should see GARP drop flows on nodes with assigned EgressIPs

## Test Report Template

After completing tests, fill this out:

```markdown
## EgressIP Workaround Script - Test Report

**Date**: $(date +%Y-%m-%d)
**Cluster Version**: 4.21.0-nightly
**Tester**: Your Name

### Test Results

| Test | Result | Duration | Notes |
|------|--------|----------|-------|
| DRY_RUN Mode | PASS ✅ | - | Correctly detected cordoned node, no changes made |
| Manual Cordon | PASS/FAIL | - | |
| Full MCP Update | PASS/FAIL | Xm | |

### Observations

**Script Behavior:**
- Detected cordoned nodes: YES/NO
- Removed labels correctly: YES/NO
- Waited for migration: YES/NO
- Re-added labels after update: YES/NO
- Script exited cleanly: YES/NO

**EgressIP Migration:**
- Average migration time: X seconds
- All migrations successful: YES/NO
- Any timeouts (>30s): YES/NO

**Duplicate ARP Issues:**
- Duplicate ARP warnings found: X
- Duplicate MAC warnings found: X
- Total duration of test: X hours

### Issues Found

1. (List any issues, errors, or unexpected behavior)

### Validation Results

```bash
# Paste output of ./test-validate.sh here
```

### Logs

```bash
# Paste any relevant error messages or warnings
```

### Recommendation

[ ] ✅ APPROVED - Script is production-ready for customer use
[ ] ⚠️  NEEDS REVISION - Issues found, see above
[ ] ❌ FAILED - Critical issues, do not provide to customer

### Next Steps

- (What needs to happen next)
```

## Cleanup

After testing is complete:

```bash
# Clean up test resources
./test-cleanup.sh

# Verify cleanup
export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig
oc get egressip
oc get ns egressip-test
oc get nodes -l node-needs-eiplabel=true

# All should return "No resources found"
```

## Troubleshooting

### Script doesn't detect cordoned node

**Check MCP status:**
```bash
oc get mcp
# If UPDATING=False, the script won't process nodes
# The node must be cordoned as part of an MCP update
```

### EgressIP doesn't migrate

**Check other nodes:**
```bash
oc get nodes -l k8s.ovn.org/egress-assignable="" -o wide
# At least 2 nodes should have the label for migration to work
```

**Check ovnkube-master logs:**
```bash
oc logs -n openshift-ovn-kubernetes -l app=ovnkube-master --tail=50
```

### Script hangs or loops forever

**Check if MCP is actually updating:**
```bash
oc get mcp -o json | jq '.items[] | select(.status.conditions[] | select(.type=="Updating" and .status=="True")) | .metadata.name'
# Should return "worker" if update is in progress
# If empty, script will loop forever waiting for update
```

**Solution**: Press Ctrl+C to stop the script when MCP is not updating

## Files to Share with Coworker

When providing to customer/coworker, share:

1. ✅ `workaroundModified.sh` - The main script
2. ✅ `WORKAROUND_TEST_PLAN.md` - Full test plan
3. ✅ Your completed test report (from template above)
4. ✅ Any relevant logs showing successful migration

## Success Criteria

Before approving for customer use, ensure:

- [x] DRY_RUN mode works correctly ✅
- [ ] Script detects cordoned nodes
- [ ] Script removes egress-assignable label
- [ ] EgressIPs migrate within 30 seconds
- [ ] Script re-adds label when node is Done
- [ ] Script exits cleanly when MCP update completes
- [ ] No duplicate ARP/MAC warnings in logs
- [ ] All validation checks pass
- [ ] No script errors or hangs

**Current Status**: 1/8 tests passed - DRY_RUN verified ✅

Ready to continue testing!
