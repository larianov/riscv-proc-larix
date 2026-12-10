library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity observable is
end entity;

architecture sim of observable is
    signal clk     : std_logic := '0';
    signal rst     : std_logic := '1';
    signal Illegal : std_logic;
begin
    dut : entity work.cpu
        port map(
            clk     => clk,
            rst     => rst,
            Illegal => Illegal,
            irq     => '0',
            tx      => open,
            rx      => '1',
            pins    => open
        );
    
    clk <= not clk after 5 ns;

    process
    begin
        wait for 20 ns;
        rst <= '0';
        for i in 1 to 100000 loop
            wait until falling_edge(clk);
        end loop;
        std.env.finish;
    end process;
end architecture;