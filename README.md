# Turbopie
A RetroPie systems integration project.

## Context
The motivation behind this project was mainly my affinity for both retro gaming and systems integration. I built my first RetroPie about eight years ago using a 3B and have built several more since then. In my opinion, RetroPie is an outstanding project that requires a systems integration approach in order to do the project justice. In other words, I wanted to make a RetroPie *properly*.

I use this RetroPie to play NES, SNES, Sega Megadrive, and Gameboy Advance games. The goal was to make a system that plays games as faithfully as reasonably possible whilst also having many of the conveniences that one would enjoy in a modern console.

The system is built around a Raspberry Pi 3B+, which in my opinion strikes the perfect balance between cost and performance. It is built into a modified RetroFlag Nespi Case+, which looks cool and helpfully has one latching power button and one N/O momentary reset button to play around with. The only real modification I've done to it is to cut some of the material out of the inside of the lid to create quite a bit of ventilation.

Other hardware includes a descrete TP-Link bluetooth receiver, a nice heatsink and fan, a software-controlled PWM fan controller from MiniMods, and a microcontroller running some Neopixels inside the case. I've also added an RTC module so that game cartridges which originally included an RTC in them behave properly. This is particularly important for time-based functions in games like Pokémon Emerald for berry growth.


## Power Button
When the power button is switched to the ON position, the Pi of course powers on and boots up. A bootlog is also created using a systemd service. More on that below. The microcontroller running the LEDs is also mounted as a serial device so that text commands can be issued to it by other scripts.

When the power button is switched to the OFF position, the Pi shuts itself down gracefully. It performs the following actions in this order:
* Sends a text command to the microcontroller to make the LEDs animate during the shutdown process
* Quits whatever emulator core is running
* Kills the `emulationstation` instance that is running and waits for the process to end
* Copies the running `emulationstation` log to a separate file in the `logs` directory
* Powers off the controllers by quitting the bluetooth service
* Issues the shutdown command

The script uses `pgrep` to listen to processes and make sure that each of the above steps has completed before moving onto the next thing.

The reason why I have a separate step in there to quit the emulator core is to save me from myself - When playing a game like Pokémon where I 'save the game', this is written to memory, and not actually written to the `.srm` save file until the emulator core exits. I would often find myself save the game in Pokémon Emerald, then shut off the system, only to find my progress completely erased the next time I played it. By adding the step to quit the emulator core first, I ensure that the `.srm` file is written to even if I forget to exit the game before I press the power button.


## Reset Button
The reset button performs a few functions, detailed below. For each second the button is held, the power LED on the front of the case blinks once.

| Button Press   | Function                 |
| -------------- | ------------------------ |
| 0-1 sec        | Restart bluetooth        |
| 1-2 sec        | Quit the current game    |
| 2-3 sec        | Restart emulationstation |
| 3-4 sec        | Reboot system            |
| 4-5 sec        | Nothing                  |
| 5-10 sec       | Start or stop backup     |


## Bootlogs
A systemd service called `create_bootlog.service` creates a bootlog with the current date/time and symlinks it to `/var/logs/bootlogs/bootlog` so that other things can write events to it easily. I initially did this to make debugging a little easier, but I think at this point I should be calling it something other than a bootlog. Whatever. Many things are written to the bootlog, including:
* Boot ID
* The kernel
* RTC clock sync
* Time to boot
* Launching or exiting a game
* Connecting or disconnecting a bluetooth controller
* Any function performed by the reset button
* Backup starting, finishing, or being aborted, as well as the file name
* Each step in the shutdowndown process
* Whether or not there were any issues with that boot
* The name of the ES log(s) which correspond to that boot

Example of a bootlog:
```
============= 2026-12-05 23:49:59 +0000 =============

kernel  : Linux 6.12.115+rpt-rpi-v8 aarch64

Boot ID: 058b4a13-44ea-41e1-bb01-f20d8c5e7a74

Startup finished in 4.511s (kernel) + 9.076s (userspace) = 13.587s 
multi-user.target reached after 8.973s in userspace.

====================== Events =======================

2026-12-05 23:50:09     8Bitdo SN30 Pro (E4:17:D8:39:70:25) connected
2026-12-05 23:50:22     Reset button held for 5 seconds. Starting backup...
2026-12-05 23:50:23     Backup started (rpi-clone to image, then upload to argonpi).
2026-12-05 23:51:12     rpi-clone finished in 0 min. Uploading...
2026-12-05 23:51:58     lr-mgba launched with goodboy.gba
2026-12-05 23:57:20     Backup made: argonpi:/home/alex/backups/retropie/retropie-2026-12-05_23-50.img (took 6 min).
2026-12-05 23:57:20     Logs copied to argonpi:/home/alex/backups/retropie/logs/ (bootlogs, es-logs).
2026-12-06 00:35:56     lr-mgba exited (goodboy.gba)
2026-12-06 00:37:32     lr-mgba launched with goodboy.gba
2026-12-06 00:38:01     lr-mgba exited (goodboy.gba)
2026-12-06 00:38:08     Restarting bluetooth...
2026-12-06 00:38:08     bluetooth service restarted (exit code 0)
2026-12-06 00:38:13     No running emulator to quit.

===================== Shutdown ======================

2026-12-06 00:38:19     Power button pressed.
2026-12-06 00:38:19     No running emulator to quit.
2026-12-06 00:38:19     Killing emulationstation...
2026-12-06 00:38:20     emulationstation exited successfully.
2026-12-06 00:38:20     Saved es-log to /var/log/es-logs/es-log_2026-12-06_00-38-20.log
2026-12-06 00:38:20     Disconnecting controllers...
2026-12-06 00:38:20     Controllers disconnected
2026-12-06 00:38:20     Running shutdown command...
2026-12-06 00:38:21     Clean shutdown (up 48 minutes)
```


## ES Logs
When `emulationstation` is running, it writes events to `~/.emulationstation/es_log.txt`. The problem with this however is that this log is nuked when the machine is shut down, which makes the log a bit useless if anything goes wrong and you need to reboot and debug. When the power button is pressed, the function `snapshot_es_log()` in `buttons.py` copies `es_log.txt` to `/var/log/es-logs` with its own date/time stamp.


## System backups
When the reset button is held for more than 5 seconds, a backup service is triggered. This runs [Jeff Geerling's fork](https://github.com/geerlingguy/rpi-clone) of `rpi-clone` and then rsyncs the resulting disk image to a Raspberry Pi 5 that I use for tinkering. I just did this because I could, and I don't trust microSD cards as far as I can throw them. The backup runs as a daemon and doesn't really affect system performance when running a game. A backup can be cancelled by holding down the reset button for another 5 seconds.

In addition to rsyncing the disk image to my dev raspberry pi, the most recent bootlogs and es-logs are copied over to it for further debugging. Only the most recent 3 logs are kept on the retropie itself.


## LEDs
I wanted to add some LEDs to the inside of the case because LEDs in computers look cool. I also felt compelled to keep them red to match the red power LED on the front.

The microcontroller I chose for this is an Adafruit Trinket M0, and the addressable LEDs are a stick of 8 Adafruit Neopixels. Again, a balance between cost and function. The Trinket M0 is also designed to work with CircuitPython, which I prefer over something like Arduino C.

When the pi is first powered on, it delivers power to the USB ports and powering on the Trinket pretty much immediately. The LEDs breathe in and out for roughly the amount of time it takes for the pi to boot into the RetroPie front end. LED brightness is also gamma-corrected with a bit of dwell time at the top of the fade so the breathing looks a bit more organic.

When the power button is switched to the OFF position, a text command is issued to the microcontroller which causes the LEDs to breathe just a couple of times before fading out during the system shutdown.
The Trinket is mounted to the pi on boot with `mnt-trinket.automount` and the mount point is symlinked to `~/trinket`.


## Fan controller
The cooler that I'm using just has a normal dumb 5V fan. In order to control the speed, I installed a software-controlled PWM fan controller board in between the NesPi case daughterboard and the fan, with the PWM wire connected to GPIO17. GPIO18 was also an option for this, which on paper has the potential to reduce jitter given that it would enable me to use hardware PWM, however by using GPIO17 I'm able to do some more fine-tuning in software. The jitter might be a problem if the pin was driving LEDs, but given that it is driving a fan which has momentum, jitter is pretty inconsequential.

The fan controller board is made by [MiniMods](https://mini-mods.com/product/retroflag-nespi-fan-control/) and is now discontinued. The fan is controlled by `fan_ctrl.py`. The fan is kept at a constant 40% duty cycle to keep the noise very low, but it is capable of throttling up to 100% duty cycle in the event of thermal runaway.

Temperatures tend to remain in the mid-40s during normal gameplay, rarely exceeding 47C even under heavy loads.

I also had to get rid of the GPIO cleanup step I previously had at the end of `fan_ctrl.py` because it would stop pulling a pin low, which mean that when `fan_ctrl.service` would exit on shutdown, the fan would throttle up right before the system powered off. By leaving out the GPIO cleanup, the fan remains at the nominal speed until the pi is powered off.


## systemd tuning
A lot of systemd services have been disabled to get boot times down and make the system a bit more lightweight overall. Boot times into emulationstation average around 11-12 seconds. Shutdown times are about 3 seconds.

The systemd services that I disabled and masked are as follows:
```
apt-daily.timer
apt-daily-upgrade.timer
fstrim.timer
e2scrub_all.timer
rpi-eeprom-update.service
triggerhappy.socket
blueman-mechanism.service
dphys-swapfile.service
man-db.timer
avahi-daemon
rpcbind
nfs-client.target
ModemManager.service
triggerhappy.service
hciuart.service
keyboard-setup.service
NetworkManager-wait-online.service
e2scrub_reap.service
```


## Make dmesg shut up
I've tweaked a few things to make sure the screen is blank when the system boots by editing `/boot/firmware/cmdline.txt`.


## Performance Tuning
The pi has lots of other things going on to optimise performance. Too many things in fact that I'll need to work on this bit later.

* A modest overclock to 1450Mhz. I didn't go overboard with this to ensure system stability. Throttle mode is set to Performance. Because emulationstation and the emulator cores are CPU-bound, making changes to the RAM timings or clock speeds offers no performance gains, so I left all of that alone. GPU overclocking is also a bit pointless and only offers stability issues. The overclock block from the boot config is pasted below.
* Wifi forced to 5Ghz only. I did this for three reasons:
    * My router is a bit too clever for its own good and kept switching the pi between the 2.4Ghz network and the 5Ghz network, which would disrupt my ssh connection all the time. This got old very quickly.
    * I realised that the 2.4Ghz network fights for bandwidth with the bluetooth module, which in turn created bluetooth instability. This was also the motivation for using the descrete bluetooth reciever.
    * The giant heatsink sits on top of the wifi chip and reduces the connection quality a bit.
* CPU governer is set to `Performance` because I don't like seeing dropped frames whilst the pi figures out that it needs to throttle up the CPU.


### Overclock Profile
```
#### --- Overclock Profile --- ####

# -- CPU -- #
arm_freq=1450         # CPU clock speed    # Stock=1400
over_voltage=3        # CPU overvoltage    # Stock=0
force_turbo=0         # Forces max CPU clock all the time
temp_soft_limit=70    # Stops CPU dropping to 1200 MHz at 60°C

# -- GPU -- #
#gpu_freq=            # core,h264,isp,v3d  # Stock=300
#core_freq=           # VPU Core           # Stock=400 absolutely do not mess with this plz
#h264_freq=           # Video Decoder      # Stock=
#isp_freq=            # Image Pipeline     # Stock=
#v3d_freq=            # 3D Block           # Stock=

# -- RAM -- #
#sdram_freq=500             # Stock=500
#sdram_over_voltage=0       # Stock=0
#sdram_schmoo=0x02000020    # Memory timings. Nerd stuff.
```