--------------------------------------------------------------------------------
-- cpu_boot_tb : whole-cpu testbench (pipelined core): boot ROM -> RAM program, memory map,
--               reset mid-run
--
-- Spec: README "Boot and memory map", top-level ports, "Supported instructions".
--   F1 reset: PC = 0x0000_1000; boot.hex runs lui x5,0x80000 ; jalr x0,0(x5) -> 0x8000_0000
--   F2 instructions come from the boot ROM at 0x1000 and from RAM at 0x8000_0000. The RAM has
--      no init file: the testbench writes hex.hex into it during reset through the cpu's own
--      store path (core rez / WD / WE forced -> MMIO -> WE3M_1 -> unifiedmem), as a loader would
--   F3 loads read the ROM through the data port; RAM stores/loads with byte lanes merge
--      correctly (sw, then sb and sh into the same word); misaligned lh reads 0
--   F4 a store to the ROM range is dropped: ROM unchanged, and the RAM word it aliases
--      (byte address / 4 mod 16384, the RAM size in cpu.vhd: 0x8000_1000 for 0x1000) is not
--      clobbered (the testbench preloads it with a sentinel)
--   F5 the program reaches the halt loop at 0x8000_0080 and stays there (no register writes)
--   F6 reset in the middle of a run (in the halt loop and in the middle of the program)
--      restarts the boot sequence and the program
--
-- hex.hex (RAM, 0x8000_0000; assembled with llvm-mc -triple=riscv32 -mattr=-c,-relax):
--   00 lui x6,0x1          x6  = 0x1000            34 sb  x9,0x105(x8)    lane 1 = 0x23
--   04 lw  x7,0(x6)        x7  = ROM[0] 800002B7   38 sh  x9,0x106(x8)    lanes 3..2 = 0x0123
--   08 lui x8,0x80000      x8  = 0x8000_0000       3C lw  x15,0x104(x8)   x15 = 012323FF
--   0C addi x9,x0,0x123    x9  = 0x123             40 lbu x16,0x105(x8)   x16 = 0x23
--   10 sw  x9,0x100(x8)                            44 lh  x17,0x107(x8)   misaligned: x17 = 0
--   14 lw  x10,0x100(x8)   x10 = 0x123             48 lb  x18,0x104(x8)   x18 = FFFFFFFF
--   18 sw  x9,0(x6)        store to ROM: dropped   4C..7C add x0,xN,x0    N = 5..17: xN on RezOUT
--   1C lw  x11,0(x6)       x11 = 800002B7          80 beq x0,x0,0         halt at 0x8000_0080
--   20 lui x19,0x80001     x19 = 0x8000_1000 (RAM word 1024 = alias of 0x1000)
--   24 lw  x13,0(x19)      x13 = sentinel, not clobbered by the store to ROM
--   28 auipc x12,0         x12 = 0x8000_0028
--   2C addi x14,x0,-1 ; 30 sw x14,0x104(x8)
-- Checking: the register writes the program must make, in program order (from the listing
-- above, not from the RTL), compared with the register file write port. The cpu has no retire
-- port, so the write port and the PC are read with VHDL-2008 external names (white-box, read
-- only; PC = fetch-stage PC, the memories are synchronous). No timing is assumed (pipeline latency, stalls and flushes are free); a missing,
-- extra, duplicated or wrong write fails, and so does a run that does not finish in time.
-- Not checked: RezOUT (M-stage ALU result, no architectural meaning in a pipeline) and Illegal
-- (decode-stage flag, also set for pipeline bubbles; see controlblock_tb).
-- E1 wrong register write prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.tb_pkg.all;

entity cpu_boot_tb is
    generic(
        G_INJECT : boolean := true
    );
end entity cpu_boot_tb;

architecture sim of cpu_boot_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    constant C_PERIOD : time := 10 ns;
    constant C_TCO    : time := 1 ns;
    constant C_MAX_CYCLES : positive := 300;     -- 35 instructions: generous bound for a deadlock
    constant SENTINEL     : std_logic_vector(31 downto 0) := x"5E471E1D";   -- RAM word 1024

    type wr_t is record
        rd  : natural;
        val : word_t;
    end record;
    type wr_array is array (natural range <>) of wr_t;
    constant WRITES : wr_array := (
        (5,  x"80000000"),   -- boot: lui x5, 0x80000         (jalr x0 writes nothing)
        (6,  x"00001000"),   -- lui x6, 0x1
        (7,  x"800002B7"),   -- lw x7, 0(x6): ROM word 0 through the data port
        (8,  x"80000000"),   -- lui x8, 0x80000
        (9,  x"00000123"),   -- addi x9, x0, 0x123
        (10, x"00000123"),   -- lw x10 after sw: RAM store/load
        (11, x"800002B7"),   -- lw x11: ROM unchanged after the store to ROM
        (19, x"80001000"),   -- lui x19, 0x80001
        (13, SENTINEL),      -- lw x13: RAM word 1024 (alias of 0x1000) not clobbered
        (12, x"80000028"),   -- auipc x12, 0 in RAM
        (14, x"FFFFFFFF"),   -- addi x14, x0, -1
        (15, x"012323FF"),   -- lw x15: sw + sb + sh merged
        (16, x"00000023"),   -- lbu x16
        (17, x"00000000"),   -- lh x17 misaligned: 0
        (18, x"FFFFFFFF"));  -- lb x18 sign-extends
        -- the "add x0, xN, x0" dump and the halt write nothing

    signal clk     : std_logic;
    signal run     : boolean := true;
    signal done    : boolean := false;
    signal rst     : std_logic := '1';
    signal Illegal : std_logic;
    signal rez     : word_t;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, 100 us);

    dut : entity work.cpu
        port map(clk => clk, rst => rst, Illegal => Illegal, irq => '0', RezOUT => rez,
                 tx => open, rx => '1',   -- UART line idle
                 pins => open);           -- GPIO pins unused

    stimulus : process
        -- fetch-stage PC (core PC_OLD); dut.PC_s is the address presented to the synchronous
        -- memories, one word ahead
        alias PC      is <<signal .cpu_boot_tb.dut.PC_FOR_MMIO : std_logic_vector(31 downto 0)>>;
        alias PC_mem  is <<signal .cpu_boot_tb.dut.PC_s : std_logic_vector(31 downto 0)>>;
        alias rf_we   is <<signal .cpu_boot_tb.dut.core_inst.DataPath_inst.riscvregfile_inst.write_en : std_logic>>;
        alias rf_idx  is <<signal .cpu_boot_tb.dut.core_inst.DataPath_inst.riscvregfile_inst.write_idx : std_logic_vector(4 downto 0)>>;
        alias rf_data is <<signal .cpu_boot_tb.dut.core_inst.DataPath_inst.riscvregfile_inst.write_In : std_logic_vector(31 downto 0)>>;
        -- the core's store port inside cpu (forced only while rst = 1, to load the RAM)
        alias st_a    is <<signal .cpu_boot_tb.dut.rez : std_logic_vector(31 downto 0)>>;
        alias st_we   is <<signal .cpu_boot_tb.dut.WE  : std_logic_vector(3 downto 0)>>;
        alias st_d    is <<signal .cpu_boot_tb.dut.WD  : std_logic_vector(31 downto 0)>>;

        -- one word store through the cpu's store path, while the core is held in reset
        procedure ram_write(a, d : word_t) is
        begin
            wait until falling_edge(clk);
            st_a  <= force a;
            st_d  <= force d;
            st_we <= force "1111";
        end procedure;

        -- hex file (one word per line) -> RAM from 0x8000_0000, then the sentinel
        procedure load_ram(name : string) is
            file f     : text open read_mode is name;
            variable l : line;
            variable w : word_t;
            variable n : natural := 0;
        begin
            rst <= '1';
            while not endfile(f) loop
                readline(f, l);
                if l'length > 0 then
                    hread(l, w);
                    ram_write(std_logic_vector(x"80000000" + to_unsigned(4 * n, 32)), w);
                    n := n + 1;
                end if;
            end loop;
            ram_write(x"80001000", SENTINEL);
            wait until falling_edge(clk);
            st_a <= release; st_d <= release; st_we <= release;
            tb_info("loaded " & integer'image(n) & " words of " & name & " into RAM (+ sentinel at 0x8000_1000)");
            tb_check(n > 30, "hex.hex has too few words");
        end procedure;

        -- reset for 2 cycles, then run; stop after n_stop writes (reset mid-program) or, for a
        -- full run, after the halt loop has been reached and stayed quiet
        procedure run_prog(pass : string; n_stop : natural := WRITES'length; inject_at : integer := -1) is
            variable n   : natural := 0;
            variable cyc : natural := 0;
            variable exp : word_t;
            variable quiet : natural := 0;
        begin
            rst <= '1';
            wait until falling_edge(clk);
            wait until falling_edge(clk);
            tb_check_equal(PC, x"00001000", pass & ": PC during reset");
            tb_check_equal(PC_mem, x"00001000", pass & ": memory fetch address during reset");
            rst <= '0';
            loop
                wait until falling_edge(clk);       -- the register file writes on this edge
                cyc := cyc + 1;
                if is_x(rf_we) then
                    tb_error(pass & ": register file write enable is " & to_str(rf_we));
                elsif rf_we = '1' and rf_idx /= "00000" then
                    if n >= WRITES'length then
                        tb_error(pass & ": unexpected write x" & integer'image(to_integer(unsigned(rf_idx))) &
                                 " = " & to_str(rf_data) & " at PC " & to_str(PC));
                    else
                        exp := WRITES(n).val;
                        if n = inject_at then exp := not exp; end if;
                        tb_check_equal(to_integer(unsigned(rf_idx)), WRITES(n).rd, pass & ": write #" & integer'image(n) & ": rd");
                        tb_check_equal(rf_data, exp, pass & ": write #" & integer'image(n) & " to x" & integer'image(WRITES(n).rd));
                        n := n + 1;
                    end if;
                end if;
                exit when n_stop < WRITES'length and n = n_stop;
                if n = WRITES'length then
                    quiet := quiet + 1;
                    exit when quiet = 30;
                end if;
                if cyc = C_MAX_CYCLES then
                    tb_error(pass & ": only " & integer'image(n) & " of " & integer'image(WRITES'length) &
                             " register writes after " & integer'image(cyc) & " cycles (PC " & to_str(PC) & ")");
                    exit;
                end if;
            end loop;
            if n_stop = WRITES'length then
                tb_check(unsigned(PC) >= x"80000080" and unsigned(PC) <= x"8000008C",
                         pass & ": PC " & to_str(PC) & " is not in the halt loop at 0x8000_0080");
                tb_info(pass & ": " & integer'image(n) & " writes checked, finished within " & integer'image(cyc - 30) & " cycles");
            end if;
        end procedure;
    begin
        tb_info("cpu_boot_tb");
        wait until falling_edge(clk);
        load_ram("hex.hex");
        tb_info("T1: reset, boot ROM -> RAM program -> halt");
        run_prog("run 1");
        tb_info("T2: reset in the middle of the halt loop, everything again (RAM keeps its data)");
        run_prog("run 2");
        tb_info("T3: reset in the middle of the program (after 7 writes), then a full run");
        run_prog("run 3", n_stop => 7);
        run_prog("run 4");

        if G_INJECT then
            tb_expect_errors(1, "E1: wrong register write prediction must be caught");
            run_prog("run 5", inject_at => 5);
            tb_end_expect;
        end if;

        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process stimulus;
end architecture sim;
