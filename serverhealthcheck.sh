#!/bin/bash
# ServerHealthCheck.sh
# Author:  Mishelle Nunez
# Ticket:  ACME-4166 (fixed and rewritten from BadServerHealthCheck.sh)
# Purpose: Check the health of an Acme Corp report server and save one clean
#          report per run: uptime and load, CPU, memory, disk, the busiest
#          processes, failed SSH logins, and network.
# Works on: Ubuntu and Rocky Linux. Needs the sysstat package for mpstat.
# Run:     ./ServerHealthCheck.sh
#          sudo ./ServerHealthCheck.sh   (sudo also counts failed SSH logins)
# Output:  ~/health_reports/health_<hostname>_<date>_<time>.txt  (one per run)
#          ~/health_reports/health_history.csv  (one line per run, for a dashboard)
#
# Citations: every line of code ends with a number in brackets that matches
# a source below.
#  [1]  Bash manual (variables, functions, if, loops, arithmetic, read, echo,
#       command -v, redirection): https://www.gnu.org/software/bash/manual/bash.html
#  [2]  sudo manual, SUDO_USER variable: https://www.sudo.ws/docs/man/sudo.man/
#  [3]  getent: https://man7.org/linux/man-pages/man1/getent.1.html
#  [4]  cut: https://man7.org/linux/man-pages/man1/cut.1.html
#  [5]  hostname: https://man7.org/linux/man-pages/man1/hostname.1.html
#  [6]  date: https://man7.org/linux/man-pages/man1/date.1.html
#  [7]  tee: https://man7.org/linux/man-pages/man1/tee.1.html
#  [8]  uptime: https://man7.org/linux/man-pages/man1/uptime.1.html
#       (also in the class Server Security notes:
#        https://www.aholdengouveia.name/LinuxAdmin/serversecurity.html)
#  [9]  /proc/loadavg: https://man7.org/linux/man-pages/man5/proc_loadavg.5.html
#  [10] mpstat: https://man7.org/linux/man-pages/man1/mpstat.1.html
#       (also in the class Server Security notes, link in [8])
#  [11] GNU awk manual: https://www.gnu.org/software/gawk/manual/gawk.html
#  [12] /proc/meminfo: https://man7.org/linux/man-pages/man5/proc_meminfo.5.html
#       (cat /proc/meminfo is in the class Server Security notes, link in [8])
#  [13] df: https://man7.org/linux/man-pages/man1/df.1.html
#  [14] ps: https://man7.org/linux/man-pages/man1/ps.1.html
#       (also in the class Server Security notes, link in [8])
#  [15] head: https://man7.org/linux/man-pages/man1/head.1.html
#  [16] sed (used in the Sed lab in this class):
#       https://www.gnu.org/software/sed/manual/sed.html
#  [17] journalctl: https://man7.org/linux/man-pages/man1/journalctl.1.html
#  [18] grep: https://man7.org/linux/man-pages/man1/grep.1.html
#  [19] ip route: https://man7.org/linux/man-pages/man8/ip-route.8.html
#  [20] ping: https://man7.org/linux/man-pages/man8/ping.8.html
#  [21] mkdir: https://man7.org/linux/man-pages/man1/mkdir.1.html
#  [22] chown: https://man7.org/linux/man-pages/man1/chown.1.html
#  [23] id: https://man7.org/linux/man-pages/man1/id.1.html
#  [24] LC_ALL and locales: https://man7.org/linux/man-pages/man7/locale.7.html

# ---------- Thresholds: change these to adjust when warnings appear ----------
CPU_WARN=85        # warn above this percent of CPU in use          [1]
MEM_WARN=85        # warn above this percent of memory in use       [1]
DISK_WARN=90       # warn when any disk is fuller than this percent [1]
LOGIN_WARN=10      # warn above this many failed SSH logins a day    [1]

# Outside hosts for the internet test. Any one answering means it works,
# so the check never depends on a single host.
PING_TARGETS=(8.8.8.8 1.1.1.1 9.9.9.9)    # array of hosts         [1]
DNS_TEST_NAMES=(google.com wikipedia.org)  # names to look up       [1]

# ---------- Setup ----------
export LC_ALL=C    # use plain English output and dots for decimals, so the numbers read correctly [24]

# Save the report in the home folder of the person who ran the script,
# even when it is run with sudo
REAL_USER="${SUDO_USER:-$(id -un)}"                     # [1] [2] [23]
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)   # [3] [4]
REPORT_DIR="$REAL_HOME/health_reports"                  # [1]
HOST=$(hostname)                                        # [5]
STAMP=$(date +%Y-%m-%d_%H%M%S)                          # [6]
REPORT="$REPORT_DIR/health_${HOST}_${STAMP}.txt"        # new file every run, so old results never repeat [1]
HISTORY="$REPORT_DIR/health_history.csv"                # [1]
WARNINGS=0                                              # counts warnings in this run [1]

# ---------- Helper functions ----------

# Prints a line on the screen and adds it to this run's report
say() {                                 # [1]
    echo "$*" | tee -a "$REPORT"        # [1] [7]
}                                       # [1]

# Prints a warning and adds one to the warning count
warn() {                                # [1]
    say "  WARNING: $*"                 # [1]
    WARNINGS=$((WARNINGS + 1))          # [1]
}                                       # [1]

# ---------- Checks ----------

# How long the server has been up and how busy it has been
check_uptime() {                                        # [1]
    say "UPTIME AND LOAD"                               # [1]
    say "  Up for: $(uptime -p)"                        # [1] [8]
    read -r load1 load5 load15 _ < /proc/loadavg        # first three numbers are the 1, 5 and 15 minute load [1] [9]
    say "  Load average (1, 5, 15 min): $load1 $load5 $load15"  # [1]
    say ""                                              # [1]
}                                                       # [1]

# CPU in use, measured over one second with mpstat
check_cpu() {                                           # [1]
    say "CPU"                                           # [1]
    if ! command -v mpstat > /dev/null 2>&1; then       # skip cleanly if sysstat is missing [1]
        CPU_USED="n/a"                                  # [1]
        warn "mpstat was not found. Install the sysstat package."  # [1]
        say ""                                          # [1]
        return                                          # [1]
    fi                                                  # [1]
    idle=$(mpstat 1 1 | awk '/^Average/ {print $NF}')   # last column of the Average line is percent idle [10] [11]
    CPU_USED=$(awk -v idle="$idle" 'BEGIN {printf "%d", 100 - idle + 0.5}')  # in use = 100 minus idle, rounded [11]
    say "  CPU in use: ${CPU_USED}%"                    # [1]
    if [ "$CPU_USED" -gt "$CPU_WARN" ]; then            # [1]
        warn "CPU use is above ${CPU_WARN}%"            # [1]
    else                                                # [1]
        say "  OK (limit ${CPU_WARN}%)"                 # [1]
    fi                                                  # [1]
    say ""                                              # [1]
}                                                       # [1]

# Memory in use, based on what is really available to programs
check_memory() {                                                        # [1]
    say "MEMORY"                                                        # [1]
    total_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)             # [11] [12]
    avail_kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)         # [11] [12]
    used_kb=$((total_kb - avail_kb))                                    # [1]
    MEM_USED=$((used_kb * 100 / total_kb))                              # whole number percent [1]
    say "  Memory in use: ${MEM_USED}% ($((used_kb / 1024)) MB of $((total_kb / 1024)) MB)"  # [1]
    if [ "$MEM_USED" -gt "$MEM_WARN" ]; then                            # [1]
        warn "Memory use is above ${MEM_WARN}%"                         # [1]
    else                                                                # [1]
        say "  OK (limit ${MEM_WARN}%)"                                 # [1]
    fi                                                                  # [1]
    say ""                                                              # [1]
}                                                                       # [1]

# How full each real disk is. tmpfs, devtmpfs, squashfs (snaps) and
# overlay (containers) are skipped because they are not real disks.
check_disk() {                                          # [1]
    say "DISK"                                          # [1]
    DISK_MAX=0                                          # fullest disk, for the history file [1]
    while read -r mount used; do                        # one line per disk: mount point and percent used [1]
        used=${used%\%}                                 # remove the % sign so it can be compared [1]
        say "  $mount is ${used}% full"                 # [1]
        if [ "$used" -gt "$DISK_WARN" ]; then           # [1]
            warn "$mount is above ${DISK_WARN}%"        # [1]
        fi                                              # [1]
        if [ "$used" -gt "$DISK_MAX" ]; then            # [1]
            DISK_MAX=$used                              # [1]
        fi                                              # [1]
    done < <(df -P -x tmpfs -x devtmpfs -x squashfs -x overlay | awk 'NR > 1 {print $6, $5}')  # -P keeps each disk on one line [1] [11] [13]
    say ""                                              # [1]
}                                                       # [1]

# The five processes using the most CPU right now
check_processes() {                                     # [1]
    say "BUSIEST PROCESSES (top 5 by CPU)"              # [1]
    ps -eo pid,user,%cpu,%mem,comm --sort=-%cpu | head -n 6 | sed 's/^/  /' | tee -a "$REPORT"  # header plus 5 rows, indented [7] [14] [15] [16]
    say ""                                              # [1]
}                                                       # [1]

# Failed SSH password attempts in the last 24 hours (needs sudo to read the logs)
check_logins() {                                        # [1]
    say "FAILED SSH LOGINS (last 24 hours)"             # [1]
    if [ "$EUID" -ne 0 ]; then                          # EUID 0 means running as root [1]
        FAILED="n/a"                                    # [1]
        say "  Skipped: run with sudo to read the login logs"  # [1]
    else                                                # [1]
        FAILED=$(journalctl -t sshd -t sshd-session --since "24 hours ago" --no-pager -q | grep -c "Failed password")  # sshd-session is the newer name for the SSH login process [17] [18]
        say "  Failed password attempts: $FAILED"       # [1]
        if [ "$FAILED" -gt "$LOGIN_WARN" ]; then        # [1]
            warn "More than $LOGIN_WARN failed SSH logins"  # [1]
        fi                                              # [1]
    fi                                                  # [1]
    say ""                                              # [1]
}                                                       # [1]

# Network: the local gateway, then several outside hosts, then DNS
check_network() {                                       # [1]
    say "NETWORK"                                       # [1]
    NET="ok"                                            # [1]
    gateway=$(ip route | awk '/^default/ {print $3; exit}')  # [11] [19]
    if [ -z "$gateway" ]; then                          # [1]
        NET="problem"                                   # [1]
        warn "No default gateway is set"                # [1]
    elif ping -c 1 -W 2 "$gateway" > /dev/null 2>&1; then  # ping's exit status says if it answered [1] [20]
        say "  Gateway $gateway: reachable"             # [1]
    else                                                # [1]
        NET="problem"                                   # [1]
        warn "Gateway $gateway did not answer"          # [1]
    fi                                                  # [1]

    reached=""                                          # [1]
    for target in "${PING_TARGETS[@]}"; do              # try each host until one answers [1]
        if ping -c 1 -W 2 "$target" > /dev/null 2>&1; then  # [1] [20]
            reached=$target                             # [1]
            break                                       # [1]
        fi                                              # [1]
    done                                                # [1]
    if [ -n "$reached" ]; then                          # [1]
        say "  Internet: reachable ($reached answered)" # [1]
    else                                                # [1]
        NET="problem"                                   # [1]
        warn "Internet: none of ${PING_TARGETS[*]} answered"  # [1]
    fi                                                  # [1]

    dns_ok=""                                           # [1]
    for name in "${DNS_TEST_NAMES[@]}"; do              # [1]
        if getent hosts "$name" > /dev/null; then       # looks the name up the same way programs do [1] [3]
            dns_ok=$name                                # [1]
            break                                       # [1]
        fi                                              # [1]
    done                                                # [1]
    if [ -n "$dns_ok" ]; then                           # [1]
        say "  DNS: working ($dns_ok looked up)"        # [1]
    else                                                # [1]
        NET="problem"                                   # [1]
        warn "DNS: could not look up ${DNS_TEST_NAMES[*]}"  # [1]
    fi                                                  # [1]
    say ""                                              # [1]
}                                                       # [1]

# ---------- Run the report once ----------
mkdir -p "$REPORT_DIR"                                  # make the folder if it is not there yet [21]

say "SERVER HEALTH REPORT"                              # [1]
say "Server: $HOST"                                     # [1]
say "Date:   $(date '+%Y-%m-%d %H:%M:%S %Z')"           # [1] [6]
say "Run by: $REAL_USER"                                # [1]
say ""                                                  # [1]

check_uptime                                            # [1]
check_cpu                                               # [1]
check_memory                                            # [1]
check_disk                                              # [1]
check_processes                                         # [1]
check_logins                                            # [1]
check_network                                           # [1]

say "SUMMARY: $WARNINGS warning(s)"                     # [1]

# Add one line to the history file so results can be graphed on a dashboard
if [ ! -f "$HISTORY" ]; then                            # write the column names the first time only [1]
    echo "date,host,cpu_percent,memory_percent,disk_max_percent,failed_ssh_logins,network,warnings" > "$HISTORY"  # [1]
fi                                                      # [1]
echo "$(date '+%Y-%m-%d %H:%M:%S'),$HOST,$CPU_USED,$MEM_USED,$DISK_MAX,$FAILED,$NET,$WARNINGS" >> "$HISTORY"  # [1] [6]

# With sudo the files belong to root, so give them back to the real user
if [ -n "$SUDO_USER" ]; then                            # [1] [2]
    chown -R "$REAL_USER":"$(id -gn "$REAL_USER")" "$REPORT_DIR"  # [22] [23]
fi                                                      # [1]

echo ""                                                 # [1]
echo "Report saved to: $REPORT"                         # [1]
echo "History updated: $HISTORY"                        # [1]
