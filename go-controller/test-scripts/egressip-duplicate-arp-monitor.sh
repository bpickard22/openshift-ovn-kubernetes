#!/bin/bash
# Egress IP Duplicate ARP Testing - Monitoring Script
# This script monitors for duplicate ARP entries during egress IP migration

set -euo pipefail

# Configuration
EGRESS_IP="${EGRESS_IP:-192.168.1.100}"
INTERFACE="${INTERFACE:-}"  # Auto-detect if not specified
LOG_DIR="${LOG_DIR:-/tmp/egressip-arp-test}"
DURATION="${DURATION:-300}"  # Monitor for 5 minutes by default

echo "=== Egress IP Duplicate ARP Monitoring ==="
echo "Egress IP: ${EGRESS_IP}"
echo "Duration: ${DURATION} seconds"
echo "Log directory: ${LOG_DIR}"
echo ""

# Create log directory
mkdir -p "${LOG_DIR}"

# Auto-detect interface if not specified
if [ -z "${INTERFACE}" ]; then
    echo "Auto-detecting network interface..."
    # Get the default route interface
    INTERFACE=$(ip route | grep default | awk '{print $5}' | head -n 1)
    if [ -z "${INTERFACE}" ]; then
        echo "ERROR: Could not auto-detect network interface. Please set INTERFACE environment variable."
        exit 1
    fi
    echo "Detected interface: ${INTERFACE}"
fi

# Check if tcpdump is available
if ! command -v tcpdump &>/dev/null; then
    echo "ERROR: tcpdump not found. Please install tcpdump."
    exit 1
fi

# Get current timestamp
TIMESTAMP=$(date +%Y%m%d-%H%M%S)

# File paths
TCPDUMP_LOG="${LOG_DIR}/tcpdump-${TIMESTAMP}.log"
TCPDUMP_PCAP="${LOG_DIR}/tcpdump-${TIMESTAMP}.pcap"
ARP_SUMMARY="${LOG_DIR}/arp-summary-${TIMESTAMP}.log"
GARP_LOG="${LOG_DIR}/garp-${TIMESTAMP}.log"
ARP_REPLY_LOG="${LOG_DIR}/arp-reply-${TIMESTAMP}.log"

echo "Starting monitoring..."
echo "  tcpdump log: ${TCPDUMP_LOG}"
echo "  tcpdump pcap: ${TCPDUMP_PCAP}"
echo "  ARP summary: ${ARP_SUMMARY}"
echo "  GARP log: ${GARP_LOG}"
echo "  ARP reply log: ${ARP_REPLY_LOG}"
echo ""

# Function to cleanup on exit
cleanup() {
    echo ""
    echo "=== Monitoring stopped ==="
    echo "Analyzing captured data..."

    # Extract GARP announcements (broadcasts to ff:ff:ff:ff:ff:ff)
    grep "ff:ff:ff:ff:ff:ff" "${TCPDUMP_LOG}" | grep "${EGRESS_IP}" > "${GARP_LOG}" || true

    # Extract ARP replies (unicast responses)
    grep -v "ff:ff:ff:ff:ff:ff" "${TCPDUMP_LOG}" | grep "${EGRESS_IP}" > "${ARP_REPLY_LOG}" || true

    # Count unique MACs responding for the egress IP
    UNIQUE_MACS=$(grep "${EGRESS_IP}" "${TCPDUMP_LOG}" | grep -oE '([0-9a-f]{2}:){5}[0-9a-f]{2}' | sort -u | wc -l)

    echo "=== Analysis Results ===" | tee "${ARP_SUMMARY}"
    echo "" | tee -a "${ARP_SUMMARY}"
    echo "Egress IP: ${EGRESS_IP}" | tee -a "${ARP_SUMMARY}"
    echo "Monitoring duration: ${DURATION} seconds" | tee -a "${ARP_SUMMARY}"
    echo "" | tee -a "${ARP_SUMMARY}"
    echo "GARP announcements (Issue A indicator):" | tee -a "${ARP_SUMMARY}"
    echo "  Count: $(wc -l < "${GARP_LOG}")" | tee -a "${ARP_SUMMARY}"
    if [ -s "${GARP_LOG}" ]; then
        echo "  Sample:" | tee -a "${ARP_SUMMARY}"
        head -n 5 "${GARP_LOG}" | sed 's/^/    /' | tee -a "${ARP_SUMMARY}"
    fi
    echo "" | tee -a "${ARP_SUMMARY}"
    echo "ARP replies (Issue B indicator):" | tee -a "${ARP_SUMMARY}"
    echo "  Count: $(wc -l < "${ARP_REPLY_LOG}")" | tee -a "${ARP_SUMMARY}"
    if [ -s "${ARP_REPLY_LOG}" ]; then
        echo "  Sample:" | tee -a "${ARP_SUMMARY}"
        head -n 5 "${ARP_REPLY_LOG}" | sed 's/^/    /' | tee -a "${ARP_SUMMARY}"
    fi
    echo "" | tee -a "${ARP_SUMMARY}"
    echo "Unique MAC addresses responding: ${UNIQUE_MACS}" | tee -a "${ARP_SUMMARY}"
    if [ "${UNIQUE_MACS}" -gt 1 ]; then
        echo "⚠️  WARNING: Multiple MACs detected for same egress IP!" | tee -a "${ARP_SUMMARY}"
        echo "Unique MACs:" | tee -a "${ARP_SUMMARY}"
        grep "${EGRESS_IP}" "${TCPDUMP_LOG}" | grep -oE '([0-9a-f]{2}:){5}[0-9a-f]{2}' | sort -u | sed 's/^/  /' | tee -a "${ARP_SUMMARY}"
    else
        echo "✓ No duplicate MACs detected" | tee -a "${ARP_SUMMARY}"
    fi
    echo "" | tee -a "${ARP_SUMMARY}"
    echo "Logs saved to: ${LOG_DIR}" | tee -a "${ARP_SUMMARY}"

    # Check OVS flows for GARP drops (if running on a cluster node)
    if command -v ovs-ofctl &>/dev/null; then
        echo "" | tee -a "${ARP_SUMMARY}"
        echo "=== OVS GARP Drop Flows ===" | tee -a "${ARP_SUMMARY}"
        ovs-ofctl dump-flows br-ex 2>/dev/null | grep -E "priority=498|priority=499" | grep arp_op=1 | tee -a "${ARP_SUMMARY}" || echo "No GARP drop flows found (Issue A fix may not be active)" | tee -a "${ARP_SUMMARY}"
    fi
}

trap cleanup EXIT

# Start tcpdump in background
echo "Starting tcpdump capture (duration: ${DURATION}s)..."
echo "Press Ctrl+C to stop early"
echo ""

# Capture to both pcap and text log
timeout "${DURATION}" tcpdump -i "${INTERFACE}" -nn arp host "${EGRESS_IP}" -l 2>&1 | tee "${TCPDUMP_LOG}" | while read line; do
    TIMESTAMP=$(date '+%H:%M:%S.%3N')
    echo "[${TIMESTAMP}] ${line}"
done

# Wait for timeout or Ctrl+C (cleanup will be called by trap)
wait
