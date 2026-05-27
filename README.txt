PONG PROJECT

Luca Volpi  |  2157845  |   luca.volpi@studenti.unipd.it

This project implements a hardware-accelerated Pong-style game on an FPGA, using:

- VGA output (640×480 @ 60 Hz)
- UART serial input (115200 baud, 8N1)
- Physical push-buttons
- Real-time game logic implemented in VHDL

Project Use

to build up the project in TCL terminal on vivado use "source PONG_project.tcl" to build the project with the right dependecies. Make sure to have the right version (in this case VIVAVDO 2018.3).

Input System

1.  FPGA inputs:
	- btn3 → left paddle up
	- btn2 → left paddle down
	- btn1 → right paddle up
	- btn0 → right paddle down


2. PC-controlled:
	- W → left paddle up
	- S → left paddle down
	- I → right paddle up
	- K → right paddle down
	- R → reset game

To use this print "python command_pong.py" on terminal.

Score System

The first team that reaches 4 points wins the game. The score is represented with the led on board:
	- 00 → 0
	- 01 → 1
	- 10 → 2
	- 11 → 3
	- green led → win