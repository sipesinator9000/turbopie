#!/usr/bin/env bash
set -uo pipefail
source /opt/alex/pi_health.sh

LOG="/var/log/bootlogs/bootlog"
STATE="/run/throttle-monitor.sticky"

temp=$(pi_temp)
record_max_temp "$temp"

throttled=$(pi_throttled)
val=$(( ${throttled:-0} ))
sticky=$(( val & 0xF0000 ))

prev=0
[[ -r "$STATE" ]] && prev=$(< "$STATE")
prev=$(( ${prev:-0} ))

new=$(( sticky & ~prev ))

if (( new != 0 )); then
    printf '%s\tWARN throttle event: %s°C throttled=%s [%s]\n' \
        "$(date '+%F %T')" "${temp}" "$throttled" "$(decode_throttled "$new")" >> "$LOG"
    echo "$sticky" > "$STATE"
fi
