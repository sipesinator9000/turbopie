A set of scripts and services for the most badass 3B+ RetroPie build under the sun. 

## Project Description
The motivation behind this project was mainly because I am a retro game enthusiast and I wanted a rock solid emulator console to play games on. I use this RetroPie to play NES, SNES, Sega Megadrive, and Gameboy Advance games.
The system is built around a Raspberry Pi 3B+, which runs emulators for these consoles very well, and a modified RetroFlag Nespi Case+, which looks cool and helpfully has one latching power button and one N/O momentary reset button to play around with.
I've also added some other hardware, including a descrete TP-Link bluetooth receiver, a nice cooler, a software-controlled PWM fan controller (this runs at a constant low speed to stay quiet, although it is capable of throttling up in the event of thermal runaway), and a microcontroller controlling some addressable LEDs. I've also recently added an RTC module so that games which included an RTC in them behave properly. This is particularly important for time-based functions in games like Pokémon Emerald for berry growth.


## Power Button
When the power button is switched to the ON position, the Pi simply powers on and boots up. When the system boots up, a bootlog is also created using a systemd service. More on that later.

When the power button is switched to the OFF position, the Pi shuts itself down gracefully. It performs the following actions in this order:
* Sends a text command to the ItsyBitsy microcontroller to make the lights breathe a couple of times and then power off
* Quits whatever emulator core is running
* Kills the `emulationstation` instance that is running
* Copies the running `emulationstation` log to a permanent one in the `logs` directory
* Powers off the controllers

The script uses `pgrep` to listen to processes and make sure that each of the above steps has completed before moving onto the next thing.


## Reset Button
The reset button performs a few functions, detailed below:

| Button Press   | Function                 |
| -------------- | ------------------------ |
| 0-1 sec        | Restart bluetooth        |
| 1-2 sec        | Quit the current game    |
| 2-3 sec        | Restart emulationstation |
| 3-4 sec        | Reboot system            |
| 5-10 sec       | Start or stop backup     |


## Bootlogs
A systemd service `create_bootlog.service` creates a bootlog with the current date/time and symlinks it to `/var/logs/bootlogs/bootlog`. I created this bootlog service and integrated it into lots of other functions in the RetroPie for debugging purposes. Many things are written to the bootlog, including:
* Boot ID hash
* Some basic system information like clock speed
* RTC clock sync
* Time to boot
* Launching or exiting a game
* Connecting or disconnecting a bluetooth controller
* Any function performed by the reset button
* Backup starting, finishing, or being aborted, as well as the file name
* Each step in the boot down process
* Whether or not there were any issues with that boot
* The name of the ES log(s) which correspond to that boot


## ES Logs
When `emulationstation` is running, it writes events to `{HOME}/.emulationstation/es_log.txt`. The problem with this however is that this log is nuked when the machine is shut down, which makes the logs a bit useless for the purposes of debugging. When the power button is pressed, the function `snapshot_es_log()` copies `es_log.txt` to `/var/log/es-logs` with its own date/time stamp.


## System backups
When the reset button is held for more than 5 seconds, a backup service is triggered. This runs Jeff Geerling's fork of `rpi-clone` and then rsyncs the resulting disk image to a Raspberry Pi 5 that I use for tinkering. I just did this because I could, and I don't trust microSD cards as far as I can throw them. The backup runs as a daemon and doesn't really affect system performance when running a game.


## LEDs
I wanted to add some LEDs to the inside of the case because LEDs in computers look cool. I wanted to keep them red to match the red power LED on the front.


## systemd tuning
A lot of systemd tuning has been done to get boot times down and make the overall system a bit more lightweight. Boot times average around 11.5 seconds. Boot down times are about 3 seconds.


## Performance Tuning
The pi has lots of other things going on. Too many things in fact that I'll need to work on this bit later.

* A modest overclock to 1450Mhz. I didn't go overboard with this to ensure system stability. Throttle mode is set to Performance.
* Wifi forced to 5Ghz only. I did this for three reasons:
    * My router is a bit too clever for its own good and kept switching the pi between the 2.4Ghz network and the 5Ghz network, which would disrupt my ssh connection all the time. This got old very quickly.
    * I realised that the 2.4Ghz network fights for bandwidth with the bluetooth module, which created bluetooth instability. This was also the motivation for using the descrete bluetooth reciever.
    * The giant heatsink sits on top of the wifi chip and reduces the connection quality a bit.