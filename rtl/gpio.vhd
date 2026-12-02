library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity gpio is
    port(
        clk     : in    std_logic;
        rst     : in    std_logic;
        pins    : inout std_logic_vector(31 downto 0);
        RD      : out   std_logic_vector(31 downto 0);
        WD      : in    std_logic_vector(31 downto 0);
        WE      : in    std_logic;
        address : in    std_logic_vector(31 downto 0)
    );
end entity gpio;

architecture RTL of gpio is
    signal oe : std_logic_vector(31 downto 0);
    signal out_reg : std_logic_vector(31 downto 0);
    signal sync1 : std_logic_vector(31 downto 0);
    signal inp_AFT_sync : std_logic_vector(31 downto 0);
    signal short_addr : std_logic_vector(2 downto 0);
    signal PREV_RD : std_logic_vector(31 downto 0) := (others => '0');
    
begin
    clocking : process (clk) is
    begin
        if rising_edge(clk) then
            if rst = '1' then
                oe <= (others => '0');
                sync1 <= (others => '0');
                out_reg <= (others => '0');
                inp_AFT_sync <= (others => '0');
            else
                sync1 <= pins;
                inp_AFT_sync <= sync1;
                if WE = '1' then
                    if short_addr = "001" then
                        out_reg <= WD;
                    elsif short_addr = "010" then
                        oe <= WD;
                    elsif short_addr = "011" then
                        out_reg <= out_reg or WD;
                    elsif short_addr = "100" then
                        out_reg <= out_reg and not WD;
                    elsif short_addr = "101" then
                        out_reg <= out_reg xor WD;
                    end if;
                end if;             
            end if;
            RD <= PREV_RD;
        end if;
    end process clocking;
    addrcheck : process(short_addr, inp_AFT_sync, out_reg, oe) is
        
    begin
        if short_addr = "000" then
            PREV_RD <= inp_AFT_sync;
        elsif short_addr = "001" then
            PREV_RD <= out_reg;
        elsif short_addr = "010" then
            PREV_RD <= oe;
        else
            PREV_RD <= (others => '0');
        end if;
        
    end process addrcheck;
    
    gen_pins : for i in 0 to 31 generate
        pins(i) <= out_reg(i) when oe(i) = '1' else 'Z';
    end generate;

    short_addr <= address(4 downto 2);
end architecture RTL;
