	.text
    .globl _start
_start:
	li sp, 0x80020000
    call main
halt: 
	j 	halt
