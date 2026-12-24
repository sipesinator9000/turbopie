#!/usr/bin/env python3
import re
from datetime import datetime

import dbus
import dbus.mainloop.glib
from gi.repository import GLib

LOG_FILE = "/var/log/bootlogs/bootlog"
NAME_MAP = "/etc/bt-controller-names.conf"

bus = None

def load_names():
    names = {}
    try:
        with open(NAME_MAP) as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                mac, name = line.split("=", 1)
                names[mac.strip().upper()] = name.strip()
    except FileNotFoundError:
        pass
    return names

def mac_from_path(path):
    # /org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF -> AA:BB:CC:DD:EE:FF
    m = re.search(r"dev_([0-9A-Fa-f_]+)$", path)
    return m.group(1).replace("_", ":").upper() if m else None

def bluez_alias(path):
    try:
        props = dbus.Interface(bus.get_object("org.bluez", path),
                               "org.freedesktop.DBus.Properties")
        return str(props.Get("org.bluez.Device1", "Alias"))
    except dbus.DBusException:
        return None

def on_props_changed(interface, changed, invalidated, path=None):
    if "Connected" not in changed:
        return
    mac = mac_from_path(path)
    if not mac:
        return
    label = load_names().get(mac) or bluez_alias(path) or mac
    state = "connected" if changed["Connected"] else "disconnected"
    with open(LOG_FILE, "a") as f:
        f.write(f"{datetime.now():%Y-%m-%d %H:%M:%S}\t{label} ({mac}) {state}\n")

def main():
    global bus
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    bus.add_signal_receiver(
        on_props_changed,
        dbus_interface="org.freedesktop.DBus.Properties",
        signal_name="PropertiesChanged",
        arg0="org.bluez.Device1",
        path_keyword="path",
    )
    GLib.MainLoop().run()

if __name__ == "__main__":
    main()
