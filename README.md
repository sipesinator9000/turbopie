A set of scripts and services for the most badass 3B+ RetroPie build under the sun. 

## Project Description
The motivation behind this project was mainly because I am a retro game enthusiast and I wanted a rock solid emulator console. I use this RetroPie to play NES, SNES, Sega Megadrive, and Gameboy Advance games. The system is built around a Raspberry Pi 3B+, which runs emulators for these consoles very well, and a modified RetroFlag Nespi Case+, which looks cool and helpfully has one latching power button and one N/O momentary reset button to play around with.


## Power Button
When the power button is switched to the ON position, the Pi simply powers on and boots up. For every boot, a bootlog is also created. More on that later.

When the power button is switched to the OFF position, the Pi shuts itself down gracefully. It performs the following actions in this order:
* Sends a text command to the ItsyBitsy microcontroller to make the lights breathe a couple of times and then power off
* Quits whatever emulator core is running
* Kills the `emulationstation` instance that is running
* Copies the running `emulationstation` log to a permanent one in the `logs` directory
* Powers off the controllers

The script uses `pgrep` to listen to processes and make sure that each of the above steps has completed before moving onto the next thing.


## Reset Button
The reset button performs a few functions, detailed below:


## Bootlogs
A systemd service `create_bootlog.service` creates a bootlog with the current date/time and symlinks it to `/var/logs/bootlogs/bootlog`. Lots and lots of things are written to the bootlog, including:
* Boot ID hash
* Time to boot
* Launching or exiting a game
* Connecting or disconnecting a bluetooth controller
* Any function performed by the reset button
* Each step in the boot down process
* If there any issues with the previous boot


## ES Logs
When `emulationstation` is running, it writes events to `{HOME}/.emulationstation/es_log.txt`. The problem with it however is that this log is nuked on shutdown. This makes the logs a bit useless for the purposes of debugging. When the power button is pressed, the function `snapshot_es_log()` copies `es_log.txt` to `/var/log/es-logs` with its own date/time stamp.


## LEDs
I wanted to add some LEDs to the inside of the case because LEDs in computers look cool. I wanted to keep them red to match the red power LED on the front.


## Performance Tuning
The pi has a modest overclock and lots of other things going on. Too many things in fact that I'll need to work on this later.


## systemd tuning
A lot of systemd tuning has been done to get boot times down and make the overall system a bit more lightweight. Boot times average around 11.5 seconds. Boot down times are about 3 seconds.