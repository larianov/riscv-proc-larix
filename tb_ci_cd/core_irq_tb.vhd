--------------------------------------------------------------------------------
-- core_irq_tb : interrupt testbench for the pipelined core (black-box: PC, WE, rez, WD)
--
-- Spec: README "CSRs and interrupts", made precise for a pipeline (precise interrupts):
-- The core has three interrupt inputs: irq (external, mie.MEIE bit 11, mcause 0x8000_000B),
-- mtip_ALARM (timer, mie.MTIE bit 7, mcause 0x8000_0007) and msip_IRQ_SOFT (software,
-- mie.MSIE bit 3, mcause 0x8000_0003). G_SRC picks the source under test (0 external,
-- 1 timer, 2 software): the program enables only that one, and "irq" below means that
-- input. The two other inputs get random noise every cycle; their enable bit is 0, so they
-- must never cause a trap (any extra trap shows up as an unexplained handler store).
--   F1 a trap is only taken when irq = 1 and mstatus.MIE = 1 and its mie bit = 1 (level-sensitive)
--   F2 a trap happens between two instructions: everything before mepc has completed (all
--      its stores done), the instruction at mepc and everything after it is cancelled (no
--      register write, no store); mepc <- that PC, mcause <- the source's code, MPIE <- MIE,
--      MIE <- 0, PC <- mtvec
--   F3 the trap wins over jumps (jal in the loop): mepc may be the jal itself
--   F4 while MIE = 0 (setup, handler) irq is ignored: no re-entry while irq is held
--   F5 mret: PC <- mepc, MIE <- MPIE, MPIE <- 1; if irq is still 1 the handler is entered again
--      right after mret (the README: the source must drop irq before mret)
--   F6 liveness: with irq held high while the core fetches in the enabled loop (0x101C..0x1030,
--      wrong-path fetches after the jal included), the handler is
--      entered within C_MAX_LAT cycles (the pipeline may delay a trap, not lose it)
--   F7 a handler entry needs irq: the first fetch from mtvec follows a cycle with irq = 1
-- Memory interface: synchronous (registered) instruction ROM. The core's PC port is the
-- address presented to it, instr is the word at the PC of the previous rising edge, and
-- PC_OLD is the fetch-stage PC; "PC" in the checks below is PC_OLD (fetch stage).
--
-- Program (ROM at 0x1000, fed by the testbench):
--   setup   mtvec = 0x1100, mie = the G_SRC bit only, mstatus.MIE = 1
--   loop    0x101C addi x4,x4,1 ; 0x1020 sw x4,0x200(x0) ; 0x1024 jal x0,-8
--   handler 0x1100 addi x5,x5,1 ; read mcause, mepc, mstatus ; store x5/mcause/mepc/mstatus
--           to 0x300/0x304/0x308/0x30C ; mret
-- Checking: an instruction-level model of this program consumes the observed store stream in
-- order. When a trap is possible (MIE = MEIE = 1) the model only advances once it knows the
-- next store: a loop store means "no trap before it", a handler store (0x300) means a trap,
-- and the mepc the handler stored (third handler store) says at which boundary. The model then
-- traps exactly there, so a trap at a wrong / non-existent boundary, a lost or extra store, a
-- half-executed instruction or wrong CSR values all show up as a store mismatch.
-- irq is random with bursts (setup, loop, handler, around mret). run.sh runs every G_SRC.
-- RUN_VARIANTS: -gG_SRC=0 -gG_SRC=1 -gG_SRC=2
-- Coverage: trap at each loop instruction, irq held in the handler, re-entry right after mret,
-- irq during setup, long bursts (liveness).
-- E1 wrong store prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_pkg.all;

entity core_irq_tb is
    generic(
        G_SEED     : positive := 1;
        G_SRC      : natural range 0 to 2 := 0;     -- 0 external (irq), 1 timer (mtip), 2 software (msip)
        G_N_CYCLES : natural  := 6000;
        G_INJECT   : boolean  := true
    );
end entity core_irq_tb;

architecture sim of core_irq_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    constant C_PERIOD  : time := 10 ns;
    constant C_TCO     : time := 1 ns;
    constant C_MAX_LAT : positive := 12;     -- F6: cycles of held irq in the loop before a trap is due

    type rom_t is array (natural range <>) of word_t;
    type src_words_t is array (0 to 2) of word_t;
    -- 0x100C addi x2, x0, <mie bit of the source>
    constant C_EN_INSTR : src_words_t := (x"80000113",    -- -2048 = 0xFFFFF800: bit 11 MEIE
                                          x"08000113",    --  0x80: bit 7 MTIE
                                          x"00800113");   --  0x08: bit 3 MSIE
    constant C_CAUSE    : src_words_t := (x"8000000B", x"80000007", x"80000003");
    constant MAIN : rom_t(0 to 9) := (
        x"000010B7",   -- 0x1000 lui   x1, 0x1
        x"10008093",   -- 0x1004 addi  x1, x1, 0x100      x1 = 0x1100
        x"30509073",   -- 0x1008 csrrw x0, mtvec, x1
        C_EN_INSTR(G_SRC), -- 0x100C addi x2, x0, <mie bit of G_SRC>
        x"30412073",   -- 0x1010 csrrs x0, mie, x2        MEIE / MTIE / MSIE = 1
        x"00800193",   -- 0x1014 addi  x3, x0, 8
        x"3001A073",   -- 0x1018 csrrs x0, mstatus, x3    MIE = 1
        x"00120213",   -- 0x101C addi  x4, x4, 1
        x"20402023",   -- 0x1020 sw    x4, 0x200(x0)
        x"FF9FF06F");  -- 0x1024 jal   x0, -8
    constant HANDLER : rom_t(0 to 9) := (
        x"00128293",   -- 0x1100 addi  x5, x5, 1
        x"34202373",   -- 0x1104 csrrs x6, mcause, x0
        x"341023F3",   -- 0x1108 csrrs x7, mepc, x0
        x"30002473",   -- 0x110C csrrs x8, mstatus, x0
        x"30502023",   -- 0x1110 sw    x5, 0x300(x0)
        x"30602223",   -- 0x1114 sw    x6, 0x304(x0)
        x"30702423",   -- 0x1118 sw    x7, 0x308(x0)
        x"30802623",   -- 0x111C sw    x8, 0x30C(x0)
        x"30200073",   -- 0x1120 mret
        x"00000013");  -- 0x1124 (never executed)

    signal clk     : std_logic;
    signal run     : boolean := true;
    signal done    : boolean := false;
    signal rst     : std_logic := '1';
    signal irq     : std_logic := '0';    -- level of the source under test
    signal irq_ext, mtip, msip : std_logic := '0';
    signal instr   : word_t := x"00000013";
    signal PC      : word_t;              -- PC_OLD of the core: fetch-stage PC
    signal fetch_a : word_t;              -- PC of the core: address presented to the ROM
    signal Illegal : std_logic;
    signal rez, WD : word_t;
    signal WE      : std_logic_vector(3 downto 0);
    signal noise   : std_logic_vector(0 to 2) := "000";

    shared variable rnd : tb_rand_t;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, 2 ms);

    fetch : process(clk)                  -- synchronous ROM: 1 cycle read latency
        variable a : natural;
    begin
        if rising_edge(clk) then
            instr <= x"00000013";
            if fetch_a(31 downto 16) = x"0000" then
                a := to_integer(unsigned(fetch_a(15 downto 0)));
                if a >= 16#1000# and a < 16#1000# + 4 * MAIN'length then
                    instr <= MAIN((a - 16#1000#) / 4);
                elsif a >= 16#1100# and a < 16#1100# + 4 * HANDLER'length then
                    instr <= HANDLER((a - 16#1100#) / 4);
                end if;
            end if;
        end if;
    end process fetch;

    dut : entity work.core
        port map(rst => rst, clk => clk, irq => irq_ext, mtip_ALARM => mtip, msip_IRQ_SOFT => msip, instr => instr, PC => fetch_a, PC_OLD => PC, Illegal => Illegal,
                 rez => rez, OUT_OF_MEMORY_DATA => x"00000000", WD => WD, WE => WE);

    -- the source under test gets irq, the two disabled ones get noise (driven by check)
    irq_ext <= irq when G_SRC = 0 else noise(0);
    mtip    <= irq when G_SRC = 1 else noise(1);
    msip    <= irq when G_SRC = 2 else noise(2);

    check : process
        -- observed stores (filled every cycle), consumed in order by the model
        type obs_t is record
            addr, data : word_t;
            we         : std_logic_vector(3 downto 0);
        end record;
        type obs_array is array (0 to 8191) of obs_t;
        variable obs        : obs_array;
        variable n_obs      : natural := 0;
        variable n_used     : natural := 0;

        -- architectural state of the model
        variable pc_m : natural := 16#1000#;
        variable x4, x5, x6, x7, x8 : unsigned(31 downto 0) := (others => '0');
        variable mie_b, mpie_b, meie_b : std_logic := '0';
        variable mepc : natural := 0;
        variable prev_mret : boolean := false;

        -- coverage / bookkeeping
        type trap_hits_t is array (16#101C# / 4 to 16#1024# / 4) of natural;
        variable trap_at : trap_hits_t := (others => 0);
        variable n_trap, n_irq_setup, n_held_in_handler, n_reentry, n_long_burst : natural := 0;
        variable n_instr, n_stores : natural := 0;
        variable irq_run     : natural := 0;     -- cycles irq has been 1 while fetching in the loop
        variable irq_at_edge : std_logic := '0'; -- irq level the DUT sampled at the last rising edge
        variable prev_pc     : word_t := (others => '0');
        variable corrupt_n   : natural := 0;     -- E1: store number to mispredict (0 = none)

        function w(v : natural) return word_t is
        begin
            return std_logic_vector(to_unsigned(v, 32));
        end function;

        -- the model's next store must be the next observed one
        procedure use_store(addr : natural; data : unsigned(31 downto 0)) is
            variable o   : obs_t := obs(n_used);
            variable exp : word_t := std_logic_vector(data);
        begin
            n_used := n_used + 1;
            n_stores := n_stores + 1;
            if n_stores = corrupt_n then exp := not exp; end if;
            tb_check_equal(o.addr, w(addr), "store #" & integer'image(n_stores) & " (model PC " & to_str(w(pc_m)) & "): address");
            tb_check_equal(o.we, "1111", "store #" & integer'image(n_stores) & ": WE");
            tb_check_equal(o.data, exp, "store #" & integer'image(n_stores) & " to " & to_str(w(addr)) & ": data");
        end procedure;

        -- run the model as far as the observed stores allow
        procedure advance is
            variable steps : natural := 0;
            variable trap  : boolean;
        begin
            while steps < 64 loop
                trap := false;
                if mie_b = '1' and meie_b = '1' then
                    -- a trap may be pending: decide only with the next observed store known
                    exit when n_obs = n_used;
                    if obs(n_used).addr = w(16#300#) then
                        exit when n_obs < n_used + 3;                  -- need the stored mepc
                        trap := unsigned(obs(n_used + 2).data) = to_unsigned(pc_m, 32);
                    end if;
                end if;

                if trap then
                    mepc := pc_m;
                    mpie_b := mie_b;
                    mie_b := '0';
                    n_trap := n_trap + 1;
                    if pc_m >= 16#101C# and pc_m <= 16#1024# then
                        trap_at(pc_m / 4) := trap_at(pc_m / 4) + 1;
                    end if;
                    if prev_mret then n_reentry := n_reentry + 1; end if;
                    prev_mret := false;
                    pc_m := 16#1100#;
                else
                    -- a store instruction needs its observation
                    exit when (pc_m = 16#1020# or (pc_m >= 16#1110# and pc_m <= 16#111C#)) and n_obs = n_used;
                    prev_mret := pc_m = 16#1120#;
                    case pc_m is
                        when 16#1010# => meie_b := '1';
                        when 16#1018# => mie_b := '1';
                        when 16#101C# => x4 := x4 + 1;
                        when 16#1020# => use_store(16#200#, x4);
                        when 16#1100# => x5 := x5 + 1;
                        when 16#1104# => x6 := unsigned(C_CAUSE(G_SRC));
                        when 16#1108# => x7 := to_unsigned(mepc, 32);
                        when 16#110C# => x8 := (others => '0'); x8(3) := mie_b; x8(7) := mpie_b;
                        when 16#1110# => use_store(16#300#, x5);
                        when 16#1114# => use_store(16#304#, x6);
                        when 16#1118# => use_store(16#308#, x7);
                        when 16#111C# => use_store(16#30C#, x8);
                        when others   => null;
                    end case;
                    if pc_m = 16#1024# then
                        pc_m := 16#101C#;
                    elsif pc_m = 16#1120# then
                        pc_m := mepc; mie_b := mpie_b; mpie_b := '1';
                    elsif (pc_m >= 16#1000# and pc_m < 16#1024#) or (pc_m >= 16#1100# and pc_m < 16#1120#) then
                        pc_m := pc_m + 4;
                    else
                        tb_error("model left the program at " & to_str(w(pc_m)) & " (wrong mepc stored?)");
                        pc_m := 16#101C#;
                    end if;
                    n_instr := n_instr + 1;
                end if;
                steps := steps + 1;
                exit when tb_error_count > 20;
            end loop;
        end procedure;

        -- one clock cycle with irq level i
        procedure cycle(i : std_logic) is
        begin
            irq <= i;                          -- right after a falling edge, sampled at the next rising one
            noise <= rnd.slv(3);               -- disabled sources: must be ignored
            wait until rising_edge(clk);
            irq_at_edge := i;
            wait until falling_edge(clk);
            -- the store port (M stage) of this cycle
            if is_x(WE) then
                tb_error("WE is " & to_str(WE));
            elsif WE /= "0000" then
                obs(n_obs) := (rez, WD, WE);
                n_obs := n_obs + 1;
            end if;
            -- F7: entering the handler needs irq at the edge that redirected the fetch
            if PC = x"00001100" and prev_pc /= x"00001100" then
                tb_check_equal(irq_at_edge, '1', "fetch jumped to mtvec without irq");
            end if;
            -- F6: held irq while fetching in the enabled loop must lead to a trap
            if irq_at_edge = '1' and unsigned(PC) >= 16#101C# and unsigned(PC) <= 16#1030# and mie_b = '1' then
                irq_run := irq_run + 1;
                if irq_run = C_MAX_LAT then
                    tb_error("irq held " & integer'image(C_MAX_LAT) & " cycles in the enabled loop, no trap");
                end if;
            else
                irq_run := 0;
            end if;
            if i = '1' and unsigned(PC) < 16#101C# then n_irq_setup := n_irq_setup + 1; end if;
            if i = '1' and unsigned(PC) >= 16#1100# then n_held_in_handler := n_held_in_handler + 1; end if;
            prev_pc := PC;
            advance;
        end procedure;

        variable level : std_logic := '0';
    begin
        rnd.seed(G_SEED);
        tb_info("core_irq_tb seed=" & integer'image(G_SEED) & " source=" & integer'image(G_SRC) &
                " (0 external, 1 timer, 2 software)");
        wait until falling_edge(clk);
        wait until falling_edge(clk);
        tb_check_equal(PC, x"00001000", "reset vector");
        tb_check_equal(fetch_a, x"00001000", "fetch address during reset = reset vector");
        rst <= '0';

        tb_info("T1: irq held during setup (MIE / mie bit still 0)");
        for k in 1 to 8 loop
            cycle('1');
        end loop;

        tb_info("T2: random irq level (short and long bursts) in loop, handler and on mret");
        tb_set_verbose(false);
        for k in 1 to G_N_CYCLES loop
            if rnd.bool(0.12) then level := not level; end if;
            if level = '1' and rnd.bool(0.02) then          -- a long burst: liveness / re-entry
                if unsigned(PC) >= 16#101C# and unsigned(PC) <= 16#1030# then n_long_burst := n_long_burst + 1; end if;
                for j in 1 to rnd.int(15, 30) loop
                    cycle('1');
                end loop;
            end if;
            cycle(level);
            exit when tb_error_count > 20;
        end loop;
        tb_set_verbose(true);

        tb_info("T3: irq low, drain: every observed store must be explained by the model");
        for k in 1 to 40 loop
            cycle('0');
        end loop;
        tb_check(n_obs - n_used <= 4, integer'image(n_obs - n_used) & " observed stores the model could not explain");

        tb_info(integer'image(n_trap) & " traps (at addi/sw/jal " & integer'image(trap_at(16#101C# / 4)) & "/" &
                integer'image(trap_at(16#1020# / 4)) & "/" & integer'image(trap_at(16#1024# / 4)) &
                "), " & integer'image(n_instr) & " instructions, " & integer'image(n_stores) & " stores checked, " &
                "irq in setup " & integer'image(n_irq_setup) & ", held in handler " &
                integer'image(n_held_in_handler) & ", re-entry right after mret " & integer'image(n_reentry) &
                ", long bursts " & integer'image(n_long_burst));
        for a in trap_at'range loop
            tb_check(trap_at(a) > 0, "coverage: no trap at PC " & to_str(w(4 * a)));
        end loop;
        tb_check(n_irq_setup > 0 and n_held_in_handler > 0 and n_reentry > 0 and n_long_burst > 0,
                 "coverage: irq corner cases");
        tb_check(n_stores > 100, "too few stores checked");

        if G_INJECT then
            tb_expect_errors(1, "E1: wrong store prediction must be caught");
            corrupt_n := n_stores + 1;
            for k in 1 to 20 loop
                cycle('0');
                exit when n_stores >= corrupt_n;
            end loop;
            tb_end_expect;
        end if;

        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process check;
end architecture sim;
