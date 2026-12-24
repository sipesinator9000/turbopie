#!/usr/bin/env bash
# Manual backup, started by holding the reset button for 5 s (buttons.py starts
# alex-backup.service): rpi-clone the running system into a sparse disk image,
# then rsync that image to argonpi.
set -uo pipefail

IMG=/var/backups/rpi-clone/retropie.img
STATE=/var/lib/alex-backup/last-success     # touched only after a successful upload (a record)
LOG=/var/log/bootlogs/bootlog
# rrsync on argonpi maps this to ~/backups/retropie/. Send to the folder, not to a file
# name: rsync 3.5 + rrsync fails with --backup when the destination is a file name.
DEST="alex@argonpi:./"
SSH="ssh -i /root/.ssh/id_backup -o BatchMode=yes -o ConnectTimeout=15"

log() { printf '%s\t%s\n' "$(date '+%F %T')" "$*" >> "$LOG"; echo "$*"; }

# Cancelled (reset button held 5 s, or systemd stopping it at shutdown/reboot).
# ExecStopPost=backup-cleanup.sh then unmounts and releases the image. The copy on
# argonpi is untouched: rsync only replaces it once a new one has fully arrived.
trap 'rm -f "${LINK:-}"; log "Backup cancelled before it finished. Existing backups on argonpi are unchanged."; exit 143' TERM

if ! rsync -e "$SSH" --list-only "alex@argonpi:" >/dev/null 2>&1; then
    log "Backup FAILED: argonpi not reachable."
    exit 1
fi

start=$(date +%s)
log "Backup started (rpi-clone to image, then upload to argonpi)."

loop=$(losetup -fP --show "$IMG") || { log "Backup FAILED: could not attach $IMG"; exit 1; }
# -F: rpi-clone counts this image file as "used" on /, but it is excluded from the copy
/usr/local/sbin/rpi-clone -u -F "${loop#/dev/}" --exclude='/var/backups/rpi-clone/*'
rc=$?
losetup -d "$loop"
if (( rc != 0 )); then
    log "Backup FAILED: rpi-clone exit code $rc (see journalctl -u alex-backup)."
    exit 1
fi
log "rpi-clone finished in $(( ($(date +%s) - start) / 60 )) min. Uploading..."

# Upload under a dated name. --fuzzy makes rsync use the newest similar-named image
# already on argonpi as the basis, so only changes are sent. That only works when the
# destination is the folder, so a dated hard link (no extra space) is sent instead of $IMG.
# rsync writes to a hidden temp file and renames it when complete, so a failed or
# cancelled upload leaves no half-written image. argonpi keeps the newest 3 itself
# (~/bin/retropie-backup-prune there).
NAME="retropie-$(date -d "@$start" +%F_%H-%M).img"
LINK="$(dirname "$IMG")/$NAME"
ln -f "$IMG" "$LINK"
rsync -a --sparse -z --fuzzy -e "$SSH" "$LINK" "$DEST"
rc=$?
rm -f "$LINK"
if (( rc != 0 )); then
    log "Backup FAILED: upload to argonpi exit code $rc."
    exit 1
fi
# The new image is on argonpi now, so a cancel from here on only skips the log copy.
trap 'log "Log copy cancelled. The backup itself was already uploaded: argonpi:/home/alex/backups/retropie/$NAME"; exit 0' TERM

mkdir -p "$(dirname "$STATE")" && touch "$STATE"
log "Backup made: argonpi:/home/alex/backups/retropie/$NAME (took $(( ($(date +%s) - start) / 60 )) min)."

# Copy the log folders as plain files too (they're also inside the image), after the
# line above so argonpi's copy includes it. No --delete: old logs stay on argonpi.
# The "bootlog" symlink is skipped; it only points at the current boot's file.
if rsync -a --exclude=/bootlogs/bootlog -e "$SSH" /var/log/bootlogs /var/log/es-logs "alex@argonpi:./logs/"; then
    log "Logs copied to argonpi:/home/alex/backups/retropie/logs/ (bootlogs, es-logs)."
else
    log "WARNING: copying bootlogs/es-logs to argonpi failed (the image backup itself is fine)."
fi
