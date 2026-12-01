library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity core is
    port(
        rst                : in  std_logic;
        clk                : in  std_logic;
        irq                : in  std_logic;
        instr              : in  std_logic_vector(31 downto 0);
        PC                 : out std_logic_vector(31 downto 0);
        PC_OLD             : out std_logic_vector(31 downto 0);
        Illegal            : out std_logic;
        rez                : out std_logic_vector(31 downto 0);
        OUT_OF_MEMORY_DATA : in  std_logic_vector(31 downto 0);
        WD                 : out std_logic_vector(31 downto 0);
        WE                 : out std_Logic_vector(3 downto 0);
        mtip_ALARM         : in  std_logic;
        msip_IRQ_SOFT      : in  std_logic;
        DefineRead_M       : out std_logic
    );
end entity core;
architecture RTL of core is
    signal zero        : std_logic                     := '0';
    signal Mem_Write   : STD_LOGIC                     := '0';
    signal RegWrite    : std_logic;
    signal ASrc        : std_logic_vector(1 downto 0);
    signal BSrc        : std_logic                     := '0';
    signal ImmSrc      : std_logic_vector(2 downto 0)  := (others => '0');
    signal alu_control : std_logic_vector(3 downto 0);
    signal PC_src      : std_logic_vector(1 downto 0)  := (others => '0');
    signal Result_Src  : std_logic_vector(1 downto 0);
    signal WD_Temp     : std_logic_vector(31 downto 0);
    signal temp_res    : std_logic_vector(31 downto 0) := (others => '0');
    signal READDATA    : std_logic_vector(31 downto 0);
    signal JalrReg     : std_logic;
    signal TRAP        : std_logic;
    signal instr_D     : std_Logic_vector(31 downto 0);
    signal CSRop       : std_logic_vector(1 downto 0);
    signal CSRwrite    : std_logic;
    signal MRET        : std_logic;
    signal funct3M     : std_logic_vector(2 downto 0);
    signal FlushE      : std_logic;
    signal ValidE      : std_logic;
    signal FlushM_C    : std_logic;
    signal REZW        : std_logic_vector(31 downto 0);
    signal funct3W     : std_logic_vector(2 downto 0);
    signal Fin_Irq     : STD_LOGIC;
    signal DefineRead  : std_logic;
begin
    DataPath_inst : entity work.DataPath
        port map(
            clk           => clk,
            rst           => rst,
            PC_Src        => PC_src,
            ImmSrc        => ImmSrc,
            instr         => instr,
            AluSrcB       => BSrc,
            AluSRCA       => ASrc,
            alu_control   => alu_control,
            RegWrite      => RegWrite,
            Zero          => Zero,
            REZ           => temp_res,
            PC            => PC,
            ReadData      => ReadData,
            Result_Src    => Result_Src,
            WD            => WD_Temp,
            JalrReg       => JalrReg,
            TRAP          => TRAP,
            CSRwrite      => CSRwrite,
            CSRop         => CSRop,
            MRET          => MRET,
            irq_ext       => irq,
            instrD_DATAP  => instr_D,
            funct3M       => funct3M,
            FlushE_C      => FlushE,
            ValidE        => ValidE,
            FlushM_C      => FlushM_C,
            PC_OLD        => PC_OLD,
            rezW          => REZW,
            funct3W       => funct3W,
            mtip_ALARM    => mtip_ALARM,
            msip_IRQ_SOFT => msip_IRQ_SOFT,
            Fin_Irq       => Fin_Irq,
            DefineRead    => DefineRead,
            DefineRead_M  => DefineRead_M
        );

    controlblock_inst : entity work.controlblock
        port map(
            clk          => clk,
            rst          => rst,
            instrD       => instr_D,
            zero         => zero,
            Illegal      => Illegal,
            RegWrite     => RegWrite,
            ASrc         => ASrc,
            BSrc         => BSrc,
            ImmSrc       => ImmSrc,
            alu_control  => alu_control,
            PCsrc        => PC_src,
            Result_Src   => Result_Src,
            Mem_Write    => Mem_Write,
            JalrReg      => JalrReg,
            irq_From_Csr => Fin_Irq,
            TRAP         => TRAP,
            CSRop        => CSRop,
            CSWrite      => CSRwrite,
            MRET         => MRET,
            FlushE       => FlushE,
            ValidE       => ValidE,
            FlushM       => FlushM_C,
            DefineRead   => DefineRead
        );

    WriteBlock_inst : entity work.WriteBlock
        port map(
            rd2         => WD_Temp,
            addr_2_bits => temp_res(1 downto 0),
            Mem_Write   => Mem_Write,
            funct3      => funct3M,
            WE          => WE,
            wD          => WD
        );

    ReadBlock_inst : entity work.ReadBlock
        port map(
            Memory_Data => OUT_OF_MEMORY_DATA,
            addr_2_bits => REZW(1 downto 0),
            funct3      => funct3w,
            ReadData    => READDATA
        );
    rez <= temp_res;
end architecture RTL;