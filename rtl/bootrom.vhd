library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use ieee.std_logic_textio.all;

entity bootrom is
    generic(
        file_S : string   := "boot.hex";
        size   : positive := 64
    );
    port(
        PC        : in  std_logic_vector(31 downto 0);
        address   : in  std_logic_vector(31 downto 0);
        RD        : out std_logic_vector(31 downto 0);
        clk       : in  std_logic;
        instr_out : out std_logic_vector(31 downto 0)
    );
end entity bootrom;

architecture RTL of bootrom is
    type mem_arr is array (0 to size - 1) of std_logic_vector(31 downto 0);
    impure function ParseFile(file_S : string)
    return mem_arr is
        variable loc_arr : mem_arr := (others => (others => '0'));
        variable ln      : line;
        file     f       : text open READ_MODE is file_S;
        variable line_c  : integer := 0;
    begin
        for i in 0 to size - 1 loop
            if endfile(f) then
                exit;
            end if;
            readline(f, ln);
            if ln'length /= 0 then
                hread(ln, loc_arr(line_c));
                line_c := line_c + 1;
            end if;
        end loop;
        file_close(f);
        report "ROM loaded, words = " & integer'image(line_c);
        return loc_arr;
    end function ParseFile;


    -- synthesis translate_off
    signal uni_mem : mem_arr := ParseFile(file_S);
    -- synthesis translate_on

    -- synthesis read_comments_as_HDL on
    -- signal uni_mem : mem_arr;
    -- synthesis read_comments_as_HDL off

    attribute ram_init_file : string;
    attribute ram_init_file of uni_mem : signal is "boot_rom.mif";
begin

    clocking : process(clk) is
    begin
        if rising_edge(clk) then
            instr_out <= uni_mem(TO_INTEGER(SHIFT_RIGHT((UNSIGNED(PC)), 2)) mod size);
            RD        <= uni_mem(TO_INTEGER(SHIFT_RIGHT((UNSIGNED(address)), 2)) mod size);
        end if;
    end process clocking;
end architecture RTL;
