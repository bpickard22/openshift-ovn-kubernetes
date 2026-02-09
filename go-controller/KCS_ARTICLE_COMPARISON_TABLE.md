# KCS Article Comparison: What They Say vs What They Should Say

**Date**: February 3, 2026
**Purpose**: Side-by-side comparison for quick reference during revision

---

## Article 1: Impact of Disabling EgressIP Reachability Check

### Current State vs Required State

| Topic | What Article Says | What Investigation Shows | What Article Should Say |
|-------|-------------------|-------------------------|------------------------|
| **Health Check Mechanism** | ✅ gRPC on port 9107, default timeout 5 sec | Same | ✅ Keep as-is (accurate) |
| **Behavior when timeout=0** | ✅ No probes, relies on node Ready status | Same | ✅ Keep as-is (accurate) |
| **Failover triggers** | ✅ Node NotReady triggers rebalance | Same | ✅ Keep as-is (accurate) |
| **Issue A (GARP)** | ❌ Not mentioned | Fixed in 4.18+ via OVS flows | ⚠️ ADD: "GARP duplicates fixed in 4.18+ independent of this setting" |
| **Issue B (MAC)** | ❌ Not mentioned | Unfixed in all versions | ⚠️ ADD: "MAC duplicates during shutdown not prevented by health checks" |
| **Default behavior** | ❌ Not explained | Timeout=5 enables proactive migration | ⚠️ ADD: Section on default behavior |
| **Version guidance** | ❌ Not provided | 4.18+ has GARP fix | ⚠️ ADD: Version-specific notes |
| **When to use** | ❌ Not provided | Specific use cases only | ⚠️ ADD: "When to Use This Configuration" section |
| **Verification** | ❌ Not provided | GARP drop flows can be verified | ⚠️ ADD: Verification commands |

**Summary**: Technical content is accurate, needs context and guidance additions.

---

## Article 2: EgressIP Failover Dynamics

### Current State vs Required State

| Topic | What Article Says | What Investigation Shows | What Article Should Say | Priority |
|-------|-------------------|-------------------------|------------------------|----------|
| **Health check mechanism** | ✅ gRPC port 9107, 5 sec timeout | Same | ✅ Keep as-is | Low |
| **Scenario 1: Pod restart** | ✅ Timeout triggers rebalance | Same | ✅ Keep as-is | Low |
| **GARP announcements** | ✅ New node broadcasts GARP | Same | ⚠️ ADD: "GARP duplicates fixed in 4.18+" | **HIGH** |
| **Dual MAC duration** | ❌ "approximately 20 seconds" | 24 sec - 1.5 min (normal), 10-20 min (hung) | ⚠️ CHANGE: "24 seconds to 1.5 minutes normally, up to 20 minutes if shutdown delayed" | **CRITICAL** |
| **Characterization** | ❌ "expected behavior" | Issue B is unfixed bug | ⚠️ CHANGE: "known issue (Issue B) under investigation" | **CRITICAL** |
| **Issue A (GARP)** | ❌ Described but fix not mentioned | FIXED in 4.18+ (OCPBUGS-42303) | ⚠️ ADD: Issue classification section | **CRITICAL** |
| **Issue B (MAC)** | ❌ Described but not identified as bug | UNFIXED, under investigation | ⚠️ ADD: Status and tracking info | **CRITICAL** |
| **Version guidance** | ❌ Not provided | 4.17 vs 4.18+ behavior differs | ⚠️ ADD: Version-specific section | **HIGH** |
| **Root cause** | ⚠️ Incomplete | Shutdown race, br-ex cleanup | ⚠️ ENHANCE: Add shutdown race details | **HIGH** |
| **Troubleshooting** | ❌ Not provided | Extended duration needs investigation | ⚠️ ADD: Troubleshooting section | **MEDIUM** |
| **Fix references** | ❌ Not provided | OCPBUGS-42303, FDP-1537 | ⚠️ ADD: References section | **HIGH** |

**Summary**: Accurate technical content but critically misleading characterization. Major revisions required.

---

## Side-by-Side: Dual MAC Characterization

### Article 2 Current Statement (PROBLEMATIC)

> "This 'dual MAC' state persists until the crio service becomes inactive or dead during the shutdown sequence. Once the original node's services are fully stopped, the old MAC response ceases. **This is considered expected behavior during a graceful transition.**"

### Why This Is Misleading

**Problem 1**: Normalizes unfixed bug
- Issue B (MAC duplicates) is an **unfixed bug**, not expected behavior
- Calling it "expected" reduces urgency for permanent fix
- Support teams may dismiss customer reports

**Problem 2**: No distinction between Issue A and Issue B
- Issue A (GARP): Should NOT occur in 4.18+ (it's fixed)
- Issue B (MAC): IS unfixed but shouldn't be called "expected"
- Customers can't tell which issue they have

**Problem 3**: No version context
- In 4.18+, GARP duplicates should NOT occur
- Customers on 4.18+ reading this may think duplicates are normal

### What It Should Say

> "This 'dual MAC' state persists until the crio service terminates and the br-ex interface is destroyed. Duration is typically 24 seconds to 1.5 minutes but may extend to 10-20 minutes if shutdown is delayed.
>
> **This behavior represents Issue B (MAC duplicates during shutdown), a known issue affecting all OpenShift versions. It is currently under investigation by Red Hat OVN-Kubernetes team with a permanent fix planned for a future release.**
>
> **Note**: This is distinct from Issue A (GARP duplicates during startup), which is fixed in OpenShift 4.18+ and should not occur in those versions."

---

## Side-by-Side: Duration Estimates

### Article 2 Current Statement (INACCURATE)

> "In virtualized environments, this typically lasts **approximately 20 seconds**, though timing varies on bare-metal hardware."

### Investigation Findings

**Red Hat Testing** (4.19.21 baremetal):
- Test 1: **90 seconds** (1.5 minutes)
- Test 2: **24 seconds**

**Customer Environment** (4.18.27/28 VMware):
- **10-20 minutes** (significantly extended)

**Normal Range**: 24 seconds to 1.5 minutes
**Extended Range**: Up to 10-20 minutes (hung shutdown)

### What It Should Say

> "**Normal shutdown scenarios**: Duplicate MAC state persists for **24 seconds to 1.5 minutes**, depending on cri-o exit timing.
>
> **Extended shutdown scenarios**: Duration may extend to **10-20 minutes or longer** if:
> - Node shutdown is delayed or hung
> - Containers fail to terminate cleanly
> - Storage I/O waits or hung mounts occur
> - Platform-specific delays (VMware tools, cloud agents)
>
> If duplicates persist beyond 2 minutes, investigate shutdown process for delays (see Troubleshooting section)."

---

## Critical Missing Content: Issue Classification

### What's Missing from BOTH Articles

Neither article includes this essential context:

```markdown
## Understanding Two Distinct Issues

The "duplicate ARP" behavior involves TWO SEPARATE issues with different
status, triggers, and fixes:

### Issue A: GARP Duplicates (Startup)

**Status**: ✅ FIXED in OpenShift 4.18+

**What happens**:
- ovn-controller sends stale GARP announcements during startup
- Race condition between ovn-controller reconnect and SB DB sync
- Multiple nodes broadcast GARPs for same egress IP

**Trigger**: ovnkube-node pod restart/startup

**Duration**: 2-10 seconds (in versions without fix)

**Fix**:
- OVS flows drop stale GARPs (priority 498)
- Allow GARPs from node IPs only (priority 499)
- Commits: 82fc3bf7a, 5b5380318, 3b5da01cb
- Jira: OCPBUGS-42303, FDP-1537

**Verification** (4.18+ only):
```bash
ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"
```

**Affected Versions**: 4.17 and earlier
**Fixed In**: 4.18 and later

---

### Issue B: MAC Duplicates (Shutdown)

**Status**: ❌ UNFIXED in ALL versions (including 4.18+)

**What happens**:
- br-ex interface on shutting-down node retains egress IP
- ovnkube-controller terminated before cleanup completes
- Both old and new nodes respond to ARP requests with different MACs

**Trigger**: Node shutdown/reboot

**Duration**:
- Normal: 24 seconds to 1.5 minutes
- Extended: Up to 10-20 minutes (if shutdown hung)

**Root Cause**:
- Graceful shutdown race condition
- ovnkube-controller terminated before egress IP removal
- br-ex persists until cri-o exits

**Fix**:
- Currently under investigation by Red Hat
- No permanent fix available yet
- Temporary mitigation: Proactive egress IP migration before shutdown

**Affected Versions**: All versions (4.17, 4.18, 4.19, 4.20, 4.21+)

---

### How to Identify Which Issue You're Experiencing

**Issue A (GARP Duplicates)**:
- ✅ Occurs during ovnkube-node pod restart (not full node reboot)
- ✅ Very short duration (2-10 seconds)
- ✅ tcpdump shows GARP broadcasts (dl_dst=ff:ff:ff:ff:ff:ff)
- ✅ OpenShift 4.17 or earlier (or 4.18+ with fix not active)

**Issue B (MAC Duplicates)**:
- ✅ Occurs during full node shutdown/reboot
- ✅ Longer duration (24 sec - 1.5 min, or 10-20 min)
- ✅ tcpdump shows unicast ARP replies (multiple MACs)
- ✅ All OpenShift versions including 4.18+
```

**This section is CRITICAL and must be added to both articles.**

---

## Version-Specific Guidance Matrix

### What BOTH Articles Are Missing

| OpenShift Version | Issue A (GARP) | Issue B (MAC) | What Customer Should Know |
|-------------------|----------------|---------------|---------------------------|
| **4.17 and earlier** | ❌ UNFIXED | ❌ UNFIXED | Both issues may occur. Upgrade to 4.18+ eliminates Issue A. |
| **4.18** | ✅ FIXED | ❌ UNFIXED | GARP duplicates should NOT occur. MAC duplicates still occur during shutdown. |
| **4.19** | ✅ FIXED | ❌ UNFIXED | Same as 4.18 |
| **4.20** | ✅ FIXED | ❌ UNFIXED | Same as 4.18 |
| **4.21+** | ✅ FIXED | ❌ UNFIXED | Same as 4.18 |

### Key Messages by Version

**If on 4.17 or earlier**:
- Experiencing both Issue A and Issue B
- Recommendation: Upgrade to 4.18+ to eliminate Issue A
- Issue B will still require mitigation after upgrade

**If on 4.18+**:
- Issue A is fixed (GARP duplicates should NOT occur)
- If seeing GARP duplicates, verify fix is active:
  ```bash
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"
  ```
- Issue B is still unfixed (MAC duplicates during shutdown will occur)
- Mitigation: Proactive egress IP migration before shutdown

---

## Reference Material to Add

### Both Articles Should Reference

**Issue A (GARP Duplicates - FIXED)**:

**Jira/Bugzilla**:
- FDP-1537: GARP duplicate issue
- OCPBUGS-42303: Fix race between SB DB and OVN-Controller

**Commits**:
- 82fc3bf7a: ovn-controller: block GARP during startup (upstream)
- 5b5380318: ovn-controller: block GARP during startup (4.18)
- 37dd4e2ab: ovn-controller: block GARP during startup (4.19)
- 50a94e1e7: ovn-controller: block GARP during startup (4.20)
- 3b5da01cb: Fix race between SB DB and OVN-Controller (sync)

**Verification Commands**:
```bash
# Check GARP drop flows
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"

# Check configuration
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig}' | jq

# Check logs
oc -n openshift-ovn-kubernetes logs <ovnkube-node-pod> | grep -i GARP
```

---

**Issue B (MAC Duplicates - UNFIXED)**:

**Status**: Under investigation by Red Hat OVN-Kubernetes team

**Bugzilla/Jira**: To be filed (provide link once available)

**Affected Versions**: All (4.17, 4.18, 4.19, 4.20, 4.21+)

**Red Hat Testing Evidence**:
- Tested by: Rupesh Patel
- Version: 4.19.21 baremetal
- Results: 24 sec to 1.5 min duplicate window
- Confirmation: "ovnkube-controller fails to remove the EIP from br-ex interface as it gets terminated abruptly"

**Temporary Mitigation**:
- Proactive egress IP migration before node shutdown
- Script to delete ovnkube-node pod before MCO drain
- Allows controlled migration with proper cleanup time

**Permanent Fix**: Under development (no timeline available)

---

## Troubleshooting Section to Add (Article 2)

### Article 2 Should Include Troubleshooting Guidance

```markdown
## Troubleshooting

### Determining Which Issue You're Experiencing

Follow this decision tree:

1. **When do duplicates appear?**
   - During ovnkube-node pod restart → Likely Issue A
   - During full node shutdown/reboot → Likely Issue B

2. **What OpenShift version are you running?**
   - 4.17 or earlier → Could be either issue
   - 4.18+ → Should only be Issue B (Issue A is fixed)

3. **What does tcpdump show?**
   - GARP broadcasts (ff:ff:ff:ff:ff:ff) → Issue A
   - Unicast ARP replies (multiple MACs) → Issue B

4. **How long do duplicates persist?**
   - 2-10 seconds → Likely Issue A
   - 24+ seconds → Likely Issue B

### If Experiencing Issue A (GARP Duplicates) on 4.18+

This should NOT happen. Verify fix is active:

```bash
# 1. Check GARP drop flows exist
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"

# Expected output:
# cookie=0xdeff1050,priority=498,arp,arp_op=1,actions=drop
# cookie=0xdeff1050,priority=499,arp,arp_op=1,arp_spa=<node-ip>,actions=NORMAL

# 2. Check configuration requirements
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig}' | jq

# Verify:
# - enableInterconnect: true
# - gatewayConfig.mode: "Shared" (not "Local")
# - egressIPConfig.enable: true
```

**If fix is not active**: Open support case to troubleshoot configuration.

### If Experiencing Issue B (MAC Duplicates - Extended Duration)

If duplicates persist for more than 2 minutes, investigate shutdown delays:

**Step 1: Check Node Shutdown Logs**
```bash
# Get console logs during shutdown
# Look for delays in systemd shutdown sequence
```

**Step 2: Check cri-o Exit Timing**
```bash
# Check when cri-o received shutdown signal vs when it exited
tail -f /var/log/crio/crio.log
# Note timing from shutdown to exit
```

**Step 3: Look for Hung Processes**
```bash
# Check for processes in D state (uninterruptible sleep)
oc debug node/<node> -- chroot /host ps aux | awk '$8 ~ /D/ {print}'
```

**Step 4: Check Storage/Network Issues**
```bash
# Look for hung NFS/iSCSI mounts
# Check for stuck container terminations
# Review storage logs for errors
```

**Step 5: Platform-Specific Checks**
- VMware: Check vSphere tools, VM customization delays
- Cloud: Check platform agent logs (AWS/Azure/GCP agents)
- Bare metal: Check BMC/iDRAC logs

**If extended duration root cause identified**: File separate case for node shutdown delay issue.
```

---

## Summary: What Needs to Change

### Article 1 Changes (Moderate Effort)

**Add** (5 sections):
1. Context: Issue A vs Issue B overview
2. Default Behavior: What happens with timeout=5
3. Version Notes: 4.18+ has GARP fix
4. When to Use: Appropriate use cases
5. Verification: Commands to check GARP drop flows

**Keep** (all current content is accurate):
- Health check mechanism description
- Timeout=0 behavior
- Failover scenarios
- Root cause explanation

**Estimated effort**: 2-3 hours

---

### Article 2 Changes (Major Effort)

**Change** (CRITICAL):
1. "Expected behavior" → "Known issue under investigation"
2. "~20 seconds" → "24 seconds to 1.5 minutes, up to 20 minutes if delayed"

**Add** (6 sections):
1. Issue Classification: Issue A vs Issue B with status
2. Version-Specific: 4.17 vs 4.18+ behavior
3. Root Cause Enhancement: Shutdown race details
4. Troubleshooting: How to identify issue, extended duration investigation
5. References: OCPBUGS-42303, FDP-1537, commit hashes
6. Status: Issue B is unfixed, under investigation

**Keep** (accurate content):
- Health check mechanism
- Scenario 1 (pod restart)
- Scenario 2 sequence (but enhance context)
- GARP announcement mechanism

**Estimated effort**: 4-6 hours

---

## Quick Reference Card for Authors

### Article 1 Checklist

- [ ] Add "Context" section on Issue A vs B
- [ ] Add "Default Behavior" section
- [ ] Add version-specific notes
- [ ] Add "When to Use" guidance
- [ ] Add verification commands
- [ ] Keep all existing technical content

### Article 2 Checklist

- [ ] **CRITICAL**: Change "expected behavior" language
- [ ] **CRITICAL**: Correct duration (24 sec - 1.5 min)
- [ ] **CRITICAL**: Add Issue A vs B classification
- [ ] Add version-specific section (4.18+ fix)
- [ ] Add troubleshooting section
- [ ] Add references (Jira, commits)
- [ ] Enhance root cause (shutdown race)
- [ ] Keep existing technical accuracy

---

**Bottom Line**: Both articles are salvageable with clear revision paths. Article 1 needs additions, Article 2 needs corrections + additions.
