library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity UartBus is
    generic(
        freq : integer := 50000000;
        baud : positive range 1 to 10_000_000 := 115200;
        amm_data_bits : integer range 1 to 16 := 8;
        amm_stop_bits : integer range 1 to 4 := 1;
        en_pairity : integer := 0;
        pairity : STD_LOGIC := '0';
        fifo_size : integer range 1 to 16 := 16;
        rx_treshold_level : integer range 0 to 16 := 1
    );
    port(
        clk : in std_logic;
        rst : in std_logic;
        tx  : out std_logic;
        rx  : in std_logic;
        WD  : in std_logic_vector(31 downto 0);
        RD  : out std_logic_vector(31 downto 0);
        WE  : in STD_LOGIC;
        RE  : in std_logic;
        address : in std_logic_vector(31 downto 0)
    );
end entity UartBus;


architecture RTL of UartBus is
    signal send_byte : std_logic := '0';
    signal RD_BUFF : std_logic_vector(amm_data_bits-1 downto 0);   
    signal tx_fifo_full : std_logic;
    signal tx_busy : std_logic;
    signal tx_fifo_err : std_logic;
    signal rx_empty_fifo : std_logic;
    signal rx_fifo_err : std_logic;
    signal rx_uart_err : std_logic;
    signal read_byte : std_logic;
    signal RD_BUFF_REG : std_logic_vector(31 downto 0);
    signal RD_BUFF_REG_AFter : std_logic_vector(31 downto 0);
    signal CH : std_logic;
    signal CH_AFT : std_logic;
    
    
    
    
    
     
begin
    uart_inst : entity work.uart
        generic map(
            freq              => freq,
            baud              => baud,
            amm_data_bits     => amm_data_bits,
            amm_stop_bits     => amm_stop_bits,
            en_pairity        => en_pairity,
            pairity           => pairity,
            fifo_size         => fifo_size,
            rx_treshold_level => rx_treshold_level
        )
        port map(
            clk            => clk,
            rst            => rst,
            tx_enable      => '1',
            tx_line        => tx,
            place_for_tx   => WD(amm_data_bits-1 downto 0),
            send_byte      => send_byte,
            tx_fifo_full   => tx_fifo_full,
            tx_fifo_err    => tx_fifo_err,
            tx_busy        => tx_busy,
            rx_enable      => '1',
            rx_line        => rx,
            place_for_rx   => RD_BUFF,
            recieve_byte   => read_byte,
            rx_empty_fifo  => rx_empty_fifo,
            rx_fifo_err    => rx_fifo_err,
            rx_uart_err    => rx_uart_err,
            rx_water_level => open
        );
    Reading : process(address, RE, tx_fifo_err, rx_fifo_err, rx_uart_err, tx_busy, tx_fifo_full, rx_empty_fifo, RD_BUFF) is
    begin
        read_byte <= '0';
        RD_BUFF_REG <= (others => '0');
        CH <= '0';
        if RE = '1' then
            if address(3 downto 0) = "0100" then
                CH <= '1';
                RD_BUFF_REG <= (31 downto 6 => '0') & (tx_fifo_err & rx_fifo_err & rx_uart_err & tx_busy & tx_fifo_full & rx_empty_fifo);
            elsif address(3 downto 0) = "0000" then
                read_byte <= '1';
            end if;
        end if;
    end process Reading;
    Writing : process(WE, address) is
    begin
        send_byte <= '0';
        if WE = '1' and address(3 downto 0) = "0000" then
            send_byte <= '1';
        end if;
    end process Writing;
    clocking : process(clk) is
    begin
        if rising_edge(clk) then
            RD_BUFF_REG_AFter <= RD_BUFF_REG;
            CH_AFT <= CH;
        end if;
    end process clocking;
    
    RD <= (31 downto amm_data_bits => '0') & RD_BUFF when CH_AFT = '0' else RD_BUFF_REG_AFter;
end architecture RTL;
