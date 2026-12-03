--------------------------------------------------------------------------------
-- cpu_periph_tb : whole-cpu testbench for the peripherals as the program sees them
--                 (GPIO, UART, CLINT timer / software interrupt, external irq pin)
--
-- Spec: README "Top level", "Boot and memory map", "CLINT", "UART", "GPIO", "CSRs and interrupts".
-- The unit testbenches (gpio_tb, uartbus_tb, clint_tb, mmio_tb, core_irq_tb) check each block
-- alone; this one checks that cpu.vhd connects them: a store reaches the right block, a load
-- returns that block's data through RdselReg / ReadDatamux, the CLINT interrupts reach the core.
--   F1 GPIO: OE / OUT stores drive the pins; IN reads the input pins and the outputs back;
--      OUT / OE read back; SET / CLR / TOGGLE; OE = 0 releases the pins
--   F2 UART TX: sb / sw at offset 0 send WD[7:0] as an 8N1 frame at 115 200 baud (cpu.vhd
--      generics: 25 MHz clock), a store at another offset sends nothing
--   F3 UART RX: status polling (rx_empty), lbu pops the bytes in order, a load at another offset
--      returns the last byte without popping, a pop of the empty FIFO returns the last byte and
--      sets rx_fifo_err
--   F4 CLINT: mtime counts, mtimecmp reads all ones after reset; mtime >= mtimecmp with MTIE
--      traps with mcause 8000_0007; msip = 1 with MSIE traps with mcause 8000_0003
--   F5 irq pin: with MEIE traps with mcause 8000_000B; mip.MEIP follows the pin; while MIE = 0
--      or MEIE = 0 the pin never traps (irq gets random noise in those phases)
--   F6 the pins never carry 'X' (no contention: the tb only drives pins whose OE is 0)
--
-- Program: cpu_periph/prog.s (assembled into cpu_periph/hex.hex by cpu_periph/build.sh; the
-- simulation runs in cpu_periph/, so bootrom loads its boot.hex). The RAM has no init file:
-- during reset the testbench writes hex.hex into it through the cpu's own store path (core
-- rez / WD / WE forced -> MMIO -> WE3M_1 -> unifiedmem), as a loader would.
-- Every result is stored to the unmapped mailbox 0x7FFF_FFFC; small marker words tell the
-- testbench where the program is (it then checks / drives pins, sends rx bytes, raises irq).
-- Checking: the mailbox store stream (core store port, read with VHDL-2008 external names: the
-- cpu has no other result port) is compared in order with MBOX below, written from prog.s and
-- the spec; a UART BFM decodes every frame on tx and compares it in order with TX_EXP; pins are
-- checked at the markers. No timing is assumed: every wait is bounded.
-- RUN_DIR: cpu_periph
-- E1 wrong mailbox prediction, E2 wrong tx byte prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.tb_pkg.all;
use work.uart_bfm_pkg.all;

entity cpu_periph_tb is
    generic(
        G_SEED   : positive := 1;
        G_INJECT : boolean  := true
    );
end entity cpu_periph_tb;

architecture sim of cpu_periph_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    constant C_PERIOD : time := 40 ns;           -- cpu.vhd: UartBus freq = 25 MHz
    constant C_TCO    : time := 2 ns;
    constant MBOX_A   : word_t := x"7FFFFFFC";
    constant CFG      : uart_cfg_t := (baud => 115_200, data_bits => 8, stop_bits => 1,
                                       parity_en => false, parity_odd => false);
    constant T_FRAME  : time := 10 * bit_period(CFG);

    type word_array is array (natural range <>) of word_t;
    constant MBOX : word_array := (
        x"00000101",                 --  0 M1: GPIO outputs set
        x"C3A5ABCD",                 --  1 IN: pins[31:16] from the tb, [15:0] = OUT read back
        x"1234ABCD",                 --  2 OUT
        x"0000FFFF",                 --  3 OE
        x"123454F0",                 --  4 OUT after SET F0, CLR 0D, TOGGLE FF00
        x"00000102",                 --  5 M2
        x"00000103",                 --  6 M3: OE = 0
        x"00000201",                 --  7 M4: tb sends 31 32 33 on rx
        x"00000031", x"00000032", x"00000033",   -- 8..10 popped bytes
        x"00000033",                 -- 11 load at offset 8: last popped byte
        x"00000033",                 -- 12 pop of the empty FIFO: last byte
        x"00000011",                 -- 13 status & 0x11: rx_empty, rx_fifo_err
        x"00000001",                 -- 14 mtime counts
        x"FFFFFFFF",                 -- 15 mtimecmp high after reset
        x"80000007",                 -- 16 timer trap
        x"00000301",                 -- 17 M5
        x"80000003",                 -- 18 software trap
        x"00000302",                 -- 19 M6
        x"00000401",                 -- 20 M7: tb raises irq
        x"8000000B",                 -- 21 external trap: tb drops irq
        x"00000402",                 -- 22 M8
        x"000007FF");                -- 23 done
    constant I_M1 : natural := 0;  constant I_M2 : natural := 5;  constant I_M3 : natural := 6;
    constant I_M4 : natural := 7;  constant I_M7 : natural := 20; constant I_EXT : natural := 21;
    constant I_DONE : natural := 23;
    constant I_SOFT : natural := 18;

    type byte_array is array (natural range <>) of natural;
    constant TX_EXP : byte_array := (16#4F#, 16#4B#, 16#44#, 16#32#, 16#33#, 16#34#);

    signal clk     : std_logic;
    signal run     : boolean := true;
    signal done    : boolean := false;
    signal rst     : std_logic := '1';
    signal irq     : std_logic := '0';
    signal Illegal : std_logic;
    signal rez_out : word_t;
    signal tx      : std_logic;
    signal rx      : std_logic := '1';
    signal pins    : word_t := (others => 'Z');

    signal mbox_n     : natural := 0;          -- mailbox stores seen so far
    signal tx_n       : natural := 0;          -- frames seen so far
    signal noise_en   : boolean := true;       -- random irq while it must not trap
    signal irq_ctl    : std_logic := '0';      -- irq from the stimulus once noise_en = false
    signal irq_noise  : std_logic := '0';
    signal inj_mbox   : boolean := false;
    signal inj_tx     : boolean := false;

    shared variable rnd : tb_rand_t;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, 10 ms);

    dut : entity work.cpu
        port map(clk => clk, rst => rst, Illegal => Illegal, irq => irq, RezOUT => rez_out,
                 tx => tx, rx => rx, pins => pins);

    irq <= irq_noise when noise_en else irq_ctl;

    -- mailbox: in-order compare of every store to MBOX_A (store in M = architectural)
    mbox_mon : process(clk)
        alias st_a  is <<signal .cpu_periph_tb.dut.rez : std_logic_vector(31 downto 0)>>;
        alias st_we is <<signal .cpu_periph_tb.dut.WE  : std_logic_vector(3 downto 0)>>;
        alias st_d  is <<signal .cpu_periph_tb.dut.WD  : std_logic_vector(31 downto 0)>>;
        variable n : natural := 0;
        variable e : word_t;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                n := 0;
            elsif st_we /= "0000" and st_a = MBOX_A then
                tb_check_equal(st_we, "1111", "mailbox store must be a sw");
                if n > MBOX'high then
                    tb_error("extra mailbox store " & to_str(st_d));
                else
                    e := MBOX(n);
                    if inj_mbox then e := not e; end if;
                    tb_check_equal(st_d, e, "mailbox word " & integer'image(n));
                end if;
                n := n + 1;
            end if;
            mbox_n <= n;
        end if;
    end process;

    -- F2: every frame on tx, in order
    tx_mon : process
        variable fr : uart_frame_t;
        variable n  : natural := 0;
        variable e  : natural;
    begin
        wait until rst = '0';
        loop
            wait until tx = '0' or rst = '1';
            if rst = '1' then                       -- restart: count from frame 0 again
                n := 0; tx_n <= 0;
                wait until rst = '0';
                next;
            end if;
            uart_recv(tx, CFG, 2.0, 2 * C_PERIOD, fr);
            tb_check(fr.start_ok and fr.stop_ok and fr.bits_valid and fr.timing_ok,
                     "tx frame " & integer'image(n) & " malformed (115 200 baud 8N1 at the 25 MHz clock)");
            if n > TX_EXP'high then
                tb_error("extra tx frame " & integer'image(fr.data));
            else
                e := TX_EXP(n);
                if inj_tx then e := 255 - e; end if;
                tb_check_equal(fr.data, e, "tx byte " & integer'image(n));
            end if;
            n := n + 1;
            tx_n <= n;
            if tx = '0' then wait until tx = '1'; end if;
        end loop;
    end process;

    -- F6
    pin_x : process(clk)
    begin
        if rising_edge(clk) and rst = '0' then
            for i in pins'range loop
                if pins(i) = 'X' then
                    tb_error("pin " & integer'image(i) & " = X (contention)");
                end if;
            end loop;
        end if;
    end process;

    noise : process
    begin
        wait until rising_edge(clk);
        if rnd.bool(0.05) then irq_noise <= not irq_noise after C_TCO; end if;
    end process;

    stimulus : process
        alias st_a  is <<signal .cpu_periph_tb.dut.rez : std_logic_vector(31 downto 0)>>;
        alias st_we is <<signal .cpu_periph_tb.dut.WE  : std_logic_vector(3 downto 0)>>;
        alias st_d  is <<signal .cpu_periph_tb.dut.WD  : std_logic_vector(31 downto 0)>>;

        -- hex file (one word per line) -> RAM from 0x8000_0000, one sw per cycle while rst = 1
        procedure load_ram(name : string) is
            file f     : text open read_mode is name;
            variable l : line;
            variable w : word_t;
            variable n : natural := 0;
        begin
            while not endfile(f) loop
                readline(f, l);
                if l'length > 0 then
                    hread(l, w);
                    wait until falling_edge(clk);
                    st_a  <= force std_logic_vector(x"80000000" + to_unsigned(4 * n, 32));
                    st_d  <= force w;
                    st_we <= force "1111";
                    n := n + 1;
                end if;
            end loop;
            wait until falling_edge(clk);
            st_a <= release; st_d <= release; st_we <= release;
            tb_info("loaded " & integer'image(n) & " words of " & name & " into RAM");
            tb_check(n > 100, name & " has too few words");
        end procedure;

        procedure wait_mbox(n : natural; what : string; max_time : time := 2 ms) is
        begin
            if mbox_n < n then
                wait until mbox_n >= n for max_time;
            end if;
            if mbox_n < n then
                tb_error("program did not reach mailbox word " & integer'image(n) & " (" & what &
                         "), stuck after " & integer'image(mbox_n));
                done <= true; run <= false;
                tb_finish;
                wait;
            end if;
            wait for C_TCO;
        end procedure;

        procedure check_pins(lo : std_logic_vector(15 downto 0); hi : std_logic_vector(15 downto 0);
                             msg : string) is
        begin
            for i in 0 to 15 loop
                tb_check(pins(i) = lo(i), msg & ": pin " & integer'image(i) & " = " & to_str(pins(i)) &
                         ", expected " & to_str(lo(i)));
                tb_check(pins(16 + i) = hi(i), msg & ": pin " & integer'image(16 + i) & " = " &
                         to_str(pins(16 + i)) & ", expected " & to_str(hi(i)));
            end loop;
        end procedure;
    begin
        rnd.seed(G_SEED);
        tb_info("cpu_periph_tb seed=" & integer'image(G_SEED));
        load_ram("hex.hex");                          -- rst = 1 since time 0
        for k in 1 to 5 loop wait until rising_edge(clk); end loop;
        rst <= '0' after C_TCO;

        tb_info("GPIO");
        wait_mbox(I_M1 + 1, "M1");
        check_pins(x"ABCD", (others => 'Z'), "OE = 0000FFFF, OUT = 1234ABCD");
        pins(31 downto 16) <= x"C3A5";
        wait_mbox(I_M2 + 1, "M2");
        check_pins(x"54F0", x"C3A5", "after SET / CLR / TOGGLE");
        wait_mbox(I_M3 + 1, "M3");
        check_pins((others => 'Z'), x"C3A5", "OE = 0 releases the outputs");
        pins(31 downto 16) <= (others => 'Z');

        tb_info("UART");
        wait_mbox(I_M4 + 1, "M4");
        for b in 16#31# to 16#33# loop
            uart_send(rx, CFG, b);
        end loop;
        wait_mbox(I_M4 + 7, "RX bytes popped");

        tb_info("CLINT timer and software interrupt (irq noise must not trap)");
        wait_mbox(I_SOFT + 1, "software trap", 4 ms);
        noise_en <= false;                            -- before the program sets MEIE
        irq_ctl <= '0';
        wait_mbox(I_M7 + 1, "M7");
        for k in 1 to rnd.int(5, 40) loop wait until rising_edge(clk); end loop;
        irq_ctl <= '1' after C_TCO;
        tb_info("external irq raised");
        wait_mbox(I_EXT + 1, "external trap");
        for k in 1 to rnd.int(0, 20) loop wait until rising_edge(clk); end loop;
        irq_ctl <= '0' after C_TCO;
        wait_mbox(I_DONE + 1, "done");

        -- the echo bytes are still on the line
        if tx_n < TX_EXP'length then
            wait until tx_n >= TX_EXP'length for 4 * TX_EXP'length * T_FRAME;
        end if;
        tb_check_equal(tx_n, TX_EXP'length, "number of tx frames");
        wait for 2 * T_FRAME;
        tb_check_equal(tx_n, TX_EXP'length, "no tx frame after the last one");
        tb_check_equal(mbox_n, MBOX'length, "number of mailbox stores (none after done)");

        if G_INJECT then
            tb_expect_errors(1, "E1: wrong mailbox prediction must be caught");
            inj_mbox <= true;
            rst <= '1'; for k in 1 to 3 loop wait until rising_edge(clk); end loop;
            rst <= '0' after C_TCO;
            wait_mbox(I_M1 + 1, "M1 after reset");
            inj_mbox <= false;
            tb_end_expect;
            tb_expect_errors(1, "E2: wrong tx byte prediction must be caught");
            inj_tx <= true;
            -- the restarted program sends 'O' first
            pins(31 downto 16) <= x"C3A5";
            wait until tx_n >= 1 for 4 ms;
            inj_tx <= false;
            tb_end_expect;
        end if;

        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process stimulus;
end architecture sim;
