# Issue B (MAC Duplicates During Shutdown) Investigation Guide

## Overview

**Issue B** is the shutdown-time duplicate ARP problem where multiple MAC addresses respond for the same egress IP during node reboot. Unlike Issue A (GARP duplicates), Issue B is **UNFIXED in all OpenShift versions** including 4.18+.

This guide provides step-by-step procedures for investigating Issue B.

---

## Quick Reference

**What**: Multiple MAC addresses respond to ARP requests for the same egress IP
**When**: During node shutdown/reboot
**Why**: br-ex interface on shutting-down node retains egress IP after reassignment
**Duration**: 24 seconds to 1.5+ minutes (normal), 10-20+ minutes (slow/hung shutdown)
**Fix Status**: ❌ UNFIXED (under Red Hat investigation)

---

## Prerequisites

### Required Access

- [ ] OpenShift cluster access (cluster-admin)
- [ ] Node console access (for shutdown timing analysis)
- [ ] Network monitoring capability (tcpdump on gateway or tap)
- [ ] SSH/oc debug access to nodes

### Required Tools

- [ ] `oc` CLI
- [ ] `tcpdump`
- [ ] `wireshark` (optional, for packet analysis)
- [ ] `jq` (for JSON parsing)
- [ ] Text editor for timeline documentation

---

## Phase 1: Confirm Issue B Presence

### Step 1.1: Verify Customer Symptoms

**Check symptom timing**:

✅ **Issue B indicators**:
- Duplicates appear during **node shutdown** (not startup)
- Duration is **> 20 seconds** (usually 24 sec to 1.5+ min)
- Multiple MAC addresses respond to same egress IP

❌ **NOT Issue B** (likely Issue A):
- Duplicates appear during ovnkube-node **startup/restart**
- Duration is **< 10 seconds**
- Only GARP broadcasts observed (no unicast ARP replies)

### Step 1.2: Capture ARP Traffic

**Setup tcpdump**:

```bash
# Find the egress IP to monitor
EGRESS_IP=$(oc get egressip -o jsonpath='{.items[0].status.items[0].egressIP}')
echo "Monitoring egress IP: ${EGRESS_IP}"

# Start tcpdump (on gateway or monitoring node)
INTERFACE="eth0"  # Adjust to your network interface
tcpdump -i ${INTERFACE} -nn arp host ${EGRESS_IP} -w /tmp/egressip-shutdown.pcap | tee /tmp/egressip-shutdown.log
```

**Trigger node shutdown**:

In a separate terminal:
```bash
# Get node with egress IP
NODE=$(oc get egressip -o jsonpath='{.items[0].status.items[0].node}')
echo "Node with egress IP: ${NODE}"

# Cordon and drain (simulates upgrade)
oc adm cordon ${NODE}
oc adm drain ${NODE} --ignore-daemonsets --delete-emptydir-data --force

# OR trigger actual reboot (CAUTION: destructive)
# oc debug node/${NODE} -- chroot /host systemctl reboot
```

**Monitor for duplicates**:

Watch the tcpdump output for:
1. **Before shutdown**: Single MAC responds
2. **After reassignment**: Multiple MACs respond (DUPLICATE)
3. **After cri-o exit**: Single MAC responds again (new node)

**Example output showing Issue B**:

```
12:34:56.100 ARP, Reply 10.74.235.124 is-at 00:50:56:86:40:ab, length 28
12:34:56.101 ARP, Reply 10.74.235.124 is-at 00:50:56:86:3a:58, length 28
  ↑ TWO different MACs = Issue B present
```

### Step 1.3: Verify br-ex Interface State

**During shutdown, check if egress IP is still on br-ex**:

```bash
# While node is shutting down (before cri-o exits)
NODE="<node-being-shutdown>"
EGRESS_IP="<egress-ip-address>"

# Check br-ex interface
oc debug node/${NODE} -- chroot /host ip a s br-ex | grep ${EGRESS_IP}
```

**Expected result if Issue B present**:
```
inet 10.74.235.124/32 scope global br-ex
   ↑ Egress IP still configured on br-ex (should have been removed)
```

**If egress IP is present on br-ex**: ✅ **Issue B confirmed**

**If egress IP is NOT on br-ex**: ❌ Issue B may not be present (or already cleaned up)

---

## Phase 2: Document Shutdown Timeline

### Step 2.1: Capture Key Timestamps

Create a timeline document tracking these events:

| Event | Timestamp | Command/Evidence |
|-------|-----------|------------------|
| **T+0: Reboot initiated** | [TIME] | `oc debug node/${NODE} -- chroot /host systemctl reboot` |
| **T+X: Node cordoned** | [TIME] | `oc get node ${NODE} -o jsonpath='{.spec.unschedulable}'` → true |
| **T+Y: Egress IP reassigned** | [TIME] | `oc get egressip -w` (watch for node change) |
| **T+Z: Duplicate MACs appear** | [TIME] | tcpdump shows multiple MACs |
| **T+A: cri-o exits** | [TIME] | Check `/var/log/crio/crio.log` or console logs |
| **T+B: Duplicate MACs disappear** | [TIME] | tcpdump shows single MAC only |

**Critical calculation**:

```
Duplicate MAC Window = T+B - T+Z
Cleanup Delay = T+A - T+Y  (time from reassignment to cri-o exit)
```

**Normal values**:
- Duplicate MAC Window: 24 seconds to 1.5 minutes
- Cleanup Delay: 24 seconds to 1.5 minutes

**Abnormal values** (requires further investigation):
- Duplicate MAC Window: > 2 minutes
- Cleanup Delay: > 2 minutes

### Step 2.2: Collect Console Logs

**Get node console logs** (method varies by platform):

**For baremetal/VMware**:
- Access iDRAC/iLO/vSphere console
- Capture logs from reboot command to cri-o exit

**For cloud (AWS/Azure/GCP)**:
- Use platform-specific console output capture
- `oc debug node/${NODE}` before reboot to capture logs

**Key log lines to find**:

1. **Reboot initiation**:
```
systemd[1]: Shutting down...
```

2. **Pod terminations**:
```
kubelet[...]: Killing container...
```

3. **cri-o shutdown**:
```
crio[...]: Stopping CRI-O...
crio[...]: Exited
```

4. **br-ex destruction**:
```
systemd-networkd[...]: br-ex: Lost carrier
ip[...]: Deleted [...] dev br-ex
```

### Step 2.3: Collect OVN/OVS Logs

**Before shutdown, capture baseline**:

```bash
NODE="<node-with-egressip>"

# Get ovnkube-node pod on this node
POD=$(oc -n openshift-ovn-kubernetes get pod --field-selector=spec.nodeName=${NODE} -l app=ovnkube-node -o name | head -n 1)

# Check br-ex configuration
oc -n openshift-ovn-kubernetes exec -it ${POD} -- ip a s br-ex

# Check OVS flows
oc -n openshift-ovn-kubernetes exec -it ${POD} -- ovs-ofctl dump-flows br-ex

# Save logs
oc -n openshift-ovn-kubernetes logs ${POD} > /tmp/${NODE}-ovnkube-node-before.log
```

**After shutdown, check new node**:

```bash
NEW_NODE=$(oc get egressip -o jsonpath='{.items[0].status.items[0].node}')

# Get ovnkube-node pod on new node
POD=$(oc -n openshift-ovn-kubernetes get pod --field-selector=spec.nodeName=${NEW_NODE} -l app=ovnkube-node -o name | head -n 1)

# Check br-ex configuration (should have egress IP)
oc -n openshift-ovn-kubernetes exec -it ${POD} -- ip a s br-ex

# Save logs
oc -n openshift-ovn-kubernetes logs ${POD} > /tmp/${NEW_NODE}-ovnkube-node-after.log
```

---

## Phase 3: Analyze Extended Duration (10-20 Minutes)

If the customer reports duplicate windows significantly longer than the normal 24 sec - 1.5 min range, investigate why shutdown is taking so long.

### Step 3.1: Check for Hung Shutdown Processes

**During shutdown, check running processes**:

```bash
NODE="<node-shutting-down>"

# Get process list
oc debug node/${NODE} -- chroot /host ps auxf > /tmp/${NODE}-processes.txt

# Check for processes stuck in D state (uninterruptible sleep)
oc debug node/${NODE} -- chroot /host ps aux | awk '$8 ~ /D/ {print}'
```

**Common culprits**:
- Stuck containers (not terminating)
- Storage I/O waits (NFS, iSCSI, Ceph)
- Network file systems (hung mounts)
- kubelet not draining pods properly

### Step 3.2: Check cri-o Exit Timing

**Check cri-o logs for delays**:

```bash
# On the node (via console or oc debug before shutdown)
tail -f /var/log/crio/crio.log

# Look for:
# - When cri-o receives shutdown signal
# - How long it takes to stop containers
# - When cri-o finally exits
```

**Example analysis**:

```
[TIME 1] crio[PID]: Received signal to shutdown
[TIME 2] crio[PID]: Stopping container ...
[TIME 2 + 5min] crio[PID]: Container still not stopped
[TIME 2 + 10min] crio[PID]: Forcefully killing container
[TIME 2 + 10min + 30s] crio[PID]: Exited
  ↑ 10+ minute delay in stopping containers
```

**If cri-o takes > 2 minutes to exit**: Investigate why containers are not stopping.

### Step 3.3: Check MCO Drain Logs

**Check if MCO drain is hanging**:

```bash
# Get MCO operator logs
oc -n openshift-machine-config-operator logs deployment/machine-config-operator | grep -A 20 ${NODE}

# Check for:
# - PodDisruptionBudget violations
# - Pods not evicting
# - Drain timeouts
```

**Common issues**:
- PDBs blocking eviction
- StatefulSets not scaling down
- Local storage pods (cannot be evicted)
- DaemonSets blocking (should use --ignore-daemonsets)

### Step 3.4: Check for Node Health Issues

**Before shutdown, check node health**:

```bash
NODE="<node>"

# Check node conditions
oc get node ${NODE} -o jsonpath='{.status.conditions}' | jq

# Check for NotReady, DiskPressure, MemoryPressure, etc.

# Check kubelet logs
oc debug node/${NODE} -- chroot /host journalctl -u kubelet -n 100

# Check for errors, warnings about:
# - Container runtime issues
# - Storage issues
# - Network issues
```

### Step 3.5: Document Extended Duration Root Cause

**Create timeline with delays identified**:

```
T+0:     Reboot command issued
T+30s:   Node cordoned (normal)
T+1m:    Pods draining (normal)
T+2m:    Egress IP reassigned (normal)
T+2m:    Duplicate MACs appear (normal so far)
T+5m:    [DELAY] cri-o still running (should have exited by now)
T+10m:   [DELAY] Container X still not stopped
T+15m:   [DELAY] cri-o forcefully killing containers
T+18m:   [DELAY] cri-o exits
T+18m:   Duplicate MACs disappear
  ↑ 16-minute delay caused by stuck containers
```

**Root cause summary**: [Describe what caused the delay]

**Recommendation**: [File separate BZ for node shutdown delay issue]

---

## Phase 4: Comparative Testing

### Step 4.1: Test Without Workaround

**Reproduce Issue B in controlled environment**:

1. Setup test cluster (same version as customer)
2. Configure egress IP
3. Monitor with tcpdump
4. Trigger node reboot
5. Measure duplicate MAC window

**Expected result**: Duplicate MACs for 24 sec to 1.5 min (or customer's duration)

### Step 4.2: Test With Workaround

**Deploy customer's workaround script**:

1. Run workaround script in background
2. Configure egress IP
3. Monitor with tcpdump
4. Trigger MCO upgrade
5. Measure duplicate MAC window

**Expected result**: Near-zero duplicate MAC window (workaround migrates egress IP proactively)

### Step 4.3: Compare Results

| Metric | Without Workaround | With Workaround | Improvement |
|--------|-------------------|----------------|-------------|
| Duplicate MAC count | [X] | [Y] | [X-Y] |
| Duplicate duration | [A seconds] | [B seconds] | [A-B seconds] |
| Connection failures | [Yes/No] | [Yes/No] | [Better/Worse/Same] |

**Verdict**:
- [ ] ✅ Workaround effective (significant improvement)
- [ ] ⚠️ Workaround partially effective (some improvement)
- [ ] ❌ Workaround ineffective (no improvement)

---

## Phase 5: Evidence Package for Escalation

### Step 5.1: Required Evidence Checklist

For filing BZ or escalating to product team:

**Required**:
- [ ] tcpdump/pcap showing duplicate MAC addresses
- [ ] Timeline with timestamps (from Phase 2)
- [ ] br-ex interface dump showing egress IP persisting
- [ ] Customer OpenShift version and OVN-Kubernetes commit
- [ ] Customer case number and business impact description

**Highly Recommended**:
- [ ] cri-o logs showing exit timing
- [ ] Console logs showing shutdown sequence
- [ ] ovnkube-controller logs showing reassignment
- [ ] ovnkube-node logs from old and new nodes
- [ ] Test results showing workaround effectiveness

**Optional but Helpful**:
- [ ] Video/screenshot of duplicate MAC issue
- [ ] Network diagram showing topology
- [ ] External service failure logs (if applicable)

### Step 5.2: Evidence Organization

Create a directory structure:

```
issue-b-evidence/
├── tcpdump/
│   ├── egressip-shutdown.pcap
│   ├── egressip-shutdown.log
│   └── analysis-summary.txt
├── logs/
│   ├── ovnkube-controller.log
│   ├── ovnkube-node-old.log
│   ├── ovnkube-node-new.log
│   ├── crio.log
│   └── console.log
├── configs/
│   ├── network-operator.yaml
│   ├── egressip-object.yaml
│   └── cluster-version.txt
├── timeline/
│   └── shutdown-timeline.md
└── README.md  (summary of evidence)
```

### Step 5.3: BZ Filing Template

**Title**: Egress IP MAC duplicates during node shutdown (br-ex cleanup race)

**Component**: Networking / OVN-Kubernetes

**Version**: [Customer OpenShift version]

**Description**:

```
Summary:
During node shutdown/reboot, egress IPs remain configured on the br-ex interface
of the shutting-down node even after ovnkube-controller has reassigned them to
a different node. This causes multiple MAC addresses to respond to ARP requests
for the same egress IP, resulting in connection failures.

Environment:
- OpenShift version: [VERSION]
- OVN-Kubernetes commit: [COMMIT]
- Platform: [VMware / AWS / etc.]
- Gateway mode: Shared
- Interconnect: Enabled

Reproduction:
1. Configure egress IP on node A
2. Initiate node A reboot
3. ovnkube-controller reassigns egress IP to node B
4. Node A's br-ex interface still has egress IP configured
5. Both node A and node B respond to ARP requests
6. Duplicates persist until cri-o exits on node A (24 sec to 20+ min)

Impact:
- External services with whitelisted egress IPs experience connection failures
- Duration: [SPECIFY - e.g., "10-20 minutes during customer upgrades"]
- Affects all pods using the egress IP

Root Cause:
ovnkube-controller on the shutting-down node is terminated before it can remove
the egress IP from the br-ex interface. The interface persists until cri-o exits,
continuing to respond to ARP requests.

Evidence:
- tcpdump showing duplicate MACs: [ATTACH]
- br-ex interface dump: [ATTACH]
- Timeline documentation: [ATTACH]
- Customer case: [CASE NUMBER]

Related Issues:
- FDP-1537: GARP duplicate issue (separate, fixed in 4.18+)
- OCPBUGS-42303: GARP race fix (does not address this shutdown issue)

Workaround:
Customer has developed a script to proactively migrate egress IPs before shutdown.
This is effective but not a permanent solution.

Request:
Please prioritize a permanent fix for this issue. It affects all OpenShift versions
including 4.18+, and customers are experiencing significant business impact.

Red Hat Testing:
Rupesh Patel confirmed this issue in 4.19.21 baremetal testing, observing
24 sec to 1.5 min duplicate windows.
```

**Severity**: High (business impact)

**Attachments**:
- [Upload evidence package]

---

## Phase 6: Workaround Validation

### Step 6.1: Test Original Workaround

**Deploy customer's original script**:

```bash
# Copy original script
cp customer-workaround/original-workaround.sh /usr/local/bin/

# Run in background
./original-workaround.sh &

# Monitor effectiveness
tail -f /var/log/messages  # or wherever script output goes
```

**Measure**:
- Does it detect cordoned nodes correctly?
- Does it delete ovnkube-node pods at the right time?
- Does egress IP migrate before shutdown?
- Are duplicate MACs eliminated or reduced?

### Step 6.2: Test Enhanced Workaround

**Deploy enhanced version**:

```bash
# Copy enhanced script
cp customer-workaround/enhanced-workaround.sh /usr/local/bin/

# Configure
export LOG_FILE=/var/log/egressip-workaround.log
export MIGRATION_WAIT=30

# Run
./enhanced-workaround.sh
```

**Monitor logs**:

```bash
tail -f /var/log/egressip-workaround.log

# Look for:
# - Node detection
# - Egress IP migration confirmation
# - Timing information
# - Any errors or warnings
```

### Step 6.3: Validate Effectiveness

**Success criteria**:

- [ ] ✅ Duplicate MAC window reduced to < 10 seconds (from 24+ sec)
- [ ] ✅ No connection failures during migration
- [ ] ✅ Egress IPs successfully migrate before shutdown
- [ ] ✅ No operational issues with script

**Failure criteria**:

- [ ] ❌ Duplicate MACs still occur with same duration
- [ ] ❌ Script causes issues (pod deletion failures, etc.)
- [ ] ❌ Egress IPs not migrating properly

---

## Quick Troubleshooting

### Symptom: No duplicate MACs captured in tcpdump

**Possible causes**:
- Wrong network interface
- Egress IP not actually in use during test
- ARP cache hiding duplicates

**Resolution**:
- Verify interface with `ip route`
- Generate traffic using egress IP
- Clear ARP cache: `ip -s -s neigh flush all`

### Symptom: br-ex shows egress IP removed before shutdown

**Possible causes**:
- Shutdown was slow enough for cleanup to complete
- Script/manual intervention removed it
- Not experiencing Issue B

**Resolution**:
- Trigger faster shutdown (reboot instead of drain)
- Check logs for cleanup events
- May not be experiencing Issue B

### Symptom: Extended shutdown duration cannot be explained

**Possible causes**:
- Platform-specific issue (VMware tools, cloud agent)
- Hardware issues
- Kernel/systemd bugs

**Resolution**:
- Compare to other nodes (is it node-specific?)
- Check platform-specific logs
- Engage platform support team

---

## Summary Checklist

After completing investigation:

- [ ] Issue B confirmed (duplicate MAC addresses during shutdown)
- [ ] Timeline documented with key timestamps
- [ ] Duplicate MAC window duration measured
- [ ] br-ex interface state captured
- [ ] Extended duration root cause identified (if applicable)
- [ ] Workaround tested and validated
- [ ] Evidence package prepared
- [ ] BZ filed (if appropriate)
- [ ] Customer updated with findings and recommendations

---

## References

- Main analysis: `EGRESSIP_DUPLICATE_ARP_ANALYSIS.md`
- Workaround analysis: `WORKAROUND_ANALYSIS.md`
- Investigation report template: `INVESTIGATION_REPORT_TEMPLATE.md`
- Test scripts: `test-scripts/README.md`

