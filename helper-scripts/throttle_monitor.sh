#!/usr/bin/env bash
# Runs every minute (alex-throttle-monitor.timer). Logs ONLY when a new
# "occurred-since-boot" throttle/under-voltage bit latches. Silent otherwise.
# Also keeps the session's highest temperature for the shutdown line.
set -uo pipefail
source /opt/alex/pi_health.sh

LOG="/var/log/bootlogs/bootlog"
STATE="/run/throttle-monitor.sticky"   # tmpfs: resets each boot, exactly like the bits do

temp=$(pi_temp)
record_max_temp "$temp"

throttled=$(pi_throttled)
val=$(( ${throttled:-0} ))
sticky=$(( val & 0xF0000 ))            # the "has occurred" nibble only

prev=0
[[ -r "$STATE" ]] && prev=$(< "$STATE")
prev=$(( ${prev:-0} ))

new=$(( sticky & ~prev ))              # bits set now that weren't set before

if (( new != 0 )); then
    printf '%s\tWARN throttle event: %s°C throttled=%s [%s]\n' \
        "$(date '+%F %T')" "${temp}" "$throttled" "$(decode_throttled "$new")" >> "$LOG"
    echo "$sticky" > "$STATE"
fi
