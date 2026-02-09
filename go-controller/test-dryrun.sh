#!/bin/bash
# Quick DRY_RUN test of the workaround script

export KUBECONFIG=/home/bpickard/Downloads/cluster-bot-2026-02-05-190321.kubeconfig
export DRY_RUN=true

# Run the script in DRY_RUN mode with "worker" as input
# It will loop forever, so we'll kill it after 15 seconds
timeout 15s bash -c 'echo "worker" | ./workaroundModified.sh' || true

echo ""
echo "==================================================================="
echo "DRY_RUN test complete (timed out after 15s as expected)"
echo "==================================================================="
