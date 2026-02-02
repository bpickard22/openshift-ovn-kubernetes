# Egress IP Duplicate ARP Investigation Report

**Case Number**: [INSERT CASE NUMBER]
**Customer**: [INSERT CUSTOMER NAME]
**Date**: [INSERT DATE]
**Investigator**: [INSERT NAME]
**Priority**: High / Critical

---

## Executive Summary

<!-- Brief overview of the issue, findings, and recommendation -->

**Issue**: Customer is experiencing [describe symptoms - e.g., "duplicate MAC addresses for egress IPs during node upgrades, lasting 10-20 minutes"]

**Root Cause**: [Issue A / Issue B / Both / Unknown - to be determined]

**Customer Impact**: [Business impact - e.g., "External services with whitelisted egress IPs experience connection failures during upgrades"]

**Recommendation**: [Short summary - e.g., "Approve enhanced workaround script as interim mitigation for Issue B; investigate extended shutdown duration"]

---

## Environment Information

### Cluster Details

- **OpenShift Version**: [e.g., 4.18.27 → 4.18.28]
- **OVN-Kubernetes Version**: [from `oc -n openshift-ovn-kubernetes get pods -o yaml | grep image:`]
- **OVN-Kubernetes Commit**: [if available]
- **Platform**: [VMware vSphere / AWS / Azure / Baremetal / etc.]
- **Node Count**: [Total nodes / Worker nodes]
- **Egress-Assignable Nodes**: [Number of nodes labeled]

### Network Configuration

- **Egress IP Enabled**: [ ] Yes  [ ] No
- **Interconnect Enabled**: [ ] Yes  [ ] No
- **Gateway Mode**: [ ] Shared  [ ] Local
- **IPv4 Mode**: [ ] Yes  [ ] No
- **IPv6 Mode**: [ ] Yes  [ ] No
- **VLAN ID**: [if applicable]

**Configuration Verification Commands**:
```bash
# Get network configuration
oc get network.operator cluster -o yaml

# Check EnableEgressIP
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.egressIPConfig}'

# Check EnableInterconnect
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.policyAuditConfig}'

# Check gateway mode
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.gatewayConfig}'
```

### Egress IP Setup

- **Number of Egress IPs**: [Total egress IP objects]
- **Total Egress IP Addresses**: [Total IPs across all objects]
- **Egress IP Range**: [Network range]
- **Assignment Strategy**: [Auto / Manual]

**Egress IP Inventory**:
```bash
oc get egressip -o wide
```

```
[INSERT OUTPUT]
```

---

## Issue Classification

### Symptom Analysis

**When do duplicates appear?**
- [ ] During ovnkube-node pod restart/startup (Issue A indicator)
- [ ] During node shutdown/reboot (Issue B indicator)
- [ ] Both scenarios
- [ ] Unsure / Need more data

**What is the duration of duplicates?**
- [ ] 2-10 seconds (likely Issue A)
- [ ] 24 seconds to 1.5 minutes (likely Issue B)
- [ ] 10-20 minutes or longer (likely Issue B + slow shutdown)
- [ ] Other: [specify]

**What type of ARP traffic is observed?**
- [ ] Gratuitous ARP announcements (broadcast to ff:ff:ff:ff:ff:ff) → Issue A
- [ ] ARP replies (unicast responses) → Issue B
- [ ] Both
- [ ] No packet capture available

### Issue A (GARP Duplicates) - Startup Issue

**Status**: ✅ FIXED in OpenShift 4.18+

**Customer has this issue if**:
- [ ] OpenShift version is 4.17 or earlier
- [ ] GARP drop flows NOT present (verified below)
- [ ] Duplicates occur during ovnkube-node startup
- [ ] tcpdump shows GARP broadcasts

**Fix Verification**:

1. Check for GARP drop flows:
```bash
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep -E "priority=498|priority=499" | grep arp_op=1
```

**Result**:
```
[INSERT OUTPUT]
```

- [ ] ✅ GARP drop flows present (priority 498/499) → Fix is ACTIVE
- [ ] ❌ No GARP drop flows → Fix NOT active

2. Check ovnkube-node logs:
```bash
oc -n openshift-ovn-kubernetes logs <ovnkube-node-pod> | grep -i "GARP\|dropGARP"
```

**Result**:
```
[INSERT OUTPUT]
```

- [ ] ✅ Logs show "Removing flows to drop GARP" → Fix is working
- [ ] ❌ No GARP-related logs

**Verdict for Issue A**:
- [ ] ✅ Customer HAS fix (Issue A should not be present)
- [ ] ❌ Customer DOES NOT have fix (Issue A is likely present)
- [ ] ⚠️ Fix present but not active (configuration issue)

### Issue B (MAC Duplicates) - Shutdown Issue

**Status**: ❌ UNFIXED in ALL versions

**Customer has this issue if**:
- [ ] Duplicates occur during node shutdown/reboot
- [ ] tcpdump shows unicast ARP replies from multiple MACs
- [ ] br-ex interface on old node still has egress IP after reassignment
- [ ] Duration is 24 sec to 1.5+ min (or longer)

**Evidence Collection**:

1. Node shutdown timeline:
```
T+0:   [TIME] Node reboot command issued
T+X:   [TIME] Node cordoned (oc get nodes)
T+Y:   [TIME] Egress IP reassigned (oc get eip -w)
T+Z:   [TIME] Duplicate MACs appear (tcpdump)
T+A:   [TIME] cri-o exits (check logs)
T+B:   [TIME] Duplicate MACs disappear (tcpdump)

Gap (duplicate window) = T+B - T+Z = [DURATION]
```

2. br-ex interface check (during shutdown):
```bash
oc debug node/<node-being-shutdown> -- chroot /host ip a s br-ex
```

**Result**:
```
[INSERT OUTPUT - should show egress IP if Issue B present]
```

- [ ] ✅ Egress IP still configured on br-ex → Issue B confirmed
- [ ] ❌ Egress IP removed from br-ex → Issue B may not be present

**Verdict for Issue B**:
- [ ] ✅ Customer is experiencing Issue B
- [ ] ❌ Customer is NOT experiencing Issue B
- [ ] ⚠️ Need more data to confirm

### Final Classification

**Customer is experiencing**:
- [ ] Issue A only (4.17 or earlier, startup duplicates)
- [ ] Issue B only (any version, shutdown duplicates) ← **Most likely for 4.18+**
- [ ] Both Issue A and Issue B
- [ ] Neither (different issue)
- [ ] Unknown (need more investigation)

---

## Evidence Collected

### Packet Captures

**tcpdump during egress IP migration**:

**File**: [path/to/tcpdump.pcap]

**Summary**:
- Total ARP packets captured: [count]
- GARP announcements (broadcast): [count]
- ARP replies (unicast): [count]
- Unique MAC addresses for egress IP: [count]

**Sample GARP** (if Issue A):
```
[INSERT tcpdump line showing GARP broadcast]
```

**Sample ARP reply duplicates** (if Issue B):
```
[INSERT tcpdump lines showing multiple MACs responding to same IP]
```

### OVS Flow Dumps

**br-ex flows during startup**:
```bash
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex
```

**Result**:
```
[INSERT relevant flows, especially priority 498/499 GARP drops]
```

### Log Excerpts

**ovnkube-controller logs** (egress IP reassignment):
```bash
oc -n openshift-ovn-kubernetes logs <ovnkube-controller-pod> | grep -A 10 -B 10 "egress"
```

**Result**:
```
[INSERT relevant log lines showing reassignment]
```

**ovnkube-node logs** (GARP handling):
```bash
oc -n openshift-ovn-kubernetes logs <ovnkube-node-pod> | grep -i "GARP"
```

**Result**:
```
[INSERT relevant log lines]
```

**Node console logs** (cri-o exit timing):
```
[INSERT console logs showing shutdown sequence]
```

### Configuration Dumps

**Network Operator Configuration**:
```bash
oc get network.operator cluster -o yaml
```

**Result**:
```yaml
[INSERT YAML - focus on ovnKubernetesConfig section]
```

**Egress IP Object Status**:
```bash
oc get egressip <name> -o yaml
```

**Result**:
```yaml
[INSERT YAML - focus on status.items]
```

---

## Root Cause Analysis

### Issue A (if present)

**Root Cause**: [Describe - e.g., "ovn-controller sends GARPs for stale SNAT/NAT before ovnkube-controller syncs SB DB"]

**Why it occurs**: [Describe sequence]

**Why customer is affected**: [e.g., "Customer is on OpenShift 4.17, which does not have the GARP drop flow fix"]

### Issue B (if present)

**Root Cause**: ovnkube-controller on shutting-down node is terminated before it can remove egress IP from br-ex interface. br-ex persists and continues responding to ARP requests until cri-o exits.

**Why it occurs**:
1. Node reboot initiated
2. ovnkube-controller reassigns egress IP to new node
3. Old node's ovnkube-controller terminated abruptly during shutdown
4. Egress IP remains configured on br-ex (not cleaned up)
5. br-ex responds to ARP requests until cri-o destroys the interface

**Why customer is affected**: Issue B is unfixed in all OpenShift versions, including 4.18+.

**Extended duration (if 10-20 minutes)**:

**Cause**: [Investigate - e.g., "Node shutdown is hanging due to stuck containers / hung processes / slow storage"]

**Evidence needed**:
- [ ] Console logs showing shutdown timeline
- [ ] cri-o logs showing delay
- [ ] Process list during shutdown
- [ ] MCO drain logs

---

## Impact Assessment

### Business Impact

**Severity**: [ ] Critical  [ ] High  [ ] Medium  [ ] Low

**Services Affected**:
- [List services/applications using egress IPs]

**Impact Description**:
- [Describe what happens when duplicates occur - e.g., "External API calls fail with connection timeouts"]

**Frequency**:
- [How often do upgrades occur?]
- [How long does each duplicate window last?]

### Technical Impact

**During Upgrade**:
- Duplicate MAC addresses visible for egress IPs
- Duration: [specify per classification]
- Affected pods: [all pods using egress IPs]
- Connection failures: [yes/no, describe]

**External Services**:
- [ ] External services whitelist specific egress IPs
- [ ] Connection failures observed during duplicates
- [ ] Timeouts observed
- [ ] No external validation (untested)

---

## Reproduction

### Test Environment

**Setup**:
- Test cluster version: [match customer version if possible]
- Number of nodes: [minimum 3]
- Egress IP configuration: [describe]

### Reproduction Steps

**For Issue A**:
1. Label nodes for egress IP
2. Create egress IP object
3. Start tcpdump monitoring
4. Delete ovnkube-node pod on assigned node
5. Observe GARP announcements

**Result**: [Describe what was observed]

**For Issue B**:
1. Label nodes for egress IP
2. Create egress IP object
3. Start tcpdump monitoring
4. Cordon and drain node with egress IP
5. Observe ARP replies from multiple MACs

**Result**: [Describe what was observed]

### Reproduction Evidence

**Files**:
- [ ] tcpdump capture: [path]
- [ ] OVS flow dumps: [path]
- [ ] Logs: [path]
- [ ] Timeline documentation: [path]

---

## Customer Workaround Script Analysis

### Script Provided

**Source**: [Case comment ID / customer email]

**What it does**: Proactively restarts ovnkube-node pods on cordoned nodes during MCO upgrades to force egress IP migration before node shutdown.

### Effectiveness

**For Issue A**:
- [ ] Helps (if customer is on 4.17 or earlier)
- [ ] Not needed (customer on 4.18+, fix already present)

**For Issue B**:
- [ ] ✅ Should help (primary benefit)
- [ ] Tested by customer: [Yes/No, results]
- [ ] Tested by Red Hat: [Yes/No, results]

### Testing Results

**Without workaround**:
- Duplicate duration: [specify]
- [Attach evidence]

**With workaround**:
- Duplicate duration: [specify]
- [Attach evidence]

**Improvement**: [calculate reduction in duplicate window]

### Risks Identified

**High Risk**:
- [ ] [List any high-risk issues]

**Medium Risk**:
- [ ] Fixed timing assumptions (sleep 2)
- [ ] Inefficient query performance
- [ ] Race with MCO drain

**Low Risk**:
- [ ] No logging/auditability
- [ ] External execution required

### Script Recommendation

- [ ] ✅ Approve original script
- [ ] ✅ Approve enhanced script (recommended)
- [ ] ⚠️ Approve with modifications: [list modifications]
- [ ] ❌ Do not approve: [explain why]

---

## Recommendations

### Short-Term (Immediate - 1-2 Weeks)

**Primary Recommendation**:

[ ] **Option 1**: Approve customer workaround script
- **Why**: [Justification]
- **Conditions**: [List conditions]
- **Timeline**: [When to implement]

[ ] **Option 2**: Upgrade to 4.18+ (if on 4.17 or earlier)
- **Why**: Fixes Issue A permanently
- **Timeline**: [When to upgrade]
- **Note**: Issue B will still need workaround

[ ] **Option 3**: Tolerate duplicates
- **Why**: [If impact is low enough]
- **Considerations**: [List considerations]

[ ] **Option 4**: Other: [Specify]

**Action Items** (Priority 1):
- [ ] [Action 1]
- [ ] [Action 2]
- [ ] [Action 3]

### Medium-Term (1-6 Months)

**For Issue A** (if present):
- [ ] Upgrade to OpenShift 4.18+ to get permanent fix
- [ ] Test fix in non-production
- [ ] Schedule production upgrade

**For Issue B** (if present):
- [ ] File Bugzilla for Issue B:
  - Title: "Egress IP MAC duplicates during node shutdown (br-ex cleanup race)"
  - Priority: High
  - Include: Case number, tcpdump evidence, Red Hat testing reference
- [ ] Escalate to product team
- [ ] Monitor upstream fix development
- [ ] Participate in fix validation

**For Extended Shutdown Duration** (if applicable):
- [ ] Investigate why node shutdown takes 10-20 minutes
- [ ] Check for hung processes, stuck containers
- [ ] Review MCO/node health
- [ ] File separate BZ if needed

**Action Items** (Priority 2):
- [ ] [Action 1]
- [ ] [Action 2]
- [ ] [Action 3]

### Long-Term (6+ Months)

**After Upstream Fix**:
- [ ] Test upstream fix for Issue B
- [ ] Deploy fix to customer environment
- [ ] Remove workaround script
- [ ] Document resolution

**Action Items** (Priority 3):
- [ ] [Action 1]
- [ ] [Action 2]

---

## Escalation

### Bugzilla/Jira Tracking

**For Issue A** (if applicable):
- Existing BZ: FDP-1537, OCPBUGS-42303
- Status: Fixed in 4.18+

**For Issue B** (if applicable):
- [ ] New BZ to be filed
- [ ] Existing BZ: [number]
- Severity: High
- Status: [Current status]

**For Extended Shutdown** (if applicable):
- [ ] New BZ to be filed
- [ ] Existing BZ: [number]

### Product Team Contacts

- OVN-Kubernetes team: [Contact info]
- MCO team: [Contact info if shutdown issue]

---

## Follow-Up

### Next Steps

**Immediate**:
1. [Step 1]
2. [Step 2]
3. [Step 3]

**Within 1 Week**:
1. [Step 1]
2. [Step 2]

**Within 1 Month**:
1. [Step 1]
2. [Step 2]

### Monitoring

**Metrics to track**:
- [ ] Duplicate ARP duration during upgrades
- [ ] Node shutdown timing
- [ ] Workaround script effectiveness
- [ ] Upstream fix availability

### Communication Plan

**Customer Updates**:
- [ ] Weekly status updates
- [ ] Notification when BZ filed
- [ ] Notification when fix available
- [ ] Final resolution report

---

## Appendices

### Appendix A: Command Reference

**Verification Commands**:
```bash
# Check OpenShift version
oc version

# Check GARP drop flows
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep arp_op=1

# Check network configuration
oc get network.operator cluster -o yaml

# Monitor egress IP status
oc get egressip -w

# Check br-ex interface
oc debug node/<node> -- chroot /host ip a s br-ex
```

### Appendix B: Timeline of Events

| Timestamp | Event | Evidence |
|-----------|-------|----------|
| [TIME] | [Event 1] | [Log/capture reference] |
| [TIME] | [Event 2] | [Log/capture reference] |
| [TIME] | [Event 3] | [Log/capture reference] |

### Appendix C: References

**Commits**:
- 82fc3bf7a: ovn-controller: block GARP during startup (upstream)
- 5b5380318: ovn-controller: block GARP during startup (4.18 backport)
- 3b5da01cb: [IC][EIP] OCPBUGS-42303: Fix race between SB DB and OVN-Controller

**Jira/BZ**:
- FDP-1537: GARP duplicate issue (Issue A)
- OCPBUGS-42303: Fix race between SB DB and OVN-Controller

**Documentation**:
- Main analysis document: EGRESSIP_DUPLICATE_ARP_ANALYSIS.md
- Workaround analysis: WORKAROUND_ANALYSIS.md
- Test scripts: test-scripts/README.md

---

## Sign-Off

**Prepared By**: [Name]
**Date**: [Date]
**Reviewed By**: [Name]
**Date**: [Date]
**Approved By**: [Name]
**Date**: [Date]

---

**End of Report**
