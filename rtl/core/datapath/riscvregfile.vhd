library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity riscvregfile is
    port(
        clk             : in  std_logic;
        read_idx_second : in  std_logic_vector(4 downto 0);
        read_idx_first  : in  std_logic_vector(4 downto 0);
        write_idx       : in  std_logic_vector(4 downto 0);
        read_out_first  : out std_logic_vector(31 downto 0);
        read_out_second : out std_logic_vector(31 downto 0);
        write_en        : in  std_logic;
        write_In        : in  std_logic_vector(31 downto 0)
    );
end entity riscvregfile;

architecture RTL of riscvregfile is
    constant zeros : std_logic_vector(4 downto 0) := (others => '0');
    
    type   MemRam    is array (31 downto 0) of std_logic_vector(31 downto 0);
    signal mem_array : MemRam := (others => (others => '0'));
    attribute ramstyle : string;
    attribute ramstyle of mem_array : signal is "logic";
begin
    clocking : process(clk) is
    begin
        if rising_edge(clk) then
            if write_en = '1' and TO_INTEGER(UNSIGNED(write_idx)) /= 0 then
                mem_array(TO_INTEGER(UNSIGNED(write_idx))) <= write_In;
            end if;
        end if;
    end process clocking;
    read_out_first  <= write_In when write_en = '1' and write_idx = read_idx_first and read_idx_first /= zeros else mem_array(TO_INTEGER(UNSIGNED(read_idx_first))) ;
    read_out_second  <= write_In when write_en = '1' and write_idx = read_idx_second and read_idx_second /= zeros else mem_array(TO_INTEGER(UNSIGNED(read_idx_second))) ;
end architecture RTL;
