import serial
import keyboard
import time

ser = serial.Serial('COM4', 115200)
print("press W/S for left paddle, I/K for right paddle, R to reset, Q to quit")

while True:
    mask = 0
    if keyboard.is_pressed('w'): mask |= 0b1000  # bit3 = left up
    if keyboard.is_pressed('s'): mask |= 0b0100  # bit2 = left down
    if keyboard.is_pressed('i'): mask |= 0b0010  # bit1 = right up
    if keyboard.is_pressed('k'): mask |= 0b0001  # bit0 = right down
    if keyboard.is_pressed('r'): mask  = 0xFF    # reset command
    if keyboard.is_pressed('q'): break           # quit
    
    ser.write(bytes([mask]))
    time.sleep(0.01)  # send every 10ms