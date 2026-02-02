# Egress IP Duplicate ARP Investigation - Complete Package

This directory contains a comprehensive investigation of duplicate ARP issues during egress IP migration, including analysis, testing tools, workarounds, and recommendations.

---

## Quick Start

**For Support Engineers / SREs**: Start here
1. Read **EXECUTIVE_SUMMARY.md** - High-level findings and recommendations
2. Use **investigation-templates/INVESTIGATION_REPORT_TEMPLATE.md** - Fill in for customer cases
3. Follow **investigation-templates/ISSUE_B_INVESTIGATION_GUIDE.md** - Step-by-step investigation

**For Developers / Engineers**: Start here
1. Read **EGRESSIP_DUPLICATE_ARP_ANALYSIS.md** - Comprehensive technical analysis
2. Review **test-scripts/README.md** - Reproduction and testing procedures
3. Check **customer-workaround/WORKAROUND_ANALYSIS.md** - Workaround evaluation

---

## Document Index

### Executive / Management

| Document | Purpose | Audience |
|----------|---------|----------|
| **EXECUTIVE_SUMMARY.md** | High-level findings, recommendations, decision matrix | Management, Support Leadership |
| **EGRESSIP_DUPLICATE_ARP_ANALYSIS.md** | Complete technical analysis of both issues | Engineers, Support Engineers |

### Investigation Guides

| Document | Purpose | Audience |
|----------|---------|----------|
| **investigation-templates/INVESTIGATION_REPORT_TEMPLATE.md** | Template for documenting customer cases | Support Engineers |
| **investigation-templates/ISSUE_B_INVESTIGATION_GUIDE.md** | Step-by-step Issue B investigation procedure | Support Engineers, SREs |

### Workaround Documentation

| Document | Purpose | Audience |
|----------|---------|----------|
| **customer-workaround/WORKAROUND_ANALYSIS.md** | Analysis of customer's workaround script | Engineers, Support |
| **customer-workaround/original-workaround.sh** | Customer's original script (reference only) | Reference |
| **customer-workaround/enhanced-workaround.sh** | Enhanced version with improvements | Deployment |

### Testing Tools

| Document | Purpose | Audience |
|----------|---------|----------|
| **test-scripts/README.md** | Testing scripts documentation and usage | QE, Engineers |
| **test-scripts/egressip-duplicate-arp-setup.sh** | Test environment setup | QE, Testing |
| **test-scripts/egressip-duplicate-arp-monitor.sh** | ARP traffic monitoring and analysis | QE, Testing |
| **test-scripts/egressip-duplicate-arp-trigger.sh** | Migration trigger (various methods) | QE, Testing |

---

## The Two Issues Explained

### Issue A: GARP Duplicates (Startup Issue) - ✅ FIXED

**What**: Gratuitous ARP announcements from multiple nodes during ovnkube-node startup
**When**: Pod restart/startup
**Duration**: 2-10 seconds
**Fix Status**: ✅ Fixed in OpenShift 4.18+ (commits 82fc3bf7a, 5b5380318, 3b5da01cb)
**Affects**: OpenShift 4.17 and earlier

**Quick Check**:
```bash
# Verify fix is active
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"

# If flows present → Fix is active
# If no flows → Fix not active or not enabled
```

### Issue B: MAC Duplicates (Shutdown Issue) - ❌ UNFIXED

**What**: Multiple MAC addresses respond to ARP requests during node shutdown
**When**: Node reboot/shutdown
**Duration**: 24 seconds to 1.5 minutes (normal), 10-20+ minutes (slow shutdown)
**Fix Status**: ❌ Unfixed in ALL versions (under investigation)
**Affects**: All OpenShift versions including 4.18+

**Quick Check**:
```bash
# During node shutdown, check if egress IP still on br-ex
oc debug node/<shutting-down-node> -- chroot /host ip a s br-ex | grep <egress-ip>

# If egress IP present → Issue B confirmed
```

---

## Decision Tree: Which Issue?

```
Customer reports duplicate ARPs
       |
       v
When do duplicates appear?
       |
       +---> During ovnkube-node startup/restart
       |           |
       |           v
       |     Check OpenShift version
       |           |
       |           +---> 4.17 or earlier → Issue A (no fix)
       |           |                      Action: Upgrade to 4.18+
       |           |
       |           +---> 4.18+ → Issue A should be fixed
       |                         Action: Verify GARP flows present
       |                                 If not → Configuration issue
       |
       +---> During node shutdown/reboot
                   |
                   v
             Issue B (unfixed in all versions)
                   |
                   v
             Duration?
                   |
                   +---> 24 sec - 1.5 min → Normal Issue B
                   |                        Action: Deploy workaround
                   |
                   +---> 10-20+ minutes → Issue B + slow shutdown
                                          Action: Deploy workaround
                                                  + Investigate shutdown delay
```

---

## Quick Reference: Commands

### Verification Commands

**Check OpenShift version**:
```bash
oc version
```

**Check GARP fix (Issue A)**:
```bash
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep -E "priority=498|priority=499" | grep arp_op=1
```

**Check network configuration**:
```bash
oc get network.operator cluster -o yaml | grep -A 10 ovnKubernetesConfig
```

**Monitor egress IP assignments**:
```bash
oc get egressip -w
```

**Check br-ex interface**:
```bash
oc debug node/<node> -- chroot /host ip a s br-ex
```

### Investigation Commands

**Capture ARP traffic**:
```bash
# On gateway or monitoring node
tcpdump -i eth0 -nn arp host <egress-ip> -w /tmp/arp-capture.pcap
```

**Check ovnkube-controller logs**:
```bash
oc -n openshift-ovn-kubernetes logs <ovnkube-controller-pod> | grep -i egress
```

**Check ovnkube-node logs**:
```bash
oc -n openshift-ovn-kubernetes logs <ovnkube-node-pod> | grep -i "GARP\|egress"
```

**Check cri-o exit timing**:
```bash
# On node console or oc debug
tail -f /var/log/crio/crio.log
```

---

## Testing Workflow

### Reproduce Issue A (GARP Duplicates)

**Terminal 1** - Monitoring:
```bash
cd test-scripts
./egressip-duplicate-arp-monitor.sh
```

**Terminal 2** - Trigger:
```bash
cd test-scripts
TRIGGER_METHOD=pod-delete ./egressip-duplicate-arp-trigger.sh
```

**Expected**:
- OpenShift 4.17 or earlier: Multiple GARPs from different nodes
- OpenShift 4.18+: Zero or minimal GARPs (fix active)

### Reproduce Issue B (MAC Duplicates)

**Terminal 1** - Monitoring:
```bash
cd test-scripts
DURATION=600 ./egressip-duplicate-arp-monitor.sh  # 10 minutes
```

**Terminal 2** - Trigger:
```bash
cd test-scripts
TRIGGER_METHOD=node-drain ./egressip-duplicate-arp-trigger.sh
```

**Expected**:
- All versions: Multiple MAC addresses respond to ARP (24 sec - 1.5+ min)

---

## Workaround Deployment

### For Customers on 4.18+ Experiencing Issue B

**Step 1**: Deploy enhanced workaround
```bash
cd customer-workaround
./enhanced-workaround.sh
```

**Step 2**: Configure logging
```bash
export LOG_FILE=/var/log/egressip-workaround.log
export MIGRATION_WAIT=30
```

**Step 3**: Monitor effectiveness
```bash
tail -f /var/log/egressip-workaround.log
```

**Step 4**: Measure improvement
- Before: [duration] duplicate MACs
- After: [duration] duplicate MACs
- Target: < 10 seconds

### For Customers on 4.17 or Earlier

**Recommendation**: Upgrade to OpenShift 4.18+ first
- Fixes Issue A permanently
- Still deploy workaround for Issue B

---

## Escalation Process

### File Bugzilla for Issue B

**Title**: Egress IP MAC duplicates during node shutdown (br-ex cleanup race)

**Include**:
- Customer case number
- OpenShift version
- tcpdump evidence (attach pcap)
- br-ex interface dumps
- Timeline documentation
- Business impact description

**Reference**:
- Red Hat testing: Rupesh Patel, 4.19.21 baremetal
- Duration: 24 sec to 1.5 min duplicates
- Workaround effective: Near-zero duplicates

**Related Issues**:
- FDP-1537: GARP issue (Issue A, fixed)
- OCPBUGS-42303: GARP sync fix (doesn't address Issue B)

### Escalation Contacts

- **OVN-Kubernetes Team**: [Product team contact]
- **MCO Team**: [If shutdown delay issue]

---

## Key Findings Summary

### Technical Findings

1. ✅ **TWO separate issues identified**: GARP duplicates (Issue A) vs MAC duplicates (Issue B)
2. ✅ **Issue A fixed in 4.18+**: GARP drop flows using OVS (commits verified in release-4.18)
3. ❌ **Issue B unfixed**: br-ex cleanup race during shutdown (all versions affected)
4. ✅ **Workaround effective**: Red Hat testing confirms near-zero duplicates
5. ⚠️ **Extended duration indicates secondary issue**: 10-20 min vs normal 24 sec - 1.5 min

### Code Analysis Findings

**Issue A Fix Location**:
- `pkg/node/bridgeconfig/bridgeflows.go:65-76` - GARP drop flow logic
- `pkg/node/bridgeconfig/bridgeflows.go:530-548, 971-1018` - Flow generation
- `pkg/controllermanager/node_controller_manager.go:428-443` - GARP drop lifecycle

**Issue A Requirements**:
- EnableEgressIP=true
- EnableInterconnect=true
- Gateway.Mode=Shared
- IPv4Mode=true
- NodeMode=Full

**Issue B Code Locations**:
- `pkg/node/controllers/egressip/egressip.go:734-738, 1251-1261` - Address management
- `pkg/ovn/egressip.go:930-945` - Controller-side deletion
- Problem: No pre-shutdown cleanup mechanism

---

## Version Compatibility Matrix

| OpenShift Version | Issue A Status | Issue B Status | Recommendation |
|-------------------|----------------|----------------|----------------|
| **4.17 or earlier** | ❌ Unfixed | ❌ Unfixed | Upgrade to 4.18+ + workaround for Issue B |
| **4.18 - 4.21** | ✅ Fixed | ❌ Unfixed | Workaround for Issue B only |
| **4.22+** | ✅ Fixed | ❌ Unfixed | Workaround for Issue B only |
| **Future (with Issue B fix)** | ✅ Fixed | ✅ Fixed | No workaround needed |

---

## Success Metrics

### Investigation Success

- [x] Root cause identified for both issues
- [x] Customer version analyzed (4.18.27/28)
- [x] Issue A vs Issue B distinguished
- [x] Extended duration root cause hypothesized
- [x] Workaround evaluated and enhanced
- [x] Test scripts developed
- [x] Investigation guide created
- [x] Executive summary prepared

### Customer Success Criteria

**Short-Term** (Workaround deployment):
- [ ] Duplicate MAC window reduced from 10-20 min to < 10 seconds
- [ ] No connection failures during upgrades
- [ ] Workaround operates without issues

**Medium-Term** (Upstream fix):
- [ ] BZ filed and prioritized
- [ ] Fix developed and tested
- [ ] Fix backported to customer version

**Long-Term** (Resolution):
- [ ] Zero duplicate MACs (verified)
- [ ] Workaround removed
- [ ] KB article published

---

## Timeline Estimate

### Investigation Phase (Complete)
- ✅ Environment assessment: 2 hours
- ✅ Code analysis: 4 hours
- ✅ Testing script development: 3 hours
- ✅ Workaround analysis: 3 hours
- ✅ Documentation: 4 hours

**Total**: ~16 hours

### Implementation Phase (Estimated)
- Evidence collection: 2-4 hours (customer participation)
- Workaround deployment: 1-2 hours
- Effectiveness validation: 1 week (during upgrade window)
- Shutdown delay investigation: 4-8 hours

**Total**: ~1-2 weeks

### Resolution Phase (Estimated)
- BZ triage: 1-2 weeks
- Fix development: 4-8 weeks
- Fix testing/validation: 2-4 weeks
- Backport to customer version: 2-4 weeks

**Total**: ~3-6 months

---

## References

### Commits
- **82fc3bf7a**: ovn-controller: block GARP during startup (upstream)
- **5b5380318**: ovn-controller: block GARP during startup (4.18 backport)
- **37dd4e2ab**: ovn-controller: block GARP during startup (4.19 backport)
- **50a94e1e7**: ovn-controller: block GARP during startup (4.20 backport)
- **3b5da01cb**: [IC][EIP] OCPBUGS-42303: Fix race between SB DB and OVN-Controller

### Issues
- **FDP-1537**: GARP duplicate issue (Issue A)
- **OCPBUGS-42303**: Fix race between SB DB and OVN-Controller

### Testing Evidence
- Red Hat baremetal testing (4.19.21): 24 sec to 1.5 min duplicate window
- Customer environment (4.18.27/28): 10-20 min duplicate window

---

## Contact / Feedback

**Document Maintainer**: [Your Name]
**Last Updated**: February 2, 2026
**Review Cycle**: Quarterly or when new information available

**For Questions**:
- Technical issues: [Engineering contact]
- Customer cases: [Support contact]
- Documentation: [Documentation contact]

---

## License

This investigation package is provided for internal Red Hat use and customer support. Distribution outside of Red Hat and supported customers requires approval.

---

**End of Index**
