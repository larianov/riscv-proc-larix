	.text
    .globl _start
_start:
	li sp, 0x80008000
    call main
halt: 
	j 	halt
