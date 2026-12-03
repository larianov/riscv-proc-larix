library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity controlblock is
    port(
        clk          : in  std_logic;
        rst          : in  std_logic;
        instrD       : in  std_logic_vector(31 downto 0);
        zero         : in  STD_LOGIC;
        Illegal      : out std_logic;
        RegWrite     : out std_logic;
        ASrc         : out std_logic_vector(1 downto 0);
        BSrc         : out std_logic;
        ImmSrc       : out std_logic_vector(2 downto 0);
        alu_control  : out std_logic_vector(3 downto 0);
        PCsrc        : out STD_LOGIC_VECTOR(1 downto 0);
        Result_Src   : out std_logic_vector(1 downto 0);
        Mem_Write    : out std_logic;
        irq_From_Csr : in  STD_LOGIC;
        TRAP         : out STD_LOGIC;
        CSRop        : out STD_LOGIC_VECTOR(1 downto 0);
        CSWrite      : out STD_LOGIC;
        MRET         : out STD_LOGIC;
        JalrReg      : out std_logic;
        FlushE       : in  std_logic;
        ValidE       : in  STD_LOGIC;
        FlushM       : in  std_logic;
        DefineRead   : out STD_LOGIC
    );
end entity controlblock;

architecture RTL of controlblock is
    signal clr         : std_logic := '0';
    signal en          : std_logic := '1';
    signal Branch      : std_logic := '0';
    signal Jump        : std_logic;
    signal TRAP_INS    : std_logic := '0';
    signal MRET_R      : std_logic := '0';
    signal RegWrite_I  : std_logic := '0';
    signal MemWrite_D  : std_logic := '0';
    signal branchE     : std_logic;
    signal instrE      : std_logic_vector(31 downto 0);
    signal JumpE       : std_logic;
    signal Mem_Write_E : std_logic;
    signal MemWrite_M  : std_logic;
    signal MRETE       : std_logic;
    signal Ecall       : std_logic;
    signal EcallE      : std_logic;
    
begin
    ControlUnit_inst : entity work.ControlUnit
        port map(
            opcode      => instrd(6 downto 0),
            funct3      => instrd(14 downto 12),
            funct7      => instrd(31 downto 25),
            RegWrite    => RegWrite_I,
            ASrc        => ASrc,
            BSrc        => BSrc,
            Illegal     => Illegal,
            Branch      => Branch,
            ImmSrc      => ImmSrc,
            alu_control => alu_control,
            Mem_Write   => MemWrite_D,
            Result_Src  => Result_Src,
            JalrReg     => JalrReg,
            Jump        => Jump,
            rs1         => instrd(19 downto 15),
            MRET        => MRET_R,
            CSRwrite    => CSWrite,
            CSRop       => CSRop,
            DefineRead  => DefineRead,
            rs2         => instrD(24 downto 20),
            Ecall       => Ecall
        );

    flopenrc_inst_MemWriteE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => en,
            d(0) => MemWrite_D,
            q(0) => Mem_Write_E
        );
    flopenrc_inst_MemWriteM : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushM,
            en   => en,
            d(0) => Mem_Write_E,
            q(0) => MemWrite_M
        );
    flopenrc_inst_EcallE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => en,
            d(0)   => Ecall,
            q(0)   => EcallE
        );
    
    RegWrite  <= RegWrite_I;
    Mem_Write <= MemWrite_M;
    TRAP_INS  <= (irq_From_Csr and ValidE) or EcallE;
    TRAP      <= TRAP_INS;

    flopenrc_inst_zero : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => en,
            d(0) => branch,
            q(0) => branchE
        );
    flopenrc_inst_INSTRE : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => en,
            d   => instrD,
            q   => instrE
        );
    flopenrc_inst_JumpE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => en,
            d(0) => Jump,
            q(0) => JumpE
        );

    flopenrc_inst_MRETE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => en,
            d(0) => MRET_R,
            q(0) => MRETE
        );
    PCsrc <= "10" when TRAP_INS = '1' else
             "11" when MRETE = '1' else
             "01" when (branche = '1' and (zero xor instre(12) xor instrE(14)) = '1') or (JumpE = '1') else
             "00";
    MRET  <= MRETE;
end architecture RTL;