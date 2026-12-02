# cpu_periph_tb program (RAM at 0x8000_0000). Build: ./build.sh -> hex.hex
#
# Every result is stored to the mailbox MBOX = 0x7FFF_FFFC (unmapped: no memory is written, the
# store is seen on the core's store port); cpu_periph_tb checks that store
# stream in order and reacts to the marker words (pins, rx bytes, irq).
#
# registers: gp = RAM base (MBOX = -4(gp)), tp = UART, t0 = GPIO, t1 = CLINT msip,
#            s0 = CLINT mtimecmp, t2 = CLINT + 0xC000 (mtime = -8(t2)), s1 = "handler ran" flag,
#            t5 / t6 handler only
    .option norvc
    .text
_start:
    j       main

# ---- trap handler, mtvec = 0x8000_0004 ----------------------------------------------------
handler:
    csrr    t5, mcause
    sw      t5, -4(gp)           # report mcause
    andi    t6, t5, 0xF
    addi    t6, t6, -7
    beqz    t6, h_timer             # 7: timer
    addi    t6, t6, 4
    beqz    t6, h_soft              # 3: software
    li      t6, 0x800               # 11: external, wait until the source drops irq (mip.MEIP)
h_ext_wait:
    csrr    t5, mip
    and     t5, t5, t6
    bnez    t5, h_ext_wait
    j       h_done
h_timer:
    li      t5, -1
    sw      t5, 4(s0)               # mtimecmp high = all ones: timer interrupt off
    j       h_done
h_soft:
    sw      zero, 0(t1)             # msip = 0
h_done:
    li      s1, 1
    mret

# ---- main -------------------------------------------------------------------------------
main:
    lui     gp, 0x80000
    lui     tp, 0x10000             # UART 0x1000_0000
    lui     t0, 0x10001             # GPIO 0x1000_1000
    lui     t1, 0x2000              # CLINT msip 0x0200_0000
    lui     s0, 0x2004              # CLINT mtimecmp 0x0200_4000
    lui     t2, 0x200C              # CLINT mtime = 0x0200_BFF8 = -8(t2)

# GPIO
    li      a0, 0x0000FFFF
    sw      a0, 8(t0)               # OE: low half outputs
    li      a0, 0x1234ABCD
    sw      a0, 4(t0)               # OUT
    li      a0, 0x101
    sw      a0, -4(gp)           # M1: tb checks pins, drives pins[31:16] = C3A5
    li      a1, 20
1:  addi    a1, a1, -1
    bnez    a1, 1b
    lw      a0, 0(t0)               # IN   = C3A5ABCD (inputs + outputs read back)
    sw      a0, -4(gp)
    lw      a0, 4(t0)               # OUT  = 1234ABCD
    sw      a0, -4(gp)
    lw      a0, 8(t0)               # OE   = 0000FFFF
    sw      a0, -4(gp)
    li      a0, 0xF0
    sw      a0, 12(t0)              # SET    -> 1234ABFD
    li      a0, 0x0D
    sw      a0, 16(t0)              # CLR    -> 1234ABF0
    li      a0, 0xFF00
    sw      a0, 20(t0)              # TOGGLE -> 123454F0
    lw      a0, 4(t0)
    sw      a0, -4(gp)           # OUT = 123454F0
    li      a0, 0x102
    sw      a0, -4(gp)           # M2: tb checks pins[15:0] = 54F0
    sw      zero, 8(t0)             # OE = 0: all pins released
    li      a0, 0x103
    sw      a0, -4(gp)           # M3: tb checks pins[15:0] = Z

# UART TX
    li      a0, 0x4F
    sb      a0, 0(tp)               # 'O'
    li      a0, 0x4B
    sb      a0, 0(tp)               # 'K'
    li      a0, 0x11223344
    sw      a0, 0(tp)               # sw: byte 0x44
    li      a0, 0x55
    sw      a0, 8(tp)               # other offset: ignored
    li      a0, 0x201
    sw      a0, -4(gp)           # M4: tb sends 31 32 33 on rx

# UART RX: poll, pop, report, echo + 1
    li      a2, 3
rx_loop:
    lw      a0, 4(tp)               # status
    andi    a0, a0, 1               # rx_empty
    bnez    a0, rx_loop
    lbu     a0, 0(tp)               # pop
    sw      a0, -4(gp)
    addi    a0, a0, 1
    sb      a0, 0(tp)               # echo
    addi    a2, a2, -1
    bnez    a2, rx_loop
    lw      a0, 8(tp)               # other offset: last popped byte, no pop
    sw      a0, -4(gp)
    lw      a0, 0(tp)               # pop of the empty FIFO: previous byte
    sw      a0, -4(gp)
    lw      a0, 4(tp)
    andi    a0, a0, 0x11            # rx_empty | rx_fifo_err
    sw      a0, -4(gp)

# CLINT
    lw      a0, -8(t2)              # mtime low, twice: it counts
    lw      a1, -8(t2)
    sltu    a0, a0, a1
    sw      a0, -4(gp)           # 1
    lw      a0, 4(s0)
    sw      a0, -4(gp)           # mtimecmp high after reset = FFFFFFFF
    li      a0, 0x80000004
    csrw    mtvec, a0
    li      a0, 0x80
    csrw    mie, a0                 # MTIE only
    li      s1, 0
    lw      a0, -8(t2)
    addi    a0, a0, 200
    sw      a0, 0(s0)               # mtimecmp low = mtime + 200
    sw      zero, 4(s0)             # mtimecmp high = 0 (mtime high is still 0)
    li      a0, 8
    csrs    mstatus, a0             # MIE = 1
1:  beqz    s1, 1b                  # until the handler ran
    li      a0, 0x301
    sw      a0, -4(gp)           # M5

    li      a0, 0x8
    csrw    mie, a0                 # MSIE only
    li      s1, 0
    li      a0, 1
    sw      a0, 0(t1)               # msip = 1
1:  beqz    s1, 1b
    li      a0, 0x302
    sw      a0, -4(gp)           # M6

# external irq
    li      a0, 0x800
    csrw    mie, a0                 # MEIE only
    li      s1, 0
    li      a0, 0x401
    sw      a0, -4(gp)           # M7: tb raises irq
1:  beqz    s1, 1b
    li      a0, 0x402
    sw      a0, -4(gp)           # M8

    li      a0, 0x7FF
    sw      a0, -4(gp)           # done
halt:
    j       halt
