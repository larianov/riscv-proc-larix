--------------------------------------------------------------------------------
-- hazardcontroller_tb : self-checking testbench for HazardController (combinational)
--
-- Spec: the classic 5-stage RISC-V pipeline hazard unit (F D E M W), with this core's
-- encodings: Result_Src 00 ALU, 01 load, 10 PC+4, 11 CSR; PCsrcE 00 PC+4, 01 branch/jump
-- target, 10 mtvec (trap), 11 mepc (mret). Only Alu_Result_M can be forwarded from M.
--   F1 forwarding to E, per source (A: Rs1E, B: Rs2E):
--        10 (from M) when RegWriteM = 1, RdM = Rs, Rs /= x0 and Result_SrcM = 00
--        01 (from W) otherwise when RegWriteW = 1, RDW = Rs, Rs /= x0
--        00 otherwise
--      M has priority over W (younger value). When M matches but its result is not an ALU
--      result (load/PC+4/CSR), the value is not available: such a case must be prevented by
--      the stall / flush below, so the output is don't care there.
--   F2 x0 is never forwarded (reads of x0 must stay 0)
--   F3 load/CSR-use stall: Result_SrcE = 01 or 11 and RDE /= x0 and (Rs1D = RDE or Rs2D = RDE)
--      -> StallF = StallD = 1, FlushE = 1 (bubble). No match -> no stall. RDE = x0 with a match:
--      a stall is allowed but not required (don't care, costs only a cycle).
--   F4 control redirect from E (PCsrcE = 01 taken branch/jump, 11 mret): the two younger
--      instructions in F/D are wrong-path -> FlushD = 1, FlushE = 1, no stall
--   F5 TRAP = 1: the instruction in E is cancelled, the younger ones too: FlushD = FlushE =
--      FlushM = 1, StallF = StallD = 0 (the PC must load mtvec); has priority over F3/F4
--   F6 FlushM only on TRAP
--   F7 no hazard -> all stall/flush outputs 0
-- Stimulus: register numbers skewed to x0..x3 so matches are frequent; load/CSR in E is never
-- combined with a redirect from E (a load is not a jump: impossible input).
-- Checking: expected outputs computed from the rules above, every vector.
-- E1 wrong ForwardAE prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_pkg.all;

entity hazardcontroller_tb is
    generic(
        G_SEED   : positive := 1;
        G_N_RAND : natural  := 50000;
        G_INJECT : boolean  := true
    );
end entity hazardcontroller_tb;

architecture sim of hazardcontroller_tb is
    subtype reg_t is std_logic_vector(4 downto 0);
    subtype sel_t is std_logic_vector(1 downto 0);
    constant C_SETTLE : time := 1 ns;

    signal Rs1D, Rs2D, Rs1E, Rs2E, RDE, RdM, RDW : reg_t := (others => '0');
    signal PCsrcE, Result_SrcE, Result_SrcM        : sel_t := "00";
    signal RegWriteM, RegWriteW, TRAP              : std_logic := '0';
    signal StallF, StallD, FlushD, FlushE, FlushM  : std_logic;
    signal ForwardAE, ForwardBE                    : sel_t;
    signal done : boolean := false;

    shared variable rnd : tb_rand_t;

    function r(n : natural) return reg_t is
    begin
        return std_logic_vector(to_unsigned(n, 5));
    end function;
begin
    watchdog : tb_watchdog(done, 10 ms);

    dut : entity work.HazardController
        port map(StallF => StallF, StallD => StallD, FlushD => FlushD, Rs1D => Rs1D, Rs2D => Rs2D,
                 Rs1E => Rs1E, Rs2E => Rs2E, RDE => RDE, FlushE => FlushE, FlushM => FlushM,
                 PCsrcE => PCsrcE, ForwardAE => ForwardAE, ForwardBE => ForwardBE,
                 Result_SrcE => Result_SrcE, RdM => RdM, RegWriteM => RegWriteM, RDW => RDW,
                 RegWriteW => RegWriteW, Result_SrcM => Result_SrcM, TRAP => TRAP);

    stimulus : process
        type cnt_t is record
            fwd_m, fwd_w, m_over_w, x0_blocked, m_not_alu, stall, stall_csr, no_stall_match_e,
            redirect_br, redirect_mret, trap, trap_over_stall, quiet : natural;
        end record;
        variable cnt : cnt_t := (others => 0);

        -- F1/F2: expected forwarding select for one source register
        procedure exp_fwd(rs : reg_t; variable sel : out sel_t) is
        begin
            sel := "00";
            if rs = r(0) then
                if (RegWriteM = '1' and RdM = rs) or (RegWriteW = '1' and RDW = rs) then
                    cnt.x0_blocked := cnt.x0_blocked + 1;
                end if;
            elsif RegWriteM = '1' and RdM = rs then
                if Result_SrcM = "00" then
                    sel := "10";
                    cnt.fwd_m := cnt.fwd_m + 1;
                    if RegWriteW = '1' and RDW = rs then cnt.m_over_w := cnt.m_over_w + 1; end if;
                else
                    sel := "--";                 -- must be prevented by stall/flush
                    cnt.m_not_alu := cnt.m_not_alu + 1;
                end if;
            elsif RegWriteW = '1' and RDW = rs then
                sel := "01";
                cnt.fwd_w := cnt.fwd_w + 1;
            end if;
        end procedure;

        procedure check(corrupt : boolean := false) is
            variable fa, fb   : sel_t;
            variable use_e    : boolean;
            variable match    : boolean;
            variable stall    : std_logic := '0';
            variable redirect : boolean;
            variable exp, got : std_logic_vector(4 downto 0);   -- StallF StallD FlushD FlushE FlushM
        begin
            wait for C_SETTLE;                                   -- inputs applied: now read them
            use_e    := Result_SrcE = "01" or Result_SrcE = "11";
            match    := Rs1D = RDE or Rs2D = RDE;
            redirect := PCsrcE = "01" or PCsrcE = "11";
            exp_fwd(Rs1E, fa);
            exp_fwd(Rs2E, fb);
            if corrupt then fa := not ForwardAE; end if;
            tb_check(std_match(ForwardAE, fa), "ForwardAE: got " & to_str(ForwardAE) & ", expected " & to_str(fa) &
                     " (Rs1E=" & to_str(Rs1E) & " RdM=" & to_str(RdM) & " RegWriteM=" & to_str(RegWriteM) &
                     " Result_SrcM=" & to_str(Result_SrcM) & " RDW=" & to_str(RDW) & " RegWriteW=" & to_str(RegWriteW) & ")");
            tb_check(std_match(ForwardBE, fb), "ForwardBE: got " & to_str(ForwardBE) & ", expected " & to_str(fb) &
                     " (Rs2E=" & to_str(Rs2E) & " RdM=" & to_str(RdM) & " RegWriteM=" & to_str(RegWriteM) &
                     " Result_SrcM=" & to_str(Result_SrcM) & " RDW=" & to_str(RDW) & " RegWriteW=" & to_str(RegWriteW) & ")");

            if TRAP = '1' then                                   -- F5
                exp := "00111";
                cnt.trap := cnt.trap + 1;
                if use_e and match and RDE /= r(0) then cnt.trap_over_stall := cnt.trap_over_stall + 1; end if;
            else
                if use_e and match then                          -- F3
                    if RDE = r(0) then stall := '-'; else stall := '1'; end if;
                end if;
                exp := stall & stall & '0' & stall & '0';
                if redirect then                                 -- F4
                    exp(2) := '1';
                    exp(1) := '1';
                    if PCsrcE = "01" then cnt.redirect_br := cnt.redirect_br + 1;
                    else cnt.redirect_mret := cnt.redirect_mret + 1; end if;
                end if;
                if stall = '1' then
                    cnt.stall := cnt.stall + 1;
                    if Result_SrcE = "11" then cnt.stall_csr := cnt.stall_csr + 1; end if;
                end if;
                if not use_e and match then cnt.no_stall_match_e := cnt.no_stall_match_e + 1; end if;
                if exp = "00000" then cnt.quiet := cnt.quiet + 1; end if;
            end if;
            got := StallF & StallD & FlushD & FlushE & FlushM;
            tb_check(std_match(got, exp), "StallF StallD FlushD FlushE FlushM: got " & to_string(got) &
                     ", expected " & to_string(exp) & " (TRAP=" & to_str(TRAP) & " PCsrcE=" & to_str(PCsrcE) &
                     " Result_SrcE=" & to_str(Result_SrcE) & " Rs1D=" & to_str(Rs1D) & " Rs2D=" & to_str(Rs2D) &
                     " RDE=" & to_str(RDE) & ")");
            -- the two stall outputs must always agree (F and D stop together)
            tb_check_equal(StallF, StallD, "StallF = StallD");
        end procedure;

        impure function rreg return reg_t is
        begin
            if rnd.bool(0.7) then return r(rnd.int(0, 3)); else return r(rnd.int(0, 31)); end if;
        end function;

        procedure apply(p_rs1d, p_rs2d, p_rs1e, p_rs2e, p_rde, p_rdm, p_rdw : reg_t; p_pcsrc, p_rse, p_rsm : sel_t;
                        p_rwm, p_rww, p_trap : std_logic) is
        begin
            Rs1D <= p_rs1d; Rs2D <= p_rs2d; Rs1E <= p_rs1e; Rs2E <= p_rs2e; RDE <= p_rde; RdM <= p_rdm; RDW <= p_rdw;
            PCsrcE <= p_pcsrc; Result_SrcE <= p_rse; Result_SrcM <= p_rsm;
            RegWriteM <= p_rwm; RegWriteW <= p_rww; TRAP <= p_trap;
        end procedure;

        variable rse, pcs : sel_t;
    begin
        rnd.seed(G_SEED);
        tb_info("hazardcontroller_tb seed=" & integer'image(G_SEED));

        tb_info("T1: directed cases");
        -- nothing going on
        apply(r(1), r(2), r(3), r(4), r(5), r(6), r(7), "00", "00", "00", '1', '1', '0'); check;
        -- forward from M (ALU), from W, M wins over W, x0 never forwarded
        apply(r(1), r(2), r(6), r(7), r(5), r(6), r(7), "00", "00", "00", '1', '1', '0'); check;
        apply(r(1), r(2), r(6), r(6), r(5), r(6), r(6), "00", "00", "00", '1', '1', '0'); check;
        apply(r(1), r(2), r(0), r(0), r(5), r(0), r(0), "00", "00", "00", '1', '1', '0'); check;
        -- RegWrite = 0 means no forwarding
        apply(r(1), r(2), r(6), r(7), r(5), r(6), r(7), "00", "00", "00", '0', '0', '0'); check;
        -- load-use on rs1 and on rs2, CSR-use, no match, RDE = x0
        apply(r(5), r(2), r(3), r(4), r(5), r(6), r(7), "00", "01", "00", '0', '0', '0'); check;
        apply(r(1), r(5), r(3), r(4), r(5), r(6), r(7), "00", "01", "00", '0', '0', '0'); check;
        apply(r(5), r(2), r(3), r(4), r(5), r(6), r(7), "00", "11", "00", '0', '0', '0'); check;
        apply(r(1), r(2), r(3), r(4), r(5), r(6), r(7), "00", "01", "00", '0', '0', '0'); check;
        -- ALU / PC+4 result in E with a match: no stall (forwarding handles it / jump flushes)
        apply(r(5), r(5), r(3), r(4), r(5), r(6), r(7), "00", "00", "00", '0', '0', '0'); check;
        -- taken branch / jump, mret
        apply(r(1), r(2), r(3), r(4), r(5), r(6), r(7), "01", "10", "00", '0', '0', '0'); check;
        apply(r(1), r(2), r(3), r(4), r(5), r(6), r(7), "11", "00", "00", '0', '0', '0'); check;
        -- trap, also with a pending load-use stall and a redirect
        apply(r(1), r(2), r(3), r(4), r(5), r(6), r(7), "10", "00", "00", '0', '0', '1'); check;
        apply(r(5), r(2), r(3), r(4), r(5), r(6), r(7), "10", "01", "00", '0', '0', '1'); check;

        tb_info("T2: random vectors");
        tb_set_verbose(false);
        for k in 1 to G_N_RAND loop
            rse := rnd.slv(2);
            pcs := rnd.slv(2);
            if rse = "01" or rse = "11" then pcs := "00"; end if;     -- a load/CSR does not jump
            if pcs = "10" then pcs := "00"; end if;                    -- 10 only together with TRAP
            if rnd.bool(0.1) then
                apply(rreg, rreg, rreg, rreg, rreg, rreg, rreg, "10", rse, rnd.slv(2), rnd.slv(1)(0), rnd.slv(1)(0), '1');
            else
                apply(rreg, rreg, rreg, rreg, rreg, rreg, rreg, pcs, rse, rnd.slv(2), rnd.slv(1)(0), rnd.slv(1)(0), '0');
            end if;
            check;
        end loop;
        tb_set_verbose(true);

        tb_info("coverage: fwd M " & integer'image(cnt.fwd_m) & ", fwd W " & integer'image(cnt.fwd_w) &
                ", M over W " & integer'image(cnt.m_over_w) & ", x0 blocked " & integer'image(cnt.x0_blocked) &
                ", M not ALU " & integer'image(cnt.m_not_alu) & ", stall " & integer'image(cnt.stall) &
                " (CSR " & integer'image(cnt.stall_csr) & "), match without load " & integer'image(cnt.no_stall_match_e) &
                ", redirect br/mret " & integer'image(cnt.redirect_br) & "/" & integer'image(cnt.redirect_mret) &
                ", trap " & integer'image(cnt.trap) & " (over stall " & integer'image(cnt.trap_over_stall) &
                "), quiet " & integer'image(cnt.quiet));
        tb_check(cnt.fwd_m > 0 and cnt.fwd_w > 0 and cnt.m_over_w > 0 and cnt.x0_blocked > 0 and
                 cnt.stall > 0 and cnt.stall_csr > 0 and cnt.no_stall_match_e > 0 and cnt.redirect_br > 0 and
                 cnt.redirect_mret > 0 and cnt.trap > 0 and cnt.trap_over_stall > 0 and cnt.quiet > 0,
                 "coverage: a hazard case was never produced");

        if G_INJECT then
            tb_expect_errors(1, "E1: wrong ForwardAE prediction must be caught");
            apply(r(1), r(2), r(6), r(7), r(5), r(6), r(7), "00", "00", "00", '1', '1', '0');
            check(corrupt => true);
            tb_end_expect;
        end if;

        done <= true;
        tb_finish;
        wait;
    end process stimulus;
end architecture sim;
