--------------------------------------------------------------------------------
-- core_tb : random-program testbench for the pipelined core against an instruction-level
--           RV32I model (no timing in the model: latency independent)
--
-- Spec: README "Supported instructions", "CSRs", top-level port meanings, RV32I semantics.
-- A pipeline must give exactly the results of executing the instructions one at a time, so
-- the expectations are architectural, not per cycle. irq = mtip = msip = 0 here (interrupts:
-- core_irq_tb), so mie.MEIE/MTIE/MSIE (bits 11/7/3) are plain read/write bits.
--   F1 every supported instruction does what RV32I says: R-type, I-type ALU, lui, auipc,
--      lb lh lw lbu lhu, sb sh sw, beq bne blt bge bltu bgeu, jal, jalr (bit 0 cleared),
--      csrrw csrrs csrrc (csrrs/csrrc with rs1 = x0 only read), csrrwi csrrsi csrrci (write
--      value = zimm, the 5-bit rs1 field zero-extended; csrrsi/csrrci with zimm = 0 only read),
--      fence / fence.i / wfi as no-ops
--      branch comparison corners are exercised per funct3: equal operands (bge/bgeu taken,
--      blt/bltu not), operands that differ in exactly one bit and operands whose signed and
--      unsigned order differ (blt vs bltu); a directed block after the prologue hits all of them
--      for every funct3, random branches with t = s xor (1 << k) add them anywhere in the body
--   F12 ecall (privileged spec): traps in program order, the instruction before it completes,
--      the ones after it do not; mepc <- PC of the ecall, mcause <- 0x0000_000B, MPIE <- MIE,
--      MIE <- 0, PC <- mtvec; mret: PC <- mepc, MIE <- MPIE, MPIE <- 1. An ecall skipped by a
--      taken branch / jump (wrong path) never traps.
--   F2 misaligned lh/lhu/lw read 0; misaligned sh/sw write nothing (WE = 0000)
--   F3 store interface: when WE /= 0000, rez = byte address, WE = exactly the stored byte
--      lanes, each enabled lane of WD carries the right byte of rs2; no other cycle stores
--   F4 hazards are invisible: back-to-back dependences (distance 1/2/3), load-use, CSR-use,
--      store data / branch operands / jalr base produced by the previous instruction
--   F5 control hazards are invisible: instructions fetched after a taken branch / jump are
--      never executed (no write, no store from the wrong path)
--   F6 illegal instructions are no-ops: no register write, no store, PC + 4
--   F7 x0 stays 0 (random rd includes x0)
--   F8 reset: PC = 0x0000_1000, fetch advances one word per cycle right after reset
--   F10 synchronous memory interface (instruction and data memories are registered BRAMs):
--      PC is the fetch address presented to the memory, instr is the word at the PC of the
--      previous rising edge; PC_OLD is the fetch-stage PC (the address of the word on instr
--      now). During reset PC = PC_OLD = 0x0000_1000, so the first instruction is ready when
--      reset drops. Load data (OUT_OF_MEMORY_DATA) is the word at the rez of the previous edge.
--   F9 the program finishes (no deadlock) and CPI stays < 3
--   F11 memory through the pipeline: a load after a store to the same word returns the merged
--      bytes (store in M, load in M the next cycle), also inside loops
-- Not checked here: the Illegal flag (decode-stage signal, also set for bubbles; covered by
-- controlblock_tb), rez outside store cycles, the per-cycle PC (speculative fetch).
--
-- Program (random per seed): prologue sets x1..x15 to random values, x31 = 0x1000 (jalr
-- base, never a destination) and mtvec = the ecall handler; body of random instructions on
-- x0..x15 with forward branches/jumps only, so it always terminates; epilogue "sw xN, 4N(x0)"
-- for N = 1..31 dumps every register on the store port (black-box final state); halt
-- "beq x0, x0, 0". The ecall handler (after the halt) reads mstatus / mcause / mepc into
-- x27 / x28 / x29 (register writes, so checked), writes mepc + 4 back and returns with mret.
-- x27..x29 are never random operands, and random CSR writes leave mtvec alone (it is only read).
-- Data memory: 256 words (byte address mod 1 KiB), initialised with a hash of the address; stores
-- change it (synchronous, byte lanes), so random loads often read stored data. The ISA model keeps
-- its own copy. Store -> load pairs through the same base (distance 1 / 2, offsets 0..3 for lane
-- merging) are generated on purpose.
-- Counted loops: "addi x30, x0, K ; straight-line body ; addi x30, x30, -1 ; bne/blt/bltu back"
-- (x30 is never a random operand; three nops before a loop keep forward jumps out of it), so
-- backward branches and repeated execution of the same instructions are covered.
-- Checking: the model produces two ordered streams, register writes (rd /= x0) and stores.
--   reg_mon compares the register file write port (white-box, VHDL-2008 external names:
--     the core has no retire port) with the first stream, in order,
--   st_mon compares the store port (black-box) with the second stream, in order.
--   Leftovers (lost writes), extra events (wrong-path / duplicated) and a stuck pipeline fail.
-- E1 wrong register write, E2 wrong store prediction must be caught.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tb_pkg.all;
use work.riscv_ref_pkg.all;

entity core_tb is
    generic(
        G_SEED   : positive := 1;
        G_INJECT : boolean  := true
    );
end entity core_tb;

architecture sim of core_tb is
    subtype word_t is std_logic_vector(31 downto 0);
    constant C_PERIOD : time := 10 ns;
    constant ROM_SIZE : positive := 2048;
    constant BASE     : natural := 16#1000#;     -- reset vector
    constant BASE_REG : natural := 31;           -- holds BASE, jalr base register
    constant N_REG    : natural := 15;           -- random instructions use x0..x15
    constant LOOP_REG : natural := 30;           -- loop counter, never a random operand
    constant HANDLER_I : natural := ROM_SIZE - 8;  -- ecall handler: ROM word index
    constant HANDLER  : natural := BASE + 4 * HANDLER_I;
    constant ECALL_W  : word_t := x"00000073";
    constant DMEM_WORDS : natural := 256;        -- data memory: byte address mod 1 KiB
    constant NOP      : word_t := x"00000013";
    constant HALT_W   : word_t := x"00000063";   -- beq x0, x0, 0
    type rom_t is array (0 to ROM_SIZE - 1) of word_t;

    signal clk     : std_logic;
    signal run     : boolean := true;
    signal done    : boolean := false;
    signal rst     : std_logic := '1';
    signal instr   : word_t := NOP;
    signal PC      : word_t;              -- PC_OLD of the core: fetch-stage PC
    signal fetch_a : word_t;              -- PC of the core: address presented to the memory
    signal Illegal : std_logic;
    signal rez     : word_t;
    signal WE      : std_logic_vector(3 downto 0);
    signal WD      : word_t;
    signal mem_rd  : word_t;
    signal rom     : rom_t := (others => NOP);
    signal halt_pc : natural := BASE;

    constant C_TCO    : time := 1 ns;
    signal program_ready, model_ready : boolean := false;
    signal n_retired  : positive := 1;
    signal n_reg_seen, n_st_seen : natural := 0;

    shared variable rnd   : tb_rand_t;
    shared variable reg_q : tb_queue_t;      -- expected register writes: rd(5) & value(32)
    shared variable st_q  : tb_queue_t;      -- expected stores: addr(32) & WE(4) & WD lanes(32, '-' = unused)

    ---------------------------------------------------------------- encoders (assembler)
    function u(v, n : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(v, n));
    end function;

    function enc_r(f7, rs2, rs1, f3, rd : natural) return word_t is
    begin
        return u(f7, 7) & u(rs2, 5) & u(rs1, 5) & u(f3, 3) & u(rd, 5) & "0110011";
    end function;

    function enc_i(op : std_logic_vector(6 downto 0); imm : integer; rs1, f3, rd : natural) return word_t is
    begin
        return std_logic_vector(to_signed(imm, 12)) & u(rs1, 5) & u(f3, 3) & u(rd, 5) & op;
    end function;

    function enc_s(imm : integer; rs2, rs1, f3 : natural) return word_t is
        variable o : std_logic_vector(11 downto 0) := std_logic_vector(to_signed(imm, 12));
    begin
        return o(11 downto 5) & u(rs2, 5) & u(rs1, 5) & u(f3, 3) & o(4 downto 0) & "0100011";
    end function;

    function enc_b(off : integer; rs2, rs1, f3 : natural) return word_t is
        variable o : std_logic_vector(12 downto 0) := std_logic_vector(to_signed(off, 13));
    begin
        return o(12) & o(10 downto 5) & u(rs2, 5) & u(rs1, 5) & u(f3, 3) & o(4 downto 1) & o(11) & "1100011";
    end function;

    function enc_j(off : integer; rd : natural) return word_t is
        variable o : std_logic_vector(20 downto 0) := std_logic_vector(to_signed(off, 21));
    begin
        return o(20) & o(10 downto 1) & o(11) & o(19 downto 12) & u(rd, 5) & "1101111";
    end function;

    function enc_u(imm20 : natural; rd : natural; op : std_logic_vector(6 downto 0)) return word_t is
    begin
        return u(imm20, 20) & u(rd, 5) & op;
    end function;

    function enc_csr(csr : std_logic_vector(11 downto 0); rs1, f3, rd : natural) return word_t is
    begin
        return csr & u(rs1, 5) & u(f3, 3) & u(rd, 5) & "1110011";
    end function;

    ---------------------------------------------------------------- data memory model
    type dmem_t is array (0 to DMEM_WORDS - 1) of word_t;

    function dmem_idx(addr : word_t) return natural is
    begin
        return to_integer(unsigned(addr(9 downto 2)));
    end function;

    function dmem_init return dmem_t is
        variable m : dmem_t;
        variable a : unsigned(31 downto 0);
    begin
        for i in m'range loop
            a := to_unsigned(4 * i, 32);
            m(i) := std_logic_vector(resize(a * unsigned'(x"9E3779B1"), 32) xor x"5A5AC3C3");
        end loop;
        return m;
    end function;
begin
    clock    : tb_clock(clk, C_PERIOD, run);
    watchdog : tb_watchdog(done, 2 ms);

    -- F10: synchronous memories (registered read, 1 cycle): instruction ROM at BASE (nop
    -- elsewhere) addressed by the core's PC port, data memory addressed by rez
    memory : process(clk)
        variable dm : dmem_t := dmem_init;
        variable i  : natural;
    begin
        if rising_edge(clk) then
            if unsigned(fetch_a) >= BASE and unsigned(fetch_a) < BASE + 4 * ROM_SIZE then
                instr <= rom((to_integer(unsigned(fetch_a)) - BASE) / 4);
            else
                instr <= NOP;
            end if;
            if is_x(rez) then
                mem_rd <= (others => 'X');
            else
                i := dmem_idx(rez);
                mem_rd <= dm(i);                                  -- read-first, like the BRAM
                if rst = '0' and not is_x(WE) then
                    for l in 0 to 3 loop
                        if WE(l) = '1' then dm(i)(8 * l + 7 downto 8 * l) := WD(8 * l + 7 downto 8 * l); end if;
                    end loop;
                end if;
            end if;
        end if;
    end process memory;

    dut : entity work.core
        port map(rst => rst, clk => clk, instr => instr, PC => fetch_a, PC_OLD => PC, Illegal => Illegal, rez => rez,
                 OUT_OF_MEMORY_DATA => mem_rd, WD => WD, WE => WE, irq => '0',
                 mtip_ALARM => '0', msip_IRQ_SOFT => '0');

    ---------------------------------------------------------------- program generator
    gen : process
        variable p   : rom_t := (others => NOP);
        variable n   : natural := 0;
        variable f3, kind : natural;
        variable st_base, n_body : natural;
        variable t_reg, bit_k : natural;
        variable imm_i : integer;
        type csr_array is array (natural range <>) of std_logic_vector(11 downto 0);
        -- mtvec (0x305) is not written at random (the ecall handler must stay reachable)
        constant CSRS : csr_array := (x"300", x"304", x"341", x"342", x"344", x"340");
        type word_array is array (natural range <>) of word_t;
        constant ILLEGALS : word_array := (
            x"00100073",  -- ebreak
            x"10200073",  -- sret
            x"00200073",  -- uret
            x"00008073",  -- ecall encoding with rs1 = 1
            x"12000073",  -- sfence.vma
            x"0000200F",  -- MISC-MEM funct3 = 2
            x"00004073",  -- SYSTEM funct3 = 4
            x"02208133",  -- mul (funct7 = 1)
            x"40209133",  -- sll with funct7 = 0x20
            x"4020C133",  -- xor with funct7 = 0x20
            x"0020B183",  -- load funct3 = 3 (ld)
            x"0020E183",  -- load funct3 = 6
            x"0020B023",  -- store funct3 = 3 (sd)
            x"0020C023",  -- store funct3 = 4
            x"00002063",  -- branch funct3 = 2
            x"00003063",  -- branch funct3 = 3
            x"00009067",  -- jalr funct3 = 1
            x"40209093",  -- slli with funct7 = 0x20
            x"0420D093",  -- srli with funct7 = 2
            x"00000000",  -- all zero
            x"FFFFFFFF",  -- all ones
            x"0000002B",  -- custom opcode
            x"00000057"); -- vector opcode
        constant NOPS_SYS : word_array := (
            x"0FF0000F",  -- fence iorw, iorw
            x"0330000F",  -- fence rw, rw
            x"8330000F",  -- fence.tso
            x"0000100F",  -- fence.i
            x"10500073"); -- wfi

        impure function r_reg return natural is
        begin
            return rnd.int_skewed(0, N_REG);
        end function;

        procedure emit(w : word_t) is
        begin
            p(n) := w;
            n := n + 1;
        end procedure;
    begin
        rnd.seed(G_SEED);
        -- prologue: x1..x15 random (lui + addi), x31 = BASE
        for r in 1 to N_REG loop
            emit(enc_u(rnd.int(0, 1048575), r, "0110111"));
            emit(enc_i("0010011", rnd.int(-2048, 2047), r, 0, r));
        end loop;
        emit(enc_u(BASE / 4096, BASE_REG, "0110111"));
        emit(enc_u((HANDLER + 2048) / 4096, 29, "0110111"));                      -- x29 = handler
        emit(enc_i("0010011", HANDLER - 4096 * ((HANDLER + 2048) / 4096), 29, 0, 29));
        emit(enc_csr(x"305", 29, 1, 0));                                           -- csrrw x0, mtvec, x29

        -- branch comparator corners, every funct3 (straight line, always executed): rs2 = rs1,
        -- rs2 = rs1 xor 0x8000_0000 (only the sign differs: signed and unsigned order disagree),
        -- rs2 = rs1 xor (1 << k); the shadow "addi t, t, 1" makes taken / not taken visible
        for b_i in 0 to 5 loop
            case b_i is
                when 0 => f3 := 0;
                when 1 => f3 := 1;
                when 2 => f3 := 4;
                when 3 => f3 := 5;
                when 4 => f3 := 6;
                when others => f3 := 7;
            end case;
            for pat in 0 to 2 loop
                st_base := rnd.int(1, N_REG);                                         -- s
                t_reg   := (st_base mod N_REG) + 1;                                   -- t /= s
                case pat is
                    when 0 => emit(enc_i("0010011", 0, st_base, 0, t_reg));           -- addi t, s, 0
                    when 1 => emit(enc_u(16#80000#, t_reg, "0110111"));               -- lui t, 0x80000
                              emit(enc_r(0, t_reg, st_base, 4, t_reg));               -- xor t, s, t
                    when others =>
                        bit_k := rnd.int(12, 30);
                        emit(enc_u(2 ** (bit_k - 12), t_reg, "0110111"));            -- lui t, 1 << (k - 12)
                        emit(enc_r(0, t_reg, st_base, 4, t_reg));                     -- xor t, s, t
                end case;
                emit(enc_b(8, st_base, t_reg, f3));                                   -- s vs t
                emit(enc_i("0010011", 1, t_reg, 0, t_reg));                           -- shadow: addi t, t, 1
                emit(enc_b(8, t_reg, st_base, f3));                                   -- t vs s (other order)
                emit(enc_i("0010011", 1, t_reg, 0, t_reg));
            end loop;
        end loop;

        -- body (stops early enough that the epilogue ends before the handler)
        while n < ROM_SIZE - 48 loop
            kind := rnd.int(0, 121);
            if kind < 22 then                                    -- R-type
                case rnd.int(0, 9) is
                    when 0 => emit(enc_r(0, r_reg, r_reg, 0, r_reg));
                    when 1 => emit(enc_r(32, r_reg, r_reg, 0, r_reg));
                    when 2 => emit(enc_r(32, r_reg, r_reg, 5, r_reg));
                    when others => emit(enc_r(0, r_reg, r_reg, rnd.int(1, 7), r_reg));
                end case;
            elsif kind < 40 then                                 -- I-type ALU
                f3 := rnd.int(0, 7);
                if f3 = 1 then
                    emit(enc_i("0010011", rnd.int(0, 31), r_reg, 1, r_reg));            -- slli
                elsif f3 = 5 then
                    emit(enc_i("0010011", rnd.int(0, 31) + 1024 * rnd.int(0, 1), r_reg, 5, r_reg));  -- srli / srai
                else
                    emit(enc_i("0010011", rnd.int_skewed(-2048, 2047), r_reg, f3, r_reg));
                end if;
            elsif kind < 50 then                                 -- loads, any base, any alignment
                case rnd.int(0, 4) is
                    when 0 => f3 := 0;
                    when 1 => f3 := 1;
                    when 2 => f3 := 2;
                    when 3 => f3 := 4;
                    when others => f3 := 5;
                end case;
                emit(enc_i("0000011", rnd.int(-2048, 2047), r_reg, f3, r_reg));
            elsif kind < 60 then                                 -- stores, any alignment
                emit(enc_s(rnd.int(-2048, 2047), r_reg, r_reg, rnd.int(0, 2)));
            elsif kind < 70 then                                 -- forward branches, all six
                case rnd.int(0, 5) is
                    when 0 => f3 := 0;
                    when 1 => f3 := 1;
                    when 2 => f3 := 4;
                    when 3 => f3 := 5;
                    when 4 => f3 := 6;
                    when others => f3 := 7;
                end case;
                if rnd.bool(0.25) then
                    -- operands that differ in exactly one bit (often the sign bit): t = s xor (1 << k)
                    st_base := rnd.int(0, N_REG);                          -- s
                    t_reg   := rnd.int(1, N_REG);                          -- t /= s, t /= x0
                    if t_reg = st_base then t_reg := (t_reg mod N_REG) + 1; end if;
                    if rnd.bool(0.4) then bit_k := 31; else bit_k := rnd.int(0, 30); end if;
                    if bit_k <= 10 then
                        emit(enc_i("0010011", 2 ** bit_k, 0, 0, t_reg));            -- addi t, x0, 1 << k
                    elsif bit_k = 11 then
                        emit(enc_i("0010011", 1024, 0, 0, t_reg));                  -- addi t, x0, 1024
                        emit(enc_r(0, t_reg, t_reg, 0, t_reg));                     -- add t, t, t
                    else
                        emit(enc_u(2 ** (bit_k - 12), t_reg, "0110111"));           -- lui t, 1 << (k - 12)
                    end if;
                    emit(enc_r(0, t_reg, st_base, 4, t_reg));                       -- xor t, s, t
                    if rnd.bool then
                        emit(enc_b(4 * rnd.int(2, 3), st_base, t_reg, f3));
                    else
                        emit(enc_b(4 * rnd.int(2, 3), t_reg, st_base, f3));
                    end if;
                elsif rnd.bool(0.3) then
                    emit(enc_b(4 * rnd.int(2, 3), rnd.int(0, N_REG), rnd.int(0, N_REG) mod 4, f3));   -- small regs: equal more often
                else
                    emit(enc_b(4 * rnd.int(2, 3), r_reg, r_reg, f3));
                end if;
            elsif kind < 74 then                                 -- jal forward
                emit(enc_j(4 * rnd.int(1, 3), r_reg));
            elsif kind < 76 and n < 480 then                     -- jalr x31 + odd imm -> bit 0 cleared
                emit(enc_i("1100111", 4 * (n + 1 + rnd.int(1, 2)) + rnd.int(0, 1), BASE_REG, 0, r_reg));
            elsif kind < 78 then                                 -- auipc xk,0 ; jalr rd, imm(xk): base from the previous instr
                -- branches / jumps reach at most 3 words ahead: two nops keep earlier ones from
                -- landing on the jalr and skipping the auipc (the base would be garbage)
                emit(NOP); emit(NOP);
                f3 := rnd.int(1, N_REG);
                emit(enc_u(0, f3, "0010111"));
                emit(enc_i("1100111", 4 * rnd.int(2, 3) + rnd.int(0, 1), f3, 0, r_reg));
            elsif kind < 84 then                                 -- lui / auipc
                if rnd.bool then
                    emit(enc_u(rnd.int(0, 1048575), r_reg, "0110111"));
                else
                    emit(enc_u(rnd.int(0, 1048575), r_reg, "0010111"));
                end if;
            elsif kind < 94 then                                 -- csrrw / csrrs / csrrc
                emit(enc_csr(CSRS(rnd.int(0, CSRS'length - 1)), r_reg, rnd.int(1, 3), r_reg));
            elsif kind < 100 then                                -- illegal: no-op
                emit(ILLEGALS(rnd.int(0, ILLEGALS'length - 1)));
            elsif kind < 105 then                                -- store -> load, same base
                st_base := rnd.int(1, N_REG);
                imm_i := 4 * rnd.int(-500, 500);
                f3 := rnd.int(0, 2);
                emit(enc_s(imm_i, r_reg, st_base, f3));
                if rnd.bool(0.5) then                            -- distance 2: an unrelated ALU op
                    emit(enc_i("0010011", rnd.int(-2048, 2047), rnd.int(0, N_REG), 4, (st_base mod N_REG) + 1));
                end if;
                case rnd.int(0, 4) is
                    when 0 => f3 := 0;
                    when 1 => f3 := 1;
                    when 2 => f3 := 2;
                    when 3 => f3 := 4;
                    when others => f3 := 5;
                end case;
                emit(enc_i("0000011", imm_i + rnd.int(0, 3), st_base, f3, r_reg));
            elsif kind >= 110 and kind < 113 then                -- csrrwi / csrrsi / csrrci, zimm skewed to 0 / 31
                if rnd.bool(0.3) then f3 := 0; else f3 := rnd.int_skewed(0, 31); end if;   -- f3 = zimm here
                emit(enc_csr(CSRS(rnd.int(0, CSRS'length - 1)), f3, rnd.int(5, 7), r_reg));
            elsif kind >= 113 and kind < 114 then                -- read mtvec (only read)
                emit(enc_csr(x"305", 0, 2, r_reg));
            elsif kind >= 114 and kind < 118 then                -- ecall
                -- directed context so the F12 corners do not depend on luck
                case rnd.int(0, 19) is
                    when 0 to 2 => emit(enc_csr(x"300", 8, 6, 0));             -- csrrsi x0, mstatus, 8: MIE = 1 (irq = 0 here)
                    when 3 to 5 => emit(enc_s(4 * rnd.int(0, 255), r_reg, 0, 2)); -- sw right before the ecall
                    when 6 to 7 => emit(enc_j(8, 0));                           -- jal x0, +8: the ecall is skipped
                    when others => null;
                end case;
                emit(ECALL_W);
            elsif kind >= 118 then                               -- fence / fence.i / wfi: no-ops
                emit(NOPS_SYS(rnd.int(0, NOPS_SYS'length - 1)));
            elsif n < ROM_SIZE - 80 then                         -- counted loop, backward branch
                emit(NOP); emit(NOP); emit(NOP);
                emit(enc_i("0010011", rnd.int(1, 4), 0, 0, LOOP_REG));                -- addi x30, x0, K
                n_body := rnd.int(1, 6);
                for k in 1 to n_body loop
                    case rnd.int(0, 4) is
                        when 0 => emit(enc_r(0, r_reg, r_reg, 0, r_reg));
                        when 1 => emit(enc_i("0010011", rnd.int(-2048, 2047), r_reg, 0, r_reg));
                        when 2 => emit(enc_s(4 * rnd.int(-500, 500), r_reg, rnd.int(1, N_REG), 2));
                        when 3 => emit(enc_i("0000011", 4 * rnd.int(-500, 500), rnd.int(1, N_REG), 2, r_reg));
                        when others => emit(enc_r(0, LOOP_REG, r_reg, 0, rnd.int(1, N_REG)));   -- reads x30
                    end case;
                end loop;
                emit(enc_i("0010011", -1, LOOP_REG, 0, LOOP_REG));                     -- addi x30, x30, -1
                case rnd.int(0, 2) is                                                  -- back to the body
                    when 0 => emit(enc_b(-4 * (n_body + 1), 0, LOOP_REG, 1));            -- bne x30, x0
                    when 1 => emit(enc_b(-4 * (n_body + 1), LOOP_REG, 0, 4));            -- blt x0, x30
                    when others => emit(enc_b(-4 * (n_body + 1), LOOP_REG, 0, 6));       -- bltu x0, x30
                end case;
            end if;
        end loop;

        -- epilogue: register dump through rez, then halt
        for r in 1 to 31 loop
            emit(enc_s(4 * r, r, 0, 2));                         -- sw xr, 4r(x0)
        end loop;
        halt_pc <= BASE + 4 * n;
        emit(HALT_W);
        assert n <= HANDLER_I report "program overlaps the ecall handler" severity failure;
        -- ecall handler
        n := HANDLER_I;
        emit(enc_csr(x"300", 0, 2, 27));                         -- csrrs x27, mstatus, x0
        emit(enc_csr(x"342", 0, 2, 28));                         -- csrrs x28, mcause, x0
        emit(enc_csr(x"341", 0, 2, 29));                         -- csrrs x29, mepc, x0
        emit(enc_i("0010011", 4, 29, 0, 29));                    -- addi  x29, x29, 4
        emit(enc_csr(x"341", 29, 1, 0));                         -- csrrw x0, mepc, x29
        emit(x"30200073");                                       -- mret
        rom <= p;
        program_ready <= true;
        wait;
    end process gen;

    ---------------------------------------------------------------- ISA model -> expected events
    -- Runs the generated program instruction by instruction (RV32I semantics, no timing) and
    -- pushes, in program order, every register write (rd /= x0) and every store that writes at
    -- least one byte. Called once, before reset is released.
    model : process
        type reg_array is array (0 to 31) of word_t;
        variable regs : reg_array := (others => (others => '0'));
        variable pc_m : natural := BASE;
        variable s_mie, s_mpie, s_meie, s_mtie, s_msie : std_logic := '0';
        variable s_mtvec, s_mepc, s_mcause : word_t := (others => '0');
        -- hazard bookkeeping: dynamic index of the last writer of each register and its kind
        type int_array is array (0 to 31) of integer;
        variable last_wr   : int_array := (others => -100);
        variable last_kind : int_array := (others => 0);     -- 0 ALU, 1 load, 2 PC+4, 3 CSR
        variable idx       : natural := 0;
        variable n_instr   : natural := 0;
        variable dm        : dmem_t := dmem_init;
        type st_idx_t is array (0 to DMEM_WORDS - 1) of integer;
        variable last_st   : st_idx_t := (others => -100);    -- dynamic index of the last store per word
        variable last_any_st : integer := -100;               -- dynamic index of the last store

        type count_t is record
            r, i, ld, ld_mis, st, st_mis, br_t, br_n, jal, jalr, lui, auipc, csr, csr_ro, ill, x0_wr,
            csri, csri_ro, nop_sys, ecall, ecall_skip, ecall_after_st, ecall_mie1, ecall_dep, mret,
            dep1, dep2, dep3, ld_use1, ld_use2, csr_use1, link_use, st_data_dep, br_dep1, jalr_dep1,
            ld_stored, st_ld1, st_ld2, back_t, back_n : natural;
        end record;
        variable cnt : count_t := (others => 0);
        type br_array is array (0 to 7) of natural;
        variable br_taken, br_not : br_array := (others => 0);
        -- branch comparator corners (per funct3): equal operands, signed / unsigned order disagree
        variable br_eqop, br_mix : br_array := (others => 0);
        variable br_1bit : br_array := (others => 0);   -- operands differ in exactly one bit
        variable br_sign_only : natural := 0;            -- ... and that bit is bit 31

        impure function csr_read(num : std_logic_vector(11 downto 0)) return word_t is
            variable v : word_t := (others => '0');
        begin
            case num is
                when x"300" => v(3) := s_mie; v(7) := s_mpie;
                when x"304" => v(11) := s_meie; v(7) := s_mtie; v(3) := s_msie;
                when x"305" => v := s_mtvec;
                when x"341" => v := s_mepc;
                when x"342" => v := s_mcause;
                when others => null;                              -- mip = 0 (irq, mtip, msip tied 0), unknown = 0
            end case;
            return v;
        end function;

        procedure csr_write(num : std_logic_vector(11 downto 0); v : word_t) is
        begin
            case num is
                when x"300" => s_mie := v(3); s_mpie := v(7);
                when x"304" => s_meie := v(11); s_mtie := v(7); s_msie := v(3);
                when x"305" => s_mtvec := v;
                when x"341" => s_mepc := v;
                when x"342" => s_mcause := v;
                when others => null;
            end case;
        end procedure;

        impure function load_val(f3 : natural; addr : word_t) return word_t is
            variable w    : word_t := dm(dmem_idx(addr));
            variable off  : natural := to_integer(unsigned(addr(1 downto 0)));
            variable size : natural;
            variable v    : word_t := (others => '0');
        begin
            case f3 is
                when 0 | 4 => size := 1;
                when 1 | 5 => size := 2;
                when others => size := 4;
            end case;
            if off mod size /= 0 then
                return x"00000000";
            end if;
            v(8 * size - 1 downto 0) := w(8 * (off + size) - 1 downto 8 * off);
            if (f3 = 0 or f3 = 1) and v(8 * size - 1) = '1' then
                v(31 downto 8 * size) := (others => '1');
            end if;
            return v;
        end function;

        -- count how far back the producer of a source register is (forwarding / stall coverage)
        procedure note_use(rs : natural; is_store_data, is_branch, is_jalr : boolean := false) is
            variable d : integer;
        begin
            if rs = 0 then return; end if;
            d := idx - last_wr(rs);
            if d = 1 then
                cnt.dep1 := cnt.dep1 + 1;
                if last_kind(rs) = 1 then cnt.ld_use1 := cnt.ld_use1 + 1; end if;
                if last_kind(rs) = 3 then cnt.csr_use1 := cnt.csr_use1 + 1; end if;
                if is_store_data then cnt.st_data_dep := cnt.st_data_dep + 1; end if;
                if is_branch then cnt.br_dep1 := cnt.br_dep1 + 1; end if;
                if is_jalr then cnt.jalr_dep1 := cnt.jalr_dep1 + 1; end if;
            elsif d = 2 then
                cnt.dep2 := cnt.dep2 + 1;
                if last_kind(rs) = 1 then cnt.ld_use2 := cnt.ld_use2 + 1; end if;
            elsif d = 3 then
                cnt.dep3 := cnt.dep3 + 1;
            end if;
            if last_kind(rs) = 2 and d <= 3 then cnt.link_use := cnt.link_use + 1; end if;
        end procedure;

        -- an ecall the taken branch / jump at pc_m skips (wrong path, must not trap)
        procedure note_skip(from_pc, to_pc : natural) is
        begin
            if to_pc > from_pc + 4 and to_pc <= BASE + 4 * ROM_SIZE then
                for a in (from_pc + 4 - BASE) / 4 to (to_pc - 4 - BASE) / 4 loop
                    if rom(a) = ECALL_W then cnt.ecall_skip := cnt.ecall_skip + 1; end if;
                end loop;
            end if;
        end procedure;

        -- one instruction of the ISA model
        procedure step(w : word_t) is
            variable op  : std_logic_vector(6 downto 0) := w(6 downto 0);
            variable diff : word_t;
            variable f3  : natural := to_integer(unsigned(w(14 downto 12)));
            variable f7  : natural := to_integer(unsigned(w(31 downto 25)));
            variable rd  : natural := to_integer(unsigned(w(11 downto 7)));
            variable rs1 : natural := to_integer(unsigned(w(19 downto 15)));
            variable rs2 : natural := to_integer(unsigned(w(24 downto 20)));
            variable a   : word_t := regs(rs1);
            variable b   : word_t := regs(rs2);
            variable c   : ctl_t := ref_decode(w);   -- only used for "is it legal"
            variable imm_i : word_t := std_logic_vector(resize(signed(w(31 downto 20)), 32));
            variable imm_s : word_t := std_logic_vector(resize(signed(std_logic_vector'(w(31 downto 25) & w(11 downto 7))), 32));
            variable imm_b : word_t := std_logic_vector(resize(signed(std_logic_vector'(w(31) & w(7) & w(30 downto 25) & w(11 downto 8) & '0')), 32));
            variable imm_j : word_t := std_logic_vector(resize(signed(std_logic_vector'(w(31) & w(19 downto 12) & w(20) & w(30 downto 21) & '0')), 32));
            variable imm_u : word_t := w(31 downto 12) & x"000";
            variable pcv   : word_t := std_logic_vector(to_unsigned(pc_m, 32));
            variable next_pc : natural := pc_m + 4;
            variable wr_val  : word_t;
            variable do_wr   : boolean := false;
            variable kind    : natural := 0;
            variable addr    : word_t;
            variable exp_we  : std_logic_vector(3 downto 0) := "0000";
            variable exp_wd  : word_t := (others => '-');
            variable size, off : natural;
            variable taken   : boolean;
            variable old     : word_t;
            variable tgt     : word_t;
            variable src     : word_t;
        begin
            if c.Illegal = '1' then
                cnt.ill := cnt.ill + 1;
            elsif op = "0110011" then                                     -- R-type
                note_use(rs1); note_use(rs2);
                wr_val := ref_alu(a, b, alu_code(f3, f7 = 32)); do_wr := true;
                cnt.r := cnt.r + 1;
            elsif op = "0010011" then                                     -- I-type ALU
                note_use(rs1);
                wr_val := ref_alu(a, imm_i, alu_code(f3, f3 = 5 and f7 = 32)); do_wr := true;
                cnt.i := cnt.i + 1;
            elsif op = "0000011" then                                     -- load
                note_use(rs1);
                addr := std_logic_vector(unsigned(a) + unsigned(imm_i));
                wr_val := load_val(f3, addr); do_wr := true; kind := 1;
                cnt.ld := cnt.ld + 1;
                if last_st(dmem_idx(addr)) >= 0 then cnt.ld_stored := cnt.ld_stored + 1; end if;
                if idx - last_st(dmem_idx(addr)) = 1 then cnt.st_ld1 := cnt.st_ld1 + 1; end if;
                if idx - last_st(dmem_idx(addr)) = 2 then cnt.st_ld2 := cnt.st_ld2 + 1; end if;
                if (f3 = 1 or f3 = 5) and addr(0) = '1' then cnt.ld_mis := cnt.ld_mis + 1; end if;
                if f3 = 2 and addr(1 downto 0) /= "00" then cnt.ld_mis := cnt.ld_mis + 1; end if;
            elsif op = "0100011" then                                     -- store
                note_use(rs1); note_use(rs2, is_store_data => true);
                addr := std_logic_vector(unsigned(a) + unsigned(imm_s));
                size := 2 ** f3;
                off  := to_integer(unsigned(addr(1 downto 0)));
                if off mod size = 0 then
                    for i in 0 to size - 1 loop
                        exp_we(off + i) := '1';
                        exp_wd(8 * (off + i) + 7 downto 8 * (off + i)) := b(8 * i + 7 downto 8 * i);
                        dm(dmem_idx(addr))(8 * (off + i) + 7 downto 8 * (off + i)) := b(8 * i + 7 downto 8 * i);
                    end loop;
                    last_st(dmem_idx(addr)) := idx;
                    last_any_st := idx;
                    st_q.push(addr & exp_we & exp_wd);
                else
                    cnt.st_mis := cnt.st_mis + 1;                         -- WE = 0000: invisible
                end if;
                cnt.st := cnt.st + 1;
            elsif op = "1100011" then                                     -- branch
                note_use(rs1, is_branch => true); note_use(rs2, is_branch => true);
                if a = b then br_eqop(f3) := br_eqop(f3) + 1; end if;
                diff := a xor b;
                if diff /= x"00000000" and (unsigned(diff) and (unsigned(diff) - 1)) = 0 then
                    br_1bit(f3) := br_1bit(f3) + 1;
                    if diff(31) = '1' then br_sign_only := br_sign_only + 1; end if;
                end if;
                if (signed(a) < signed(b)) /= (unsigned(a) < unsigned(b)) then br_mix(f3) := br_mix(f3) + 1; end if;
                case f3 is
                    when 0 => taken := a = b;
                    when 1 => taken := a /= b;
                    when 4 => taken := signed(a) < signed(b);
                    when 5 => taken := signed(a) >= signed(b);
                    when 6 => taken := unsigned(a) < unsigned(b);
                    when others => taken := unsigned(a) >= unsigned(b);
                end case;
                if taken then
                    next_pc := to_integer(unsigned(pcv) + unsigned(imm_b));
                    note_skip(pc_m, next_pc);
                    br_taken(f3) := br_taken(f3) + 1;
                    cnt.br_t := cnt.br_t + 1;
                else
                    br_not(f3) := br_not(f3) + 1;
                    cnt.br_n := cnt.br_n + 1;
                end if;
                if imm_b(31) = '1' then                                   -- backward (loop end)
                    if taken then cnt.back_t := cnt.back_t + 1; else cnt.back_n := cnt.back_n + 1; end if;
                end if;
            elsif op = "1101111" then                                     -- jal
                wr_val := std_logic_vector(to_unsigned(pc_m + 4, 32)); do_wr := true; kind := 2;
                next_pc := to_integer(unsigned(pcv) + unsigned(imm_j));
                note_skip(pc_m, next_pc);
                cnt.jal := cnt.jal + 1;
            elsif op = "1100111" then                                     -- jalr
                note_use(rs1, is_jalr => true);
                wr_val := std_logic_vector(to_unsigned(pc_m + 4, 32)); do_wr := true; kind := 2;
                tgt := std_logic_vector(unsigned(a) + unsigned(imm_i));
                tgt(0) := '0';
                next_pc := to_integer(unsigned(tgt));
                note_skip(pc_m, next_pc);
                cnt.jalr := cnt.jalr + 1;
            elsif op = "0110111" then                                     -- lui
                wr_val := imm_u; do_wr := true;
                cnt.lui := cnt.lui + 1;
            elsif op = "0010111" then                                     -- auipc
                wr_val := std_logic_vector(unsigned(pcv) + unsigned(imm_u)); do_wr := true;
                cnt.auipc := cnt.auipc + 1;
            elsif op = "0001111" then                                     -- fence / fence.i: no-op
                cnt.nop_sys := cnt.nop_sys + 1;
            elsif f3 = 0 then                                             -- SYSTEM funct3 0
                if w = ECALL_W then                                       -- ecall: trap
                    s_mepc := pcv;
                    s_mcause := x"0000000B";
                    s_mpie := s_mie;
                    s_mie := '0';
                    next_pc := to_integer(unsigned(s_mtvec));
                    cnt.ecall := cnt.ecall + 1;
                    if idx - last_any_st = 1 then cnt.ecall_after_st := cnt.ecall_after_st + 1; end if;
                    if s_mpie = '1' then cnt.ecall_mie1 := cnt.ecall_mie1 + 1; end if;
                    for r in 1 to 31 loop                                 -- a register written just before
                        if idx - last_wr(r) = 1 then cnt.ecall_dep := cnt.ecall_dep + 1; end if;
                    end loop;
                elsif w(31 downto 20) = x"302" then                       -- mret
                    next_pc := to_integer(unsigned(s_mepc));
                    s_mie := s_mpie;
                    s_mpie := '1';
                    cnt.mret := cnt.mret + 1;
                else                                                      -- wfi: no-op
                    cnt.nop_sys := cnt.nop_sys + 1;
                end if;
            else                                                          -- csrrw / csrrs / csrrc (+ i forms)
                if f3 >= 5 then
                    src := std_logic_vector(to_unsigned(rs1, 32));        -- zimm
                    cnt.csri := cnt.csri + 1;
                else
                    note_use(rs1);
                    src := a;
                    cnt.csr := cnt.csr + 1;
                end if;
                old := csr_read(w(31 downto 20));
                wr_val := old; do_wr := true; kind := 3;
                case f3 mod 4 is
                    when 1 => csr_write(w(31 downto 20), src);
                    when 2 => if rs1 /= 0 then csr_write(w(31 downto 20), old or src); else cnt.csr_ro := cnt.csr_ro + 1; end if;
                    when others => if rs1 /= 0 then csr_write(w(31 downto 20), old and not src); else cnt.csr_ro := cnt.csr_ro + 1; end if;
                end case;
                if f3 >= 6 and rs1 = 0 then cnt.csri_ro := cnt.csri_ro + 1; end if;
            end if;

            if do_wr then
                if rd = 0 then
                    cnt.x0_wr := cnt.x0_wr + 1;
                else
                    regs(rd) := wr_val;
                    reg_q.push(std_logic_vector(to_unsigned(rd, 5)) & wr_val);
                    last_wr(rd) := idx;
                    last_kind(rd) := kind;
                end if;
            end if;
            idx := idx + 1;
            pc_m := next_pc;
        end procedure;
    begin
        wait until program_ready;
        while pc_m /= halt_pc loop
            step(rom((pc_m - BASE) / 4));
            n_instr := n_instr + 1;
        end loop;
        n_retired <= n_instr;

        tb_info("model: " & integer'image(n_instr) & " instructions: R " & integer'image(cnt.r) & ", I " & integer'image(cnt.i) &
                ", load " & integer'image(cnt.ld) & " (misaligned " & integer'image(cnt.ld_mis) & "), store " &
                integer'image(cnt.st) & " (misaligned " & integer'image(cnt.st_mis) & "), branch taken/not " &
                integer'image(cnt.br_t) & "/" & integer'image(cnt.br_n) & ", jal " & integer'image(cnt.jal) &
                ", jalr " & integer'image(cnt.jalr) & ", lui/auipc " & integer'image(cnt.lui) & "/" &
                integer'image(cnt.auipc) & ", csr " & integer'image(cnt.csr) & " (read-only " &
                integer'image(cnt.csr_ro) & "), illegal " & integer'image(cnt.ill) & ", rd=x0 " & integer'image(cnt.x0_wr));
        tb_info("model system: csrr*i " & integer'image(cnt.csri) & " (zimm = 0 read-only " & integer'image(cnt.csri_ro) &
                "), fence/fence.i/wfi " & integer'image(cnt.nop_sys) & ", ecall " & integer'image(cnt.ecall) &
                " (right after a store " & integer'image(cnt.ecall_after_st) & ", with MIE = 1 " &
                integer'image(cnt.ecall_mie1) & ", after a register write " & integer'image(cnt.ecall_dep) &
                "), mret " & integer'image(cnt.mret) & ", ecalls skipped by a taken branch / jump " &
                integer'image(cnt.ecall_skip));
        tb_check(cnt.csri > 0 and cnt.csri_ro > 0 and cnt.nop_sys > 0 and cnt.ecall > 0 and cnt.mret = cnt.ecall and
                 cnt.ecall_after_st > 0 and cnt.ecall_mie1 > 0 and cnt.ecall_dep > 0 and cnt.ecall_skip > 0,
                 "coverage: a system-instruction case (csrr*i / fence / wfi / ecall) was never produced");
        tb_info("model hazards: use at distance 1/2/3 " & integer'image(cnt.dep1) & "/" & integer'image(cnt.dep2) & "/" &
                integer'image(cnt.dep3) & ", load-use d1/d2 " & integer'image(cnt.ld_use1) & "/" & integer'image(cnt.ld_use2) &
                ", csr-use d1 " & integer'image(cnt.csr_use1) & ", link use " & integer'image(cnt.link_use) &
                ", store data d1 " & integer'image(cnt.st_data_dep) & ", branch operand d1 " & integer'image(cnt.br_dep1) &
                ", jalr base d1 " & integer'image(cnt.jalr_dep1));
        tb_info("model memory / loops: loads of stored words " & integer'image(cnt.ld_stored) &
                ", store->load distance 1/2 " & integer'image(cnt.st_ld1) & "/" & integer'image(cnt.st_ld2) &
                ", backward branch taken/not " & integer'image(cnt.back_t) & "/" & integer'image(cnt.back_n));
        tb_check(cnt.ld_stored > 50 and cnt.st_ld1 > 5 and cnt.st_ld2 > 2 and cnt.back_t > 5 and cnt.back_n > 5,
                 "coverage: store->load through memory or loops were not exercised");
        tb_check(cnt.r > 0 and cnt.i > 0 and cnt.ld_mis > 0 and cnt.st_mis > 0 and cnt.jal > 0 and cnt.jalr > 0 and
                 cnt.lui > 0 and cnt.auipc > 0 and cnt.csr_ro > 0 and cnt.ill > 0 and cnt.x0_wr > 0,
                 "coverage: an instruction class was never executed");
        tb_check(cnt.dep1 > 0 and cnt.dep2 > 0 and cnt.dep3 > 0 and cnt.ld_use1 > 0 and cnt.ld_use2 > 0 and
                 cnt.csr_use1 > 0 and cnt.st_data_dep > 0 and cnt.br_dep1 > 0 and cnt.jalr_dep1 > 0,
                 "coverage: a hazard case (forwarding / load-use / CSR-use) was never produced");
        for f3 in 0 to 7 loop
            if f3 /= 2 and f3 /= 3 then
                tb_check(br_taken(f3) > 0 and br_not(f3) > 0,
                         "coverage: branch funct3=" & integer'image(f3) & " taken " & integer'image(br_taken(f3)) &
                         ", not taken " & integer'image(br_not(f3)));
                tb_check(br_eqop(f3) > 0 and br_1bit(f3) > 0 and (f3 < 4 or br_mix(f3) > 0),
                         "coverage: branch funct3=" & integer'image(f3) & " equal operands " & integer'image(br_eqop(f3)) &
                         ", one-bit difference " & integer'image(br_1bit(f3)) &
                         ", signed/unsigned order differ " & integer'image(br_mix(f3)));
            end if;
        end loop;
        tb_info("model branches: operands differing only in bit 31 " & integer'image(br_sign_only));
        tb_check(br_sign_only > 0, "coverage: branch operands differing only in the sign bit");
        model_ready <= true;
        wait;
    end process model;

    ---------------------------------------------------------------- monitors (always listening)
    -- register writes, in order, seen at the register file write port (it writes on the falling edge)
    reg_mon : process
        alias rf_we   is <<signal .core_tb.dut.DataPath_inst.riscvregfile_inst.write_en : std_logic>>;
        alias rf_idx  is <<signal .core_tb.dut.DataPath_inst.riscvregfile_inst.write_idx : std_logic_vector(4 downto 0)>>;
        alias rf_data is <<signal .core_tb.dut.DataPath_inst.riscvregfile_inst.write_In : std_logic_vector(31 downto 0)>>;
        variable e : std_logic_vector(36 downto 0);
        variable n : natural := 0;
    begin
        wait until falling_edge(clk);
        if rst = '0' then
            if is_x(rf_we) then
                tb_error("register file write enable is " & to_str(rf_we));
            elsif rf_we = '1' and rf_idx /= "00000" then
                if reg_q.is_empty then
                    tb_error("unexpected register write x" & integer'image(to_integer(unsigned(rf_idx))) &
                             " = " & to_str(rf_data) & " (the program has no more register writes)");
                else
                    e := reg_q.pop;
                    n := n + 1;
                    if G_INJECT and n = 10 then
                        tb_expect_errors(1, "E1: wrong register write prediction must be caught");
                        e(0) := not e(0);
                    end if;
                    tb_check_equal(rf_idx, e(36 downto 32), "register write #" & integer'image(n) & ": rd");
                    tb_check_equal(rf_data, e(31 downto 0), "register write #" & integer'image(n) & " to x" &
                                   integer'image(to_integer(unsigned(e(36 downto 32)))));
                    if G_INJECT and n = 10 then tb_end_expect; end if;
                end if;
                n_reg_seen <= n;
            end if;
        end if;
    end process reg_mon;

    -- stores, in order, seen on the data port (address on rez, byte lanes on WE, data on WD)
    st_mon : process
        variable e : std_logic_vector(67 downto 0);
        variable n : natural := 0;
    begin
        wait until falling_edge(clk);
        if rst = '0' then
            if is_x(WE) then
                tb_error("WE is " & to_str(WE));
            elsif WE /= "0000" then
                if st_q.is_empty then
                    tb_error("unexpected store WE=" & to_str(WE) & " addr=" & to_str(rez) & " WD=" & to_str(WD));
                else
                    e := st_q.pop;
                    n := n + 1;
                    if G_INJECT and n = 3 then
                        tb_expect_errors(1, "E2: wrong store prediction must be caught");
                        e(35) := not e(35);
                    end if;
                    tb_check_equal(rez, e(67 downto 36), "store #" & integer'image(n) & ": address");
                    tb_check_equal(WE, e(35 downto 32), "store #" & integer'image(n) & " to " & to_str(e(67 downto 36)) & ": WE");
                    tb_check(std_match(WD, e(31 downto 0)), "store #" & integer'image(n) & " to " & to_str(e(67 downto 36)) &
                             ": WD got " & to_str(WD) & ", expected lanes " & to_string(e(31 downto 0)));
                    if G_INJECT and n = 3 then tb_end_expect; end if;
                end if;
                n_st_seen <= n;
            end if;
        end if;
    end process st_mon;

    ---------------------------------------------------------------- main: reset, run, finish
    main : process
        variable cyc : natural := 0;
    begin
        tb_info("core_tb seed=" & integer'image(G_SEED));
        wait until model_ready;
        wait until falling_edge(clk);
        wait until falling_edge(clk);
        tb_check_equal(PC, x"00001000", "PC_OLD during reset (reset vector)");
        tb_check_equal(fetch_a, x"00001000", "PC (fetch address) during reset: reset vector read before reset drops");
        wait until rising_edge(clk);
        rst <= '0' after C_TCO;
        wait until rising_edge(clk);
        wait for C_TCO;
        tb_check_equal(PC, x"00001004", "PC_OLD one cycle after reset (first fetch done)");
        tb_check_equal(fetch_a, x"00001008", "PC (fetch address) one cycle after reset: one word ahead of PC_OLD");

        -- run until every expected write / store has been seen; a stuck pipeline ends here
        while not (reg_q.is_empty and st_q.is_empty) loop
            wait until rising_edge(clk);
            cyc := cyc + 1;
            if cyc > 8 * n_retired + 200 then
                tb_error("timeout: " & integer'image(reg_q.count) & " register writes and " &
                         integer'image(st_q.count) & " stores never happened (pipeline stuck or wrong path)");
                exit;
            end if;
            exit when tb_error_count > 20;           -- diverged: stop the flood
        end loop;
        tb_info(integer'image(n_retired) & " instructions in " & integer'image(cyc) & " cycles (CPI " &
                integer'image(100 * cyc / n_retired) & "/100), " & integer'image(n_reg_seen) & " register writes, " &
                integer'image(n_st_seen) & " stores checked");
        tb_check(cyc < 3 * n_retired, "performance: CPI >= 3 means stalls / flushes far beyond the hazards");

        tb_info("halt loop: no more writes or stores for 40 cycles");
        for i in 1 to 40 loop
            wait until rising_edge(clk);
        end loop;
        tb_check(n_reg_seen > 100 and n_st_seen > 31, "monitors saw too few events");

        done <= true;
        run  <= false;
        tb_finish;
        wait;
    end process main;
end architecture sim;
