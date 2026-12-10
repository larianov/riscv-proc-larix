library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity DataPath is
    port(
        clk           : in  std_logic;
        rst           : in  std_logic;
        PC_Src        : in  std_logic_vector(1 downto 0);
        ImmSrc        : in  std_logic_vector(2 downto 0);
        instr         : in  std_logic_vector(31 downto 0);
        instrD_DATAP  : out std_logic_vector(31 downto 0);
        AluSRCA       :     std_logic_vector(1 downto 0);
        AluSrcB       : in  std_logic;
        alu_control   : in  std_logic_vector(3 downto 0);
        RegWrite      : in  STD_LOGIC;
        REZ           : out std_logic_vector(31 downto 0);
        PC            : out std_logic_vector(31 downto 0);
        PC_OLD        : out std_logic_vector(31 downto 0);
        ReadData      : in  std_logic_vector(31 downto 0);
        Result_Src    : in  std_logic_vector(1 downto 0);
        WD            : out std_logic_vector(31 downto 0);
        JalrReg       : in  std_logic;
        TRAP          : in  std_logic;
        CSRwrite      : in  std_logic;
        CSRop         : in  std_logic_vector(1 downto 0);
        MRET          : in  std_logic;
        irq_ext       : in  std_logic;
        funct3M       : out std_logic_vector(2 downto 0);
        FlushE_C      : out STD_LOGIC;
        ValidE        : out std_logic;
        FlushM_C      : out std_logic;
        funct3W       : out std_logic_vector(2 downto 0);
        rezW          : out std_logic_vector(31 downto 0);
        mtip_ALARM    : in  std_logic;
        msip_IRQ_SOFT : in  std_logic;
        Fin_Irq       : out STD_LOGIC;
        DefineRead    : in  std_logic;
        DefineRead_M  : out std_logic;
        br_taken      : out std_logic
    );
end entity DataPath;

architecture RTL of DataPath is
    constant zeros : std_logic_vector(31 downto 0) := (others => '0');

    signal ForwardAE             : std_logic_vector(1 downto 0);
    signal ForwardBE             : std_logic_vector(1 downto 0);
    signal StallFT               : std_logic;
    signal StallF                : std_logic;
    signal StallDT               : std_logic;
    signal StallD                : std_logic;
    signal FlushD                : std_logic;
    signal FlushE                : std_logic;
    signal ResultW               : std_logic_vector(31 downto 0);
    signal PCPlus4M              : std_logic_vector(31 downto 0);
    signal ReadDataW             : std_logic_vector(31 downto 0);
    signal Alu_Result_W          : std_logic_vector(31 downto 0);
    signal PCPlus4W              : std_logic_vector(31 downto 0);
    signal RD2M                  : std_logic_vector(31 downto 0);
    signal instrD                : std_logic_vector(31 downto 0);
    signal Alu_Result_E          : std_logic_vector(31 downto 0);
    signal Alu_Result_M          : std_logic_vector(31 downto 0);
    signal RD1D                  : std_logic_vector(31 downto 0);
    signal RD1E                  : std_logic_vector(31 downto 0);
    signal RD2D                  : std_logic_vector(31 downto 0);
    signal RD2E                  : std_logic_vector(31 downto 0);
    signal PCF                   : STD_LOGIC_VECTOR(31 downto 0) := (others => '0');
    signal ImmExtD               : std_logic_vector(31 downto 0) := (others => '0');
    signal PCPlus4F              : STD_LOGIC_VECTOR(31 downto 0) := (others => '0');
    signal PCPlus4D              : std_logic_vector(31 downto 0);
    signal PCD                   : std_logic_vector(31 downto 0);
    signal PCE                   : std_logic_vector(31 downto 0);
    signal ImmExtE               : std_logic_vector(31 downto 0);
    signal PCPlus4E              : std_logic_vector(31 downto 0);
    signal PC_NEXT_OFFSET_E      : std_logic_vector(31 downto 0) := (others => '0');
    signal SrcAE                 : std_logic_vector(31 downto 0);
    signal SRcBE                 : std_logic_vector(31 downto 0);
    signal PC_Next_F             : std_logic_vector(31 downto 0) := (others => '0');
    signal PCtarget_E            : std_logic_vector(31 downto 0) := (others => '0');
    signal PC_NEXT_OFFSET_ZERO_E : std_logic_vector(31 downto 0);
    signal mtvec_handler_addr    : std_logic_vector(31 downto 0);
    signal mepc_ret_addr         : std_logic_vector(31 downto 0);
    signal CSR_RES               : std_logic_vector(31 downto 0);
    signal JalrRegE              : std_logic;
    signal RegWriteE             : STD_LOGIC;
    signal RegWriteM             : std_logic;
    signal RegWriteW             : std_logic;
    signal AluSrcBE              : std_logic;
    signal AluSRCAE              : std_logic_vector(1 downto 0);
    signal alu_controlE          : std_logic_vector(3 downto 0);
    signal Result_SrcE           : std_logic_vector(1 downto 0);
    signal Result_SrcM           : std_logic_vector(1 downto 0);
    signal Result_SrcW           : std_logic_vector(1 downto 0);
    signal instrE                : std_logic_vector(31 downto 0);
    signal instrM                : std_logic_vector(31 downto 0);
    signal instrW                : std_logic_vector(31 downto 0);
    signal INPUT_SRC_ARD         : std_logic_vector(31 downto 0);
    signal INPUT_SRC_BRD         : std_logic_vector(31 downto 0);
    signal FlushM                : std_logic;
    signal CsrWriteE             : std_logic;
    signal CsrOpE                : std_logic_vector(1 downto 0);
    signal CSR_RES_M             : std_logic_vector(31 downto 0);
    signal CSR_RES_W             : std_logic_vector(31 downto 0);
    signal DefineReadE           : std_logic;
    signal w_DATA                : std_logic_vector(31 downto 0);
    signal br_cond               : std_logic;
    signal br_eq                 : std_logic;
    signal br_lt                 : std_logic;
    signal br_ltu                : std_logic;
begin
    MuxHazardForwarding_inst_A : entity work.MuxHazardForwarding
        port map(
            S            => ForwardAE,
            Orig         => RD1E,
            Result_W     => ResultW,
            Alu_Result_M => Alu_Result_M,
            OutP         => INPUT_SRC_ARD
        );
    MuxHazardForwarding_inst_B : entity work.MuxHazardForwarding
        port map(
            S            => ForwardBE,
            Orig         => RD2E,
            Result_W     => ResultW,
            Alu_Result_M => Alu_Result_M,
            OutP         => INPUT_SRC_BRD
        );

    flopenrc_inst_INSTR : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushD,
            en  => StallD,
            d   => instr,
            q   => instrD
        );
    flopenrc_inst_PLUS4 : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushD,
            en  => StallD,
            d   => PCPlus4F,
            q   => PCPlus4D
        );
    flopenrc_inst_PCD : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushD,
            en  => StallD,
            d   => PCF,
            q   => PCD
        );

    pc_inst : entity work.pc
        port map(
            clk    => clk,
            rst    => rst,
            PC_Reg => PCF,
            PCNext => PC_Next_F,
            en     => StallF
        );
    PCPlus4_inst : entity work.PCPlus4
        port map(
            PC   => PCF,
            PC_O => PCPlus4F
        );

    flopenrc_inst_MUXJALE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => '1',
            d(0) => JalrReg,
            q(0) => JalrRegE
        );

    MuxJalr_inst : entity work.MuxJalr
        port map(
            PC_NOW      => PCE,
            RD1         => INPUT_SRC_ARD,
            JalrReg     => JalrRegE,
            PCtarget_IN => PCtarget_E
        );

    PCTarget_inst : entity work.PCTarget
        port map(
            PC       => PCtarget_E,
            offset   => ImmExtE,
            PCOFFSET => PC_NEXT_OFFSET_E
        );
    ZeroGen_inst : entity work.ZeroGen
        port map(
            INP  => PC_NEXT_OFFSET_E,
            OUTP => PC_NEXT_OFFSET_ZERO_E
        );

    Pc_mux_inst : entity work.Pc_mux
        port map(
            PCPlus4            => PCPlus4F,
            PCL                => PC_NEXT_OFFSET_ZERO_E,
            mtvec_handler_addr => mtvec_handler_addr,
            mepc_ret_addr      => mepc_ret_addr,
            S                  => PC_Src,
            PCOUT              => PC_Next_F
        );

    flopenrc_inst_REGE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => '1',
            d(0) => RegWrite,
            q(0) => RegWriteE
        );

    flopenrc_inst_REGM : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushM,
            en   => '1',
            d(0) => RegWriteE,
            q(0) => RegWriteM
        );
    flopenrc_inst_REGW : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => '0',
            en   => '1',
            d(0) => RegWriteM,
            q(0) => RegWriteW
        );
    flopenrc_inst_INSTRE : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => instrD,
            q   => instrE
        );
    flopenrc_inst_INSTRM : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushM,
            en  => '1',
            d   => instrE,
            q   => instrM
        );
    flopenrc_inst_INSTRW : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => '0',
            en  => '1',
            d   => instrM,
            q   => instrW
        );

    riscvregfile_inst : entity work.riscvregfile
        port map(
            clk             => clk,
            read_idx_second => instrD(24 downto 20),
            read_idx_first  => instrD(19 downto 15),
            write_idx       => instrW(11 downto 7),
            read_out_first  => RD1D,
            read_out_second => RD2D,
            write_en        => RegWriteW,
            write_In        => ResultW
        );

    flopenrc_inst_RD1 : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => RD1D,
            q   => RD1E
        );

    flopenrc_inst_RD2 : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => RD2D,
            q   => RD2E
        );

    flopenrc_inst_PCE : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => PCD,
            q   => PCE
        );

    flopenrc_inst_Immext : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => ImmExtD,
            q   => ImmExtE
        );
    flopenrc_inst_PC4D : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => PCPlus4D,
            q   => PCPlus4E
        );

    flopenrc_inst_CSRWRITEE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => '1',
            d(0) => CSRwrite,
            q(0) => CsrWriteE
        );
    flopenrc_inst_CSROPE : entity work.flopenrc
        generic map(
            WIDTH => 2
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => CSRop,
            q   => CsrOpE
        );

    CSRblock_inst : entity work.CSRblock
        port map(
            clk                => clk,
            rst                => rst,
            w_DATA             => w_DATA,
            mtvec_handler_addr => mtvec_handler_addr,
            mepc_ret_addr_in   => PCE,
            mepc_ret_addr_out  => mepc_ret_addr,
            TRAP               => TRAP,
            CSRwrite           => CSRwriteE,
            CSROp              => CsrOpE,
            CSRnum             => instrE(31 downto 20),
            irq_ext            => irq_ext,
            MRET               => MRET,
            Fin_Irq            => Fin_Irq,
            mtip_ALARM         => mtip_ALARM,
            msip_IRQ_SOFT      => msip_IRQ_SOFT,
            CSR_RES            => CSR_RES
        );
    flopenrc_inst_CSRRESM : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushM,
            en  => '1',
            d   => CSR_RES,
            q   => CSR_RES_M
        );

    flopenrc_inst_CSRRESW : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => '0',
            en  => '1',
            d   => CSR_RES_M,
            q   => CSR_RES_W
        );

    ImmGen_inst : entity work.ImmGen
        port map(
            imm     => instrD,
            imm_src => ImmSrc,
            imm_out => ImmExtD
        );

    flopenrc_inst_ALUSRCBE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => '1',
            d(0) => AluSrcB,
            q(0) => AluSrcBE
        );

    alu_muxSRCB_inst : entity work.alu_mux
        port map(
            rd2    => INPUT_SRC_BRD,
            imm    => ImmExtE,
            S      => AluSrcBE,
            muxout => SRcBE
        );

    flopenrc_inst_ALUSRCAE : entity work.flopenrc
        generic map(
            WIDTH => 2
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => AluSRCA,
            q   => AluSRCAE
        );

    SrcAMux_inst : entity work.SrcAMux
        port map(
            SrcA => INPUT_SRC_ARD,
            PC   => PCE,
            S    => AluSRCAE,
            Y    => SrcAE
        );
    flopenrc_inst_ALu_ControlE : entity work.flopenrc
        generic map(
            WIDTH => 4
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => alu_control,
            q   => alu_controlE
        );

    alu_inst : entity work.alu
        port map(
            A_input     => SrcAE,
            B_input     => SRcBE,
            alu_control => alu_controlE,
            res_out     => Alu_Result_E,
            Z           => open
        );

    flopenrc_inst_ALuM : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushM,
            en  => '1',
            d   => Alu_Result_E,
            q   => Alu_Result_M
        );
    flopenrc_inst_PC4M : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushM,
            en  => '1',
            d   => PCPlus4E,
            q   => PCPlus4M
        );
    flopenrc_inst : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushM,
            en  => '1',
            d   => INPUT_SRC_BRD,
            q   => RD2M
        );

    flopenrc_inst_ALu_W : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => '0',
            en  => '1',
            d   => Alu_Result_M,
            q   => Alu_Result_W
        );
    flopenrc_inst_PC4W : entity work.flopenrc
        generic map(
            WIDTH => 32
        )
        port map(
            clk => clk,
            rst => rst,
            clr => '0',
            en  => '1',
            d   => PCPlus4M,
            q   => PCPlus4W
        );

    flopenrc_inst_ResultSRCE : entity work.flopenrc
        generic map(
            WIDTH => 2
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushE,
            en  => '1',
            d   => Result_Src,
            q   => Result_SrcE
        );
    flopenrc_inst_ResultSRCM : entity work.flopenrc
        generic map(
            WIDTH => 2
        )
        port map(
            clk => clk,
            rst => rst,
            clr => FlushM,
            en  => '1',
            d   => Result_SrcE,
            q   => Result_SrcM
        );
    flopenrc_inst_SRCW : entity work.flopenrc
        generic map(
            WIDTH => 2
        )
        port map(
            clk => clk,
            rst => rst,
            clr => '0',
            en  => '1',
            d   => Result_SrcM,
            q   => Result_SrcW
        );

    flopenrc_inst_DefinereadE : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushE,
            en   => '1',
            d(0) => DefineRead,
            q(0) => DefineReadE
        );

    flopenrc_inst_DefinereadM : entity work.flopenrc
        generic map(
            WIDTH => 1
        )
        port map(
            clk  => clk,
            rst  => rst,
            clr  => FlushM,
            en   => '1',
            d(0) => DefineReadE,
            q(0) => DefineRead_M
        );

    result_mux_inst : entity work.result_mux
        port map(
            Result_Src => Result_SrcW,
            ReadData   => ReadDataW,
            ALU_Res    => Alu_Result_W,
            PC_4       => PCPlus4W,
            CSR_RES    => CSR_RES_W,
            Mux_Res    => ResultW
        );

    HazardController_inst : entity work.HazardController
        port map(
            StallF      => StallFT,
            StallD      => StallDT,
            FlushD      => FlushD,
            Rs1D        => instrD(19 downto 15),
            Rs2D        => instrD(24 downto 20),
            Rs1E        => instrE(19 downto 15),
            Rs2E        => instrE(24 downto 20),
            RDE         => instrE(11 downto 7),
            FlushE      => FlushE,
            PCsrcE      => PC_Src,
            ForwardAE   => ForwardAE,
            ForwardBE   => ForwardBE,
            Result_SrcE => Result_SrcE,
            RdM         => instrM(11 downto 7),
            RegWriteM   => RegWriteM,
            RDW         => instrW(11 downto 7),
            RegWriteW   => RegWriteW,
            Result_SrcM => Result_SrcM,
            TRAP        => TRAP,
            FlushM      => FlushM
        );
    FlushM_C     <= FlushM;
    WD           <= RD2M;
    instrD_DATAP <= instrD;
    ReadDataW    <= ReadData;
    PC           <= PCF when StallF = '0' or rst = '1' else PC_Next_F;
    PC_OLD       <= PCF;
    funct3W      <= instrW(14 downto 12);
    rezW         <= Alu_Result_W;
    REZ          <= Alu_Result_M;
    funct3M      <= instrM(14 downto 12);
    StallF       <= not StallFT;
    ValidE       <= '1' when instrE /= zeros else '0';
    StallD       <= not StallDT;
    w_DATA       <= INPUT_SRC_ARD when instrE(14) = '0' else (31 downto 5 => '0') & instrE(19 downto 15);
    FlushE_C     <= FlushE;

    br_eq  <= '1' when INPUT_SRC_ARD = INPUT_SRC_BRD else '0';
    br_lt  <= '1' when signed(INPUT_SRC_ARD) < signed(INPUT_SRC_BRD) else '0';
    br_ltu <= '1' when unsigned(INPUT_SRC_ARD) < unsigned(INPUT_SRC_BRD) else '0';

    br_cond <= br_eq when instrE(14) = '0' else -- beq/bne
               br_lt when instrE(13) = '0' else -- blt/bge
               br_ltu;                  -- bltu/bgeu
    br_taken <= br_cond xor instrE(12);
end architecture RTL;

