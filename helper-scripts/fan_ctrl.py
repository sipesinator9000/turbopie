# Temp thresholds (°C)
minTEMP = 15
midTEMP = 50
maxTEMP = 70

HYSTERESIS = 3   # deadband when stepping down
POLL = 5         # seconds between temp reads

# GPIO 17 default Fan ON/OFF Signal
fanGPIO = 17

import RPi.GPIO as GPIO
import time
import signal, sys

GPIO.setmode(GPIO.BCM)
GPIO.setup(fanGPIO, GPIO.OUT)

fan = GPIO.PWM(fanGPIO, 50)    # PWM freq

# (threshold, duty cycle), highest first
levels = [(maxTEMP, 100), (midTEMP, 75), (minTEMP, 40)]

# Get CPU Temperature (°C) straight from the kernel
def getCPUtemp():
    with open('/sys/class/thermal/thermal_zone0/temp') as f:
        return int(f.read()) // 1000   # millidegrees → °C

def targetDuty(temp, current):
    for thresh, duty in levels:
        limit = thresh - HYSTERESIS if current >= duty else thresh
        if temp >= limit:
            return duty
    return 0  # off below minTEMP - HYSTERESIS

def shutdown(signum=None, frame=None):
    fan.ChangeDutyCycle(0)
    fan.stop()
    GPIO.setup(fanGPIO, GPIO.OUT)
    GPIO.output(fanGPIO, GPIO.LOW)   # hold low; no GPIO.cleanup()
    sys.exit(0)

signal.signal(signal.SIGTERM, shutdown)

# Main
fan.start(0)
duty = 0
try:
    while True:
        cpuTemp = getCPUtemp()
        new = targetDuty(cpuTemp, duty)
        if new != duty:
            fan.ChangeDutyCycle(new)
            duty = new
        time.sleep(POLL)
except KeyboardInterrupt:
    shutdown()
