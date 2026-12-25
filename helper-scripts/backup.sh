#!/usr/bin/env bash
set -uo pipefail

IMG=/var/backups/rpi-clone/retropie.img
STATE=/var/lib/alex-backup/last-success
LOG=/var/log/bootlogs/bootlog
DEST="alex@argonpi:./"
SSH="ssh -i /root/.ssh/id_backup -o BatchMode=yes -o ConnectTimeout=15"

log() { printf '%s\t%s\n' "$(date '+%F %T')" "$*" >> "$LOG"; echo "$*"; }

trap 'rm -f "${LINK:-}"; log "Backup cancelled before it finished. Existing backups on argonpi are unchanged."; exit 143' TERM

if ! rsync -e "$SSH" --list-only "alex@argonpi:" >/dev/null 2>&1; then
    log "Backup FAILED: argonpi not reachable."
    exit 1
fi

start=$(date +%s)
log "Backup started (rpi-clone to image, then upload to argonpi)."

loop=$(losetup -fP --show "$IMG") || { log "Backup FAILED: could not attach $IMG"; exit 1; }
/usr/local/sbin/rpi-clone -u -F "${loop#/dev/}" --exclude='/var/backups/rpi-clone/*'
rc=$?
losetup -d "$loop"
if (( rc != 0 )); then
    log "Backup FAILED: rpi-clone exit code $rc (see journalctl -u alex-backup)."
    exit 1
fi
log "rpi-clone finished in $(( ($(date +%s) - start) / 60 )) min. Uploading..."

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

trap 'log "Log copy cancelled. The backup itself was already uploaded: argonpi:/home/alex/backups/retropie/$NAME"; exit 0' TERM

mkdir -p "$(dirname "$STATE")" && touch "$STATE"
log "Backup made: argonpi:/home/alex/backups/retropie/$NAME (took $(( ($(date +%s) - start) / 60 )) min)."

if rsync -a --exclude=/bootlogs/bootlog -e "$SSH" /var/log/bootlogs /var/log/es-logs "alex@argonpi:./logs/"; then
    log "Logs copied to argonpi:/home/alex/backups/retropie/logs/ (bootlogs, es-logs)."
else
    log "WARNING: copying bootlogs/es-logs to argonpi failed (the image backup itself is fine)."
fi
