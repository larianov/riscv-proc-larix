--------------------------------------------------------------------------------
-- cpu_zephyr_tb : whole cpu boots Zephyr and runs the smoke test (tb_zephyr/smoke)
--
-- Spec: README "Boot and memory map", "UART", "Zephyr"; tb_zephyr/smoke/src/main.c.
-- The image is the board image (board de10, zephyrPort/riscv-port), built by tb_zephyr/build.sh
-- into smoke.hex. The RAM has no init file: during reset the testbench writes the image into it
-- through the cpu's own store path (core rez / WD / WE forced -> MMIO -> unifiedmem), as in
-- tb_ci_cd/cpu_boot_tb; the boot ROM (boot.hex in the run folder: lui x5,0x80000; jalr x0,0(x5))
-- then jumps to 0x8000_0000, where Zephyr starts. Nothing else is forced: from there on the
-- kernel, the CLINT timer interrupts, ecall and the UART run as on the board.
--   F1 Zephyr boots: the first line on tx starts with "*** Booting Zephyr OS build"
--   F2 the smoke app passes: a "smoke: ..." result line, then exactly "SMOKE PASS"
--      (the app itself checks thread switches, timer interrupts, sleep, irq_offload, heap,
--      software multiply / divide; see main.c)
--   F3 never: a malformed UART frame (115 200 baud 8N1 at the 50 MHz clock), any other line
--      (a fatal error / assert dump, "SMOKE FAIL"), more output after "SMOKE PASS"
--   F4 bounded: everything within G_MAX_CYCLES clock cycles, else the partial line and the PC
--      are reported
-- E1 a wrong expected line must be caught (the verdict line is compared once more with a
--    corrupted expectation inside an expected-error window).
-- The UART frames themselves are checked by ip/uart_vhdl/sim and tb_ci_cd/cpu_periph_tb.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.tb_pkg.all;
use work.uart_bfm_pkg.all;

entity cpu_zephyr_tb is
    generic(
        G_IMAGE      : string   := "../smoke.hex";
        G_MAX_CYCLES : positive := 3_000_000;     -- the smoke test needs ~1.5 M (0.03 s of board time)
        G_INJECT     : boolean  := true
    );
end entity cpu_zephyr_tb;

architecture sim of cpu_zephyr_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    constant C_PERIOD : time := 20 ns;            -- cpu.vhd: UartBus freq = 50 MHz
    constant CFG      : uart_cfg_t := (baud => 115_200, data_bits => 8, stop_bits => 1,
                                       parity_en => false, parity_odd => false);
    constant T_FRAME  : time := 10 * bit_period(CFG);
    constant T_MAX    : time := G_MAX_CYCLES * C_PERIOD;

    constant BANNER   : string := "*** Booting Zephyr OS build";
    constant RESULT   : string := "smoke: ";
    constant VERDICT  : string := "SMOKE PASS";

    signal clk     : std_logic;
    signal run     : boolean := true;
    signal done    : boolean := false;
    signal rst     : std_logic := '1';
    signal tx      : std_logic;
    signal Illegal : std_logic;

    -- line buffer helpers
    constant LMAX : positive := 200;
    function starts_with(s : string; n : natural; p : string) return boolean is
    begin
        return n >= p'length and s(1 to p'length) = p;
    end function;
    function equals(s : string; n : natural; p : string) return boolean is
    begin
        return n = p'length and s(1 to n) = p;
    end function;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, T_MAX + 10 ms);

    dut : entity work.cpu
        port map(clk => clk, rst => rst, Illegal => Illegal, irq => '0',
                 tx => tx, rx => '1',      -- UART rx idle
                 pins => open);

    main : process
        alias PC    is <<signal .cpu_zephyr_tb.dut.PC_FOR_MMIO : std_logic_vector(31 downto 0)>>;
        -- the core's store port inside cpu (forced only while rst = 1, to load the RAM)
        alias st_a  is <<signal .cpu_zephyr_tb.dut.rez : std_logic_vector(31 downto 0)>>;
        alias st_we is <<signal .cpu_zephyr_tb.dut.WE  : std_logic_vector(3 downto 0)>>;
        alias st_d  is <<signal .cpu_zephyr_tb.dut.WD  : std_logic_vector(31 downto 0)>>;

        variable l     : line;
        variable w     : word_t;
        variable nw    : natural := 0;
        variable buf   : string(1 to LMAX);
        variable n     : natural := 0;
        variable nline : natural := 0;
        variable fr    : uart_frame_t;
        variable t_end : time;
        variable state : natural := 0;          -- 0 banner, 1 result, 2 verdict, 3 passed
        variable c     : character;

        procedure load_ram(name : string) is
            file f : text open read_mode is name;
        begin
            while not endfile(f) loop
                readline(f, l);
                if l'length > 0 then
                    hread(l, w);
                    wait until falling_edge(clk);
                    st_a  <= force std_logic_vector(x"80000000" + to_unsigned(4 * nw, 32));
                    st_d  <= force w;
                    st_we <= force "1111";
                    nw := nw + 1;
                end if;
            end loop;
            wait until falling_edge(clk);
            st_a <= release; st_d <= release; st_we <= release;
        end procedure;

        -- one complete line (without CR / LF) in buf(1 to n)
        procedure check_line is
        begin
            tb_info("tx line " & integer'image(nline) & ": " & buf(1 to n));
            case state is
                when 0 =>
                    tb_check(starts_with(buf, n, BANNER), "F1: first line is not the Zephyr banner: " & buf(1 to n));
                    state := 1;
                when 1 =>
                    tb_check(starts_with(buf, n, RESULT), "F2: expected the smoke result line, got: " & buf(1 to n));
                    state := 2;
                when 2 =>
                    tb_check(equals(buf, n, VERDICT), "F2: expected """ & VERDICT & """, got: " & buf(1 to n));
                    if G_INJECT then
                        tb_expect_errors(1, "E1: a wrong expected line must be caught");
                        tb_check(equals(buf, n, "SMOKE PASX"), "E1: verdict compared with a corrupted expectation");
                        tb_end_expect;
                    end if;
                    state := 3;
                when others =>
                    tb_error("F3: output after the verdict: " & buf(1 to n));
            end case;
            nline := nline + 1;
            n := 0;
        end procedure;
    begin
        tb_info("cpu_zephyr_tb: " & G_IMAGE & ", at most " & integer'image(G_MAX_CYCLES) & " cycles");
        wait until falling_edge(clk);
        load_ram(G_IMAGE);
        tb_info("loaded " & integer'image(nw) & " words into RAM at 0x8000_0000");
        tb_check(nw > 1000, "the image has too few words for a Zephyr kernel");
        wait until falling_edge(clk);
        wait until falling_edge(clk);
        rst <= '0';
        t_end := now + T_MAX;

        -- every frame on tx until the verdict, then 20 frame times of silence
        loop
            if state = 3 then
                wait until tx = '0' for 20 * T_FRAME;
                exit when tx /= '0';
            else
                if now < t_end then
                    wait until tx = '0' for t_end - now;
                end if;
                if tx /= '0' or now >= t_end then
                    tb_error("F4: no verdict within " & integer'image(G_MAX_CYCLES) & " cycles; " &
                             integer'image(nline) & " lines, partial line """ & buf(1 to n) &
                             """, PC " & to_str(PC));
                    exit;
                end if;
            end if;
            uart_recv(tx, CFG, 2.0, 2 * C_PERIOD, fr);
            tb_check(fr.start_ok and fr.stop_ok and fr.bits_valid and fr.timing_ok,
                     "F3: malformed tx frame after " & integer'image(nline) & " lines");
            c := character'val(fr.data);
            if c = LF then
                check_line;
            elsif c /= CR then
                if n < LMAX then
                    n := n + 1;
                    buf(n) := c;
                end if;
            end if;
            if tx = '0' then wait until tx = '1'; end if;
        end loop;

        tb_check(state = 3, "F2: the smoke test did not reach its verdict");
        tb_info("finished after " & integer'image((now / C_PERIOD)) & " cycles");
        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process main;
end architecture sim;
