addi x1, x0, 120
lui x3, 0x80000
sw x1, 12(x3)
lw x2, 12(x3)

sh x1, 18(x3)
lh x4, 18(x3)

sb x1, 25(x3)
lb x5, 25(x3)

loop: 
    j loop
