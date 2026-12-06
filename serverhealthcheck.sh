#!/bin/bash
# ServerHealthCheck.sh
# Author:  Mishelle Nunez
# Ticket:  ACME-4166 (fixed and rewritten from BadServerHealthCheck.sh)
# Purpose: Check the health of an Acme Corp report server and save one clean
#          report per run: CPU, memory, disk and network.
# Works on: Ubuntu and Rocky Linux. Needs the sysstat package for mpstat.
# Run:     ./ServerHealthCheck.sh
# Output:  ~/health_reports/health_<hostname>_<date>_<time>.txt  (one per run)
#

# ---------- Thresholds: change these to adjust when warnings appear ----------
CPU_WARN=85  # warn above this percent of CPU in use
MEM_WARN=85  # warn above this percent of memory in use
DISK_WARN=90  # warn when any disk is fuller than this percent

# Outside hosts for the internet test. Any one answering means it works,
# so the check never depends on a single host.
PING_TARGETS=(8.8.8.8 1.1.1.1 9.9.9.9)  # array of hosts
DNS_TEST_NAMES=(google.com wikipedia.org)  # names to look up

# ---------- Setup ----------
export LC_ALL=C  # use plain English output and dots for decimals, so the numbers read correctly

# Save the report in the home folder of the person who ran the script,
# even when it is run with sudo
REAL_USER="${SUDO_USER:-$(id -un)}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
REPORT_DIR="$REAL_HOME/health_reports"
HOST=$(hostname)
STAMP=$(date +%Y-%m-%d_%H%M%S)
REPORT="$REPORT_DIR/health_${HOST}_${STAMP}.txt"  # new file every run, so old results never repeat
WARNINGS=0  # counts warnings in this run

# ---------- Helper functions ----------

# Prints a line on the screen and adds it to this run's report
say() {
    echo "$*" | tee -a "$REPORT"
}

# Prints a warning and adds one to the warning count
warn() {
    say "  WARNING: $*"
    WARNINGS=$((WARNINGS + 1))
}

# ---------- Checks ----------

# CPU in use, measured over one second with mpstat
check_cpu() {
    say "CPU"
    if ! command -v mpstat > /dev/null 2>&1; then  # skip cleanly if sysstat is missing
        CPU_USED="n/a"
        warn "mpstat was not found. Install the sysstat package."
        say ""
        return
    fi
    idle=$(mpstat 1 1 | awk '/^Average/ {print $NF}')  # last column of the Average line is percent idle
    CPU_USED=$(awk -v idle="$idle" 'BEGIN {printf "%d", 100 - idle + 0.5}')  # in use = 100 minus idle, rounded
    say "  CPU in use: ${CPU_USED}%"
    if [ "$CPU_USED" -gt "$CPU_WARN" ]; then
        warn "CPU use is above ${CPU_WARN}%"
    else
        say "  OK (limit ${CPU_WARN}%)"
    fi
    say ""
}

# Memory in use, based on what is really available to programs
check_memory() {
    say "MEMORY"
    total_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
    avail_kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    used_kb=$((total_kb - avail_kb))
    MEM_USED=$((used_kb * 100 / total_kb))  # whole number percent
    say "  Memory in use: ${MEM_USED}% ($((used_kb / 1024)) MB of $((total_kb / 1024)) MB)"
    if [ "$MEM_USED" -gt "$MEM_WARN" ]; then
        warn "Memory use is above ${MEM_WARN}%"
    else
        say "  OK (limit ${MEM_WARN}%)"
    fi
    say ""
}

# How full each real disk is. tmpfs, devtmpfs, squashfs (snaps) and
# overlay (containers) are skipped because they are not real disks.
check_disk() {
    say "DISK"
    while read -r mount used; do  # one line per disk: mount point and percent used
        used=${used%\%}  # remove the % sign so it can be compared
        say "  $mount is ${used}% full"
        if [ "$used" -gt "$DISK_WARN" ]; then
            warn "$mount is above ${DISK_WARN}%"
        fi
    done < <(df -P -x tmpfs -x devtmpfs -x squashfs -x overlay | awk 'NR > 1 {print $6, $5}')  # -P keeps each disk on one line
    say ""
}

# Network: the local gateway, then several outside hosts, then DNS
check_network() {
    say "NETWORK"
    gateway=$(ip route | awk '/^default/ {print $3; exit}')
    if [ -z "$gateway" ]; then
        warn "No default gateway is set"
    elif ping -c 1 -W 2 "$gateway" > /dev/null 2>&1; then  # ping's exit status says if it answered
        say "  Gateway $gateway: reachable"
    else
        warn "Gateway $gateway did not answer"
    fi

    reached=""
    for target in "${PING_TARGETS[@]}"; do  # try each host until one answers
        if ping -c 1 -W 2 "$target" > /dev/null 2>&1; then
            reached=$target
            break
        fi
    done
    if [ -n "$reached" ]; then
        say "  Internet: reachable ($reached answered)"
    else
        warn "Internet: none of ${PING_TARGETS[*]} answered"
    fi

    dns_ok=""
    for name in "${DNS_TEST_NAMES[@]}"; do
        if getent hosts "$name" > /dev/null; then  # looks the name up the same way programs do
            dns_ok=$name
            break
        fi
    done
    if [ -n "$dns_ok" ]; then
        say "  DNS: working ($dns_ok looked up)"
    else
        warn "DNS: could not look up ${DNS_TEST_NAMES[*]}"
    fi
    say ""
}

# ---------- Run the report once ----------
mkdir -p "$REPORT_DIR"  # make the folder if it is not there yet

say "SERVER HEALTH REPORT"
say "Server: $HOST"
say "Date:   $(date '+%Y-%m-%d %H:%M:%S %Z')"
say "Run by: $REAL_USER"
say ""

check_cpu
check_memory
check_disk
check_network

say "SUMMARY: $WARNINGS warning(s)"

# With sudo the files belong to root, so give them back to the real user
if [ -n "$SUDO_USER" ]; then
    chown -R "$REAL_USER":"$(id -gn "$REAL_USER")" "$REPORT_DIR"
fi

echo ""
echo "Report saved to: $REPORT"
