library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity unifiedmem is
    generic(
        size : positive := 16384
    );
    port(
        PC        : in  std_logic_vector(31 downto 0);
        instr_out : out std_logic_vector(31 downto 0);
        clk       : in  std_logic;
        address   : in  std_logic_vector(31 downto 0);
        wD        : in  std_logic_vector(31 downto 0);
        WE        : in  std_logic_vector(3 downto 0);
        RD        : out std_logic_vector(31 downto 0)
    );
end entity unifiedmem;

architecture RTL of unifiedmem is
    type   mem_arr  is array (0 to size - 1) of std_logic_vector(7 downto 0);
    signal index    : integer range 0 to size - 1 := 0;
    signal uni_mem1  : mem_arr                     := (others => (others => '0'));
    signal uni_mem2  : mem_arr                     := (others => (others => '0'));
    signal uni_mem3  : mem_arr                     := (others => (others => '0'));
    signal uni_mem4  : mem_arr                     := (others => (others => '0'));
    signal PC_Index : integer range 0 to size - 1 := 0;

begin
    process(clk)
    begin
        if rising_edge(clk) then
            if we /= "0000" then
                if WE(0) = '1' then
                    uni_mem1(index) <= wD(7 downto 0);
                end if;
                if WE(1) = '1' then
                    uni_mem2(index) <= wD(15 downto 8);
                end if;
                if WE(2) = '1' then
                    uni_mem3(index) <= wD(23 downto 16);
                end if;
                if WE(3) = '1' then
                    uni_mem4(index) <= wD(31 downto 24);
                end if;
            end if;
            instr_out <= uni_mem4(PC_Index) & uni_mem3(PC_Index) & uni_mem2(PC_Index) & uni_mem1(PC_Index);
            RD        <= uni_mem4(index) & uni_mem3(Index) & uni_mem2(Index) & uni_mem1(Index);
        end if;
    end process;
    PC_Index <= TO_INTEGER(SHIFT_RIGHT((UNSIGNED(PC)), 2)) mod size;
    index    <= TO_INTEGER(SHIFT_RIGHT((UNSIGNED(address)), 2)) mod size;
end architecture RTL;
