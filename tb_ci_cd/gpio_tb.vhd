--------------------------------------------------------------------------------
-- gpio_tb : self-checking testbench for gpio (32 bidirectional pins)
--
-- Spec: memory map GPIO window 0x1000_1000 (MMIO We_5 / RDsel 101); register offsets
-- (word registers, offset = address bits 4..2):
--   0x00 IN      read only: the pins, through an input synchronizer
--   0x04 OUT     read / write: output value
--   0x08 OE      read / write: 1 = pin is an output (driven with OUT), 0 = input (released, 'Z')
--   0x0C SET     write only: OUT := OUT or  WD
--   0x10 CLR     write only: OUT := OUT and not WD
--   0x14 TOGGLE  write only: OUT := OUT xor WD
--   0x18, 0x1C   unused: read 0, writes ignored; SET/CLR/TOGGLE read 0
--   F1 reset: OUT = 0, OE = 0, every pin released ('Z')
--   F2 writes (WE = 1) at the rising edge change the addressed register as above
--   F3 pins(i) = OUT(i) when OE(i) = 1, else 'Z' (the pin is not driven), right after the edge
--   F4 reads are registered like the BRAMs (the core's load path): RD after a rising edge is
--      the value the addressed register had at that edge
--   F5 IN: the pins are synchronised (metastability), so IN lags the pins. Latency is not
--      specified: each IN bit must equal the pin as sampled at one of the last three edges
--      (exact when the pin was stable over those three); an output pin reads back its own value
-- Open questions (not generated / not checked):
--   - address aliasing: only bits 4..2 decode a register, the MMIO window is 0x100 bytes, so
--     0x1000_1020.. would alias 0x1000_1000..; only 0x1000_1000..0x1000_101C is generated
--   - sub-word stores (sb / sh): WE is one bit, the whole word is written; not specified
--   - RD in a write cycle and during / right after reset; IN in the first cycles after reset
--
-- Checking: register model (OUT, OE) updated per edge, pin sample history for IN; RD and every
-- pin checked after every edge. The testbench drives 'Z' on output pins and 0 / 1 / 'Z' on
-- input pins, so a pin the DUT drives when it must not shows up as 'X' or a wrong value.
-- Stimulus: directed (reset, each register, SET/CLR/TOGGLE, OE switching, IN with stable
-- pins), then random cycles with pins changing slowly, occasional reset mid-run.
-- E1 wrong RD prediction, E2 wrong pin prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_pkg.all;

entity gpio_tb is
    generic(
        G_SEED   : positive := 1;
        G_N_RAND : natural  := 20000;
        G_INJECT : boolean  := true
    );
end entity gpio_tb;

architecture sim of gpio_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    constant C_PERIOD : time := 10 ns;
    constant C_TCO    : time := 1 ns;
    constant C_BASE   : unsigned(31 downto 0) := x"10001000";

    constant R_IN  : natural := 0;
    constant R_OUT : natural := 1;
    constant R_OE  : natural := 2;
    constant R_SET : natural := 3;
    constant R_CLR : natural := 4;
    constant R_TGL : natural := 5;

    signal clk     : std_logic;
    signal run     : boolean := true;
    signal done    : boolean := false;
    signal rst     : std_logic := '1';
    signal address : word_t := (others => '0');
    signal wdata   : word_t := (others => '0');
    signal wen     : std_logic := '0';
    signal rdata   : word_t;
    signal pins    : word_t := (others => 'Z');

    shared variable rnd : tb_rand_t;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, 20 ms);

    dut : entity work.gpio
        port map(clk => clk, rst => rst, pins => pins, RD => rdata, WD => wdata, WE => wen,
                 address => address);

    stimulus : process
        -- model state
        variable m_out, m_oe : word_t := (others => '0');
        variable ext_req     : word_t := (others => 'Z');   -- what the outside world wants to drive
        variable ext_cur     : word_t := (others => 'Z');   -- what the testbench drives now
        type hist_t is array (0 to 2) of word_t;
        variable hist        : hist_t := (others => (others => 'U'));   -- pin samples, 0 = latest
        variable n_valid     : natural := 0;                -- samples taken since the last reset
        variable known       : boolean := false;            -- false until the first reset

        type hit_t is record
            rd_in, rd_out, rd_oe, rd_wo, rd_unused, wr_out, wr_oe, wr_set, wr_clr, wr_tgl, wr_unused,
            pin_drive, pin_release_z, in_exact0, in_exact1, in_out_pin, rst_mid : natural;
        end record;
        variable hits : hit_t := (others => 0);

        function addr_of(off : natural) return word_t is
        begin
            return std_logic_vector(C_BASE + to_unsigned(off * 4, 32));
        end function;

        function is01(b : std_logic) return boolean is
        begin
            return b = '0' or b = '1';
        end function;

        -- one clock cycle: inputs C_TCO after the edge, model and checks right after the next edge
        procedure cycle(off : natural; we : std_logic; d : word_t; r : std_logic;
                        corrupt_rd, corrupt_pin : boolean := false) is
            variable rd_exp : word_t;
            variable sample : word_t;
            variable ok     : boolean;
            variable p_exp  : std_logic;
            variable h_edge : hist_t;
            variable in_chk : boolean;
        begin
            address <= addr_of(off); wen <= we; wdata <= d; rst <= r;
            wait until rising_edge(clk);
            -- what the pins were at the edge, and the registers the read sees
            for i in sample'range loop
                if m_oe(i) = '1' then sample(i) := m_out(i); else sample(i) := ext_cur(i); end if;
            end loop;
            case off is
                when R_OUT  => rd_exp := m_out;
                when R_OE   => rd_exp := m_oe;
                when others => rd_exp := (others => '0');
            end case;
            h_edge := hist;
            in_chk := off = R_IN and we = '0' and r = '0' and known and n_valid >= 3;
            -- the edge: model update
            if r = '1' then
                if known then hits.rst_mid := hits.rst_mid + 1; end if;
                m_out := (others => '0'); m_oe := (others => '0');
                n_valid := 0;
            else
                hist := (sample, hist(0), hist(1));
                n_valid := n_valid + 1;
                if we = '1' then
                    case off is
                        when R_OUT  => m_out := d;                  hits.wr_out := hits.wr_out + 1;
                        when R_OE   => m_oe := d;                   hits.wr_oe := hits.wr_oe + 1;
                        when R_SET  => m_out := m_out or d;         hits.wr_set := hits.wr_set + 1;
                        when R_CLR  => m_out := m_out and not d;    hits.wr_clr := hits.wr_clr + 1;
                        when R_TGL  => m_out := m_out xor d;        hits.wr_tgl := hits.wr_tgl + 1;
                        when others => hits.wr_unused := hits.wr_unused + 1;   -- IN and unused
                    end case;
                end if;
            end if;
            -- the testbench releases the pins the DUT now drives
            for i in word_t'range loop
                if m_oe(i) = '1' then ext_cur(i) := 'Z'; else ext_cur(i) := ext_req(i); end if;
            end loop;
            pins <= ext_cur;
            wait for C_TCO;
            if not known then
                known := r = '1';
                return;
            end if;

            -- F4 read data of the other registers (read cycles only)
            if r = '0' and we = '0' and off /= R_IN then
                case off is
                    when R_OUT  => hits.rd_out := hits.rd_out + 1;
                    when R_OE   => hits.rd_oe := hits.rd_oe + 1;
                    when R_SET | R_CLR | R_TGL => hits.rd_wo := hits.rd_wo + 1;
                    when others => hits.rd_unused := hits.rd_unused + 1;
                end case;
                if corrupt_rd then rd_exp := not rd_exp; end if;
                tb_check_equal(rdata, rd_exp, "RD of offset " & integer'image(off * 4));
            end if;

            -- F5 IN, against the pin samples before this edge
            if in_chk then
                hits.rd_in := hits.rd_in + 1;
                for i in word_t'range loop
                    if is01(h_edge(0)(i)) and is01(h_edge(1)(i)) and is01(h_edge(2)(i)) then
                        ok := rdata(i) = h_edge(0)(i) or rdata(i) = h_edge(1)(i) or rdata(i) = h_edge(2)(i);
                        tb_check(ok, "IN bit " & integer'image(i) & " = " & to_str(rdata(i)) &
                                 ", pin samples (newest first) " & to_str(h_edge(0)(i)) &
                                 to_str(h_edge(1)(i)) & to_str(h_edge(2)(i)));
                        if h_edge(0)(i) = h_edge(1)(i) and h_edge(1)(i) = h_edge(2)(i) then
                            if h_edge(0)(i) = '0' then hits.in_exact0 := hits.in_exact0 + 1;
                            else hits.in_exact1 := hits.in_exact1 + 1; end if;
                            if m_oe(i) = '1' then hits.in_out_pin := hits.in_out_pin + 1; end if;
                        end if;
                    end if;
                end loop;
            end if;

            -- F1 / F3 every pin
            for i in word_t'range loop
                if m_oe(i) = '1' then
                    p_exp := m_out(i);
                    hits.pin_drive := hits.pin_drive + 1;
                else
                    p_exp := ext_cur(i);
                    if p_exp = 'Z' then hits.pin_release_z := hits.pin_release_z + 1; end if;
                end if;
                if corrupt_pin and i = 0 then p_exp := not p_exp; end if;
                if pins(i) /= p_exp then
                    tb_error("pin " & integer'image(i) & " = " & to_str(pins(i)) & ", expected " &
                             to_str(p_exp) & " (OE=" & to_str(m_oe(i)) & " OUT=" & to_str(m_out(i)) &
                             " driven from outside: " & to_str(ext_cur(i)) & ")");
                else
                    tb_check(true, "");
                end if;
            end loop;
        end procedure;

        -- short forms
        procedure rd(off : natural) is
        begin
            cycle(off, '0', x"FFFFFFFF", '0');      -- WD all ones: a write leak would show
        end procedure;
        procedure wr(off : natural; d : word_t) is
        begin
            cycle(off, '1', d, '0');
        end procedure;
        procedure idle(n : positive) is
        begin
            for k in 1 to n loop
                rd(7);
            end loop;
        end procedure;

        variable off : natural;
        variable we  : std_logic;
        variable r   : std_logic;
    begin
        rnd.seed(G_SEED);
        tb_info("gpio_tb seed=" & integer'image(G_SEED));
        wait until rising_edge(clk);
        wait for C_TCO;

        tb_info("T1: reset with everything set: OUT / OE read 0, all pins released");
        cycle(R_OE, '1', x"FFFFFFFF", '1');
        cycle(R_OUT, '1', x"FFFFFFFF", '1');
        rd(R_OUT); rd(R_OE); rd(R_SET); rd(R_CLR); rd(R_TGL); rd(6); rd(7);

        tb_info("T2: OUT with OE = 0 does not drive the pins; then OE turns them on bit by bit");
        wr(R_OUT, x"A5A5F00F"); rd(R_OUT);
        wr(R_OE, x"0000FFFF"); rd(R_OE); rd(R_OUT);
        wr(R_OE, x"FFFFFFFF");
        wr(R_OUT, x"5A5A0FF0"); rd(R_OUT);
        wr(R_OE, x"55555555"); rd(R_OE);
        wr(R_OE, x"AAAAAAAA");
        wr(R_OE, x"00000000");

        tb_info("T3: SET / CLR / TOGGLE");
        wr(R_OE, x"FFFFFFFF");
        wr(R_OUT, x"00000000");
        wr(R_SET, x"80000001"); rd(R_OUT);
        wr(R_SET, x"0F0000F0"); rd(R_OUT);
        wr(R_CLR, x"80000010"); rd(R_OUT);
        wr(R_TGL, x"FFFF0000"); rd(R_OUT);
        wr(R_TGL, x"FFFFFFFF"); rd(R_OUT);
        wr(R_SET, x"00000000"); wr(R_CLR, x"00000000"); wr(R_TGL, x"00000000"); rd(R_OUT);
        rd(R_SET); rd(R_CLR); rd(R_TGL);

        tb_info("T4: unused offsets and IN ignore writes");
        wr(6, x"FFFFFFFF"); wr(7, x"12345678"); wr(R_IN, x"FFFFFFFF");
        rd(R_OUT); rd(R_OE); rd(6); rd(7);

        tb_info("T5: IN follows the pins (inputs driven from outside, outputs read back)");
        wr(R_OE, x"00000000");
        ext_req := x"DEADBEEF"; idle(3); rd(R_IN); rd(R_IN);
        ext_req := x"21524110"; idle(3); rd(R_IN);
        ext_req := x"00000000"; idle(3); rd(R_IN);
        ext_req := x"FFFFFFFF"; idle(3); rd(R_IN);
        wr(R_OUT, x"0000FFFF"); wr(R_OE, x"FFFF0000");     -- outputs read 0, inputs read 1
        ext_req := x"00FF00FF"; idle(3); rd(R_IN); rd(R_IN);
        ext_req := (others => 'Z'); wr(R_OE, x"00000000"); idle(2);

        tb_info("T6: reset in the middle of activity");
        wr(R_OE, x"F0F0F0F0"); wr(R_OUT, x"FFFFFFFF");
        cycle(R_TGL, '1', x"FFFFFFFF", '1');
        rd(R_OUT); rd(R_OE); idle(2);

        tb_info("T7: random cycles");
        tb_set_verbose(false);
        for k in 1 to G_N_RAND loop
            off := rnd.int_skewed(0, 7);
            we := '0';
            if rnd.bool(0.35) then we := '1'; end if;
            r := '0';
            if rnd.bool(0.002) then r := '1'; end if;
            if rnd.bool(0.1) then                        -- outside world changes some input pins
                for i in word_t'range loop
                    if rnd.bool(0.3) then
                        case rnd.int(0, 4) is
                            when 0 => ext_req(i) := 'Z';
                            when 1 | 2 => ext_req(i) := '0';
                            when others => ext_req(i) := '1';
                        end case;
                    end if;
                end loop;
            end if;
            cycle(off, we, rnd.slv(32), r);
        end loop;
        tb_set_verbose(true);

        tb_info("coverage: read IN/OUT/OE/write-only/unused=" & integer'image(hits.rd_in) & "/" &
                integer'image(hits.rd_out) & "/" & integer'image(hits.rd_oe) & "/" &
                integer'image(hits.rd_wo) & "/" & integer'image(hits.rd_unused) &
                " write OUT/OE/SET/CLR/TGL/other=" & integer'image(hits.wr_out) & "/" &
                integer'image(hits.wr_oe) & "/" & integer'image(hits.wr_set) & "/" &
                integer'image(hits.wr_clr) & "/" & integer'image(hits.wr_tgl) & "/" &
                integer'image(hits.wr_unused) &
                " pin driven/released=" & integer'image(hits.pin_drive) & "/" & integer'image(hits.pin_release_z) &
                " IN exact 0/1/output pin=" & integer'image(hits.in_exact0) & "/" &
                integer'image(hits.in_exact1) & "/" & integer'image(hits.in_out_pin) &
                " reset mid-run=" & integer'image(hits.rst_mid));
        tb_check(hits.rd_in > 10 and hits.rd_out > 10 and hits.rd_oe > 10 and hits.rd_wo > 10 and
                 hits.rd_unused > 10 and hits.wr_out > 10 and hits.wr_oe > 10 and hits.wr_set > 10 and
                 hits.wr_clr > 10 and hits.wr_tgl > 10 and hits.wr_unused > 10 and
                 hits.pin_drive > 1000 and hits.pin_release_z > 1000 and hits.in_exact0 > 100 and
                 hits.in_exact1 > 100 and hits.in_out_pin > 100 and hits.rst_mid > 1,
                 "coverage: a required case was never hit");

        if G_INJECT then
            tb_expect_errors(1, "E1: wrong RD prediction must be caught");
            cycle(R_OE, '0', x"00000000", '0', corrupt_rd => true);
            tb_end_expect;
            idle(2);
            tb_expect_errors(1, "E2: wrong pin prediction must be caught");
            cycle(7, '0', x"00000000", '0', corrupt_pin => true);
            tb_end_expect;
        end if;

        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process stimulus;
end architecture sim;
