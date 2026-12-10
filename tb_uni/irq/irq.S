auipc x1, 0              # x1 = 0x1000
addi  x1, x1, 0x40       # x1 = 0x1040
csrw  mtvec, x1          
addi  x2, x0, 8          # x2 = 8
csrw  mie, x2            
csrw  mstatus, x2       
lui   x4, 0x2000         # x4 = 0x0200_0000
addi  x5, x0, 1      
sw    x5, 0(x4)          # msip = 1 
loop:
    j loop               
.org 0x40
handler:                 # 0x1040
    sw   x0, 0(x4)       # msip = 0
    addi x0, x0, 0
    addi x0, x0, 0
    mret                 