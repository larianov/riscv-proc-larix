addi x1, x0, 19 #n = 20
add x2, x0, x0 #a = 0
add x3, x0, 1 #b = 1
loop:
    add x4, x2, x3 #t = a+b
    add x2, x0, x3 #a=b
    add x3, x0, x4 #b=t
    addi x1, x1, -1#n=n-1
    bne x1, x0, loop
end:
    beq x0, x0, end