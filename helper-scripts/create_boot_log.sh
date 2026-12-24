#!/usr/bin/env bash
set -uo pipefail

LOGDIR=/var/log/bootlogs
mkdir -p "$LOGDIR"
source /opt/alex/pi_health.sh

# alex-bootlog-init.service created this boot's file early in boot and saved
# its path; events may already have been appended to it. If that unit didn't
# run, create the file here, as this script used to.
LOG=$(cat /run/alex-bootlog-path 2>/dev/null)
if [[ -z "$LOG" || ! -f "$LOG" ]]; then
  LOG="${LOGDIR}/bootlog_$(date '+%Y-%m-%d_%H-%M-%S').log"
  touch "$LOG"
  readlink -f "$LOGDIR/bootlog" > /run/alex-bootlog-prev 2>/dev/null
  ln -sfn "$LOG" "$LOGDIR/bootlog"
fi
# Re-run by hand after the summary was written: don't add a second one.
if head -n1 "$LOG" | grep -q '^============= '; then
  echo "$LOG already has a summary; nothing to do." >&2
  exit 0
fi

boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)

# --- FS/SD scan (narrowed: real trouble only, not spurious orphan headers) ---
fs_issues=$(journalctl -b -k --no-pager 2>/dev/null | grep -iE \
  'EXT4-fs error|EXT4-fs warning|[0-9]+ orphan inode|mmc[0-9].*(error|timeout)|I/O error|[Rr]emount.*read-only' \
  | head -20)

# --- Crash scan: OOM-kills, segfaults, panics (-b, not -b -k: userspace too) ---
# Case-insensitive only for the phrases: -i on BUG: also matched "mmc_debug:0"
crash_issues=$(journalctl -b --no-pager 2>/dev/null | grep -P \
  '(?i:out of memory|oom-kill|killed process|segfault|general protection)|Kernel panic|BUG:|Oops' \
  | head -20)

# --- RTC check: did the kernel set the system clock from the RTC (hctosys)? ---
# The kernel logs "<rtc dev>: setting system clock to <time>" only when it read
# the RTC successfully at boot. If the RTC lost its battery it still "succeeds"
# but with a bogus time, and systemd/timesyncd then push the clock forward.
rtc_kmsg=$(journalctl -b -k --no-pager -o cat 2>/dev/null)
rtc_set=$(grep -m1 -E 'rtc.*: setting system clock to ' <<< "$rtc_kmsg")
rtc_err=$(grep -iE 'hctosys|(rtc|ds1307|ds3231).*(error|fail|invalid|unable|lost)' <<< "$rtc_kmsg" \
  | grep -v 'setting system clock to' | head -5)
clock_fix=$(journalctl -b --no-pager -o cat 2>/dev/null | grep -E \
  'System time before build time, advancing clock|restoring from recorded timestamp' | head -3)

if [[ -n "$rtc_set" ]]; then
  rtc_dev=${rtc_set%%: setting system clock to *}
  rtc_time=$(sed -E 's/.*setting system clock to ([^ ]+ [A-Z]+).*/\1/' <<< "$rtc_set")
  rtc_line="YES - clock set from ${rtc_dev} (${rtc_time})"
else
  if ls /dev/rtc[0-9]* >/dev/null 2>&1; then
    rtc_line="NO - RTC present but the kernel did not set the clock from it"
  else
    rtc_line="NO - no RTC device found (/dev/rtc0 missing)"
  fi
fi
rtc_notes=""
[[ -n "$rtc_set" && -n "$clock_fix" ]] && \
  rtc_notes+="  WARNING: clock was moved forward after the RTC set it (RTC time bogus? check battery)"$'\n'
[[ -n "$rtc_err" ]]   && rtc_notes+="$(sed 's/^/  /' <<< "$rtc_err")"$'\n'
[[ -n "$clock_fix" ]] && rtc_notes+="$(sed 's/^/  /' <<< "$clock_fix")"$'\n'

# --- Config-change detection: hash tracked files, compare to last boot ---
HASHFILE="$LOGDIR/.config-hashes"
CONFIG_FILES=(
  /boot/firmware/config.txt
  /boot/firmware/cmdline.txt
  /opt/retropie/configs/all/retroarch.cfg
  /home/alex/.emulationstation/es_systems.cfg
  /etc/emulationstation/es_systems.cfg
  /etc/alsa/conf.d/99-retropie.conf
)

current_hashes=$(sha256sum "${CONFIG_FILES[@]}" 2>/dev/null)

declare -A old_hashes
if [[ -f "$HASHFILE" ]]; then
  while read -r h p; do old_hashes["$p"]="$h"; done < "$HASHFILE"
fi

config_changes=""
if [[ ! -f "$HASHFILE" ]]; then
  config_changes="  (no changes)"
else
  while read -r h p; do
    [[ -z "$p" ]] && continue
    if [[ -z "${old_hashes[$p]:-}" ]]; then
      config_changes+="  NEW      $p"$'\n'
    elif [[ "${old_hashes[$p]}" != "$h" ]]; then
      config_changes+="  CHANGED  $p"$'\n'
    fi
  done <<< "$current_hashes"
  for p in "${!old_hashes[@]}"; do
    grep -qF "  $p" <<< "$current_hashes" || config_changes+="  REMOVED  $p"$'\n'
  done
fi

printf '%s\n' "$current_hashes" > "$HASHFILE"

# --- Power: the CPU is overclocked (arm_freq/over_voltage in config.txt) ---
temp=$(pi_temp)
volts=$(vc measure_volts core | grep -oE '[0-9.]+')
arm_hz=$(vc measure_clock arm | cut -d= -f2)
cfg_arm=$(vc get_config arm_freq | cut -d= -f2)
cfg_ov=$(vc get_config over_voltage | cut -d= -f2)
throttled=$(pi_throttled)
power_line="${temp:-?}°C, core ${volts:-?}V, ARM now $(( ${arm_hz:-0} / 1000000 )) MHz"
power_line+=" (arm_freq=${cfg_arm:-?}, over_voltage=${cfg_ov:-?}), throttled=${throttled:-?}"
throttle_flags=$(decode_throttled "${throttled:-0}")
record_max_temp "$temp"
# The throttle monitor's first run is at 45 s. Hand it the bits that latched
# during boot (reported here) so it doesn't log them again with a later time.
[[ -n "$throttled" ]] && echo $(( throttled & 0xF0000 )) > /run/throttle-monitor.sticky

# --- SD card: mode, space, ext4's saved error count (survives crashes) ---
root_dev=$(findmnt -no SOURCE /)
ext4=/sys/fs/ext4/${root_dev##*/}
card=$(cat "/sys/block/$(lsblk -no PKNAME "$root_dev")/device/name" 2>/dev/null)
read -r fs_size fs_avail fs_pcent < <(df -h --output=size,avail,pcent / | tail -1)
fs_mode=rw
findmnt -no OPTIONS / | grep -qE '(^|,)ro(,|$)' && fs_mode="READ-ONLY"
ext4_errs=$(cat "$ext4/errors_count" 2>/dev/null || echo '?')
written_gb=$(( $(cat "$ext4/lifetime_write_kbytes" 2>/dev/null || echo 0) / 1048576 ))
sd_line="${card:+$card, }$fs_mode, $fs_avail free of $fs_size ($fs_pcent used)"
sd_line+=", ext4 errors: $ext4_errs, ${written_gb} GB written in total"
sd_notes=""
if [[ "$ext4_errs" =~ ^[0-9]+$ ]] && (( ext4_errs > 0 )); then
  e_first=$(date -d "@$(cat "$ext4/first_error_time")" '+%F %T' 2>/dev/null)
  e_last=$(date -d "@$(cat "$ext4/last_error_time")" '+%F %T' 2>/dev/null)
  sd_notes="  WARNING: first ext4 error ${e_first:-?} in $(cat "$ext4/first_error_func" 2>/dev/null)"
  sd_notes+=", last ${e_last:-?} in $(cat "$ext4/last_error_func" 2>/dev/null)"
fi

# --- Units that have already failed this boot ---
failed_units=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{ print "  " $1 }')

# --- Previous boot: did its log end with the "Clean shutdown" line? ---
PREV=$(cat /run/alex-bootlog-prev 2>/dev/null)     # saved by bootlog_init.sh
prev_line="unknown (no previous bootlog)"
prev_notes=""
prev_unclean=0
if [[ -n "$PREV" && -f "$PREV" && "$PREV" != "$LOG" ]]; then
  last=$(grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8}' "$PREV" | tail -1)
  if [[ "$last" == *"Clean shutdown ("* ]]; then
    prev_line="clean shutdown at ${last:0:19}"
  else
    prev_unclean=1
    prev_line="UNCLEAN - no shutdown line in ${PREV##*/}"
    prev_notes="  last event: ${last:-none}"
  fi
fi
# Firmware reset status (PM_RSTS, hex). 0x1000 = power-on. 0x20 = full reset by
# the watchdog, which is also how Linux reboots a Pi, so: clean shutdown + 0x20
# = a reboot; unclean + 0x20 = a hang or panic; unclean + power-on = power cut.
rsts=$(vc get_rsts | cut -d= -f2)
reset_line="${rsts:-?}"
if [[ "$rsts" =~ ^[0-9a-fA-F]+$ ]]; then
  if   (( 16#$rsts & 0x1000 )); then reset_line="0x$rsts (power-on)"
  elif (( 16#$rsts & 0x20 ));   then reset_line="0x$rsts (watchdog reset: a reboot, or the watchdog after a hang)"
  else                               reset_line="0x$rsts"
  fi
fi

# --- pstore (dtoverlay=ramoops): crash logs and the kernel console of the
# previous boot, kept in RAM across the reset. systemd-pstore moves them to
# /var/lib/systemd/pstore early in boot. ---
PSTORE=/var/lib/systemd/pstore
boot_epoch=$(date -d "$(uptime -s)" +%s)
prev_stamp=${PREV##*/bootlog_}; prev_stamp=${prev_stamp%.log}
[[ "$prev_stamp" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}_ ]] || prev_stamp=$(date -d "@$boot_epoch" '+%Y-%m-%d_%H-%M-%S')-prev
pstore_line="nothing saved from the previous boot"
crash_log=""
console_tail=""
mapfile -t ps_new < <(find "$PSTORE" -type f -newermt "@$boot_epoch" ! -name "console_*" 2>/dev/null | sort)
ps_other=()
for f in "${ps_new[@]}"; do
  case "${f##*/}" in
    console-ramoops*)
      # Same name every boot: give it the previous boot's name so it's kept.
      dst="$PSTORE/console_${prev_stamp}.txt"
      mv -f "$f" "$dst"
      pstore_line="previous boot's kernel console saved to $dst ($(( ($(stat -c %s "$dst") + 1023) / 1024 )) kB)"
      (( prev_unclean )) && console_tail=$(tail -n 15 "$dst")
      ;;
    dmesg*)
      crash_log+="  [${f#"$PSTORE"/}]"$'\n'"$(tail -n 25 "$f" | sed 's/^/  /')"$'\n'
      ;;
    *) ps_other+=("${f#"$PSTORE"/}") ;;
  esac
done
(( ${#ps_other[@]} )) && pstore_line+="; also: ${ps_other[*]}"
# Keep 60 days of it.
find "$PSTORE" -mindepth 1 -mtime +60 -exec rm -rf {} + 2>/dev/null

# --- Software changes since the last boot: versions + dpkg actions ---
VERFILE="$LOGDIR/.versions"
DPKGMARK="$LOGDIR/.dpkg-checked"
fw=$(vc version | awk 'NR==1 { d=$0 } NR==3 { h=substr($2,1,8) } END { sub(/ +$/,"",d); print d " (" h ")" }')
current_versions=$(
  echo "kernel $(uname -r) $(uname -v)"
  echo "firmware $fw"
  echo "RetroPie-Setup $(git -c safe.directory='*' -C /home/alex/RetroPie-Setup log -1 --format='%h %cs' 2>/dev/null)"
  for f in /opt/retropie/*/*/retropie.pkg; do
    commit=$(sed -n 's/^pkg_repo_commit="\(.*\)"/\1/p' "$f")
    pdate=$(sed -n 's/^pkg_date="\(.*\)"/\1/p' "$f")
    echo "$(basename "$(dirname "$f")") ${commit:0:8} ${pdate:0:10}"
  done
)
sw_changes=""
if [[ -f "$VERFILE" ]]; then
  declare -A old_ver
  while read -r k v; do old_ver["$k"]="$v"; done < "$VERFILE"
  while read -r k v; do
    [[ -z "$k" ]] && continue
    if [[ -z "${old_ver[$k]+x}" ]]; then sw_changes+="  NEW      $k: $v"$'\n'
    elif [[ "${old_ver[$k]}" != "$v" ]]; then sw_changes+="  CHANGED  $k: ${old_ver[$k]} -> $v"$'\n'
    fi
    unset 'old_ver[$k]'
  done <<< "$current_versions"
  for k in "${!old_ver[@]}"; do sw_changes+="  REMOVED  $k"$'\n'; done
fi
printf '%s\n' "$current_versions" > "$VERFILE"

since=$(cat "$DPKGMARK" 2>/dev/null)
date '+%F %T' > "$DPKGMARK"
if [[ -n "$since" ]]; then
  dpkg_actions=$(cat /var/log/dpkg.log.1 /var/log/dpkg.log 2>/dev/null | awk -v s="$since" '
    ($1 " " $2) > s && ($3 == "install" || $3 == "upgrade" || $3 == "remove" || $3 == "purge") {
      sub(/:.*/, "", $4); printf "  %-7s  %s %s -> %s\n", $3, $4, $5, $6 }')
  if [[ -n "$dpkg_actions" ]]; then
    n=$(wc -l <<< "$dpkg_actions")
    sw_changes+="$(head -n 20 <<< "$dpkg_actions")"$'\n'
    (( n > 20 )) && sw_changes+="  ... and $(( n - 20 )) more (see /var/log/dpkg.log)"$'\n'
  fi
fi

SUMMARY=$(mktemp -p /run alex-bootlog-summary.XXXXXX)

{
  echo "============= $(date '+%Y-%m-%d %H:%M:%S %z') ============="
  echo ""
  echo "Boot ID  : $boot_id"
  echo "Kernel   : $(uname -srm)"
  echo ""
  echo "Last boot: $prev_line"
  [[ -n "$prev_notes" ]] && echo "$prev_notes"
  echo "Reset    : $reset_line"
  echo "pstore   : $pstore_line"
  echo ""
  echo "RTC time : $rtc_line"
  [[ -n "$rtc_notes" ]] && printf '%s' "$rtc_notes"
  echo "System   : $power_line"
  [[ -n "$throttle_flags" ]] && echo "  WARNING: $throttle_flags"
  echo "SD card  : $sd_line"
  [[ -n "$sd_notes" ]] && echo "$sd_notes"
  echo ""
  systemd-analyze 2>&1
  echo ""

  if [[ -n "$fs_issues" ]]; then
    echo "--- FS/SD ISSUES DETECTED this boot ---"
    echo "$fs_issues"
    echo "---"
    echo ""
  fi

  if [[ -n "$crash_issues" ]]; then
    echo "--- CRASHES / OOM DETECTED this boot ---"
    echo "$crash_issues"
    echo "---"
    echo ""
  fi

  if [[ -n "$crash_log" ]]; then
    echo "--- KERNEL CRASH LOG from the previous boot (pstore) ---"
    printf '%s' "$crash_log"
    echo "---"
    echo ""
  fi

  if [[ -n "$console_tail" ]]; then
    echo "--- Last kernel console lines of the previous (unclean) boot ---"
    sed 's/^/  /' <<< "$console_tail"
    echo "---"
    echo ""
  fi

  if [[ -n "$sw_changes" ]]; then
    echo "--- SOFTWARE CHANGES since last boot ---"
    printf '%s' "$sw_changes"
    echo "---"
    echo ""
  fi

  if [[ -n "$failed_units" ]]; then
    echo "--- FAILED UNITS at summary time ---"
    echo "$failed_units"
    echo "---"
    echo ""
  fi

  if [[ -n "$config_changes" ]]; then
    echo "--- CONFIG CHANGES since last boot ---"
    printf '%s\n' "$config_changes"
    echo "---"
    echo ""
  fi

  echo "====================== Events ======================="
  echo ""
} > "$SUMMARY"

# --- Put the summary above the events already in the file ---
# Other scripts keep appending to the file while this runs, and they all write
# through the bootlog symlink. So: build summary + current contents in a new
# file, rename it over the old one, then copy across anything that was
# appended to the old file (still open on fd 3) during the swap.
exec 3<"$LOG"
copied=$(stat -c %s "$LOG")
{ cat "$SUMMARY"; head -c "$copied" /proc/self/fd/3; } > "$LOG.new"
# runcommand-onstart.sh / runcommand-onend.sh run as alex (the ES user) and
# append game launch/exit lines here, so the group needs write access.
chgrp alex "$LOG.new" && chmod 664 "$LOG.new"
mv -f "$LOG.new" "$LOG"
sleep 1   # let any writer that opened the old file finish
tail -c +"$(( copied + 1 ))" /proc/self/fd/3 >> "$LOG"
exec 3<&-
rm -f "$SUMMARY"
