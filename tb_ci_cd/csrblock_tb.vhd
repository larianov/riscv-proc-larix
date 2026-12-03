--------------------------------------------------------------------------------
-- csrblock_tb : self-checking testbench for CSRblock
--
-- Spec: README "CSRs and interrupts".
--   F1 reset (synchronous): every CSR 0
--   F2 CSR_RES = current (old) value of CSR CSRnum, combinational:
--        mstatus 0x300 bit 3 MIE, bit 7 MPIE | mie 0x304 bit 11 MEIE, bit 7 MTIE, bit 3 MSIE |
--        mtvec 0x305, mepc 0x341, mcause 0x342 all 32 bits |
--        mip 0x344 bit 11 = irq_ext, bit 7 = mtip_ALARM, bit 3 = msip_IRQ_SOFT inputs |
--        any other number reads 0
--   F3 CSRwrite on the edge: op 01 write, 10 set (old or w), 11 clear (old and not w); only the
--      implemented bits change; mip and unknown CSRs ignore writes
--   F4 TRAP on the edge: mepc <- mepc_ret_addr_in, MPIE <- MIE, MIE <- 0, mcause <- the
--      highest-priority pending and enabled interrupt (RISC-V privileged spec order
--      MEI > MSI > MTI): 0x8000_000B external, 0x8000_0003 software, 0x8000_0007 timer;
--      the trapped instruction is cancelled, so a CSR write in the same cycle is dropped
--   F4b the core traps for two reasons only: TRAP = (Fin_Irq and ValidE) or (ecall in E), and the
--      block has no separate "ecall" input. So a TRAP while Fin_Irq = 0 is an ecall: mcause <-
--      0x0000_000B (environment call from M-mode, privileged spec), whatever is pending but
--      disabled. When Fin_Irq = 1 the interrupt wins (an ecall in E then is re-executed after
--      mret), so the cause is always "interrupt if Fin_Irq else ecall".
--   F5 MRET on the edge: MIE <- MPIE, MPIE <- 1; TRAP wins over MRET
--   F6 outputs mtvec_handler_addr, mepc_ret_addr_out always show the CSR state
--   F7 Fin_Irq (combinational) = mstatus.MIE and ((MEIE and irq_ext) or (MTIE and mtip_ALARM)
--      or (MSIE and msip_IRQ_SOFT))
-- Not generated: CSROp 00 with CSRwrite = 1 and MRET together with CSRwrite (ControlUnit
-- never produces them; the README does not define them).
--
-- Checking: shadow CSR model updated per cycle; CSR_RES checked before every edge, the
-- outputs after every edge.
-- Stimulus: directed sequences, then G_N_RAND random cycles (CSR numbers skewed to the
-- implemented ones and their neighbours, rare trap/mret/reset).
-- E1 wrong CSR prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_pkg.all;

entity csrblock_tb is
    generic(
        G_SEED   : positive := 1;
        G_N_RAND : natural  := 20000;
        G_INJECT : boolean  := true
    );
end entity csrblock_tb;

architecture sim of csrblock_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    subtype csr_t is std_logic_vector(11 downto 0);
    constant C_PERIOD : time := 10 ns;
    constant C_TCO    : time := 1 ns;

    constant MSTATUS : csr_t := x"300";
    constant MIE_CSR : csr_t := x"304";
    constant MTVEC   : csr_t := x"305";
    constant MEPC    : csr_t := x"341";
    constant MCAUSE  : csr_t := x"342";
    constant MIP     : csr_t := x"344";
    constant OP_W    : std_logic_vector(1 downto 0) := "01";
    constant OP_S    : std_logic_vector(1 downto 0) := "10";
    constant OP_C    : std_logic_vector(1 downto 0) := "11";

    signal clk      : std_logic;
    signal run      : boolean := true;
    signal done     : boolean := false;
    signal rst      : std_logic := '1';
    signal w_DATA   : word_t := (others => '0');
    signal mepc_in  : word_t := (others => '0');
    signal mtvec_o, mepc_o, res : word_t;
    signal TRAP, CSRwrite, MRET, irq, mtip, msip : std_logic := '0';
    signal CSROp    : std_logic_vector(1 downto 0) := OP_W;
    signal CSRnum   : csr_t := (others => '0');
    signal Fin_Irq  : std_logic;

    shared variable rnd : tb_rand_t;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, 10 ms);

    dut : entity work.CSRblock
        port map(clk => clk, rst => rst, w_DATA => w_DATA, mtvec_handler_addr => mtvec_o,
                 mepc_ret_addr_in => mepc_in, mepc_ret_addr_out => mepc_o, TRAP => TRAP,
                 CSRwrite => CSRwrite, CSROp => CSROp, CSRnum => CSRnum, irq_ext => irq,
                 MRET => MRET, Fin_Irq => Fin_Irq, mtip_ALARM => mtip, msip_IRQ_SOFT => msip,
                 CSR_RES => res);

    stimulus : process
        -- shadow state
        variable s_mie, s_mpie, s_meie, s_mtie, s_msie : std_logic := '0';
        variable s_mtvec, s_mepc, s_mcause : word_t := (others => '0');
        variable known : boolean := false;            -- false until the first reset
        type hit_t is record
            write, set, clr, trap, mret, trap_over_mret, trap_over_write, rst_mid, unknown_wr,
            cause_e, cause_s, cause_t, cause_ecall, ecall_masked, fin1 : natural;
        end record;
        variable hits : hit_t := (others => 0);

        impure function model_read(num : csr_t; irq_v, tip_v, sip_v : std_logic) return word_t is
            variable v : word_t := (others => '0');
        begin
            case num is
                when MSTATUS => v(3) := s_mie; v(7) := s_mpie;
                when MIE_CSR => v(11) := s_meie; v(7) := s_mtie; v(3) := s_msie;
                when MTVEC   => v := s_mtvec;
                when MEPC    => v := s_mepc;
                when MCAUSE  => v := s_mcause;
                when MIP     => v(11) := irq_v; v(7) := tip_v; v(3) := sip_v;
                when others  => null;
            end case;
            return v;
        end function;

        -- F7: interrupt pending and enabled
        impure function model_fin(irq_v, tip_v, sip_v : std_logic) return std_logic is
        begin
            return s_mie and ((s_meie and irq_v) or (s_mtie and tip_v) or (s_msie and sip_v));
        end function;

        procedure check_res(num : csr_t; exp : word_t; msg : string) is
        begin
            tb_check_equal(res, exp, msg);
        end procedure;

        procedure check_outputs(msg : string) is
        begin
            tb_check_equal(mtvec_o, s_mtvec, msg & ": mtvec output");
            tb_check_equal(mepc_o, s_mepc, msg & ": mepc output");
        end procedure;

        -- one clock cycle with the given inputs
        procedure cycle(num : csr_t; wr : std_logic; op : std_logic_vector(1 downto 0); d : word_t;
                        trap_i, mret_i, irq_i, rst_i : std_logic; pc : word_t;
                        corrupt : boolean := false; tip_i, sip_i : std_logic := '0') is
            variable old : word_t;
            variable nv  : word_t;
        begin
            wait until falling_edge(clk);
            CSRnum <= num; CSRwrite <= wr; CSROp <= op; w_DATA <= d;
            TRAP <= trap_i; MRET <= mret_i; irq <= irq_i; rst <= rst_i; mepc_in <= pc;
            mtip <= tip_i; msip <= sip_i;
            wait for C_TCO;
            if known then
                old := model_read(num, irq_i, tip_i, sip_i);
                if corrupt then old := not old; end if;
                check_res(num, old, "CSR_RES of " & to_str(num));
                tb_check_equal(Fin_Irq, model_fin(irq_i, tip_i, sip_i), "Fin_Irq before edge, mip=" &
                               to_str(irq_i) & to_str(tip_i) & to_str(sip_i));
                if model_fin(irq_i, tip_i, sip_i) = '1' then hits.fin1 := hits.fin1 + 1; end if;
            end if;
            wait until rising_edge(clk);
            -- model update, in the README's priority order
            if rst_i = '1' then
                if known then hits.rst_mid := hits.rst_mid + 1; end if;
                s_mie := '0'; s_mpie := '0'; s_meie := '0'; s_mtie := '0'; s_msie := '0';
                s_mtvec := (others => '0'); s_mepc := (others => '0'); s_mcause := (others => '0');
                known := true;
            elsif trap_i = '1' then
                -- cause from the state before the edge (spec priority MEI > MSI > MTI)
                if model_fin(irq_i, tip_i, sip_i) = '0' then
                    s_mcause := x"0000000B"; hits.cause_ecall := hits.cause_ecall + 1;   -- F4b ecall
                    if (irq_i or tip_i or sip_i) = '1' then hits.ecall_masked := hits.ecall_masked + 1; end if;
                elsif s_meie = '1' and irq_i = '1' then
                    s_mcause := x"8000000B"; hits.cause_e := hits.cause_e + 1;
                elsif s_msie = '1' and sip_i = '1' then
                    s_mcause := x"80000003"; hits.cause_s := hits.cause_s + 1;
                else
                    s_mcause := x"80000007"; hits.cause_t := hits.cause_t + 1;
                end if;
                s_mpie := s_mie; s_mie := '0'; s_mepc := pc;
                hits.trap := hits.trap + 1;
                if mret_i = '1' then hits.trap_over_mret := hits.trap_over_mret + 1; end if;
                if wr = '1' then hits.trap_over_write := hits.trap_over_write + 1; end if;
            elsif mret_i = '1' then
                s_mie := s_mpie; s_mpie := '1';
                hits.mret := hits.mret + 1;
            elsif wr = '1' then
                old := model_read(num, irq_i, tip_i, sip_i);
                case op is
                    when OP_W => nv := d; hits.write := hits.write + 1;
                    when OP_S => nv := old or d; hits.set := hits.set + 1;
                    when others => nv := old and not d; hits.clr := hits.clr + 1;
                end case;
                case num is
                    when MSTATUS => s_mie := nv(3); s_mpie := nv(7);
                    when MIE_CSR => s_meie := nv(11); s_mtie := nv(7); s_msie := nv(3);
                    when MTVEC   => s_mtvec := nv;
                    when MEPC    => s_mepc := nv;
                    when MCAUSE  => s_mcause := nv;
                    when others  => hits.unknown_wr := hits.unknown_wr + 1;   -- mip / unknown: ignored
                end case;
            end if;
            wait for C_TCO;
            if known then
                check_outputs("after edge");
                CSRwrite <= '0'; TRAP <= '0'; MRET <= '0'; rst <= '0';
                CSRnum <= num;
                wait for C_TCO;
                check_res(num, model_read(num, irq_i, tip_i, sip_i), "CSR_RES of " & to_str(num) & " after edge");
                tb_check_equal(Fin_Irq, model_fin(irq_i, tip_i, sip_i), "Fin_Irq after edge");
            end if;
        end procedure;

        -- short forms
        procedure csr(num : csr_t; op : std_logic_vector(1 downto 0); d : word_t) is
        begin
            cycle(num, '1', op, d, '0', '0', '0', '0', x"00000000");
        end procedure;
        procedure rd(num : csr_t; irq_i, tip_i, sip_i : std_logic := '0') is
        begin
            cycle(num, '0', OP_W, x"FFFFFFFF", '0', '0', irq_i, '0', x"00000000", tip_i => tip_i, sip_i => sip_i);
        end procedure;
        procedure trap_at(pc : word_t) is
        begin
            cycle(MSTATUS, '0', OP_W, x"00000000", '1', '0', '1', '0', pc);
        end procedure;
        -- ecall: TRAP with the given pending inputs (disabled or MIE = 0, so Fin_Irq = 0)
        procedure ecall_at(pc : word_t; irq_i, tip_i, sip_i : std_logic := '0') is
        begin
            cycle(MSTATUS, '0', OP_W, x"00000000", '1', '0', irq_i, '0', pc, tip_i => tip_i, sip_i => sip_i);
        end procedure;
        procedure do_mret is
        begin
            cycle(MSTATUS, '0', OP_W, x"00000000", '0', '1', '0', '0', x"00000000");
        end procedure;

        type csr_array is array (natural range <>) of csr_t;
        constant CSRS : csr_array := (MSTATUS, MIE_CSR, MTVEC, MEPC, MCAUSE, MIP,
                                      x"340", x"343", x"301", x"000", x"FFF", x"B00");
        variable num  : csr_t;
        variable op   : std_logic_vector(1 downto 0);
        variable d    : word_t;
    begin
        rnd.seed(G_SEED);
        tb_info("csrblock_tb seed=" & integer'image(G_SEED));

        tb_info("T1: reset with every input active");
        cycle(MTVEC, '1', OP_W, x"FFFFFFFF", '1', '1', '1', '1', x"FFFFFFFF");
        for i in CSRS'range loop
            rd(CSRS(i));
        end loop;

        tb_info("T2: write / set / clear on every CSR (all-ones and patterns)");
        for i in CSRS'range loop
            csr(CSRS(i), OP_W, x"FFFFFFFF");
            csr(CSRS(i), OP_C, x"AAAAAAAA");
            csr(CSRS(i), OP_S, x"00000880");
            csr(CSRS(i), OP_C, x"FFFFFFFF");
            csr(CSRS(i), OP_S, x"12345678");
        end loop;

        tb_info("T3: mip follows irq_ext / mtip_ALARM / msip_IRQ_SOFT and is read only");
        for k in 0 to 7 loop
            rd(MIP, to_unsigned(k, 3)(2), to_unsigned(k, 3)(1), to_unsigned(k, 3)(0));
        end loop;
        cycle(MIP, '1', OP_W, x"FFFFFFFF", '0', '0', '1', '0', x"00000000", tip_i => '1', sip_i => '1');
        cycle(MIP, '1', OP_C, x"FFFFFFFF", '0', '0', '1', '0', x"00000000", tip_i => '1', sip_i => '1');

        tb_info("T4: trap and mret");
        csr(MTVEC, OP_W, x"00001100");
        csr(MIE_CSR, OP_W, x"00000800");
        csr(MSTATUS, OP_W, x"00000008");          -- MIE = 1, MPIE = 0
        trap_at(x"8000001C");                     -- MPIE <- 1, MIE <- 0
        rd(MEPC); rd(MCAUSE); rd(MSTATUS);
        do_mret;                                  -- MIE <- 1, MPIE <- 1
        csr(MSTATUS, OP_W, x"00000000");
        trap_at(x"80000040");                     -- MPIE <- 0
        do_mret;                                  -- MIE stays 0
        tb_info("T5: trap wins over mret and over a CSR write in the same cycle");
        csr(MSTATUS, OP_W, x"00000008");
        cycle(MEPC, '1', OP_W, x"11111111", '1', '1', '1', '0', x"80000080");
        cycle(MCAUSE, '1', OP_W, x"22222222", '1', '0', '1', '0', x"80000084");

        tb_info("T6: every mstatus.MIE x mie(MEIE,MTIE,MSIE) x mip(ext,timer,soft): Fin_Irq, trap cause");
        for st in 0 to 1 loop
            for en in 0 to 7 loop
                for pend in 0 to 7 loop
                    csr(MIE_CSR, OP_W, x"00000" & to_unsigned(en, 3)(2) & "000" & to_unsigned(en, 3)(1) &
                                       "000" & to_unsigned(en, 3)(0) & "000");
                    csr(MSTATUS, OP_W, x"0000000" & to_unsigned(st, 1)(0) & "000");
                    rd(MSTATUS, to_unsigned(pend, 3)(2), to_unsigned(pend, 3)(1), to_unsigned(pend, 3)(0));
                    if model_fin(to_unsigned(pend, 3)(2), to_unsigned(pend, 3)(1), to_unsigned(pend, 3)(0)) = '1' then
                        -- what the core does next: trap, then read mcause in the handler
                        cycle(MSTATUS, '0', OP_W, x"00000000", '1', '0', to_unsigned(pend, 3)(2), '0',
                              x"80000100", tip_i => to_unsigned(pend, 3)(1), sip_i => to_unsigned(pend, 3)(0));
                        rd(MCAUSE, to_unsigned(pend, 3)(2), to_unsigned(pend, 3)(1), to_unsigned(pend, 3)(0));
                    end if;
                end loop;
            end loop;
        end loop;

        tb_info("T6b: ecall (TRAP with Fin_Irq = 0): mcause 0x0000000B, mepc, MPIE / MIE");
        csr(MIE_CSR, OP_W, x"00000000");
        csr(MSTATUS, OP_W, x"00000008");          -- MIE = 1, nothing enabled
        ecall_at(x"80000200");                    -- nothing pending
        rd(MCAUSE); rd(MEPC); rd(MSTATUS);        -- MPIE = 1, MIE = 0
        csr(MEPC, OP_W, x"80000204");             -- the handler skips the ecall
        do_mret;                                  -- MIE <- 1
        ecall_at(x"80000300", '1', '1', '1');     -- all pending, none enabled
        rd(MCAUSE);
        csr(MIE_CSR, OP_W, x"00000888");          -- all enabled, but MIE = 0 after the trap
        ecall_at(x"80000400", '1', '1', '1');     -- ecall inside the handler: MPIE <- 0
        rd(MCAUSE); rd(MEPC); rd(MSTATUS);
        csr(MSTATUS, OP_W, x"00000008");          -- MIE = 1: now the interrupt wins over the ecall
        cycle(MSTATUS, '0', OP_W, x"00000000", '1', '0', '0', '0', x"80000500", tip_i => '1', sip_i => '0');
        rd(MCAUSE);
        tb_check_equal(res, x"80000007", "T6b: interrupt pending with an ecall in E: interrupt cause");

        tb_info("T7: random cycles");
        tb_set_verbose(false);
        for k in 1 to G_N_RAND loop
            num := CSRS(rnd.int_skewed(0, CSRS'length - 1));
            if rnd.bool(0.1) then num := rnd.slv(12); end if;
            case rnd.int(0, 2) is
                when 0 => op := OP_W;
                when 1 => op := OP_S;
                when others => op := OP_C;
            end case;
            d := rnd.slv(32);
            if rnd.bool(0.2) then d := x"00000888"; end if;     -- the implemented status bits
            if rnd.bool(0.05) then
                cycle(num, rnd.slv(1)(0), op, d, '1', rnd.slv(1)(0), rnd.slv(1)(0), '0', rnd.slv(32),
                      tip_i => rnd.slv(1)(0), sip_i => rnd.slv(1)(0));
            elsif rnd.bool(0.05) then
                cycle(num, '0', op, d, '0', '1', rnd.slv(1)(0), '0', rnd.slv(32),
                      tip_i => rnd.slv(1)(0), sip_i => rnd.slv(1)(0));
            elsif rnd.bool(0.005) then
                cycle(num, rnd.slv(1)(0), op, d, rnd.slv(1)(0), rnd.slv(1)(0), rnd.slv(1)(0), '1', rnd.slv(32),
                      tip_i => rnd.slv(1)(0), sip_i => rnd.slv(1)(0));
            else
                cycle(num, rnd.slv(1)(0), op, d, '0', '0', rnd.slv(1)(0), '0', rnd.slv(32),
                      tip_i => rnd.slv(1)(0), sip_i => rnd.slv(1)(0));
            end if;
        end loop;
        tb_set_verbose(true);

        tb_info("coverage: write/set/clear=" & integer'image(hits.write) & "/" & integer'image(hits.set) & "/" &
                integer'image(hits.clr) & " trap=" & integer'image(hits.trap) & " mret=" & integer'image(hits.mret) &
                " trap>mret=" & integer'image(hits.trap_over_mret) & " trap>write=" &
                integer'image(hits.trap_over_write) & " reset mid-run=" & integer'image(hits.rst_mid) &
                " ignored writes=" & integer'image(hits.unknown_wr) & " cause ext/soft/timer/ecall=" &
                integer'image(hits.cause_e) & "/" & integer'image(hits.cause_s) & "/" &
                integer'image(hits.cause_t) & "/" & integer'image(hits.cause_ecall) &
                " (ecall with a disabled source pending " & integer'image(hits.ecall_masked) & ")" &
                " Fin_Irq=1 cycles=" & integer'image(hits.fin1));
        tb_check(hits.write > 0 and hits.set > 0 and hits.clr > 0 and hits.trap > 0 and hits.mret > 0 and
                 hits.trap_over_mret > 0 and hits.trap_over_write > 0 and hits.rst_mid > 0 and
                 hits.unknown_wr > 0 and hits.cause_e > 0 and hits.cause_s > 0 and hits.cause_t > 0 and
                 hits.cause_ecall > 0 and hits.ecall_masked > 0 and hits.fin1 > 0, "coverage: a required case was never hit");

        if G_INJECT then
            tb_expect_errors(1, "E1: wrong CSR prediction must be caught");
            cycle(MTVEC, '0', OP_W, x"00000000", '0', '0', '0', '0', x"00000000", corrupt => true);
            tb_end_expect;
        end if;

        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process stimulus;
end architecture sim;
