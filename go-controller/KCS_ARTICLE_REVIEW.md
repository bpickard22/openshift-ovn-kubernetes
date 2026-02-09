# KCS Article Review - Egress IP Duplicate ARP Issues

**Date**: February 3, 2026
**Reviewer**: Senior Technical Analysis
**Status**: Review Complete - Recommendations Provided

---

## Executive Summary

Two KCS articles related to egress IP duplicate ARP issues have been reviewed against comprehensive investigation findings. Both articles contain **technically accurate information** but **lack critical context** about fixes, version differences, and the distinction between fixed (Issue A) and unfixed (Issue B) problems.

### Recommendation Summary

| Article | Status | Priority | Can Recommend? |
|---------|--------|----------|----------------|
| **Article 1**: Reachability Check | ✅ Approve with MODERATE revisions | Medium | **YES** with revisions |
| **Article 2**: Failover Dynamics | ⚠️ Approve with MAJOR revisions | High | **YES** but ONLY with major revisions |

### Risk Assessment

**Publishing as-is would**:
- ❌ Mislead customers on 4.18+ to think GARP duplicates are "expected" when they're actually fixed
- ❌ Normalize Issue B as "expected behavior" reducing urgency for permanent fix
- ❌ Cause misdiagnosis of extended shutdown issues due to duration underestimation
- ❌ Prevent customers from identifying which issue they're experiencing

---

## Critical Context: Two Distinct Issues

The investigation revealed that what appears to be a single "duplicate ARP" problem is actually **TWO SEPARATE ISSUES**:

### Issue A: GARP Duplicates (Startup)
- **Status**: ✅ **FIXED** in OpenShift 4.18+
- **Trigger**: ovnkube-node pod restart
- **Duration**: 2-10 seconds (if not fixed)
- **Fix**: OVS flows drop GARPs (OCPBUGS-42303, FDP-1537)
- **Commits**: 82fc3bf7a, 5b5380318, 3b5da01cb

### Issue B: MAC Duplicates (Shutdown)
- **Status**: ❌ **UNFIXED** in ALL versions (including 4.18+)
- **Trigger**: Node shutdown/reboot
- **Duration**: 24 seconds to 1.5 minutes (normal), up to 20 minutes (hung shutdown)
- **Fix**: None available - under investigation by Red Hat
- **Root Cause**: br-ex interface retains egress IP after reassignment during shutdown

**Neither article acknowledges this critical distinction.**

---

## Article 1: Impact of Disabling EgressIP Reachability Check

**Topic**: What happens when `egressIPReachabilityTotalTimeout` is set to 0

### Technical Accuracy Assessment: ✅ GOOD

**Correct Information**:
- ✅ Health check mechanism accurately described (port 9107, gRPC)
- ✅ Default value of 5 seconds is correct
- ✅ Behavior when timeout=0 is accurate
- ✅ Failover scenarios are correctly explained
- ✅ Root cause explanation is clear and accurate

**Strengths**:
- Well-structured with clear sections
- Good use of examples
- Accurate technical details about the reachability check mechanism
- Correctly explains the dependency on kubelet state

### Completeness Assessment: ⚠️ NEEDS IMPROVEMENT

**Missing Critical Information**:

1. **No mention of Issue A vs Issue B distinction**
   - Doesn't explain that there are two separate duplicate ARP issues
   - Doesn't clarify which issue(s) are affected by disabling health checks

2. **No explanation of default behavior (timeout=5)**
   - Article focuses on what happens when disabled
   - Doesn't explain what happens with normal operation
   - Missing: How the default setting relates to Issue A (GARP) fix in 4.18+

3. **No version-specific guidance**
   - Doesn't mention that Issue A is fixed in 4.18+ via OVS flows, independent of health checks
   - Customers may incorrectly think disabling health checks will help with duplicate ARPs

4. **Impact on Issue B not clarified**
   - Doesn't mention that disabling health checks doesn't prevent MAC duplicates during shutdown (Issue B)
   - May actually prolong Issue B by preventing proactive migration

### Critical Gaps

**Gap 1: Relationship to Issue A (GARP) Fix**

The article doesn't mention that in OpenShift 4.18+:
- Issue A (GARP duplicates) is fixed via OVS flows that drop GARPs during startup
- This fix is **independent** of the reachability check setting
- Even with timeout=5 (default), GARP duplicates should NOT occur in 4.18+

**Customer Impact**: Customers on 4.18+ may think they need to disable health checks to avoid GARP duplicates, when in reality they already have the fix.

**Gap 2: Impact on Issue B (MAC Duplicates)**

The article doesn't explain that:
- Disabling health checks (timeout=0) does NOT prevent MAC duplicates during shutdown
- May actually make Issue B worse by preventing proactive migration during pod restarts
- Issue B is unfixed in all versions regardless of health check setting

**Customer Impact**: Customers may disable health checks expecting to avoid duplicate ARPs, but will still experience Issue B.

**Gap 3: When to Use This Configuration**

No guidance on:
- Use cases where setting timeout=0 is appropriate
- When to avoid this configuration
- Trade-offs and risks

### Clarity Assessment: ✅ GOOD

- Well-written and easy to understand
- Clear section structure
- Good technical explanations
- No confusing or ambiguous statements

### Recommendation: ✅ APPROVE with MODERATE Revisions

**Required Changes**:

#### 1. Add Context Section at Beginning

```markdown
## Context: Understanding Egress IP Duplicate ARP Issues

There are two distinct duplicate ARP issues that can affect egress IPs:

**Issue A: GARP Duplicates (Startup)**
- Status: ✅ FIXED in OpenShift 4.18+
- Trigger: ovnkube-node pod restart
- Fix: OVS flows drop stale GARPs (OCPBUGS-42303, FDP-1537)
- Not affected by reachability check setting

**Issue B: MAC Duplicates (Shutdown)**
- Status: ❌ UNFIXED in all versions
- Trigger: Node shutdown/reboot
- Partially mitigated by health checks (enables proactive migration)

This article focuses on the reachability check mechanism and its relationship
to these issues.
```

#### 2. Add "Default Behavior" Section

```markdown
## Default Behavior (egressIPReachabilityTotalTimeout=5)

When set to the default value of 5 seconds:

**Health Check Operation**:
- ovnkube-master probes ovnkube-node on port 9107 every 5 seconds
- If probe fails for 5 seconds, EgressIP is migrated to healthy node
- Enables proactive failover during ovnkube-node pod restarts

**Relationship to Issue A (GARP Duplicates)**:
- In OpenShift 4.18+, Issue A is fixed via OVS flows regardless of this setting
- Health checks provide additional protection but are not the primary fix

**Relationship to Issue B (MAC Duplicates)**:
- Health checks enable proactive migration during pod restarts
- Does NOT prevent MAC duplicates during full node shutdown
- Issue B requires separate mitigation (under investigation)
```

#### 3. Update Resolution Section

Add after existing content:

```markdown
## Impact on Duplicate ARP Issues

**Issue A (GARP Duplicates - FIXED in 4.18+)**:
- Disabling health checks does NOT re-introduce Issue A
- OVS flows provide the primary fix (independent of health checks)
- Health checks provide additional failover capability during pod restarts

**Issue B (MAC Duplicates - UNFIXED)**:
- Disabling health checks does NOT prevent Issue B
- May actually prolong Issue B by preventing proactive migration
- Issue B occurs during node shutdown regardless of health check setting

**Recommendation**:
- Keep default setting (timeout=5) unless specific use case requires disabling
- Disabling health checks will NOT resolve duplicate ARP issues
- For Issue B mitigation, consider proactive egress IP migration before shutdown
```

#### 4. Add "When to Use This Configuration" Section

```markdown
## When to Use egressIPReachabilityTotalTimeout=0

**Appropriate Use Cases**:
- Temporary workaround for health check false positives
- Environments where ovnkube-node restarts should NOT trigger migration
- Testing scenarios where stable EgressIP assignment is required

**Not Recommended For**:
- Avoiding duplicate ARP issues (will not help)
- Production environments without careful consideration
- Situations where ovnkube-node availability is critical

**Trade-offs**:
- ✅ Pro: EgressIP remains on node during ovnkube-node pod restarts
- ❌ Con: No automatic failover if ovnkube-node is unhealthy but node is Ready
- ❌ Con: Potential traffic loss if OVS data path is impaired
```

#### 5. Add Version-Specific Notes

```markdown
## Version-Specific Behavior

**OpenShift 4.18 and later**:
- Issue A (GARP duplicates) is fixed via OVS flows
- GARP drop flows active regardless of health check setting
- Verify fix: `ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"`

**OpenShift 4.17 and earlier**:
- Issue A (GARP duplicates) may occur during ovnkube-node restarts
- Health checks (timeout=5) provide some mitigation via proactive failover
- Upgrade to 4.18+ recommended for permanent Issue A fix

**All Versions**:
- Issue B (MAC duplicates during shutdown) is unfixed
- Health check setting does not prevent Issue B
```

**Priority**: Medium - Article is useful but needs context to prevent misunderstanding

---

## Article 2: EgressIP Failover Dynamics

**Topic**: Failover behavior during normal operations and graceful shutdowns

### Technical Accuracy Assessment: ⚠️ PARTIALLY ACCURATE

**Correct Information**:
- ✅ Scenario 1 (pod restart): Accurate description of health check failure and migration
- ✅ Health check mechanism correctly described (port 9107, gRPC, 5-second timeout)
- ✅ GARP announcement mechanism accurately explained
- ✅ Sequence of events during graceful shutdown is correct

**Problematic Statements**:

⚠️ **"This is considered expected behavior during a graceful transition"**

While technically true (it does happen), this statement is **misleading** because:
- Issue A (GARP duplicates): Should NOT occur in 4.18+ - it's FIXED
- Issue B (MAC duplicates): IS unfixed but calling it "expected" normalizes a bug

Better wording: "This behavior represents a known issue (Issue B) currently under investigation, expected to be resolved in a future release."

⚠️ **"approximately 20 seconds"**

Investigation shows:
- Red Hat testing: 24 seconds to 1.5 minutes
- Customer environment: 10-20 minutes
- Duration is significantly underestimated

### Completeness Assessment: ❌ NEEDS SIGNIFICANT IMPROVEMENT

**Missing Critical Information**:

1. ❌ **No mention of Issue A (GARP) being FIXED in 4.18+**
   - Article describes GARP announcements but doesn't mention fix
   - Customers on 4.18+ may think GARP duplicates are normal

2. ❌ **No mention of Issue B being UNFIXED**
   - Doesn't clarify that MAC duplicates during shutdown are a known bug
   - No mention that this is under investigation by Red Hat

3. ❌ **No version-specific guidance**
   - Behavior differs significantly between 4.17 and 4.18+
   - No mention of when duplicates should vs shouldn't occur

4. ❌ **No mention of fix references**
   - OCPBUGS-42303 not mentioned
   - FDP-1537 not mentioned
   - Customers can't track fix status

5. ❌ **Duration estimates are inaccurate**
   - States "approximately 20 seconds"
   - Reality: 24 sec - 1.5 min (normal), up to 10-20 min (hung shutdown)
   - No explanation of extended duration scenarios

6. ❌ **No distinction between Issue A and Issue B**
   - Mixes GARP duplicates (fixed) and MAC duplicates (unfixed)
   - Customers can't determine which issue they're experiencing

### Critical Issues

#### Issue 1: Misleading "Expected Behavior" Characterization

**Problem**: Calling dual MAC "expected behavior" without context is misleading.

**Why This Matters**:
- Customers on 4.18+ may accept GARP duplicates as normal when they shouldn't occur
- Normalizing Issue B as "expected" reduces urgency for fix
- Support teams may dismiss customer reports as "working as designed"

**What Article Should Say**:

```markdown
## Understanding Dual MAC Behavior

The "dual MAC" observation represents TWO DISTINCT issues:

**Issue A: GARP Duplicates (Startup)**
- ✅ FIXED in OpenShift 4.18+
- If you see this on 4.18+, verify GARP drop flows are active
- Should NOT occur in 4.18+ with proper configuration

**Issue B: MAC Duplicates (Shutdown)**
- ❌ UNFIXED - known issue under Red Hat investigation
- Occurs during node shutdown/reboot in all versions
- Temporary mitigation: Proactive egress IP migration before shutdown
- Permanent fix planned for future release
```

#### Issue 2: No Mention of GARP Fix in 4.18+

**Problem**: Article describes GARP mechanism but doesn't mention it's fixed.

**Impact**:
- Customers on 4.18+ reading this may think GARP duplicates are unavoidable
- May not realize they need to verify GARP drop flows are active
- May not report when GARP duplicates occur (indicating fix isn't working)

**What Article Should Add**:

```markdown
### GARP Announcement Behavior (Version-Specific)

**OpenShift 4.18 and Later**:
- OVS flows automatically drop stale GARP announcements during startup
- Fix active when EnableEgressIP=true, EnableInterconnect=true, Gateway.Mode=Shared
- Verify: `ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"`
- GARP duplicates should NOT occur

**OpenShift 4.17 and Earlier**:
- GARP duplicates may occur briefly during ovnkube-node restart
- Duration: 2-10 seconds
- Recommendation: Upgrade to 4.18+ for automatic fix
```

#### Issue 3: Duration Underestimation

**Problem**: States "approximately 20 seconds" but reality is much longer.

**Actual Durations**:
- Red Hat testing (4.19.21): 24 seconds to 1.5 minutes
- Customer environment (4.18.27/28): 10-20 minutes
- Variation factors: shutdown speed, cri-o exit timing, platform-specific delays

**Impact of Underestimation**:
- Customers experiencing 10-20 min duplicates may think something else is wrong
- Troubleshooting focused on wrong area
- Extended durations dismissed as unrelated

**What Article Should Say**:

```markdown
### Duration of Dual MAC State

**Normal Scenarios** (clean shutdown):
- Typical range: 24 seconds to 1.5 minutes
- Duration depends on cri-o exit timing
- br-ex interface destroyed when cri-o stops

**Extended Scenarios** (slow/hung shutdown):
- May persist for 10-20+ minutes
- Indicates secondary issues:
  - Hung shutdown processes
  - Stuck containers
  - Storage I/O waits
  - Platform-specific delays

**Troubleshooting Extended Durations**:
1. Check node shutdown logs for delays
2. Verify cri-o exit timing from console
3. Look for hung processes (D state)
4. Check storage/network mount issues
5. Review platform-specific logs (VMware tools, cloud agents)
```

### Clarity Assessment: ✅ GOOD

- Well-structured scenarios
- Clear sequence of events
- Good use of technical details
- Easy to follow

### Recommendation: ⚠️ APPROVE with MAJOR Revisions Required

**This article should NOT be published without significant revisions.**

**Required Changes**:

#### 1. Add Issue Classification Section (CRITICAL)

```markdown
## Understanding Two Distinct Issues

The "dual MAC" behavior described in this article actually represents TWO
SEPARATE issues with different status and fixes:

### Issue A: GARP Duplicates (Startup)
**Status**: ✅ FIXED in OpenShift 4.18+
**Trigger**: ovnkube-node pod restart
**Duration**: 2-10 seconds (in versions without fix)
**Fix**: OVS flows drop stale GARP announcements (OCPBUGS-42303, FDP-1537)
**What to do**:
- On 4.18+: Verify GARP drop flows active, should NOT see this issue
- On 4.17-: Upgrade to 4.18+ for permanent fix

### Issue B: MAC Duplicates (Shutdown)
**Status**: ❌ UNFIXED in ALL versions (including 4.18+)
**Trigger**: Node shutdown/reboot
**Duration**: 24 seconds to 1.5 minutes (normal), up to 20+ minutes (slow shutdown)
**Root Cause**: br-ex interface retains egress IP after reassignment
**What to do**:
- This is a known issue under Red Hat investigation
- Temporary mitigation: Proactive egress IP migration before shutdown
- Permanent fix planned for future release

**This article primarily describes Issue B (MAC duplicates during shutdown).**
```

#### 2. Update Scenario 1 (Pod Restart)

**Add after existing content**:

```markdown
### Relationship to Issue A (GARP Duplicates)

In OpenShift 4.17 and earlier, ovnkube-node pod restarts could trigger Issue A
(GARP duplicates) due to a race condition where ovn-controller sent stale GARPs
before SB DB sync completed.

**In OpenShift 4.18+, Issue A is FIXED**:
- OVS flows automatically drop stale GARP announcements
- Priority 499 flows allow GARPs from Node IPs
- Priority 498 flows drop all other GARPs (stale egress IP GARPs)
- Flows removed after ovnkube-controller sync completes

**Verification**:
```bash
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"

# Expected output (fix active):
# cookie=0xdeff1050,priority=498,arp,arp_op=1,actions=drop
# cookie=0xdeff1050,priority=499,arp,arp_op=1,arp_spa=<node-ip>,actions=NORMAL
```

**If you see GARP duplicates on 4.18+**: This indicates the fix is not active
or properly configured. Verify EnableInterconnect=true and Gateway.Mode=Shared.
```

#### 3. Completely Rewrite Scenario 2 (Graceful Shutdown)

**Replace "expected behavior" language**:

```markdown
### Scenario 2: Graceful Node Shutdown/Reboot (Issue B - UNFIXED)

**Important**: This scenario describes Issue B, a known bug that affects ALL
OpenShift versions including 4.18+. This is NOT fixed and is under Red Hat
investigation.

#### Sequence of Events

1. **Node Shutdown Initiated**: MCO cordons and drains node
2. **Health Check Fails**: ovnkube-cluster-manager detects node unavailability
3. **EgressIP Reassigned**: Controller assigns egress IP to new healthy node
4. **New Node Adds IP**: New node configures egress IP on its br-ex interface
5. **PROBLEM**: Old node's ovnkube-controller terminated during shutdown
6. **PROBLEM**: Egress IP NOT removed from old node's br-ex interface
7. **Duplicate MACs**: Both old and new nodes respond to ARP requests
8. **Duplicates Persist**: Until cri-o exits and destroys br-ex on old node

#### Duration

**Normal Shutdown** (clean process termination):
- **24 seconds to 1.5 minutes**
- Depends on cri-o exit timing
- Ends when br-ex interface destroyed

**Extended Shutdown** (hung processes or platform issues):
- **Up to 10-20+ minutes**
- Indicates secondary problem (see Troubleshooting section below)

**Note**: The article previously stated "approximately 20 seconds" which
underestimated the actual duration observed in Red Hat testing and customer
environments.

#### Dual MAC Observation

During the duplicate window, `arping` or ARP monitoring will show two different
MAC addresses responding for the same egress IP:

```bash
# Example during Issue B:
12:34:56.100 ARP, Reply 10.74.235.124 is-at 00:50:56:86:40:ab  # Old node
12:34:56.101 ARP, Reply 10.74.235.124 is-at 00:50:56:86:3a:58  # New node
```

**This is a known issue (Issue B), not expected behavior.**

#### Root Cause

**Race Condition During Graceful Shutdown**:
- Pod termination (SIGTERM) gives limited time for cleanup
- ovnkube-controller terminated before egress IP removal completes
- br-ex interface lifecycle tied to cri-o (container runtime)
- No mechanism ensures egress IP cleanup before pod termination

**Red Hat Engineering Confirmation** (Rupesh Patel, 4.19.21 testing):
> "ovnkube-controller fails to remove the EIP from br-ex interface as it gets
> terminated abruptly. EIP still staying attached to br-ex interface of the old
> EIP node is the actual reason behind seeing MAC corresponding to old EIP node's
> br-ex interface in response of arping."

#### Status and Mitigation

**Current Status**:
- ❌ UNFIXED in all OpenShift versions (4.17, 4.18, 4.19, 4.20, 4.21+)
- Under investigation by Red Hat OVN-Kubernetes team
- No timeline for permanent fix

**Temporary Mitigation**:
- Proactively migrate egress IPs before node shutdown
- Script to delete ovnkube-node pod before MCO drain
- Allows controlled migration with proper cleanup time

**Permanent Fix** (under investigation):
- Pre-shutdown hook to remove egress IPs before pod termination
- SIGTERM handler for graceful cleanup in ovnkube-controller
- MCO integration to trigger migration before drain
- DaemonSet finalizer to block deletion until cleanup complete
```

#### 4. Add Version-Specific Guidance Section

```markdown
## Version-Specific Behavior

### OpenShift 4.18 and Later

**Issue A (GARP Duplicates)**:
- ✅ FIXED via OVS flows that drop stale GARPs
- Commits: 82fc3bf7a (upstream), 5b5380318 (4.18), 3b5da01cb (sync)
- GARP duplicates should NOT occur during pod restarts
- If observed: Verify fix is active (see verification commands)

**Issue B (MAC Duplicates)**:
- ❌ UNFIXED - still occurs during node shutdown
- Duration: 24 seconds to 1.5 minutes (normal), up to 20+ minutes (slow)
- Mitigation: Proactive egress IP migration before shutdown

**Verification of Issue A Fix**:
```bash
# Check GARP drop flows
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"

# Check configuration
oc get network.operator cluster -o yaml | grep -E "enableInterconnect|gatewayConfig"
```

### OpenShift 4.17 and Earlier

**Issue A (GARP Duplicates)**:
- ❌ UNFIXED - may occur during ovnkube-node pod restarts
- Duration: 2-10 seconds
- Recommendation: Upgrade to 4.18+ for automatic fix

**Issue B (MAC Duplicates)**:
- ❌ UNFIXED - occurs during node shutdown (same as 4.18+)
- Duration: 24 seconds to 1.5 minutes (normal)

**Recommendation**: Upgrade to 4.18+ to eliminate Issue A
```

#### 5. Add Troubleshooting Section

```markdown
## Troubleshooting

### Determining Which Issue You're Experiencing

**Issue A (GARP Duplicates - FIXED in 4.18+)**:
- ✅ Duplicates appear during ovnkube-node pod restart (not full node reboot)
- ✅ Duration is very short (2-10 seconds)
- ✅ tcpdump shows GARP broadcasts (dl_dst=ff:ff:ff:ff:ff:ff, arp_op=1)
- ✅ You're on OpenShift 4.17 or earlier (or 4.18+ with fix not active)

**Issue B (MAC Duplicates - UNFIXED in all versions)**:
- ✅ Duplicates appear during full node shutdown/reboot
- ✅ Duration is longer (24 sec - 1.5 min, or up to 20 min)
- ✅ tcpdump shows unicast ARP replies (not just broadcasts)
- ✅ Multiple MAC addresses respond to ARP requests
- ✅ Affects all OpenShift versions including 4.18+

### Troubleshooting Extended Duration (10-20 Minutes)

If duplicate MACs persist longer than 2 minutes:

1. **Check Node Shutdown Logs**:
   - Look for delayed process termination
   - Check for hung processes (D state)
   - Review systemd shutdown sequence

2. **Verify cri-o Exit Timing**:
   - Check `/var/log/crio/crio.log` for shutdown timing
   - Look for stuck containers not terminating
   - Note time from shutdown signal to cri-o exit

3. **Check for Storage I/O Waits**:
   - Look for hung NFS/iSCSI/Ceph mounts
   - Check for pods stuck terminating
   - Review storage logs for errors

4. **Review Platform-Specific Issues**:
   - VMware: Check vSphere tools, VM customization delays
   - Cloud: Check platform agent logs
   - Bare metal: Check BMC/iDRAC logs

5. **Collect Evidence**:
   - tcpdump showing duplicate MACs with timestamps
   - Console logs showing shutdown sequence
   - cri-o logs showing exit timing
   - br-ex interface dumps during shutdown

### Verifying Issue A Fix is Active (4.18+ Only)

```bash
# 1. Check GARP drop flows exist
POD=$(oc -n openshift-ovn-kubernetes get pod -l app=ovnkube-node -o name | head -n 1)
oc -n openshift-ovn-kubernetes exec -it ${POD} -- \
  ovs-ofctl dump-flows br-ex | grep -E "priority=498|priority=499" | grep arp_op=1

# Expected output:
# cookie=0xdeff1050,priority=498,arp,arp_op=1,actions=drop
# cookie=0xdeff1050,priority=499,arp,arp_op=1,arp_spa=<node-ip>,actions=NORMAL

# 2. Check configuration requirements
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig}' | jq

# Verify:
# - enableInterconnect: true
# - gatewayConfig.mode: Shared (not Local)
# - egressIPConfig.enable: true

# 3. Check ovnkube-node logs
oc -n openshift-ovn-kubernetes logs ${POD} | grep -i "GARP\|dropGARP"

# Look for: "Removing flows to drop GARP" (indicates fix is working)
```
```

#### 6. Add References Section

```markdown
## References

### Issue A (GARP Duplicates - FIXED)

**Bugzilla/Jira**:
- FDP-1537: GARP duplicate issue
- OCPBUGS-42303: Fix race between SB DB and OVN-Controller

**Commits**:
- 82fc3bf7a: ovn-controller: block GARP during startup (upstream)
- 5b5380318: ovn-controller: block GARP during startup (4.18 backport)
- 37dd4e2ab: ovn-controller: block GARP during startup (4.19 backport)
- 50a94e1e7: ovn-controller: block GARP during startup (4.20 backport)
- 3b5da01cb: [IC][EIP] Fix race between SB DB and OVN-Controller (sync)

**Affected Versions**: 4.17 and earlier
**Fixed In**: 4.18 and later

### Issue B (MAC Duplicates - UNFIXED)

**Status**: Under investigation by Red Hat OVN-Kubernetes team
**Bugzilla/Jira**: To be filed
**Affected Versions**: All versions (4.17, 4.18, 4.19, 4.20, 4.21+)
**Workaround**: Proactive egress IP migration before node shutdown

**Red Hat Testing** (Rupesh Patel, 4.19.21 baremetal):
- Test 1: 90-second duplicate window
- Test 2: 24-second duplicate window
- Confirmed: br-ex retains egress IP until cri-o exits
```

**Priority**: High - Article is misleading without these revisions

---

## Comparative Analysis

| Aspect | Article 1 | Article 2 | Investigation Findings |
|--------|-----------|-----------|----------------------|
| **Issue A (GARP)** | Not mentioned | Described, fix not mentioned | ✅ FIXED in 4.18+ (OCPBUGS-42303) |
| **Issue B (MAC)** | Implied | Described as "expected" | ❌ UNFIXED, bug under investigation |
| **Duration** | Not specified | "~20 seconds" | 24 sec - 1.5 min (normal), 10-20 min (hung) |
| **Version Info** | None | None | CRITICAL: 4.18+ has GARP fix |
| **Fix References** | None | None | OCPBUGS-42303, FDP-1537 |
| **Characterization** | Behavioral | "Expected behavior" | Issue A: fixed, Issue B: unfixed bug |
| **Health Check** | ✅ Accurately described | ✅ Accurately described | Matches investigation |
| **Root Cause** | ✅ Correct | ⚠️ Incomplete | Missing shutdown race details |

---

## Detailed Gap Analysis

### Missing from BOTH Articles

1. ❌ **No mention of Issue A (GARP duplicates) being FIXED in 4.18+**
   - Customers on 4.18+ don't know GARP duplicates shouldn't occur
   - Can't verify if fix is active
   - May not report when fix isn't working

2. ❌ **No mention of two distinct issues (GARP vs MAC duplicates)**
   - Customers can't identify which issue they're experiencing
   - Troubleshooting guidance is unclear
   - Version-specific behavior not explained

3. ❌ **No version-specific guidance**
   - 4.17 vs 4.18+ behavior significantly different
   - No upgrade recommendations
   - No verification procedures

4. ❌ **No mention of OCPBUGS-42303 or FDP-1537**
   - Customers can't track fix status
   - Can't reference in support cases
   - No audit trail

5. ❌ **No distinction between expected behavior and unfixed bugs**
   - Issue A (4.18+): Should NOT occur = not expected
   - Issue B (all versions): IS unfixed but shouldn't be normalized
   - Customer expectations misaligned

6. ❌ **No guidance on extended duration scenarios (10-20 min)**
   - Article 2 states "~20 seconds" but reality is much longer
   - No troubleshooting for slow shutdowns
   - May dismiss actual customer problems

### Misleading Aspects

1. ⚠️ **Article 2 calls dual MAC "expected behavior"**
   - Technically true for Issue B (it does happen)
   - Misleading because:
     - Issue A should NOT happen in 4.18+ (it's fixed)
     - Issue B is an unfixed bug (shouldn't be normalized)
   - Better: "Known issue under investigation"

2. ⚠️ **No mention that GARP duplicates should NOT occur in 4.18+**
   - Customers may accept GARP duplicates as normal
   - Reduces urgency to verify fix is active
   - May prevent bug reports when fix fails

3. ⚠️ **Duration estimates too optimistic**
   - Article 2: "approximately 20 seconds"
   - Reality: 24 sec - 1.5 min (normal), up to 20 min (extended)
   - May cause misdiagnosis

---

## Recommendations Summary

### Article 1: Impact of Disabling EgressIP Reachability Check

**Status**: ✅ Recommend with MODERATE revisions
**Priority**: Medium

**Required Additions**:
1. ✅ Add context section on Issue A vs Issue B
2. ✅ Add "Default Behavior" section (timeout=5)
3. ✅ Add version-specific notes (4.18+ has GARP fix)
4. ✅ Clarify impact on Issue A (doesn't re-introduce it) and Issue B (doesn't prevent it)
5. ✅ Add "When to Use This Configuration" guidance
6. ✅ Add verification commands for GARP drop flows

**Strengths to Preserve**:
- Accurate technical description of health check mechanism
- Clear explanation of timeout=0 behavior
- Good structure and clarity

**Estimated Effort**: 2-3 hours

### Article 2: EgressIP Failover Dynamics

**Status**: ⚠️ Recommend with MAJOR revisions required
**Priority**: High - DO NOT publish without revisions

**Critical Revisions Required**:

1. ✅ **Add Issue Classification Section** (CRITICAL)
   - Distinguish Issue A (GARP - fixed 4.18+) from Issue B (MAC - unfixed)
   - Provide status, triggers, duration for each
   - Clear guidance on which issue customer is experiencing

2. ✅ **Rewrite Scenario 2** (CRITICAL)
   - Change "expected behavior" to "known issue under investigation"
   - Add root cause explanation (shutdown race condition)
   - Update duration to realistic range (24 sec - 1.5 min, up to 20 min)
   - Add Red Hat engineering confirmation quote

3. ✅ **Add Version-Specific Guidance** (CRITICAL)
   - OpenShift 4.18+: GARP fixed, MAC unfixed
   - OpenShift 4.17-: Both issues present
   - Verification commands for Issue A fix

4. ✅ **Add Troubleshooting Section** (HIGH PRIORITY)
   - How to determine which issue you're experiencing
   - Extended duration troubleshooting (10-20 min scenarios)
   - Verification procedures for Issue A fix

5. ✅ **Add References Section** (HIGH PRIORITY)
   - OCPBUGS-42303, FDP-1537
   - Commit hashes for Issue A fix
   - Status and tracking for Issue B

**Strengths to Preserve**:
- Accurate description of health check mechanism
- Good scenario structure (pod restart vs shutdown)
- Clear sequence of events

**Estimated Effort**: 4-6 hours

---

## Risk Assessment

### Risk of Publishing As-Is (Without Revisions)

**High Risk** ❌:
1. Customers on 4.18+ accept GARP duplicates as "expected" when they're actually fixed
2. Normalizing Issue B as "expected" reduces urgency for permanent fix
3. Duration underestimation leads to misdiagnosis of extended shutdown issues
4. Customers can't identify which issue they're experiencing
5. Support cases mishandled due to incorrect expectations

**Medium Risk** ⚠️:
1. Customers may disable health checks (Article 1) expecting to avoid duplicates (won't work)
2. Upgrade recommendations missed (4.17 → 4.18 eliminates Issue A)
3. Fix verification not performed (GARP drop flows on 4.18+)

**Impact on Customer Trust**:
- Publishing incomplete/misleading KB articles damages Red Hat credibility
- Customers may lose confidence in support guidance
- Field engineers may provide incorrect recommendations

### Risk of Publishing With Revisions

**Low Risk** ✅:
- Articles would provide accurate, complete guidance
- Customers can identify which issue they're experiencing
- Version-specific behavior clearly explained
- Troubleshooting procedures provided
- Fix references enable tracking

---

## Final Recommendation

### Can We Recommend These Articles?

**Article 1**: ✅ **YES, with moderate revisions**
- Technical content is sound
- Needs context about Issue A vs Issue B
- Requires version-specific guidance
- Revisions are straightforward

**Article 2**: ⚠️ **YES, but ONLY with major revisions**
- Technical content is accurate but incomplete
- "Expected behavior" language MUST be changed
- Critical context missing (Issue A fix in 4.18+)
- Duration estimates MUST be corrected
- Requires significant additional content

### Recommended Action

1. **Return both articles for revision** with specific feedback (provided above)
2. **Review revised versions** before publication
3. **Consider creating a third article** specifically about the GARP fix in 4.18+ (Issue A)
4. **Add to both articles**: Link to companion article and cross-references

### Publication Conditions

**Article 1** can be published after:
- [ ] Context section added (Issue A vs Issue B)
- [ ] Default behavior section added
- [ ] Version-specific notes added
- [ ] Impact on Issue A/B clarified
- [ ] "When to use" guidance added

**Article 2** can be published after:
- [ ] Issue classification section added
- [ ] "Expected behavior" changed to "known issue"
- [ ] Duration corrected (24 sec - 1.5 min, up to 20 min)
- [ ] Version-specific guidance added
- [ ] Troubleshooting section added
- [ ] References section added (OCPBUGS-42303, FDP-1537)
- [ ] Root cause explanation enhanced

### Timeline

**Recommended Timeline**:
- Week 1: Return articles with revision requests
- Week 2-3: Authors complete revisions
- Week 3-4: Technical review of revised versions
- Week 4: Publication approval

**Priority**: High - These articles address common customer pain points

---

## Suggested Companion Article

### Article 3: "Understanding Egress IP Duplicate ARP Issues: Issue A vs Issue B"

**Purpose**: Provide comprehensive overview distinguishing the two issues

**Content**:
- Overview of Issue A (GARP) and Issue B (MAC)
- Version matrix (which versions have which fixes)
- How to identify which issue you're experiencing
- Verification procedures for Issue A fix
- Troubleshooting guide for Issue B
- References and tracking information

**Benefits**:
- Single source of truth for duplicate ARP issues
- Clear distinction between fixed and unfixed issues
- Easy reference for support cases
- Reduces confusion from Articles 1 and 2

**Cross-References**:
- Article 1 and 2 link to Article 3 for context
- Article 3 links to Article 1 and 2 for specific scenarios

---

## Communication to Article Authors

### Feedback Summary

**Overall**: Both articles contain valuable technical information but require significant context to prevent customer confusion about fix status and version-specific behavior.

**Article 1 Feedback**:
- Technical accuracy: Excellent ✅
- Completeness: Needs improvement ⚠️
- Action: Add context about Issue A/B, version guidance, and default behavior

**Article 2 Feedback**:
- Technical accuracy: Good but incomplete ⚠️
- Critical issue: "Expected behavior" language is misleading ❌
- Action: Major revisions required before publication

**Both Articles Missing**:
- Issue A (GARP) is FIXED in 4.18+ (CRITICAL)
- Issue B (MAC) is UNFIXED in all versions (CRITICAL)
- Version-specific behavior differences
- Fix references (OCPBUGS-42303, FDP-1537)

**Recommendation**: Revise per detailed guidance above, then re-submit for review.

---

## Review Completion

**Documents Reviewed**: 2 KCS articles
**Investigation Documents Referenced**: 3 (EXECUTIVE_SUMMARY.md, EGRESSIP_DUPLICATE_ARP_ANALYSIS.md, ISSUE_B_INVESTIGATION_GUIDE.md)
**Review Status**: ✅ Complete
**Recommendation**: Approve both articles with revisions as specified
**Follow-up Required**: Yes - review revised versions before publication

**Reviewer**: Senior Technical Analysis
**Date**: February 3, 2026
**Next Action**: Provide this review to article authors for revisions
