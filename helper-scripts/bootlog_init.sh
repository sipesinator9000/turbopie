#!/usr/bin/env bash
# /opt/alex/bootlog_init.sh - run early in boot by alex-bootlog-init.service.
# Creates this boot's bootlog and points the bootlog symlink at it before any
# service can log, so early lines don't land in the previous boot's file.
# create_boot_log.sh (alex-bootlog.timer, 15 s) later adds the summary on top.
set -uo pipefail

LOGDIR=/var/log/bootlogs
mkdir -p "$LOGDIR"

LOG="$LOGDIR/bootlog_$(date '+%Y-%m-%d_%H-%M-%S').log"
touch "$LOG"
# runcommand-onstart.sh / runcommand-onend.sh run as alex (the ES user).
chgrp alex "$LOG" && chmod 664 "$LOG"
# The previous boot's log, for the summary's "did it shut down cleanly?" line.
readlink -f "$LOGDIR/bootlog" > /run/alex-bootlog-prev 2>/dev/null
ln -sfn "$LOG" "$LOGDIR/bootlog"
echo "$LOG" > /run/alex-bootlog-path
