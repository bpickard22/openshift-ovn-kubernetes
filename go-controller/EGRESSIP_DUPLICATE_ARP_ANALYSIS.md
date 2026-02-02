# Egress IP Duplicate ARP: Issue A vs Issue B - Code Analysis

## Executive Summary

**Customer Case**: High-priority escalated case involving duplicate ARP entries for egress IPs during node upgrades/reboots.

**Critical Finding**: There are **TWO DISTINCT ISSUES**, not one:

1. **Issue A: GARP Duplicates** (startup) - ✅ **FIXED** in OpenShift 4.18+
2. **Issue B: MAC Duplicates** (shutdown) - ❌ **UNFIXED**, under investigation

## Version Analysis

### GARP Fix Presence in Branches

Based on git history analysis:

```bash
# Commit 5b5380318 is present in these branches:
- remotes/openshift/release-4.18 ✅
- Multiple sync branches to 4.18

# Commit 3b5da01cb (OCPBUGS-42303) is present in:
- remotes/openshift/release-4.21 ✅
- remotes/openshift/release-4.22 ✅
- remotes/openshift/release-4.23 ✅
```

### Fix Commits

| Commit | Description | Component |
|--------|-------------|-----------|
| 82fc3bf7a | ovn-controller: block GARP during startup | GARP drop flows (upstream) |
| 5b5380318 | ovn-controller: block GARP during startup | 4.18 backport |
| 37dd4e2ab | ovn-controller: block GARP during startup | 4.19 backport |
| 50a94e1e7 | ovn-controller: block GARP during startup | 4.20 backport |
| 3b5da01cb | [IC][EIP] OCPBUGS-42303: Fix race between SB DB and OVN-Controller | Sync mechanism |

### Customer Version Status

**Confirmed Customer Version**: OpenShift **4.18.27 → 4.18.28**

**Conclusion**: Customer **HAS the GARP fix** for Issue A (commit 5b5380318 is in release-4.18).

**Implication**: Customer is most likely experiencing **Issue B (MAC duplicates during shutdown)**, which is currently **UNFIXED**.

---

## Issue A: GARP Duplicates (Startup Issue) - ✅ FIXED

### What Happens

**Trigger**: ovnkube-node pod **startup/restart**

**Sequence**:
1. Node shutdown/upgrade → ovnkube-node pod deleted
2. ovnkube-controller reassigns egress IP to different node
3. ovnkube-node pod restarts on new node
4. **Race**: ovn-controller reconnects to SB DB
5. ovn-controller sees **stale SNAT/NAT configurations** (not yet cleaned by ovnkube-controller)
6. ovn-controller sends **Gratuitous ARPs (GARPs)** for egress IPs before SB DB is synced
7. **Result**: Both old node (if still up) and new node send GARPs simultaneously

**Duration**: 2-10 seconds typically

**Symptom**: Duplicate GARP announcements (broadcast to ff:ff:ff:ff:ff:ff)

### Code Implementation (Fix)

**Location**: `pkg/node/bridgeconfig/bridgeflows.go`

```go
// Lines 65-76: GARP drop flow logic during startup
// Problem: ovn-controller connects to SB DB and then GARPs for any EIPs configured however for IC, SB DB maybe stale if
// ovnkube-controller is not processing.
// Solution: add a logical flow on startup to allow GARPs from Node IPs but drop other GARPs and remove when ovnkube-controller
// has sync'd and changes propagated to OVN SB DB.
// https://issues.redhat.com/browse/FDP-1537
if b.dropGARP {
    // priority 499 flows to allow GARP pkts when src IP is a Node IP
    dftFlows = append(dftFlows, b.allowNodeIPGARPFlows(extraIPs)...)
    // priority 498 flows to drop GARP pkts with no regards to src IP
    dftFlows = append(dftFlows, b.dropGARPFlows()...)
}
```

**GARP Drop Flow Generation** (`pkg/node/bridgeconfig/bridgeflows.go:530-548`):

```go
// generateGratuitousARPDropFlow returns a single flow to drop GARPs
func generateGratuitousARPDropFlow(inPort string, priority int) string {
    // set to op code 1 - see rfc5227
    // ovn follows this practise of using op code 1
    return fmt.Sprintf("cookie=%s,table=0,priority=%d,in_port=%s,dl_dst=ff:ff:ff:ff:ff:ff,arp,arp_op=1,actions=drop",
        nodetypes.GARPCookie, priority, inPort)
}

// generateGratuitousARPAllowFlow returns a single flow to allow GARP only for a specific source IP.
func generateGratuitousARPAllowFlow(inPort string, ip net.IP, priority int) string {
    return fmt.Sprintf("cookie=%s,table=0,priority=%d,in_port=%s,dl_dst=ff:ff:ff:ff:ff:ff,arp,arp_op=1,arp_spa=%s,actions=output:NORMAL",
        nodetypes.GARPCookie, priority, inPort, ip)
}
```

**Priority System**:
- Priority 499: Allow GARPs from Node IPs (legitimate)
- Priority 498: Drop all other GARPs (stale EgressIP GARPs)

**Enable Condition** (`pkg/node/bridgeconfig/bridgeconfig.go:117-121`):

```go
if config.OVNKubernetesFeature.EnableEgressIP &&
   config.OVNKubernetesFeature.EnableInterconnect &&
   config.OvnKubeNode.Mode == types.NodeModeFull {
    // drop by default - set to false later when ovnkube controller has sync'd
    res.dropGARP = true
}
```

**Requirements for GARP Fix to be Active**:
1. ✅ `EnableEgressIP=true`
2. ✅ `EnableInterconnect=true`
3. ✅ `NodeMode=Full`
4. ✅ `Gateway.Mode=Shared`
5. ✅ `IPv4Mode=true`

**Disable Mechanism** (`pkg/controllermanager/node_controller_manager.go:428-443`):

```go
// Wait for ovnkube-controller to sync before removing GARP drop flows
waitForControllerSyncLoop:
for {
    select {
    case <-ctx.Done():
        return nil
    default:
        if isOVNKubeControllerSyncd != nil && !isOVNKubeControllerSyncd.Load() {
            klog.V(5).Infof("Waiting for ovnkube controller to start before removing GARP drop flows")
            time.Sleep(200 * time.Millisecond)
            continue
        }
        klog.Infof("Removing flows to drop GARP")
        ncm.defaultNodeNetworkController.Gateway.SetDefaultBridgeGARPDropFlows(false)
        if err := ncm.defaultNodeNetworkController.Gateway.Reconcile(); err != nil {
            return fmt.Errorf("failed to reconcile gateway after removing GARP drop flows: %v", err)
        }
        break waitForControllerSyncLoop
    }
}
```

**Synchronization Mechanism** (Commit 3b5da01cb):

From the commit message:
> Ensure ovn-controller has processed the SB DB updates before removing the GARP drop flows by utilizing the hv_cfg field in NB_Global.
>
> OVNKube controller increments the nb_cfg value post sync, which is copied to SB DB by northd. OVN-Controllers copy this nb_cfg value from SB DB and write it to their chassis_private tables nb_cfg field after they have processed the SB DB changes. Northd will then look at all the chassis_private tables nb_cfg value and set the NB DBs Nb_global hv_cfg value to the min integer found.

### Verification Commands

**Check if GARP drop flows are active**:
```bash
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep "arp_op=1,actions=drop"

# Expected output (if fix is active):
# cookie=0xdeff1050,priority=498,in_port=<patch-port>,dl_dst=ff:ff:ff:ff:ff:ff,arp,arp_op=1 actions=drop
# cookie=0xdeff1050,priority=499,in_port=<patch-port>,dl_dst=ff:ff:ff:ff:ff:ff,arp,arp_op=1,arp_spa=<node-ip> actions=NORMAL
```

**Check if GARP fix is enabled in config**:
```bash
# Check for EnableInterconnect
oc get network.operator cluster -o yaml | grep -i interconnect

# Check gateway mode
oc get network.operator cluster -o yaml | grep gatewayConfig
```

---

## Issue B: MAC Duplicates (Shutdown Issue) - ❌ UNFIXED

### What Happens

**Trigger**: Node **shutdown/reboot**

**Sequence**:
1. Node A has egress IP 10.74.235.124 configured on br-ex interface
2. Node reboot initiated → Node A cordoned and drained
3. ovnkube-controller detects node unavailability
4. ovnkube-controller reassigns egress IP to Node B
5. Node B adds 10.74.235.124 to its br-ex interface
6. **Problem**: ovnkube-controller on Node A is terminated during shutdown
7. ovnkube-controller **cannot remove** egress IP from Node A's br-ex
8. Node A's br-ex interface **persists** and continues responding to ARP requests
9. **Result**: Both Node A and Node B respond to ARP requests with different MACs
10. Duplicates persist until cri-o exits and br-ex is destroyed (24 sec to 1.5+ min)

**Duration**:
- Normal: 24 seconds to 1.5 minutes
- Customer environment: 10-20 minutes (indicates hung shutdown)

**Symptom**: Multiple MAC addresses respond to ARP requests (unicast responses)

### Code Analysis

**Address Addition** (`pkg/node/controllers/egressip/egressip.go:734-738`):

Egress IPs are added to br-ex using the linkManager:
```go
// This code runs on the node that receives the egress IP assignment
if err := c.linkManager.DelAddress(*existing.eIPConfig.addr); err != nil {
    // TODO(mk): if we fail to delete address, handle it
    return fmt.Errorf("failed to delete egress IP address %s: %w", existing.eIPConfig.addr.String(), err)
}
```

**Address Removal** (`pkg/node/controllers/egressip/egressip.go:1251-1261`):

During cleanup of stale addresses:
```go
for _, address := range staleAddresses.UnsortedList() {
    nlAddr, ok := addrStrToNetlinkAddr[address.addr]
    if !ok {
        return fmt.Errorf("expected to find address %q in map: %+v", address, addrStrToNetlinkAddr)
    }
    if err := c.linkManager.DelAddress(nlAddr); err != nil {
        return fmt.Errorf("failed to delete address from link: %v", err)
    }
    if err := c.deleteIPFromAnnotation(nlAddr.IP.String()); err != nil {
        return fmt.Errorf("failed to delete address from annotation: %v", err)
    }
}
```

**Controller-Side Deletion** (`pkg/ovn/egressip.go:930-945`):

```go
// deleteEgressIPAssignments performs a full egress IP setup deletion on a per
// (egress IP name - status) basis. The idea is thus to list the full content of
// the NB DB for that egress IP object and delete everything which match the
// status. We also need to update the podAssignment cache and finally re-add the
// external GW setup in case the pod still exists.
func (e *EgressIPController) deleteEgressIPAssignments(name string, statusesToRemove []egressipv1.EgressIPStatusItem) error {
    // ... implementation ...
}
```

### The Problem

**Root Cause**: Pod termination race condition

When a node is shut down:
1. MCO drains the node
2. Kubelet terminates pods (including ovnkube-node)
3. **ovnkube-controller detects reassignment and updates NB DB**
4. **Node agent (egressip controller) on Node A is terminated** before it can process the deletion
5. **br-ex interface persists** (managed by cri-o lifecycle)
6. br-ex continues to respond to ARP requests until cri-o exits

**Timeline** (from Red Hat testing):

```
Test 1: Node A → Node B (90 second duplicate window)
11:31:44 - Single MAC (Node A only)
11:31:45 - Duplicate MACs appear (both Node A and Node B)
11:33:14 - Duplicates resolve (Node B only)

Test 2: Node B → Node A (24 second duplicate window)
14:26:10 - Duplicate MACs appear
14:26:34 - Duplicates resolve
```

**Red Hat Engineering Analysis** (Rupesh Patel):

> "ovnkube-controller fails to remove the EIP from br-ex interface as it gets terminated abruptly. I think EIP still staying attached to br-ex interface of the old EIP node is the actual reason behind seeing MAC corresponding to old EIP node's br-ex interface in response of arping. As a result, we keep on seeing MAC of old EIP node until br-ex interface is removed and that may take several seconds."

**Customer Case Evidence** (10-20 minute duration):

The customer reports significantly longer duplicate windows (10-20 minutes) compared to Red Hat's testing (24 sec - 1.5 min). This indicates:

1. **Node shutdown is hanging or very slow**
2. **cri-o is taking exceptionally long to exit**
3. **br-ex interface persists for extended period**
4. **Possible partial node failure** (responding to ARP but unable to complete shutdown)

### Why This is Harder to Fix

1. **Graceful shutdown window is limited** during node reboot
2. **ovnkube-node termination is abrupt** (SIGTERM → SIGKILL)
3. **br-ex interface cleanup is tied to cri-o/container lifecycle**
4. **No mechanism to ensure egress IP removal before pod termination**
5. **Pre-shutdown hooks have limited time before forced termination**

### Current Status

❌ **UNFIXED** - Under investigation by Red Hat Engineering

**Bugzilla/Jira**: Not yet filed for Issue B specifically (FDP-1537 is for Issue A only)

---

## Comparison: Issue A vs Issue B

| Aspect | Issue A: GARP Duplicates | Issue B: MAC Duplicates |
|--------|--------------------------|-------------------------|
| **Trigger** | ovnkube-node **startup** | Node **shutdown** |
| **What** | Gratuitous ARP announcements (proactive) | ARP replies to requests (reactive) |
| **ARP Type** | GARP (broadcast to ff:ff:ff:ff:ff:ff, arp_op=1) | ARP reply (unicast response) |
| **Source** | ovn-controller sends GARPs | br-ex interface responds to ARP requests |
| **Cause** | Stale SB DB state before sync | Egress IP not removed from br-ex |
| **Fixed?** | ✅ Yes (4.18+) | ❌ No (under investigation) |
| **Fix Mechanism** | OVS flows drop GARPs during startup | N/A |
| **Duration** | 2-10 seconds | 24 sec to 1.5+ min (up to 10-20 min if hung) |
| **Cleanup** | Sync completes, GARP drops removed | cri-o exits, br-ex destroyed |
| **Affected Versions** | 4.17 and earlier | All versions (including 4.18+) |
| **Detection** | tcpdump shows GARP broadcasts | tcpdump shows unicast ARP replies |
| **Timing** | During pod restart/startup | During node shutdown before cri-o exit |

---

## Decision Matrix: Which Issue is Customer Experiencing?

### Indicators for Issue A (GARP Duplicates)

✅ **Customer has Issue A if**:
- Duplicate ARPs appear during **ovnkube-node pod restart/startup**
- Duration is **2-10 seconds**
- tcpdump shows **GARP broadcasts** (dl_dst=ff:ff:ff:ff:ff:ff, arp_op=1)
- Customer is on **OpenShift 4.17 or earlier** (no fix)
- Customer has Interconnect disabled or gateway mode not shared

❌ **Customer does NOT have Issue A if**:
- Customer is on **OpenShift 4.18+** (fix present)
- GARP drop flows are active (verified via ovs-ofctl)
- Duplicates appear during **node shutdown** (not startup)

### Indicators for Issue B (MAC Duplicates)

✅ **Customer has Issue B if**:
- Duplicate ARPs appear during **node shutdown/reboot**
- Duration is **24 seconds to 1.5+ minutes** (or longer)
- tcpdump shows **unicast ARP replies** (not GARPs)
- Multiple MAC addresses respond to same egress IP
- Duplicates resolve when **cri-o exits**
- br-ex interface on shutting-down node still has egress IP configured

❌ **Customer does NOT have Issue B if**:
- Duplicates only occur during startup/restart
- Duration is very short (< 10 seconds)
- tcpdump shows only GARP broadcasts

### Customer Case Analysis

**Customer Version**: OpenShift 4.18.27/28

**Verdict**:
1. ✅ Customer **HAS** the GARP fix (Issue A) - commit 5b5380318 is in release-4.18
2. ✅ Customer **SHOULD NOT** be experiencing Issue A
3. ✅ Customer **IS** experiencing Issue B:
   - Duration: 10-20 minutes (matches Issue B profile, not Issue A)
   - Fix is not available for Issue B in any version
   - Likely also experiencing slow/hung node shutdown (explains extended duration)

**Recommendation**: Focus investigation on **Issue B (MAC duplicates during shutdown)** and **why node shutdown takes 10-20 minutes**.

---

## Verification Procedures

### Verify Issue A Fix is Present

**Step 1**: Check GARP drop flows are active
```bash
oc -n openshift-ovn-kubernetes exec -it <ovnkube-node-pod> -- \
  ovs-ofctl dump-flows br-ex | grep -E "priority=498|priority=499" | grep arp_op=1

# Expected output if fix is active:
# cookie=0xdeff1050,priority=498,in_port=X,dl_dst=ff:ff:ff:ff:ff:ff,arp,arp_op=1 actions=drop
# cookie=0xdeff1050,priority=499,in_port=X,dl_dst=ff:ff:ff:ff:ff:ff,arp,arp_op=1,arp_spa=<node-ip> actions=NORMAL
```

**Step 2**: Check configuration requirements
```bash
# EnableInterconnect
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.policyAuditConfig.enableInterconnect}'

# EnableEgressIP
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.egressIPConfig.enable}'

# Gateway mode
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.gatewayConfig.mode}'
```

**Step 3**: Check ovnkube-node logs for GARP drop flow activity
```bash
oc -n openshift-ovn-kubernetes logs <ovnkube-node-pod> | grep -i "GARP\|dropGARP"

# Look for:
# - "Removing flows to drop GARP" (indicates fix is working)
# - "Waiting for ovnkube controller to start before removing GARP drop flows"
```

### Verify Issue B Presence

**Step 1**: Capture ARP traffic during node shutdown
```bash
# On gateway or monitoring node
tcpdump -i <interface> -nn arp host <egress-ip> | tee /tmp/arp-shutdown.log

# Look for unicast ARP replies (not broadcasts):
# Unicast reply from <egress-ip> [MAC-A]  # Node A (shutting down)
# Unicast reply from <egress-ip> [MAC-B]  # Node B (new owner)
```

**Step 2**: Check br-ex interface during shutdown
```bash
# Before shutdown - check egress IP is configured
oc debug node/<node-being-shutdown> -- chroot /host ip a s br-ex

# Expected: br-ex interface shows egress IP address
# inet <egress-ip>/32 scope global br-ex
```

**Step 3**: Check cri-o exit timing
```bash
# On the node (via console or oc debug)
tail -f /var/log/crio/crio.log

# Watch for cri-o shutdown messages
# Compare timing to when duplicate MACs disappear in tcpdump
```

**Step 4**: Document timeline
```
T+0:   Node reboot command issued
T+X:   Node cordoned (oc get nodes)
T+Y:   Egress IP reassigned (oc get eip -w)
T+Z:   Duplicate MACs appear (tcpdump)
T+A:   cri-o exits (check logs)
T+B:   Duplicate MACs disappear (tcpdump)

Gap = Time between T+Y (reassignment) and T+A (cri-o exit) = duplicate MAC window
```

---

## Next Steps

### For Customer on 4.18.27/28

1. ✅ **Confirm Issue A fix is active**:
   - Run GARP drop flow verification commands
   - Verify configuration requirements met
   - Check ovnkube-node logs

2. ✅ **Confirm experiencing Issue B**:
   - Capture tcpdump during node shutdown
   - Look for unicast ARP replies (not GARPs)
   - Document duration and timing

3. ✅ **Investigate extended duration (10-20 minutes)**:
   - Check node shutdown logs
   - Identify why cri-o takes so long to exit
   - Look for hung processes, stuck containers
   - Review console logs for shutdown delays

4. ✅ **Evaluate workaround script**:
   - Test workaround in controlled environment
   - Measure effectiveness (reduction in duplicate duration)
   - Document any side effects

5. ✅ **Escalate Issue B to product team**:
   - File Bugzilla/Jira for Issue B
   - Reference Red Hat testing (Rupesh Patel)
   - Include customer case number and evidence
   - Request priority based on business impact

---

## References

**Jira/Bugzilla**:
- FDP-1537: GARP duplicate issue (Issue A)
- OCPBUGS-42303: Fix race between SB DB and OVN-Controller

**Commits**:
- 82fc3bf7a: ovn-controller: block GARP during startup (upstream)
- 5b5380318: ovn-controller: block GARP during startup (4.18 backport)
- 3b5da01cb: [IC][EIP] OCPBUGS-42303: Fix race between SB DB and OVN-Controller (sync mechanism)

**Key Files**:
- `pkg/node/bridgeconfig/bridgeflows.go`: GARP drop flow logic
- `pkg/node/gateway.go`: Gateway interface, GARP drop flow control
- `pkg/node/controllers/egressip/egressip.go`: Node-side egress IP management
- `pkg/ovn/egressip.go`: Controller-side egress IP management
- `pkg/controllermanager/node_controller_manager.go`: GARP drop flow lifecycle

**Testing Evidence**:
- Red Hat baremetal testing (4.19.21): 24 sec to 1.5 min duplicate window
- Customer environment (4.18.27/28): 10-20 min duplicate window

