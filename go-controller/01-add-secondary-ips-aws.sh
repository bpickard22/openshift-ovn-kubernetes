#!/bin/bash
# Add secondary IPs to AWS worker instances for EgressIP testing
# Requires AWS CLI and appropriate permissions

set -e

export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig

echo "==================================================================="
echo "Adding Secondary IPs to AWS Worker Instances"
echo "==================================================================="
echo ""

# Get the cluster infrastructure name
CLUSTER_ID=$(oc get infrastructure cluster -o jsonpath='{.status.infrastructureName}')
echo "Cluster ID: $CLUSTER_ID"
echo ""

# Get AWS region
REGION=$(oc get infrastructure cluster -o jsonpath='{.status.platformStatus.aws.region}')
echo "AWS Region: $REGION"
echo ""

echo "Getting worker node instances..."
for node in $(oc get nodes -l k8s.ovn.org/egress-assignable="" -o jsonpath='{.items[*].metadata.name}'); do
  echo ""
  echo "=== $node ==="

  # Get instance ID from node's provider ID
  INSTANCE_ID=$(oc get node $node -o jsonpath='{.spec.providerID}' | cut -d'/' -f5)
  echo "  Instance ID: $INSTANCE_ID"

  # Get primary network interface
  ENI_ID=$(aws ec2 describe-instances --region $REGION --instance-ids $INSTANCE_ID \
    --query 'Reservations[0].Instances[0].NetworkInterfaces[0].NetworkInterfaceId' \
    --output text)
  echo "  Network Interface: $ENI_ID"

  # Get current private IPs
  CURRENT_IPS=$(aws ec2 describe-network-interfaces --region $REGION --network-interface-ids $ENI_ID \
    --query 'NetworkInterfaces[0].PrivateIpAddresses[*].PrivateIpAddress' \
    --output text)
  echo "  Current IPs: $CURRENT_IPS"

  # Assign a secondary IP
  echo "  Assigning secondary IP..."
  SECONDARY_IP=$(aws ec2 assign-private-ip-addresses --region $REGION \
    --network-interface-id $ENI_ID \
    --secondary-private-ip-address-count 1 \
    --query 'AssignedPrivateIpAddresses[0].PrivateIpAddress' \
    --output text 2>&1)

  if [[ $? -eq 0 ]]; then
    echo "  ✅ Assigned secondary IP: $SECONDARY_IP"
  else
    echo "  ❌ Failed to assign secondary IP: $SECONDARY_IP"
  fi
done

echo ""
echo "==================================================================="
echo "Secondary IP Assignment Complete"
echo "==================================================================="
echo ""
echo "Next steps:"
echo "1. Wait a few seconds for the IPs to be configured on the instances"
echo "2. Run ./00-cluster-setup.sh again to verify the new IPs"
echo "3. Use the secondary IPs when creating EgressIP objects"
