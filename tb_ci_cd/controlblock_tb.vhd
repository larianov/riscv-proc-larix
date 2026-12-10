--------------------------------------------------------------------------------
-- controlblock_tb : self-checking testbench for controlblock (pipelined control)
--
-- Spec: README "Control signals", "CSRs and interrupts", plus the pipeline split
-- (5 stages F D E M W, stage registers with synchronous reset and flush):
--   F1 decode outputs of the instruction in D (instrD), combinational, = README table:
--      RegWrite ASrc BSrc Illegal ImmSrc Result_Src alu_control CSWrite CSRop JalrReg
--   F2 TRAP = (irq_From_Csr and ValidE) or (ecall in E). irq_From_Csr is the CSR block's
--      "interrupt pending and enabled" (mstatus.MIE / mie masking is csrblock_tb's job); no
--      interrupt trap on a bubble in E. An ecall moves D -> E like a branch, a FlushE turns it
--      into a bubble (an ecall on the wrong path must not trap), and it traps in E whatever
--      irq_From_Csr is (the CSR block picks mcause)
--   F3 branch / jump / mret of an instruction move D -> E on each rising edge; FlushE turns the
--      E stage into a bubble; the branch condition (beq..bgeu, per funct3) is computed by the
--      datapath comparator and arrives as br_taken: a branch in E jumps iff br_taken = 1,
--      br_taken means nothing for a non-branch in E (no jump); jal/jalr always jump.
--      (The comparator itself is checked at core level: core_tb, every funct3 taken / not taken.)
--   F4 PCsrc priority: 10 TRAP, else 11 mret in E, else 01 taken branch / jump in E, else 00
--   F5 MRET output = mret in E (drives the CSR block in E)
--   F6 Mem_Write = MemWrite of the instruction in M: D -> E -> M, cleared by FlushE (into E) and
--      FlushM (into M, trap cancels the instruction in E)
--   F7 synchronous reset empties E and M (PCsrc 00, Mem_Write 0, MRET 0), also mid-run
--   F8 an illegal instruction never jumps, stores or traps (ebreak, sret, ...)
-- Checking: reference decode from riscv_ref_pkg (README table), a 2-register E/M model.
-- Every cycle: inputs driven C_TCO after the rising edge, all outputs checked before the next one.
-- Stimulus: examples, every opcode x funct3 with random other fields, then random cycles with
-- random br_taken / flushes / irq_From_Csr / ValidE and occasional reset.
-- E1 wrong PCsrc prediction, E2 wrong Mem_Write prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_pkg.all;
use work.riscv_ref_pkg.all;

entity controlblock_tb is
    generic(
        G_SEED   : positive := 1;
        G_N_RAND : natural  := 20000;
        G_INJECT : boolean  := true
    );
end entity controlblock_tb;

architecture sim of controlblock_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    constant C_PERIOD : time := 10 ns;
    constant C_TCO    : time := 1 ns;

    signal clk         : std_logic := '0';
    signal running     : boolean := true;
    signal done        : boolean := false;
    signal rst         : std_logic := '1';
    signal instrD      : word_t := (others => '0');
    signal br_taken    : std_logic := '0';
    signal irq_From_Csr, ValidE : std_logic := '0';
    signal FlushE, FlushM : std_logic := '0';
    signal Illegal, RegWrite, BSrc, Mem_Write, JalrReg, TRAP, CSWrite, MRET : std_logic;
    signal PCsrc, Result_Src, CSRop, ASrc : std_logic_vector(1 downto 0);
    signal ImmSrc      : std_logic_vector(2 downto 0);
    signal alu_control : std_logic_vector(3 downto 0);

    shared variable rnd : tb_rand_t;
begin
    clock    : tb_clock(clk, C_PERIOD, running);
    watchdog : tb_watchdog(done, 20 ms);

    dut : entity work.controlblock
        port map(clk => clk, rst => rst, instrD => instrD, Illegal => Illegal,
                 RegWrite => RegWrite, ASrc => ASrc, BSrc => BSrc, ImmSrc => ImmSrc,
                 alu_control => alu_control, PCsrc => PCsrc, Result_Src => Result_Src,
                 Mem_Write => Mem_Write, irq_From_Csr => irq_From_Csr, TRAP => TRAP,
                 CSRop => CSRop, CSWrite => CSWrite, MRET => MRET, JalrReg => JalrReg,
                 FlushE => FlushE, ValidE => ValidE, FlushM => FlushM, br_taken => br_taken);

    stimulus : process
        -- E / M stage model: what the control path must remember about older instructions
        type stage_t is record
            branch, jump, mret, memwrite, ecall : std_logic;
            f3   : natural;
            w    : word_t;
        end record;
        constant BUBBLE : stage_t := ('0', '0', '0', '0', '0', 0, x"00000000");
        variable e_st     : stage_t := BUBBLE;
        variable m_wr     : std_logic := '0';

        type count_array is array (0 to 3) of natural;
        variable pcsrc_hits : count_array := (others => 0);
        variable n_mw, n_mw_flushE, n_mw_flushM, n_trap_bubble, n_rst_mid, n_br_e : natural := 0;
        variable n_ecall_trap, n_ecall_flushed, n_ecall_irq : natural := 0;
        variable n_br_t, n_br_n, n_nobr_t : natural := 0;   -- branch in E taken / not, br_taken = 1 without a branch

        -- does the instruction in E redirect the PC? (jump always, branch iff its condition holds)
        function taken(s : stage_t; bt : std_logic) return boolean is
        begin
            if s.jump = '1' then return true; end if;
            return s.branch = '1' and bt = '1';
        end function;

        -- one clock cycle: drive inputs after the edge, check outputs, then the model takes the edge
        procedure cycle(w : word_t; z, i, v, fe, fm, r : std_logic;
                        corrupt_pc, corrupt_mw : boolean := false) is
            variable c        : ctl_t := ref_decode(w);
            variable trap_e   : std_logic := (i and v) or e_st.ecall;
            variable exp_pc   : std_logic_vector(1 downto 0);
            variable exp_mw   : std_logic;
            variable exp, got : std_logic_vector(22 downto 0);
        begin
            instrD <= w; br_taken <= z; irq_From_Csr <= i; ValidE <= v;
            FlushE <= fe; FlushM <= fm; rst <= r;
            wait for C_TCO;

            -- F2 / F4 / F5 / F6: outputs that come from the E / M stages
            if trap_e = '1' then
                exp_pc := "10";
            elsif e_st.mret = '1' then
                exp_pc := "11";
            elsif taken(e_st, z) then
                exp_pc := "01";
            else
                exp_pc := "00";
            end if;
            if v = '0' and i = '1' then n_trap_bubble := n_trap_bubble + 1; end if;
            if e_st.branch = '1' then
                n_br_e := n_br_e + 1;
                if trap_e = '0' and e_st.mret = '0' then
                    if z = '1' then n_br_t := n_br_t + 1; else n_br_n := n_br_n + 1; end if;
                end if;
            elsif e_st.jump = '0' and z = '1' and trap_e = '0' and e_st.mret = '0' then
                n_nobr_t := n_nobr_t + 1;
            end if;
            if e_st.ecall = '1' then
                n_ecall_trap := n_ecall_trap + 1;
                if i = '1' and v = '1' then n_ecall_irq := n_ecall_irq + 1; end if;
            end if;
            exp_mw := m_wr;
            if corrupt_pc then exp_pc := not exp_pc; end if;
            if corrupt_mw then exp_mw := not exp_mw; end if;
            tb_check_equal(TRAP, trap_e, "TRAP irq_From_Csr/ValidE=" & to_str(i) & to_str(v) & " E instr=" & to_str(e_st.w));
            tb_check_equal(PCsrc, exp_pc, "PCsrc, E instr=" & to_str(e_st.w) & " br_taken=" & to_str(z) & " trap=" & to_str(trap_e));
            tb_check_equal(MRET, e_st.mret, "MRET, E instr=" & to_str(e_st.w));
            tb_check_equal(Mem_Write, exp_mw, "Mem_Write (store in M)");
            pcsrc_hits(to_integer(unsigned(PCsrc))) := pcsrc_hits(to_integer(unsigned(PCsrc))) + 1;

            -- F1: decode of the D-stage instruction (Branch / Jump / MemWrite / MRET are not
            -- D-stage outputs here: they are checked through PCsrc / Mem_Write / MRET later)
            got := RegWrite & ASrc & BSrc & Illegal & '-' & ImmSrc & '-' & Result_Src &
                   alu_control & CSWrite & CSRop & '-' & JalrReg & '-' & '-';
            exp := pack(c);
            exp(17) := '-';    -- Branch
            exp(13) := '-';    -- MemWrite
            exp(3)  := '-';    -- MRET
            exp(1)  := '-';    -- Jump
            exp(0)  := '-';    -- Ecall (checked through TRAP / PCsrc in E)
            tb_check(std_match(got, exp),
                     "decode instrD=" & to_str(w) & LF &
                     "        fields " & CTL_FIELDS & LF &
                     "        got      " & to_string(got) & LF & "        expected " & to_string(exp));

            -- the rising edge: D -> E, E -> M
            wait until rising_edge(clk);
            if r = '1' then
                m_wr := '0';
                e_st := BUBBLE;
            else
                if fm = '1' then
                    if e_st.memwrite = '1' then n_mw_flushM := n_mw_flushM + 1; end if;
                    m_wr := '0';
                else
                    m_wr := e_st.memwrite;
                    if e_st.memwrite = '1' then n_mw := n_mw + 1; end if;
                end if;
                if fe = '1' then
                    if c.MemWrite = '1' then n_mw_flushE := n_mw_flushE + 1; end if;
                    if c.Ecall = '1' then n_ecall_flushed := n_ecall_flushed + 1; end if;
                    e_st := BUBBLE;
                else
                    e_st := (c.Branch, c.Jump, c.MRET, c.MemWrite, c.Ecall, to_integer(unsigned(w(14 downto 12))), w);
                end if;
            end if;
        end procedure;

        -- '1' with probability p
        impure function rnd_bit(p : real) return std_logic is
        begin
            if rnd.bool(p) then return '1'; end if;
            return '0';
        end function;

        -- a cycle with no flush / irq
        procedure quiet(w : word_t; z : std_logic := '0') is
        begin
            cycle(w, z, '0', '1', '0', '0', '0');
        end procedure;

        type word_array is array (natural range <>) of word_t;
        constant EXAMPLES : word_array := (
            x"00500093",   -- addi x1,x0,5
            x"40208133",   -- sub x2,x1,x2
            x"0020A423",   -- sw x2,8(x1)
            x"008000EF",   -- jal x1,+8
            x"00408167",   -- jalr x2,4(x1)
            x"00409167",   -- jalr funct3=1: illegal
            x"123450B7",   -- lui
            x"00001117",   -- auipc
            x"00000463",   -- beq x0,x0,+8
            x"00001463",   -- bne
            x"00004463",   -- blt
            x"00005463",   -- bge
            x"00006463",   -- bltu
            x"00007463",   -- bgeu
            x"30559673",   -- csrrw x12,mtvec,x11
            x"30082073",   -- csrrs x0,mstatus,x16
            x"30002973",   -- csrrs x18,mstatus,x0 (read only)
            x"30083073",   -- csrrc
            x"30003073",   -- csrrc rs1=x0
            x"30200073",   -- mret
            x"00000073",   -- ecall: traps in E
            x"00100073",   -- ebreak: illegal
            x"10500073",   -- wfi: no-op
            x"10200073",   -- sret: illegal
            x"3005D073",   -- csrrwi mstatus, 11
            x"3047E5F3",   -- csrrsi x11, mie, 15
            x"30007673",   -- csrrci x12, mstatus, 0: read only
            x"0FF0000F",   -- fence: no-op
            x"0000100F",   -- fence.i: no-op
            x"0000200F",   -- MISC-MEM funct3 = 2: illegal
            x"0020B023",   -- store funct3 = 3: illegal, must not store
            x"FFFFFFFF");  -- garbage
        variable w : word_t;
        variable rr : std_logic;
    begin
        rnd.seed(G_SEED);
        tb_info("controlblock_tb seed=" & integer'image(G_SEED));
        wait until rising_edge(clk);
        wait for C_TCO;

        tb_info("T0: reset with a store/jump/mret in D: nothing may come out of E/M");
        cycle(x"0020A423", '1', '1', '0', '0', '0', '1');
        cycle(x"30200073", '1', '0', '0', '0', '0', '1');
        cycle(x"008000EF", '0', '0', '0', '0', '0', '1');

        tb_info("T1: each example followed by bubbles, with br_taken = 0 and 1");
        for k in EXAMPLES'range loop
            for z in 0 to 1 loop
                quiet(EXAMPLES(k));
                if z = 1 then quiet(x"00000013", '1'); else quiet(x"00000013", '0'); end if;   -- example now in E
                quiet(x"00000013");                                                           -- example now in M
            end loop;
        end loop;

        tb_info("T1b: ecall: trap in E even with ValidE = 0 / irq = 1, flushed ecall does not trap");
        quiet(x"00000073");
        cycle(x"00000013", '0', '0', '0', '0', '0', '0');      -- ecall in E, ValidE = 0: still traps
        quiet(x"00000073");
        cycle(x"00000013", '0', '1', '1', '1', '1', '0');      -- ecall in E with an irq: one trap
        cycle(x"00000073", '0', '0', '1', '1', '0', '0');      -- ecall in D flushed into E (wrong path)
        quiet(x"00000013");                                    -- bubble in E: no trap
        quiet(x"00000073"); quiet(x"00000073");                -- back to back
        quiet(x"00000013"); quiet(x"00000013");

        tb_info("T2: back-to-back stores / branches / mret, flushes on the way");
        quiet(x"0020A423"); quiet(x"0020A423"); quiet(x"00000463", '1'); quiet(x"30200073");
        cycle(x"0020A423", '0', '0', '1', '1', '0', '0');      -- store in D flushed into E
        cycle(x"00000013", '0', '0', '1', '0', '0', '0');
        quiet(x"0020A423");
        cycle(x"00000013", '0', '1', '1', '1', '1', '0');      -- trap: store in E cancelled
        quiet(x"00000013"); quiet(x"00000013");

        tb_info("T3: every opcode x funct3, random other fields and context");
        tb_set_verbose(false);
        for op in 0 to 127 loop
            for f3 in 0 to 7 loop
                w := rnd.slv(32);
                w(6 downto 0) := std_logic_vector(to_unsigned(op, 7));
                w(14 downto 12) := std_logic_vector(to_unsigned(f3, 3));
                if rnd.bool then w(31 downto 25) := "0000000"; end if;   -- make R/I-type legal often
                cycle(w, rnd.slv(1)(0), rnd_bit(0.1), rnd.slv(1)(0),          -- irq rare: keep branches visible
                      std_logic(to_unsigned(boolean'pos(rnd.bool(0.2)), 1)(0)),
                      std_logic(to_unsigned(boolean'pos(rnd.bool(0.2)), 1)(0)), '0');
            end loop;
        end loop;

        tb_info("T4: random instructions, random context, reset in the middle");
        for k in 1 to G_N_RAND loop
            w := rnd.slv(32);
            if rnd.bool(0.8) then   -- bias towards valid opcodes
                case rnd.int(0, 11) is
                    when 0 => w(6 downto 0) := "0110011";
                    when 1 => w(6 downto 0) := "0010011";
                    when 2 => w(6 downto 0) := "0000011";
                    when 3 => w(6 downto 0) := "0100011"; w(14) := '0';
                    when 4 => w(6 downto 0) := "1100011";
                    when 5 => w(6 downto 0) := "1101111";
                    when 6 => w(6 downto 0) := "1100111"; w(14 downto 12) := "000";
                    when 7 => w(6 downto 0) := "0110111";
                    when 8 => w := x"30200073";
                    when 9 => w := x"00000073";                                  -- ecall
                    when 10 => w(6 downto 0) := "0001111";                       -- fence / fence.i / illegal
                    when others => w(6 downto 0) := "1110011";
                end case;
            end if;
            rr := '0';
            if rnd.bool(0.005) then rr := '1'; n_rst_mid := n_rst_mid + 1; end if;
            cycle(w, rnd.slv(1)(0), rnd_bit(0.1), rnd.slv(1)(0),          -- irq rare: keep branches visible
                  std_logic(to_unsigned(boolean'pos(rnd.bool(0.15)), 1)(0)),
                  std_logic(to_unsigned(boolean'pos(rnd.bool(0.15)), 1)(0)), rr);
        end loop;
        tb_set_verbose(true);

        tb_info("coverage: PCsrc 00/01/10/11 = " & integer'image(pcsrc_hits(0)) & "/" &
                integer'image(pcsrc_hits(1)) & "/" & integer'image(pcsrc_hits(2)) & "/" &
                integer'image(pcsrc_hits(3)) & ", stores reaching M " & integer'image(n_mw) &
                ", store flushed into E/M " & integer'image(n_mw_flushE) & "/" & integer'image(n_mw_flushM) &
                ", irq on a bubble " & integer'image(n_trap_bubble) & ", reset mid-run " & integer'image(n_rst_mid) &
                ", ecall traps " & integer'image(n_ecall_trap) & " (with irq " & integer'image(n_ecall_irq) &
                "), ecall flushed " & integer'image(n_ecall_flushed) & ", branch in E with br_taken 1/0 " &
                integer'image(n_br_t) & "/" & integer'image(n_br_n) & ", br_taken = 1 without a branch " &
                integer'image(n_nobr_t));
        for k in 0 to 3 loop
            tb_check(pcsrc_hits(k) > 0, "coverage: PCsrc value " & integer'image(k) & " never produced");
        end loop;
        tb_check(n_mw > 0 and n_mw_flushE > 0 and n_mw_flushM > 0 and n_trap_bubble > 0 and n_rst_mid > 0 and n_br_e > 0,
                 "coverage: a pipeline case was never produced");
        tb_check(n_ecall_trap > 0 and n_ecall_flushed > 0 and n_ecall_irq > 0, "coverage: ecall cases");
        tb_check(n_br_t > 0 and n_br_n > 0 and n_nobr_t > 0, "coverage: branch / br_taken cases");

        if G_INJECT then
            quiet(x"008000EF");                       -- jal now in E
            tb_expect_errors(1, "E1: wrong PCsrc prediction must be caught");
            cycle(x"00000013", '0', '0', '1', '0', '0', '0', corrupt_pc => true);
            tb_end_expect;
            quiet(x"0020A423");
            quiet(x"00000013");                       -- store now in M
            tb_expect_errors(1, "E2: wrong Mem_Write prediction must be caught");
            cycle(x"00000013", '0', '0', '1', '0', '0', '0', corrupt_mw => true);
            tb_end_expect;
        end if;

        done    <= true;
        running <= false;
        tb_finish;
        wait;
    end process stimulus;
end architecture sim;
