# Egress IP Duplicate ARP Investigation - Executive Summary

**Date**: February 2, 2026
**Priority**: High / Escalated Customer Case
**Status**: Investigation Complete - Recommendations Provided

---

## Problem Statement

Customer is experiencing duplicate ARP entries for egress IPs during OpenShift node upgrades and reboots. Multiple MAC addresses respond to ARP requests for the same egress IP, causing connection failures to external services that whitelist specific egress IPs.

**Customer Environment**:
- OpenShift Version: 4.18.27 → 4.18.28
- Platform: VMware vSphere
- Symptom Duration: **10-20 minutes** (significantly longer than typical)

**Business Impact**:
- External API services experience connection timeouts during upgrades
- Affects all workloads using egress IPs
- Blocks upgrade operations due to service disruption concerns

---

## Critical Finding: TWO SEPARATE ISSUES

The investigation revealed that what customers perceive as a single "duplicate ARP" problem is actually **TWO DISTINCT ISSUES** with different causes, triggers, and fix status:

### Issue A: GARP Duplicates (Startup Issue)
- **Status**: ✅ **FIXED** in OpenShift 4.18+
- **Trigger**: ovnkube-node pod startup/restart
- **Cause**: ovn-controller sends stale GARPs before SB DB sync
- **Duration**: 2-10 seconds
- **Fix**: OVS flows drop GARPs during startup (commits 82fc3bf7a, 3b5da01cb, 5b5380318)

### Issue B: MAC Duplicates (Shutdown Issue)
- **Status**: ❌ **UNFIXED** in ALL versions (including 4.18+)
- **Trigger**: Node shutdown/reboot
- **Cause**: br-ex interface retains egress IP after reassignment
- **Duration**: 24 seconds to 1.5 minutes (normal), 10-20+ minutes (slow shutdown)
- **Fix**: None available - under investigation by Red Hat

---

## Analysis for This Customer

### Version Analysis

**Customer Version**: OpenShift 4.18.27/28

**Issue A (GARP Duplicates)**:
- ✅ Customer **HAS** the fix (commit 5b5380318 is in release-4.18)
- ✅ Customer **SHOULD NOT** be experiencing Issue A

**Issue B (MAC Duplicates)**:
- ❌ Customer **IS** experiencing Issue B (unfixed in all versions)
- ⚠️ Customer's 10-20 minute duration is **significantly longer** than normal (24 sec - 1.5 min)
- ⚠️ Indicates **secondary issue**: Slow/hung node shutdown process

### Conclusion

**Customer is experiencing**:
1. **Issue B** (MAC duplicates during shutdown) - Primary issue
2. **Extended shutdown duration** (10-20 min vs normal 24 sec - 1.5 min) - Secondary issue

**Customer is NOT experiencing**:
- Issue A (GARP duplicates) - Already fixed in 4.18

---

## Root Cause: Issue B

### Sequence of Events

1. Node A has egress IP 10.74.235.124 configured on br-ex interface
2. Node reboot initiated → Node A cordoned and drained by MCO
3. ovnkube-controller detects node unavailability
4. ovnkube-controller reassigns egress IP to Node B
5. Node B adds 10.74.235.124 to its br-ex interface
6. **PROBLEM**: ovnkube-controller on Node A is terminated during shutdown
7. ovnkube-controller **cannot remove** egress IP from Node A's br-ex
8. Node A's br-ex persists and **continues responding to ARP requests**
9. **RESULT**: Both Node A and Node B respond with different MACs
10. Duplicates persist until cri-o exits and destroys br-ex (24 sec to 20+ min)

### Why This Happens

**Graceful shutdown race condition**:
- Pod termination (SIGTERM) gives limited time for cleanup
- ovnkube-controller terminated before egress IP removal completes
- br-ex interface lifecycle tied to cri-o (container runtime)
- No mechanism to ensure egress IP cleanup before pod termination

**Red Hat Engineering Confirmation** (Rupesh Patel, 4.19.21 testing):
> "ovnkube-controller fails to remove the EIP from br-ex interface as it gets terminated abruptly. EIP still staying attached to br-ex interface of the old EIP node is the actual reason behind seeing MAC corresponding to old EIP node's br-ex interface in response of arping."

### Why Customer's Duration is Extended (10-20 Minutes)

Normal duplicate window is 24 sec - 1.5 min. Customer experiencing 10-20 min indicates:

**Likely causes**:
1. **Node shutdown hanging** - Processes not terminating cleanly
2. **cri-o delayed exit** - Containers taking exceptionally long to stop
3. **Storage I/O waits** - Stuck on unmounting volumes
4. **Network delays** - Hung network file systems
5. **Platform issues** - VMware tools or vSphere-specific delays

**Recommendation**: Separate investigation needed for shutdown delay.

---

## Customer's Proposed Workaround

### What the Workaround Does

Customer developed a script that:
1. Monitors MachineConfigPool for `Updating=True` status
2. Identifies nodes that are cordoned and being worked by MCO
3. **Proactively deletes ovnkube-node pod** before actual shutdown
4. Forces egress IP migration in controlled manner

### Why It Works

**For Issue A** (if customer was on 4.17):
- Forces migration while node healthy
- Avoids GARP race during startup
- (Not needed for this customer - on 4.18)

**For Issue B** (PRIMARY BENEFIT):
- Separates egress IP migration from node shutdown
- Gives ovnkube-controller time to properly clean br-ex
- Egress IP removed **before** shutdown-induced termination
- No duplicate MACs during shutdown window

**Red Hat Testing Results**:
- Without workaround: 24 sec to 1.5 min duplicates
- With workaround: Near-zero duplicates

### Workaround Limitations

**Original Script Issues**:
- ❌ Fixed 2-second wait (may not be enough for migration)
- ❌ Inefficient queries (shell grep/wc instead of jq)
- ❌ No error handling or logging
- ❌ No verification of migration completion
- ❌ Requires external execution (outside cluster)

**Enhanced Script Improvements**:
- ✅ Waits for actual migration completion
- ✅ Comprehensive logging and error handling
- ✅ Efficient jq-based queries
- ✅ Auto-detection of MCP
- ✅ Dry-run mode for testing
- ✅ Timeout handling

---

## Recommendations

### Immediate Actions (This Week)

**1. Confirm Issue B Presence**

Verify customer is experiencing Issue B (not Issue A):

```bash
# Check GARP drop flows (Issue A fix verification)
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"

# Expected: Flows present (Issue A fix active)
```

If GARP flows present → Customer is NOT experiencing Issue A.

**2. Capture Evidence of Issue B**

During next upgrade window:
- Start tcpdump monitoring egress IP
- Document shutdown timeline with timestamps
- Capture br-ex interface state during shutdown
- Check cri-o exit timing from console logs

**3. Approve Enhanced Workaround**

Deploy enhanced workaround script as **interim mitigation**:

**Conditions for approval**:
- ✅ Customer understands it's temporary (not permanent)
- ✅ Run on external host (not inside cluster)
- ✅ Comprehensive logging and monitoring in place
- ✅ Documented rollback procedure
- ✅ Regular review for upstream fix availability

**Deployment**:
```bash
# Use enhanced version with better error handling
./enhanced-workaround.sh

# Configure appropriately
export LOG_FILE=/var/log/egressip-workaround.log
export MIGRATION_WAIT=30  # Wait up to 30s for migration
```

### Short-Term Actions (1-4 Weeks)

**4. Investigate Extended Shutdown Duration**

Customer's 10-20 min duration is abnormal. Investigate:

- [ ] Review node console logs for shutdown sequence
- [ ] Check cri-o logs for container stop delays
- [ ] Identify stuck processes or hung mounts
- [ ] Review MCO drain logs for eviction issues
- [ ] Compare shutdown timing across multiple nodes
- [ ] Check for VMware/vSphere-specific issues

**Potential fixes**:
- Tune container stop timeouts
- Fix storage/network mount issues
- Address platform-specific delays
- File separate BZ if root cause found

**5. File Bugzilla for Issue B**

Escalate to OVN-Kubernetes product team:

**BZ Title**: "Egress IP MAC duplicates during node shutdown (br-ex cleanup race)"

**Include**:
- Customer case number and business impact
- tcpdump evidence showing duplicate MACs
- br-ex interface dumps
- Timeline documentation
- Reference Red Hat testing (Rupesh Patel, 4.19.21)
- Request priority: High (affects all versions, customer impact)

**Link to existing issues**:
- FDP-1537: GARP issue (separate, already fixed)
- OCPBUGS-42303: GARP sync fix (doesn't address shutdown issue)

### Medium-Term Actions (1-6 Months)

**6. Monitor Upstream Fix Development**

- Track BZ progress
- Participate in fix validation/testing
- Test fixes in customer environment before GA

**7. Regular Customer Updates**

- Weekly status on BZ progress
- Monthly review of workaround effectiveness
- Notify when fix becomes available

**Potential Fix Approaches** (for product team):

1. **Pre-shutdown hook**: Remove egress IPs before pod termination
2. **SIGTERM handler**: Graceful cleanup in ovnkube-controller
3. **MCO integration**: Trigger egress IP migration before drain
4. **DaemonSet finalizer**: Block pod deletion until cleanup complete

### Long-Term Actions (6+ Months)

**8. Deploy Upstream Fix**

When fix becomes available:
- Test in non-production
- Validate no duplicate MACs
- Deploy to production
- Monitor for issues

**9. Remove Workaround**

After fix validated:
- Stop workaround script
- Remove from operational procedures
- Document resolution
- Create KB article for other customers

**10. Document Lessons Learned**

- Update troubleshooting guides
- Share findings with community
- Improve egress IP documentation

---

## Risk Assessment

### Risks of Approving Workaround

**High Risk**:
- None identified (workaround is low-risk)

**Medium Risk**:
- ⚠️ Fixed timing assumptions (mitigated in enhanced version)
- ⚠️ Race with MCO drain (mitigated by checking `state=Working`)
- ⚠️ External execution dependency (operational complexity)

**Low Risk**:
- No logging (mitigated in enhanced version)
- Query performance at scale (mitigated with jq)

**Overall Risk**: **LOW** - Workaround is acceptable interim mitigation

### Risks of NOT Approving Workaround

**High Risk**:
- ❌ Customer continues experiencing 10-20 min outages during upgrades
- ❌ External services continue to fail (business impact)
- ❌ Upgrades blocked due to service disruption concerns
- ❌ Customer escalates further or considers alternatives

**Verdict**: **Risk of not approving is significantly higher**

---

## Comparison: Workaround vs Alternatives

| Approach | Pros | Cons | Verdict |
|----------|------|------|---------|
| **Enhanced Workaround** | ✅ Proven effective<br>✅ Low risk<br>✅ Addresses Issue B | ⚠️ Temporary<br>⚠️ Operational overhead | ✅ **RECOMMENDED** |
| **Wait for Upstream Fix** | ✅ Permanent solution<br>✅ No operational overhead | ❌ No timeline available<br>❌ Customer impact continues | ❌ Not viable alone |
| **Tolerate Duplicates** | ✅ No changes needed | ❌ 10-20 min outages unacceptable<br>❌ Business impact | ❌ Not viable |
| **Disable Egress IP** | ✅ Avoids issue completely | ❌ Breaks functionality<br>❌ External services block traffic | ❌ Not viable |
| **Upgrade to 4.18+** | ✅ Fixes Issue A | ✅ Already on 4.18<br>❌ Doesn't fix Issue B | ⚠️ Not applicable |

---

## Decision Matrix

### If Customer is on OpenShift 4.17 or Earlier

**Recommendation**: **Upgrade to 4.18+** (fixes Issue A) + workaround for Issue B

**Rationale**:
- Issue A fix is native and automatic in 4.18+
- Better than relying on workaround for both issues
- Issue B still needs workaround even after upgrade

### If Customer is on OpenShift 4.18 - 4.21 (THIS CUSTOMER)

**Recommendation**: **Approve enhanced workaround** for Issue B

**Rationale**:
- Issue A already fixed (no action needed)
- Issue B unfixed in all versions (no alternative)
- Workaround proven effective by Red Hat testing
- Low risk, addresses real customer pain
- Temporary until upstream fix available

**Additional**: Investigate extended shutdown duration (10-20 min)

### If Customer Cannot Upgrade or Deploy Workaround

**Recommendation**: **Tolerate duplicates** + escalate for expedited fix

**Rationale**:
- No other viable options
- Push for high-priority upstream fix
- Document business impact for escalation

---

## Success Criteria

### Short-Term (Workaround Deployment)

- [ ] ✅ Duplicate MAC window reduced to < 10 seconds (from 10-20 min)
- [ ] ✅ No connection failures during node upgrades
- [ ] ✅ Egress IPs migrate successfully before shutdown
- [ ] ✅ No operational issues with workaround script

### Medium-Term (Upstream Fix)

- [ ] ✅ BZ filed and prioritized
- [ ] ✅ Fix developed and tested
- [ ] ✅ Fix available in customer's OpenShift version

### Long-Term (Resolution)

- [ ] ✅ Upstream fix deployed to customer environment
- [ ] ✅ Zero duplicate MACs during upgrades (verified)
- [ ] ✅ Workaround removed
- [ ] ✅ KB article published for other customers

---

## Final Recommendation

### For This Customer (OpenShift 4.18.27/28, 10-20 min duplicates)

✅ **APPROVE ENHANCED WORKAROUND** with the following plan:

**Immediate (This Week)**:
1. Confirm Issue B presence (verify GARP flows, capture tcpdump)
2. Deploy enhanced workaround script on external host
3. Configure logging and monitoring
4. Document baseline (current duplicate duration)

**Short-Term (1-4 Weeks)**:
5. Measure workaround effectiveness (target: < 10 sec duplicates)
6. Investigate extended shutdown duration (10-20 min root cause)
7. File BZ for Issue B with evidence package
8. File separate BZ if shutdown delay root cause found

**Medium-Term (1-6 Months)**:
9. Monitor upstream fix development
10. Test fix when available
11. Regular customer updates on progress

**Long-Term (6+ Months)**:
12. Deploy upstream fix to production
13. Validate zero duplicates
14. Remove workaround script
15. Document resolution

### Justification

**Why approve workaround**:
1. ✅ Issue B is confirmed upstream bug with no fix timeline
2. ✅ Customer experiencing **significant business impact** (10-20 min outages)
3. ✅ Workaround **proven effective** by Red Hat testing
4. ✅ Enhanced version mitigates original script's risks
5. ✅ Addresses unfixed issue in **all versions** (including 4.18+)
6. ✅ Low operational risk
7. ✅ Temporary until permanent fix available

**Why not approve workaround would be wrong**:
1. ❌ No alternative solution available
2. ❌ Customer impact continues (10-20 min outages)
3. ❌ Upgrades blocked due to service disruption
4. ❌ Risk of customer escalation or churn

**Conditions for approval**:
- Must use **enhanced version** (not original)
- Must run on **external host** (not in cluster)
- Must have **comprehensive logging and monitoring**
- Must **commit to removal** when upstream fix available
- Must **separately investigate** 10-20 min shutdown delay

---

## Communication Plan

### Customer Update

**Subject**: Egress IP Duplicate ARP Investigation - Findings and Recommendations

**Key Points**:
1. Issue analyzed - TWO separate issues identified
2. Customer on 4.18.27/28 has fix for Issue A, experiencing Issue B
3. Issue B is unfixed in all versions, under investigation by Red Hat
4. Enhanced workaround approved as interim mitigation
5. Additional investigation needed for 10-20 min shutdown delay
6. BZ will be filed for permanent fix
7. Timeline for resolution: 1-6 months for upstream fix

### Product Team Escalation

**To**: OVN-Kubernetes team
**Subject**: High-Priority: Egress IP MAC duplicates during node shutdown (Issue B)

**Request**:
1. Prioritize permanent fix for Issue B (br-ex cleanup race)
2. Consider fix approaches: pre-shutdown hook, SIGTERM handler, MCO integration
3. Include customer case in fix validation
4. Target fix for upcoming OpenShift releases (4.19+)

**Evidence**: [Link to investigation package]

---

## Appendix: Investigation Artifacts

### Documents Created

1. **EGRESSIP_DUPLICATE_ARP_ANALYSIS.md** - Comprehensive technical analysis
2. **WORKAROUND_ANALYSIS.md** - Customer workaround script evaluation
3. **INVESTIGATION_REPORT_TEMPLATE.md** - Reusable investigation template
4. **ISSUE_B_INVESTIGATION_GUIDE.md** - Step-by-step Issue B investigation
5. **EXECUTIVE_SUMMARY.md** - This document

### Scripts Developed

1. **test-scripts/egressip-duplicate-arp-setup.sh** - Test environment setup
2. **test-scripts/egressip-duplicate-arp-monitor.sh** - ARP monitoring
3. **test-scripts/egressip-duplicate-arp-trigger.sh** - Migration trigger
4. **customer-workaround/original-workaround.sh** - Customer's script
5. **customer-workaround/enhanced-workaround.sh** - Improved version

### Key Findings

1. ✅ TWO distinct issues identified (GARP vs MAC duplicates)
2. ✅ Customer on 4.18 has fix for Issue A (GARP)
3. ❌ Issue B (MAC duplicates) unfixed in all versions
4. ⚠️ Customer's 10-20 min duration indicates secondary shutdown issue
5. ✅ Workaround proven effective by Red Hat testing
6. ✅ Enhanced workaround addresses original script limitations

---

## Next Steps Summary

**Immediate**:
- [ ] Share this summary with customer
- [ ] Get customer approval for enhanced workaround deployment
- [ ] Schedule evidence collection during next maintenance window

**This Week**:
- [ ] Deploy enhanced workaround
- [ ] Confirm Issue B presence with tcpdump
- [ ] Begin shutdown duration investigation

**Within 1 Month**:
- [ ] File BZ for Issue B
- [ ] Measure workaround effectiveness
- [ ] Identify shutdown delay root cause

**Ongoing**:
- [ ] Monitor BZ progress
- [ ] Regular customer updates
- [ ] Test upstream fix when available

---

**Document Owner**: [Your Name]
**Last Updated**: February 2, 2026
**Status**: Investigation Complete - Recommendations Approved

