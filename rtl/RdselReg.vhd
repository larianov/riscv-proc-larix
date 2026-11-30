library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity RdselReg is
    port(
        clk : in std_logic;
        rst : in std_logic;
        RdselReg : in std_logic_vector(2 downto 0);
        RDsel : out std_logic_vector(2 downto 0)
    );
end entity RdselReg;

architecture RTL of RdselReg is
begin
    name : process (clk, rst) is
    begin
        if rst = '1' then
            RDsel <= (others => '0');    
        elsif rising_edge(clk) then
            RDsel <= RdselReg;
        end if;
    end process name;
end architecture RTL;
