#!/bin/bash
# Creates test EgressIP objects and test applications

set -e

export KUBECONFIG=${KUBECONFIG:-/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig}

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
apiVersion: k8s.ovn.org/v1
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
apiVersion: k8s.ovn.org/v1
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
