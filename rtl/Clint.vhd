library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity Clint is
    port(
        clk : in std_logic;
        rst : in std_logic;
        address : in std_logic_vector(15 downto 0);
        WD : in std_logic_vector(31 downto 0);
        WE : in std_logic_vector(3 downto 0);
        RD : out std_logic_vector(31 downto 0);
        mtip_ALARM : out std_logic;
        msip_IRQ_SOFT : out std_logic
    );
end entity Clint;


architecture RTL of Clint is
    signal mtime_ABS_TIME : std_logic_vector(63 downto 0) := (others => '0');
    signal mtimecmp : std_logic_vector(63 downto 0) := (others => '1');
    signal msip_IRQ_EN_IN_BETW : STD_LOGIC := '0';
begin
    clocking : process (clk, rst) is
    begin
        if rst = '1' then
            msip_IRQ_EN_IN_BETW <= '0';
            mtime_ABS_TIME <= (others => '0');
            mtimecmp <= (others => '1');
            mtip_ALARM <= '0';
            RD <= (others => '0');
        elsif rising_edge(clk) then
            mtime_ABS_TIME <= STD_LOGIC_VECTOR(UNSIGNED(mtime_ABS_TIME)+1);
            if address = x"BFF8" then
                if WE = "1111" then
                    mtime_ABS_TIME(31 downto 0) <= WD;
                end if;
                RD <= mtime_ABS_TIME(31 downto 0);
            elsif address = x"BFFC" then
                if WE = "1111" then
                    mtime_ABS_TIME(63 downto 32) <= WD;
                end if;
                RD <= mtime_ABS_TIME(63 downto 32);
            elsif address = x"4004" then
                if WE = "1111" then
                    mtimecmp(63 downto 32) <= WD;
                end if;
                RD <= mtimecmp(63 downto 32);
            elsif address = x"4000" then
                if WE = "1111" then
                    mtimecmp(31 downto 0) <= WD;
                end if;
                RD <= mtimecmp(31 downto 0);
            elsif address = x"0000" then
                if WE = "1111" then
                    msip_IRQ_EN_IN_BETW <= WD(0);
                end if;
                RD <= (31 downto 1 => ('0')) & msip_IRQ_EN_IN_BETW;
            else
                RD <= (others => '0');
            end if;
            if UNSIGNED(mtime_ABS_TIME) >= UNSIGNED(mtimecmp) then
                mtip_ALARM <= '1';
            else
                mtip_ALARM <= '0';
            end if;
        end if;
    end process clocking;
    msip_IRQ_SOFT <= msip_IRQ_EN_IN_BETW;
end architecture RTL;
