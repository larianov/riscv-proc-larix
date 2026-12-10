    auipc x1, 0          # 0x1000
    jalr  x0, 24(x1)     # 0x1004 -> 0x1018
    addi  x6, x0, 1      # 0x1008  
    addi  x6, x0, 2      # 0x100C
    addi  x6, x0, 3      # 0x1010
    addi  x6, x0, 4      # 0x1014
loop:                    # 0x1018
    j     loop
