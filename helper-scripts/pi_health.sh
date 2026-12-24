# /opt/alex/pi_health.sh - helpers shared by the bootlog scripts (sourced, not run).

# vcgencmd with a timeout: these also run during shutdown, which must not hang.
vc() { timeout 3 vcgencmd "$@" 2>/dev/null; }

pi_temp()      { vc measure_temp  | grep -oE '[0-9]+(\.[0-9]+)?'; }
pi_throttled() { vc get_throttled | grep -oE '0x[0-9a-fA-F]+'; }

# Names the set bits of a get_throttled value ("-now" = right now,
# "-occurred" = latched since boot). Prints nothing when it is 0x0.
decode_throttled() {
  local v=$(( ${1:-0} )) out=()
  (( v & 0x1 ))     && out+=(under-voltage-now)
  (( v & 0x2 ))     && out+=(arm-capped-now)
  (( v & 0x4 ))     && out+=(throttled-now)
  (( v & 0x8 ))     && out+=(soft-temp-limit-now)
  (( v & 0x10000 )) && out+=(under-voltage-occurred)
  (( v & 0x20000 )) && out+=(arm-cap-occurred)
  (( v & 0x40000 )) && out+=(throttle-occurred)
  (( v & 0x80000 )) && out+=(soft-temp-occurred)
  echo "${out[*]}"
}

# Keeps this session's highest temperature in /run (tmpfs, so it resets each
# boot) as "<temp> <HH:MM>". Fed by the boot summary and the throttle monitor
# (once a minute); read by log_clean_shutdown.sh.
MAXTEMP_FILE=/run/alex-max-temp
record_max_temp() {
  local t=$1 max=0
  [[ -n "$t" ]] || return 0
  [[ -r "$MAXTEMP_FILE" ]] && read -r max _ < "$MAXTEMP_FILE"
  if awk -v t="$t" -v m="${max:-0}" 'BEGIN { exit !(t > m) }'; then
    echo "$t $(date +%H:%M)" > "$MAXTEMP_FILE"
  fi
}
