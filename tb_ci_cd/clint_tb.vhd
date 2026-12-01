--------------------------------------------------------------------------------
-- clint_tb : self-checking testbench for Clint (core-local interruptor)
--
-- Spec: RISC-V CLINT / ACLINT register map (offsets within 0x0200_0000, address = low 16 bits):
--   0x0000 msip      bit 0 = software interrupt pending, other bits read 0
--   0x4000 mtimecmp  low word,  0x4004 high word
--   0xBFF8 mtime     low word,  0xBFFC high word
--   any other offset reads 0, writes are ignored
--   F1 reset: mtime = 0, mtimecmp = all ones (no timer interrupt), msip = 0
--   F2 mtime is a 64-bit counter, +1 every clock (carry from the low into the high word);
--      a word write (WE = 1111) replaces the addressed half: the counter ticks in that cycle
--      and the written half then holds WD
--   F3 mtimecmp / msip: word writes replace the register
--   F6 only whole-word writes (WE = 1111) count: sub-word writes (sb / sh, any other non-zero
--      WE) are ignored and change no register
--   F4 reads are registered like the BRAMs (the core's load path): RD after a rising edge is
--      the value the addressed register had at that edge
--   F5 mtip_ALARM = (mtime >= mtimecmp), unsigned 64-bit; msip_IRQ_SOFT = msip bit 0.
--      Latency is not specified: an output may lag the registers by at most one cycle, so
--      it is checked exactly whenever the condition was the same before and after the edge
-- Open questions (not generated / not checked):
--   - RD in a write cycle (read-during-write): unreachable from the core (one data access
--     per cycle), not checked. RD during / right after reset: not checked.
--
-- Checking: 64-bit model in unsigned arithmetic, updated per edge; RD, mtip, msip checked after
-- every edge.
-- Stimulus: directed (reset values, each register, carry, compare boundary), then random
-- cycles with addresses skewed to the registers and mtimecmp written close to mtime so mtip
-- toggles often, occasional reset mid-run.
-- E1 wrong RD prediction, E2 wrong mtip prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_pkg.all;

entity clint_tb is
    generic(
        G_SEED   : positive := 1;
        G_N_RAND : natural  := 20000;
        G_INJECT : boolean  := true
    );
end entity clint_tb;

architecture sim of clint_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    subtype addr_t is std_logic_vector(15 downto 0);
    subtype u64 is unsigned(63 downto 0);
    constant C_PERIOD : time := 10 ns;
    constant C_TCO    : time := 1 ns;

    constant A_MSIP   : addr_t := x"0000";
    constant A_CMP_LO : addr_t := x"4000";
    constant A_CMP_HI : addr_t := x"4004";
    constant A_MT_LO  : addr_t := x"BFF8";
    constant A_MT_HI  : addr_t := x"BFFC";

    signal clk     : std_logic;
    signal run     : boolean := true;
    signal done    : boolean := false;
    signal rst     : std_logic := '1';
    signal address : addr_t := (others => '0');
    signal wdata   : word_t := (others => '0');
    signal wen     : std_logic_vector(3 downto 0) := "0000";
    signal rdata   : word_t;
    signal mtip, msip : std_logic;

    shared variable rnd : tb_rand_t;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, 20 ms);

    dut : entity work.Clint
        port map(clk => clk, rst => rst, address => address, WD => wdata, WE => wen, RD => rdata,
                 mtip_ALARM => mtip, msip_IRQ_SOFT => msip);

    stimulus : process
        -- model state
        variable mt    : u64 := (others => '0');
        variable cmp   : u64 := (others => '1');
        variable sip   : std_logic := '0';
        variable known : boolean := false;     -- false until the first reset

        type hit_t is record
            rd_msip, rd_cmp, rd_mt, rd_other, wr_msip, wr_cmp, wr_mt, wr_other,
            mtip_rise, mtip_fall, msip_rise, msip_fall, carry, rst_mid, wr_partial : natural;
        end record;
        variable hits : hit_t := (others => 0);

        impure function model_read(a : addr_t) return word_t is
        begin
            case a is
                when A_MSIP   => return (31 downto 1 => '0') & sip;
                when A_CMP_LO => return std_logic_vector(cmp(31 downto 0));
                when A_CMP_HI => return std_logic_vector(cmp(63 downto 32));
                when A_MT_LO  => return std_logic_vector(mt(31 downto 0));
                when A_MT_HI  => return std_logic_vector(mt(63 downto 32));
                when others   => return x"00000000";
            end case;
        end function;

        impure function model_mtip return std_logic is
        begin
            if mt >= cmp then return '1'; end if;
            return '0';
        end function;

        -- an output that may lag by one cycle: exact when before = after, else either
        procedure check_lag(got, v_old, v_new : std_logic; msg : string) is
        begin
            if v_old = v_new then
                tb_check_equal(got, v_new, msg);
            else
                tb_check(got = v_old or got = v_new, msg & ": got " & to_str(got));
            end if;
        end procedure;

        -- one clock cycle: inputs C_TCO after the edge, model and checks right after the next edge
        procedure cycle(a : addr_t; we : std_logic_vector(3 downto 0); d : word_t; r : std_logic;
                        corrupt_rd, corrupt_tip : boolean := false) is
            variable rd_exp       : word_t;
            variable tip0, sip0   : std_logic;
            variable tip_exp      : std_logic;
            variable hi0          : unsigned(31 downto 0);
        begin
            address <= a; wen <= we; wdata <= d; rst <= r;
            wait until rising_edge(clk);
            -- state at the edge
            rd_exp := model_read(a);
            tip0   := model_mtip;
            sip0   := sip;
            hi0    := mt(63 downto 32);
            -- the edge
            if r = '1' then
                if known then hits.rst_mid := hits.rst_mid + 1; end if;
                mt := (others => '0'); cmp := (others => '1'); sip := '0';
            else
                mt := mt + 1;
                if mt(63 downto 32) /= hi0 then hits.carry := hits.carry + 1; end if;
                if we = "1111" then
                    case a is
                        when A_MSIP   => sip := d(0);                   hits.wr_msip := hits.wr_msip + 1;
                        when A_CMP_LO => cmp(31 downto 0) := unsigned(d);  hits.wr_cmp := hits.wr_cmp + 1;
                        when A_CMP_HI => cmp(63 downto 32) := unsigned(d); hits.wr_cmp := hits.wr_cmp + 1;
                        when A_MT_LO  => mt(31 downto 0) := unsigned(d);   hits.wr_mt := hits.wr_mt + 1;
                        when A_MT_HI  => mt(63 downto 32) := unsigned(d);  hits.wr_mt := hits.wr_mt + 1;
                        when others   => hits.wr_other := hits.wr_other + 1;
                    end case;
                elsif we /= "0000" then
                    hits.wr_partial := hits.wr_partial + 1;          -- F6: ignored
                end if;
            end if;
            wait for C_TCO;
            if not known then
                known := r = '1';
                return;
            end if;

            -- F4 read data (read cycles only)
            if r = '0' and we = "0000" then
                case a is
                    when A_MSIP            => hits.rd_msip := hits.rd_msip + 1;
                    when A_CMP_LO | A_CMP_HI => hits.rd_cmp := hits.rd_cmp + 1;
                    when A_MT_LO | A_MT_HI   => hits.rd_mt := hits.rd_mt + 1;
                    when others            => hits.rd_other := hits.rd_other + 1;
                end case;
                if corrupt_rd then rd_exp := not rd_exp; end if;
                tb_check_equal(rdata, rd_exp, "RD of " & to_str(a));
            end if;

            -- F5 interrupt outputs
            if r = '1' then tip0 := '0'; sip0 := '0'; end if;   -- reset clears the state at once
            tip_exp := model_mtip;
            if corrupt_tip then
                tb_check_equal(mtip, not tip_exp, "mtip_ALARM (injected)");
            else
                check_lag(mtip, tip0, tip_exp, "mtip_ALARM, mtime=" & to_str(std_logic_vector(mt)) &
                          " mtimecmp=" & to_str(std_logic_vector(cmp)));
            end if;
            check_lag(msip, sip0, sip, "msip_IRQ_SOFT");
            if tip0 = '0' and tip_exp = '1' then hits.mtip_rise := hits.mtip_rise + 1; end if;
            if tip0 = '1' and tip_exp = '0' then hits.mtip_fall := hits.mtip_fall + 1; end if;
            if sip0 = '0' and sip = '1' then hits.msip_rise := hits.msip_rise + 1; end if;
            if sip0 = '1' and sip = '0' then hits.msip_fall := hits.msip_fall + 1; end if;
        end procedure;

        -- short forms
        procedure rd(a : addr_t) is
        begin
            cycle(a, "0000", x"FFFFFFFF", '0');      -- WD all ones: a write leak would show
        end procedure;
        procedure wr(a : addr_t; d : word_t) is
        begin
            cycle(a, "1111", d, '0');
        end procedure;
        procedure idle(n : positive) is
        begin
            for k in 1 to n loop
                rd(x"1234");
            end loop;
        end procedure;

        function w32(v : unsigned) return word_t is
        begin
            return std_logic_vector(resize(v, 32));
        end function;

        type addr_array is array (natural range <>) of addr_t;
        constant ADDRS : addr_array := (A_MSIP, A_CMP_LO, A_CMP_HI, A_MT_LO, A_MT_HI,
                                        x"0004", x"3FFC", x"4008", x"BFF4", x"C000", x"4001", x"FFFF");
        variable a  : addr_t;
        variable d  : word_t;
        variable we : std_logic_vector(3 downto 0);
    begin
        rnd.seed(G_SEED);
        tb_info("clint_tb seed=" & integer'image(G_SEED));
        wait until rising_edge(clk);
        wait for C_TCO;

        tb_info("T1: reset with a write on every register");
        cycle(A_CMP_LO, "1111", x"00000000", '1');
        cycle(A_MSIP, "1111", x"00000001", '1');
        for i in ADDRS'range loop
            rd(ADDRS(i));
        end loop;

        tb_info("T2: msip set / clear, only bit 0 counts");
        wr(A_MSIP, x"00000001"); rd(A_MSIP); idle(2);
        wr(A_MSIP, x"FFFFFFFE"); rd(A_MSIP); idle(2);
        wr(A_MSIP, x"FFFFFFFF"); rd(A_MSIP);
        wr(A_MSIP, x"00000000"); rd(A_MSIP); idle(2);

        tb_info("T3: mtime counts, write low / high, carry into the high word");
        rd(A_MT_LO); rd(A_MT_LO); rd(A_MT_HI);
        wr(A_MT_LO, x"FFFFFFF8");
        for k in 1 to 12 loop
            rd(A_MT_LO); rd(A_MT_HI);
        end loop;
        wr(A_MT_HI, x"FFFFFFFF");
        wr(A_MT_LO, x"FFFFFFFC");
        for k in 1 to 6 loop                        -- 64-bit wrap to 0
            rd(A_MT_LO); rd(A_MT_HI);
        end loop;

        tb_info("T4: mtimecmp registers, mtip on the compare boundary (low and high word)");
        wr(A_CMP_HI, x"00000000"); rd(A_CMP_HI);
        wr(A_MT_HI, x"00000000");
        wr(A_MT_LO, x"00000100");
        wr(A_CMP_LO, x"00000108"); rd(A_CMP_LO);
        idle(12);                                   -- mtime passes mtimecmp: mtip rises
        wr(A_CMP_LO, x"FFFFFFFF");                  -- mtimecmp far away: mtip falls
        idle(3);
        wr(A_CMP_HI, x"00000001");
        wr(A_CMP_LO, x"00000000");
        wr(A_MT_LO, x"FFFFFFF8");
        idle(12);                                   -- carry makes mtime >= 1_0000_0000
        wr(A_CMP_HI, x"FFFFFFFF");
        idle(3);
        wr(A_CMP_LO, x"FFFFFFFF");                  -- reset value: never pending
        rd(A_CMP_HI); rd(A_CMP_LO);

        tb_info("T5: writes to unmapped offsets change nothing");
        for i in 5 to ADDRS'high loop
            wr(ADDRS(i), x"FFFFFFFF");
        end loop;
        for i in ADDRS'range loop
            rd(ADDRS(i));
        end loop;

        tb_info("T5b: sub-word writes (every WE except 0000 / 1111) are ignored");
        wr(A_CMP_HI, x"00000000"); wr(A_CMP_LO, x"00001000");
        wr(A_MT_HI, x"00000000"); wr(A_MT_LO, x"00000000");
        for i in 0 to 4 loop
            for m in 1 to 14 loop
                cycle(ADDRS(i), std_logic_vector(to_unsigned(m, 4)), x"FFFFFFFF", '0');
                rd(ADDRS(i));
            end loop;
        end loop;
        cycle(A_MSIP, "0001", x"00000001", '0');    -- sb 1 to msip: no software interrupt
        rd(A_MSIP);

        tb_info("T6: reset in the middle of activity");
        wr(A_MSIP, x"00000001");
        wr(A_CMP_HI, x"00000000"); wr(A_CMP_LO, x"00000000");
        idle(2);
        cycle(A_MT_LO, "1111", x"12345678", '1');
        for i in 0 to 4 loop
            rd(ADDRS(i));
        end loop;

        tb_info("T7: random cycles");
        tb_set_verbose(false);
        for k in 1 to G_N_RAND loop
            a := ADDRS(rnd.int_skewed(0, ADDRS'length - 1));
            if rnd.bool(0.05) then a := rnd.slv(16); end if;
            we := "0000";
            if rnd.bool(0.3) then
                we := "1111";
            elsif rnd.bool(0.1) then
                we := std_logic_vector(to_unsigned(rnd.int(1, 14), 4));   -- sb / sh: ignored
            end if;
            d := rnd.slv(32);
            case a is                                -- keep mtimecmp near mtime: mtip toggles
                when A_CMP_LO => if rnd.bool(0.8) then d := w32(mt(31 downto 0) + to_unsigned(rnd.int(0, 40), 32) - 8); end if;
                when A_CMP_HI => if rnd.bool(0.8) then d := w32(mt(63 downto 32) + to_unsigned(rnd.int(0, 2), 32) - 1); end if;
                when A_MT_LO  => if rnd.bool(0.3) then d := x"FFFFFF" & rnd.slv(8); end if;   -- carries
                when A_MT_HI  => if rnd.bool(0.8) then d := w32(cmp(63 downto 32) + to_unsigned(rnd.int(0, 2), 32) - 1); end if;
                when others   => null;
            end case;
            cycle(a, we, d, std_logic(to_unsigned(boolean'pos(rnd.bool(0.002)), 1)(0)));
        end loop;
        tb_set_verbose(true);

        tb_info("coverage: read msip/cmp/mtime/other=" & integer'image(hits.rd_msip) & "/" &
                integer'image(hits.rd_cmp) & "/" & integer'image(hits.rd_mt) & "/" & integer'image(hits.rd_other) &
                " write msip/cmp/mtime/other=" & integer'image(hits.wr_msip) & "/" & integer'image(hits.wr_cmp) &
                "/" & integer'image(hits.wr_mt) & "/" & integer'image(hits.wr_other) &
                " mtip rise/fall=" & integer'image(hits.mtip_rise) & "/" & integer'image(hits.mtip_fall) &
                " msip rise/fall=" & integer'image(hits.msip_rise) & "/" & integer'image(hits.msip_fall) &
                " sub-word writes=" & integer'image(hits.wr_partial) & " carry=" & integer'image(hits.carry) & " reset mid-run=" & integer'image(hits.rst_mid));
        tb_check(hits.rd_msip > 0 and hits.rd_cmp > 0 and hits.rd_mt > 0 and hits.rd_other > 0 and
                 hits.wr_msip > 0 and hits.wr_cmp > 0 and hits.wr_mt > 0 and hits.wr_other > 0 and
                 hits.mtip_rise > 10 and hits.mtip_fall > 10 and hits.msip_rise > 0 and hits.msip_fall > 0 and
                 hits.carry > 2 and hits.rst_mid > 1 and hits.wr_partial > 100, "coverage: a required case was never hit");

        if G_INJECT then
            tb_expect_errors(1, "E1: wrong RD prediction must be caught");
            cycle(A_MT_LO, "0000", x"00000000", '0', corrupt_rd => true);
            tb_end_expect;
            idle(2);
            tb_expect_errors(1, "E2: wrong mtip prediction must be caught");
            cycle(A_MSIP, "0000", x"00000000", '0', corrupt_tip => true);
            tb_end_expect;
        end if;

        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process stimulus;
end architecture sim;
