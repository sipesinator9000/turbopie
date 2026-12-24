#!/usr/bin/env python3
import gpiod
import os
import shutil
import signal
import subprocess
import time
import traceback
from threading import Thread

# ---------------------------------------------------------------- CONFIG
powerPin   = 3
resetPin   = 2
ledPin     = 14
powerenPin = 4

USER        = "alex"
HOME        = f"/home/{USER}"
BOOTLOG     = f"/var/log/bootlogs/bootlog"
ES_LOG      = f"{HOME}/.emulationstation/es_log.txt"
ES_LOG_DIR  = f"/var/log/es-logs"
ES_BINARY   = "/opt/retropie/supplementary/emulationstation/emulationstation"
EMU_PATTERN = "^/opt/retropie/emulators/"
DEBOUNCE    = 0.05
TRINKET = "/dev/serial/by-id/usb-Adafruit_Industries_LLC_Trinket_M0_66118AC2434C585020312E32071D19FF-if02"

# ---------------------------------------------------------------- GPIO
# All GPIO goes through libgpiod: event_wait() sleeps in the kernel until an
# edge arrives. RPi.GPIO here is the rpi-lgpio shim, whose wait_for_edge() polls
# ~1750 times a second, and lgpio wakes 50 times a second once the chip is open.
buttons = {}
outputs = {}   # keep references: a released line is free for others to claim

def init():
    chip = gpiod.Chip("gpiochip0")
    for pin in (ledPin, powerenPin):
        line = chip.get_line(pin)
        # Bias off, as RPi.GPIO did: POWER_EN must float at halt so the case cuts power
        line.request(consumer="alex-buttons", type=gpiod.LINE_REQ_DIR_OUT, default_val=1,
                     flags=gpiod.LINE_REQ_FLAG_BIAS_DISABLE)
        outputs[pin] = line
    for pin in (powerPin, resetPin):
        line = chip.get_line(pin)
        line.request(consumer="alex-buttons", type=gpiod.LINE_REQ_EV_FALLING_EDGE,
                     flags=gpiod.LINE_REQ_FLAG_BIAS_PULL_UP)
        buttons[pin] = line

def pressed(pin):
    return buttons[pin].get_value() == 0

def wait_for_press(pin):
    line = buttons[pin]
    while not line.event_wait(sec=3600):
        pass
    line.event_read()

def drain_events(pin):
    # Discard edges queued by contact bounce while the button was being handled
    line = buttons[pin]
    while line.event_wait(nsec=1_000_000):
        line.event_read()

class blink:
    def __init__(self, on, off):
        self.on, self.off = on, off

    def __call__(self, times):
        led = outputs[ledPin]
        for _ in range(times):
            led.set_value(1)
            time.sleep(self.on)
            led.set_value(0)
            time.sleep(self.off)
        led.set_value(1)

blink.fast = blink(0.07, 0.15)
blink.slow = blink(0.20, 0.25)

# ---------------------------------------------------------------- LOGGING
def append_to_bootlog(text):
    write_bootlog(f"{time.strftime('%F %T')}\t{text}\n")

def bootlog_header(title):
    write_bootlog(f"\n{f' {title} ':=^53}\n\n")

def write_bootlog(line):
    try:
        with open(BOOTLOG, "a") as f:
            f.write(line)
    except OSError:
        pass

# ---------------------------------------------------------------- PROCESS HELPERS

def run(*cmd):
    return subprocess.call(cmd, stdout=subprocess.DEVNULL)

def find_pids(pattern, user=None):
    cmd = ["pgrep", "-f", pattern]
    if user:
        cmd[1:1] = ["-u", user]
    result = subprocess.run(cmd, capture_output=True, text=True)
    return {int(pid) for pid in result.stdout.split()}

def emulator_pids():
    return find_pids(EMU_PATTERN)

def signal_pids(pids, sig):
    for pid in pids:
        try:
            os.kill(pid, sig)
        except ProcessLookupError:
            pass  # already gone

def fmt_pids(pids):
    return ", ".join(map(str, sorted(pids)))

def wait_for_exit(finder, timeout, pids=None, tick=None):
    tick = tick or (lambda: time.sleep(0.25))
    deadline = time.time() + timeout
    check = (lambda: finder()) if pids is None else (lambda: pids & finder())
    remaining = check()
    while remaining and time.time() < deadline:
        tick()
        remaining = check()
    return remaining

def es_binary_pids():
    return find_pids(f"^{ES_BINARY}( |$)", user=USER)

def wait_for_es_restart(old_pids, timeout=15.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        pids = es_binary_pids() - old_pids
        if pids:
            return True, f"PID {fmt_pids(pids)}"
        blink.slow(1)
    return False, f"not running after {timeout:.0f}s"

def wait_for_es_exit(timeout=10.0, min_blinks=2):
    start = time.time()
    blink.fast(min_blinks)
    remaining = wait_for_exit(es_binary_pids, max(0, timeout - (time.time() - start)),
                              tick=lambda: blink.fast(1))
    if remaining:
        append_to_bootlog(f"emulationstation still running after {timeout:.0f}s.")
    else:
        append_to_bootlog("emulationstation exited successfully.")
    return not remaining

# ---------------------------------------------------------------- ACTIONS

def snapshot_es_log():
    if not os.path.isfile(ES_LOG):
        append_to_bootlog("No emulationstation log found. Oh well.")
        return
    os.makedirs(ES_LOG_DIR, exist_ok=True)
    dst = f"{ES_LOG_DIR}/es-log_{time.strftime('%F_%H-%M-%S')}.log"
    shutil.copy2(ES_LOG, dst)
    append_to_bootlog(f"Saved es-log to {dst}")

def quit_game(timeout=5.0):
    pids = emulator_pids()
    if not pids:
        append_to_bootlog("No running emulator to quit.")
        return True

    append_to_bootlog(f"Quitting emulator (PID {fmt_pids(pids)})...")
    signal_pids(pids, signal.SIGTERM)
    remaining = wait_for_exit(emulator_pids, timeout, pids)

    if not remaining:
        append_to_bootlog("Emulator exited cleanly.")
        blink.fast(2)
        return True

    append_to_bootlog(f"Emulator still running after {timeout:.0f}s, force killing it.")
    signal_pids(remaining, signal.SIGKILL)
    remaining = wait_for_exit(emulator_pids, 2.0, remaining)

    if remaining:
        append_to_bootlog(f"Failed to kill emulator (PID {fmt_pids(remaining)}).")
        return False
    append_to_bootlog("Emulator force-killed.")
    blink.fast(2)
    return True

# Signal only the real ES binary. Its RetroPie wrapper scripts are also named
# "emulationstation", and killing them takes ES off tty1.
def kill_es(min_blinks=2):
    append_to_bootlog("Killing emulationstation...")
    signal_pids(es_binary_pids(), signal.SIGTERM)
    if not wait_for_es_exit(timeout=10.0, min_blinks=min_blinks):
        signal_pids(es_binary_pids(), signal.SIGKILL)
        append_to_bootlog("emulationstation force killed.")
        wait_for_es_exit(timeout=1.0)

# RetroPie's emulationstation.sh relaunches ES on tty1 when /tmp/es-restart
# exists. Create it as USER: the wrapper runs as USER and must be able to delete it.
def restart_es():
    append_to_bootlog("Reset button pressed. Restarting emulationstation...")
    old_pids = es_binary_pids()
    if not old_pids:
        append_to_bootlog("emulationstation is not running, nothing to restart.")
        return
    run("runuser", "-u", USER, "--", "touch", "/tmp/es-restart")
    signal_pids(old_pids, signal.SIGTERM)
    ok, detail = wait_for_es_restart(old_pids)
    if ok:
        append_to_bootlog(f"emulationstation restarted successfully ({detail}).")
    else:
        append_to_bootlog(f"WARNING: emulationstation failed to restart ({detail}).")

def disconnect_controllers():
    append_to_bootlog("Disconnecting controllers...")
    run("bluetoothctl", "power", "off")
    append_to_bootlog("Controllers disconnected")

def lights_animate():
    try:
        with open(TRINKET, "w") as f:
            f.write("lights\n")
    except OSError as e:
        append_to_bootlog(f"Trinket not reachable: {e}")

def restart_bluetooth():
    append_to_bootlog("Restarting bluetooth...")
    rc = run("systemctl", "restart", "bluetooth")
    append_to_bootlog(f"bluetooth service restarted (exit code {rc})")
    blink.slow(2)

# A failing step is logged and skipped so the power-off itself still happens.
def run_steps(steps, pause):
    for step in steps:
        try:
            step()
        except Exception:
            append_to_bootlog(f"ERROR in {step.__name__}:\n{traceback.format_exc()}")
        time.sleep(pause)

# systemd stops bluetooth itself during shutdown, so it isn't stopped here.
def shutdown():
    bootlog_header("Shutdown")
    append_to_bootlog("Power button pressed.")
    run_steps((lights_animate, quit_game, kill_es, snapshot_es_log, disconnect_controllers), 0.1)
    append_to_bootlog("Running shutdown command...")
    run("shutdown", "-h", "now")

def reboot():
    bootlog_header("Reboot")
    append_to_bootlog("Reset button held for 3 seconds")
    run_steps((lights_animate, quit_game, snapshot_es_log, kill_es), 0.2)
    append_to_bootlog("Running reboot command...")
    blink.fast(2)
    run("reboot")

# alex-backup.service (backup.sh) rpi-clones the SD card into an image and rsyncs it
# to argonpi. Holding reset for 5 s starts it, or cancels it if one is running.
# LED: 2 slow blinks = started, 4 Hz flashing while it runs (or waits to start), then
# 3 slow blinks = success, 10 fast blinks = failed or never started, one long off = cancelled.
BACKUP_UNIT = "alex-backup.service"
BACKUP_RUNNING = ("activating", "active", "deactivating")
backup_cancelled = False

blink.backup = blink(0.125, 0.125)   # 4 Hz
blink.cancelled = blink(0.05, 1.0)

def unit_prop(prop):
    result = subprocess.run(["systemctl", "show", "-P", prop, BACKUP_UNIT],
                            capture_output=True, text=True)
    return result.stdout.strip()

# "running", "queued" or "stopped". A queued start job (e.g. waiting for
# network-online.target) leaves the unit "inactive" or "failed" until it runs.
def backup_state():
    if unit_prop("ActiveState") in BACKUP_RUNNING:
        return "running"
    return "queued" if unit_prop("Job") else "stopped"

def backup_running():
    return backup_state() != "stopped"

def watch_backup(previous_run):
    # Check the unit every 2 s (8 flashes); pause flashing while reset is held so the
    # once-a-second hold count stays readable.
    started = False
    while (state := backup_state()) != "stopped":
        started = started or state == "running"
        for _ in range(8):
            if pressed(resetPin):
                time.sleep(0.25)
            else:
                blink.backup(1)
    # Result belongs to the previous run until this one starts, and an unloaded unit
    # reads "success". A run too short to be seen running is caught by its
    # InvocationID: each run gets a new one, and a failed unit stays loaded with it.
    started = started or unit_prop("InvocationID") not in ("", previous_run)
    if backup_cancelled:
        blink.cancelled(1)
    elif not started:
        append_to_bootlog("Backup FAILED: alex-backup.service did not start (see journalctl -u alex-backup).")
        blink.fast(10)
    elif unit_prop("Result") == "success":
        blink.slow(3)
    else:
        blink.fast(10)

def backup_button():
    global backup_cancelled
    if backup_running():
        append_to_bootlog("Reset button held for 5 seconds during a backup. Cancelling backup...")
        backup_cancelled = True
        run("systemctl", "stop", "--no-block", BACKUP_UNIT)   # backup.sh logs when it has stopped
        return
    append_to_bootlog("Reset button held for 5 seconds. Starting backup...")
    backup_cancelled = False
    previous_run = unit_prop("InvocationID")
    run("systemctl", "start", "--no-block", BACKUP_UNIT)
    blink.slow(2)
    Thread(target=watch_backup, args=(previous_run,), daemon=True).start()

# ---------------------------------------------------------------- BUTTONS
RESET_ACTIONS = [
    (DEBOUNCE,  1.0, restart_bluetooth),    # Pressed
    (1.0,       2.0, quit_game),            # Held 1s
    (2.0,       3.0, restart_es),           # Held 2s
    (3.0,       4.0, backup_button),        # Held 3s
    (4.0,       5.0, reboot),               # Held 5s: start or cancel backup (4-5 s is a gap)
]

# Released only once the pin has read high for DEBOUNCE, so a single bounce
# mid-hold doesn't end the hold early.
def measure_hold(pin):
    start = time.time()
    released_at = None
    seconds_shown = 0
    while True:
        now = time.time()
        if pressed(pin):
            released_at = None
            elapsed = now - start
            if int(elapsed) > seconds_shown:
                seconds_shown = int(elapsed)
                blink.fast(1)
        elif released_at is None:
            released_at = now
        elif now - released_at >= DEBOUNCE:
            return released_at - start
        time.sleep(0.02)

def handle_reset_hold(held):
    for low, high, action in RESET_ACTIONS:
        if low <= held < high:
            try:
                action()
            except Exception:
                append_to_bootlog(f"ERROR in {getattr(action, '__name__', action)}:\n{traceback.format_exc()}")
                blink.slow(3)
            return
    append_to_bootlog(f"Reset button press of {held:.2f}s ignored.")

def reset():
    while True:
        wait_for_press(resetPin)
        if pressed(resetPin):
            handle_reset_hold(measure_hold(resetPin))
        drain_events(resetPin)

def poweroff():
    while True:
        wait_for_press(powerPin)
        time.sleep(0.3)  # debounce
        if pressed(powerPin):
            shutdown()
            return
        drain_events(powerPin)

# ---------------------------------------------------------------- MAIN
if __name__ == "__main__":
    init()
    reset_thread = Thread(target=reset, daemon=True)
    reset_thread.start()
    poweroff()
    reset_thread.join()
