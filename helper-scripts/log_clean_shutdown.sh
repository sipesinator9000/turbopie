#!/usr/bin/env bash
# ExecStop of alex-log-clean-shutdown.service: the last line of a bootlog.
# Keep the "Clean shutdown (" prefix: it is how a cleanly ended boot is spotted.
set -uo pipefail
source /opt/alex/pi_health.sh

LOG="/var/log/bootlogs/bootlog"
mkdir -p "$(dirname "$LOG")"

parts=()
if [[ -r "$MAXTEMP_FILE" ]]; then
    read -r max_t max_at < "$MAXTEMP_FILE"
    parts+=("max ${max_t}°C at ${max_at}")
fi

throttled=$(pi_throttled)
if [[ -n "$throttled" ]]; then
    flags=$(decode_throttled "$throttled")
    parts+=("throttled=${throttled}${flags:+ [$flags]}")
fi

# The buttons and fan services are already stopped by now, but systemd keeps
# their restart count and result until the next start.
svc=()
for u in alex-buttons alex-fan-ctrl alex-bt-link-logger; do
    n=$(systemctl show -p NRestarts --value "$u.service" 2>/dev/null)
    r=$(systemctl show -p Result --value "$u.service" 2>/dev/null)
    [[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )) && svc+=("$u restarted x$n")
    [[ -n "$r" && "$r" != success ]] && svc+=("$u result=$r")
done
if (( ${#svc[@]} )); then
    parts+=("services: $(IFS=';'; echo "${svc[*]}" | sed 's/;/; /g')")
else
    parts+=("services: no restarts")
fi

summary=$(printf '%s, ' "${parts[@]}")
printf '%s\tClean shutdown (%s) - %s\n' \
    "$(date '+%F %T')" "$(uptime -p 2>/dev/null || echo '?')" "${summary%, }" >> "$LOG"
