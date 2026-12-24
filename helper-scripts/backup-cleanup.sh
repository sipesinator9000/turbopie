#!/usr/bin/env bash
# Runs after alex-backup stops (finished, failed or cancelled): release the image.
# After a cancel, rsync may still be exiting for a moment, so retry the unmount.
for _ in $(seq 30); do
    mounts=$(findmnt -rn -o TARGET | grep '^/mnt/clone' | sort -r)
    [[ -z $mounts ]] && break
    for m in $mounts; do umount "$m" 2>/dev/null; done
    sleep 0.5
done
findmnt -rn -o TARGET | grep -q '^/mnt/clone' && echo "WARNING: /mnt/clone still mounted"
losetup -j /var/backups/rpi-clone/retropie.img | cut -d: -f1 | xargs -r -n1 losetup -d
rm -f /var/backups/rpi-clone/retropie-*.img   # dated upload links (the image itself is retropie.img)
exit 0
