# Egress IP Duplicate ARP Test Scripts

This directory contains test scripts for reproducing and analyzing duplicate ARP issues during egress IP migration.

## Overview

There are **TWO DISTINCT ISSUES** that can cause duplicate ARPs:

1. **Issue A: GARP Duplicates** (startup) - ✅ FIXED in OpenShift 4.18+
2. **Issue B: MAC Duplicates** (shutdown) - ❌ UNFIXED

These scripts help you:
- Set up a test environment
- Monitor for duplicate ARPs
- Trigger egress IP migration
- Distinguish between Issue A and Issue B
- Analyze results

## Scripts

### 1. egressip-duplicate-arp-setup.sh

Sets up the test environment:
- Labels worker nodes for egress IP assignment
- Creates test namespace
- Creates egress IP object
- Waits for initial assignment

**Usage:**
```bash
# Use default egress IP (192.168.1.100)
./egressip-duplicate-arp-setup.sh

# Use custom egress IP
EGRESS_IP=10.0.0.100 ./egressip-duplicate-arp-setup.sh

# Label 5 worker nodes instead of default 3
WORKER_NODES=5 ./egressip-duplicate-arp-setup.sh
```

### 2. egressip-duplicate-arp-monitor.sh

Monitors for duplicate ARP entries:
- Captures ARP traffic via tcpdump
- Distinguishes GARP announcements vs ARP replies
- Identifies duplicate MAC addresses
- Generates analysis report

**Usage:**
```bash
# Monitor on auto-detected interface for 5 minutes
./egressip-duplicate-arp-monitor.sh

# Monitor on specific interface for 10 minutes
INTERFACE=eth0 DURATION=600 ./egressip-duplicate-arp-monitor.sh

# Use custom egress IP
EGRESS_IP=10.0.0.100 ./egressip-duplicate-arp-monitor.sh
```

**Output:**
- `tcpdump-TIMESTAMP.log`: Raw tcpdump output
- `tcpdump-TIMESTAMP.pcap`: Packet capture (for Wireshark analysis)
- `garp-TIMESTAMP.log`: GARP announcements only (Issue A)
- `arp-reply-TIMESTAMP.log`: ARP replies only (Issue B)
- `arp-summary-TIMESTAMP.log`: Analysis summary

### 3. egressip-duplicate-arp-trigger.sh

Triggers egress IP migration using different methods:
- **pod-delete**: Delete ovnkube-node pod (tests Issue A)
- **node-drain**: Drain node (tests Issue B)
- **node-reboot**: Reboot node (tests Issue B, most realistic)

**Usage:**
```bash
# Test Issue A (GARP duplicates during startup)
TRIGGER_METHOD=pod-delete ./egressip-duplicate-arp-trigger.sh

# Test Issue B (MAC duplicates during shutdown)
TRIGGER_METHOD=node-drain ./egressip-duplicate-arp-trigger.sh

# Test Issue B with actual node reboot (WARNING: destructive)
TRIGGER_METHOD=node-reboot ./egressip-duplicate-arp-trigger.sh
```

## Complete Test Workflow

### Test Issue A (GARP Duplicates - Startup)

This tests whether the GARP drop flow fix is working.

**Terminal 1** (Monitoring):
```bash
./egressip-duplicate-arp-monitor.sh
```

**Terminal 2** (Trigger):
```bash
# Wait for monitoring to start, then trigger
TRIGGER_METHOD=pod-delete ./egressip-duplicate-arp-trigger.sh
```

**Expected Results:**

| Scenario | GARP Count | Result |
|----------|------------|--------|
| OpenShift 4.17 or earlier (no fix) | Multiple GARPs from different nodes | ❌ Issue A present |
| OpenShift 4.18+ (fix active) | Zero or minimal GARPs | ✅ Issue A fixed |

**Analysis:**
- Check `garp-TIMESTAMP.log` for GARP broadcasts
- Look for `dl_dst=ff:ff:ff:ff:ff:ff, arp_op=1` in tcpdump
- Duration should be < 10 seconds if Issue A is present

### Test Issue B (MAC Duplicates - Shutdown)

This tests whether MAC duplicates occur during node shutdown.

**Terminal 1** (Monitoring):
```bash
# Run for longer duration (Issue B can last 1-20 minutes)
DURATION=1200 ./egressip-duplicate-arp-monitor.sh
```

**Terminal 2** (Trigger):
```bash
# Use node-drain to simulate graceful shutdown
TRIGGER_METHOD=node-drain ./egressip-duplicate-arp-trigger.sh

# OR use node-reboot for realistic test (destructive)
# TRIGGER_METHOD=node-reboot ./egressip-duplicate-arp-trigger.sh
```

**Expected Results:**

| Scenario | ARP Reply Count | Unique MACs | Result |
|----------|-----------------|-------------|--------|
| All versions (Issue B unfixed) | Multiple unicast ARP replies | 2+ MACs | ❌ Issue B present |
| After upstream fix (future) | Single ARP reply | 1 MAC | ✅ Issue B fixed |

**Analysis:**
- Check `arp-reply-TIMESTAMP.log` for unicast ARP replies
- Look for multiple MAC addresses in summary
- Duration can be 24 seconds to 20+ minutes depending on shutdown speed

### Verification Checklist

After running tests, verify:

**For Issue A:**
- [ ] Check OVS flows: `oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- ovs-ofctl dump-flows br-ex | grep arp_op=1`
  - If priority 498/499 flows present → Fix is active
  - If no flows → Fix not active
- [ ] Check configuration: `oc get network.operator cluster -o yaml`
  - EnableInterconnect: true
  - EnableEgressIP: true
  - gatewayConfig.mode: shared
- [ ] Check logs: `oc -n openshift-ovn-kubernetes logs <ovnkube-node-pod> | grep GARP`
  - Look for "Removing flows to drop GARP"

**For Issue B:**
- [ ] Capture br-ex state during shutdown
- [ ] Document cri-o exit timing
- [ ] Measure duplicate MAC duration (from reassignment to cri-o exit)
- [ ] Check for hung shutdown processes

## Interpreting Results

### GARP Announcements (Issue A)

**Indicators:**
- Broadcast to `ff:ff:ff:ff:ff:ff`
- ARP opcode 1 (request)
- Appears during **ovnkube-node startup**
- Duration: 2-10 seconds

**Example tcpdump line:**
```
12:34:56.789 ARP, Request who-has 192.168.1.100 tell 192.168.1.100, length 28
  ff:ff:ff:ff:ff:ff > Broadcast
```

### ARP Replies (Issue B)

**Indicators:**
- Unicast responses (not broadcast)
- Multiple MAC addresses reply to same IP
- Appears during **node shutdown**
- Duration: 24 sec to 20+ minutes

**Example tcpdump lines:**
```
12:34:56.789 ARP, Reply 192.168.1.100 is-at 00:50:56:86:40:ab, length 28
12:34:56.790 ARP, Reply 192.168.1.100 is-at 00:50:56:86:3a:58, length 28
  ↑ Two different MACs for same IP = Issue B
```

### Summary Analysis

The monitoring script generates a summary with:
- GARP announcement count (Issue A indicator)
- ARP reply count (Issue B indicator)
- Unique MAC count (duplicate detector)
- OVS GARP drop flows (fix verification)

**Decision Matrix:**

| GARP Count | ARP Reply MACs | Diagnosis |
|------------|----------------|-----------|
| High | 1 | Issue A present, Issue B not present |
| Low/Zero | 2+ | Issue A fixed, Issue B present ← Customer scenario |
| High | 2+ | Both issues present (OpenShift 4.17 or earlier) |
| Low/Zero | 1 | Both issues fixed (future state) |

## Troubleshooting

### tcpdump permission denied

Run on a cluster node or use a network tap/mirror port.

### Interface not found

Specify the interface manually:
```bash
INTERFACE=<your-interface> ./egressip-duplicate-arp-monitor.sh
```

### Egress IP not assigned

Check egress IP conditions:
```bash
oc get egressip test-egressip -o yaml
oc get nodes -l k8s.ovn.org/egress-assignable
```

### No duplicate ARPs captured

This could mean:
1. Fix is working (for Issue A)
2. Issue B is not present (unlikely)
3. Wrong network interface
4. Egress IP not actually in use

### Node drain hangs

This can happen if:
- PodDisruptionBudgets are blocking eviction
- Pods are not terminating gracefully
- Node has local storage pods

Use `--force` and `--grace-period=0` if needed (testing only).

## Cleanup

To remove test resources:

```bash
# Delete egress IP object
oc delete egressip test-egressip

# Delete test namespace
oc delete namespace eip-test

# Remove labels from nodes
oc label node <node-name> k8s.ovn.org/egress-assignable-

# Uncordon nodes (if drained)
oc adm uncordon <node-name>
```

## Advanced Usage

### Test with Customer Workaround Script

To test if the customer's workaround script prevents duplicates:

1. Set up monitoring
2. Run the customer's workaround script in the background
3. Trigger MCO upgrade on a node
4. Compare results with and without workaround

### Continuous Testing

For repeated tests (e.g., during development):

```bash
#!/bin/bash
# Run tests in loop
for i in {1..10}; do
    echo "=== Test iteration $i ==="
    ./egressip-duplicate-arp-setup.sh
    ./egressip-duplicate-arp-monitor.sh &
    MONITOR_PID=$!
    sleep 5
    TRIGGER_METHOD=pod-delete ./egressip-duplicate-arp-trigger.sh
    wait $MONITOR_PID
    sleep 30  # Wait for stabilization
done
```

### Integration with CI/CD

Scripts can be integrated into automated testing:

```bash
#!/bin/bash
# Exit code indicates test result
./egressip-duplicate-arp-setup.sh
./egressip-duplicate-arp-monitor.sh &
MONITOR_PID=$!
TRIGGER_METHOD=pod-delete ./egressip-duplicate-arp-trigger.sh
wait $MONITOR_PID

# Check for duplicates in summary
if grep -q "Multiple MACs detected" /tmp/egressip-arp-test/arp-summary-*.log; then
    echo "FAIL: Duplicate MACs detected"
    exit 1
else
    echo "PASS: No duplicate MACs"
    exit 0
fi
```

## References

- Issue A (GARP Duplicates): FDP-1537, OCPBUGS-42303
- Issue B (MAC Duplicates): Under investigation by Red Hat
- Fix commits: 82fc3bf7a, 5b5380318, 3b5da01cb

## Support

For questions or issues with these scripts:
1. Check script output and logs
2. Review the main analysis document: `EGRESSIP_DUPLICATE_ARP_ANALYSIS.md`
3. File a bug in the ovn-kubernetes repository
