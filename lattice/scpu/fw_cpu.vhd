-- Stands in for the Cyclone build's Nios system: a RISC-V with 32 KB of memory
-- and the same addresses, so the firmware in ../firmware runs unchanged.
--
--   00000000  32 KB memory, loaded with the firmware
--   00008000  JTAG UART: characters go to a ring in the mailbox (80-EF, words)
--   00008030  LED
--   00008060  gate: bit 0 opens it, bit 1 reports DDR2 calibrated
--   00008070  word from the Mac: 0 valid, 1 overrun, 2 armed, 15..8 kind
--   00008074  its data; reading it makes room for the next
--   00008800  mailbox, 256 words
--   04000000  scpu128_fw_bridge, 64 MB
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.core_pkg.all;
use work.fw_image_pkg.all;

entity fw_cpu is
    generic ( g_reset_clocks : positive );
    port (
        clock, reset     : in  std_logic;
        fw_waitrequest   : in  std_logic;
        fw_readdata      : in  std_logic_vector(31 downto 0);
        fw_readdatavalid : in  std_logic;
        fw_writedata     : out std_logic_vector(31 downto 0);
        fw_address       : out std_logic_vector(25 downto 0);
        fw_write         : out std_logic;
        fw_read          : out std_logic;
        fw_byteenable    : out std_logic_vector(3 downto 0);
        status           : in  std_logic_vector(223 downto 0);
        pc               : out std_logic_vector(15 downto 0);   -- for diagnosis
        armed            : out std_logic;
        host_reset       : out std_logic;
        gate             : out std_logic;
        ddr_ready        : out std_logic;
        led              : out std_logic );
end entity;

architecture rtl of fw_cpu is
    type t_state is (idle, ram_read, reg_read, bridge_request, bridge_data, bridge_settle);
    signal state     : t_state := idle;
    signal settle    : natural range 0 to 3 := 0;
    signal imem_req  : t_imem_req;
    signal imem_resp : t_imem_resp;
    signal dmem_req  : t_dmem_req;
    signal dmem_resp : t_dmem_resp;
    signal ram_ena   : std_logic;
    signal ram_we    : std_logic_vector(3 downto 0);
    signal ram_q     : std_logic_vector(31 downto 0);
    signal reg_ena   : std_logic;

    signal address   : std_logic_vector(25 downto 0) := (others => '0');
    signal wdata     : std_logic_vector(31 downto 0) := (others => '0');
    signal sel       : std_logic_vector(3 downto 0) := (others => '0');
    signal we        : std_logic := '0';

    signal box_we    : std_logic_vector(3 downto 0) := "0000";
    signal box_addr  : std_logic_vector(7 downto 0) := (others => '0');
    signal box_data  : std_logic_vector(31 downto 0) := (others => '0');
    signal ring      : unsigned(15 downto 0) := (others => '0');
    signal gate_i, ddr_i, led_i : std_logic := '0';
    signal rx_valid, rx_overrun, rx_taken, armed_i : std_logic := '0';
    signal rx_kind   : std_logic_vector(7 downto 0);
    signal rx_data   : std_logic_vector(31 downto 0);
    signal live      : std_logic_vector(255 downto 0);
begin
    gate      <= gate_i;
    ddr_ready <= ddr_i;
    led       <= led_i;
    pc        <= imem_req.adr_o(15 downto 0) when rising_edge(clock) and imem_req.ena_o = '1';
    armed     <= armed_i;

    i_core: entity work.core
        generic map ( g_mult => false, g_start_addr => X"00000000" )
        port map (
            clock => clock, reset => reset, irq => '0',
            imem_req => imem_req, imem_resp => imem_resp,
            dmem_req => dmem_req, dmem_resp => dmem_resp );

    -- Memory: one port fetches, the other loads and stores.
    ram_ena <= '1' when state = idle and dmem_req.ena_o = '1' and
                        unsigned(dmem_req.adr_o(31 downto 15)) = 0 else '0';
    ram_we  <= dmem_req.sel_o when ram_ena = '1' and dmem_req.we_o = '1' else "0000";
    imem_resp.ena_i <= '1';
    r_lane: for i in 0 to 3 generate
        signal ram : t_fw_lane := fw_lane(i);
    begin
        process(clock)
        begin
            if rising_edge(clock) then
                if imem_req.ena_o = '1' then
                    imem_resp.dat_i(8*i + 7 downto 8*i) <=
                        ram(to_integer(unsigned(imem_req.adr_o(14 downto 2))));
                end if;
            end if;
        end process;
        process(clock)
        begin
            if rising_edge(clock) then
                if ram_ena = '1' then
                    if ram_we(i) = '1' then
                        ram(to_integer(unsigned(dmem_req.adr_o(14 downto 2)))) <=
                            dmem_req.dat_o(8*i + 7 downto 8*i);
                    else
                        ram_q(8*i + 7 downto 8*i) <=
                            ram(to_integer(unsigned(dmem_req.adr_o(14 downto 2))));
                    end if;
                end if;
            end if;
        end process;
    end generate;

    dmem_resp.ena_i <= '1' when state = idle else '0';
    fw_address      <= address(25 downto 2) & "00";
    fw_writedata    <= wdata;
    fw_byteenable   <= sel;
    fw_write        <= '1' when state = bridge_request and we = '1' else '0';
    fw_read         <= '1' when state = bridge_request and we = '0' else '0';
    reg_ena         <= '1' when state = idle and dmem_req.ena_o = '1' and ram_ena = '0' and
                                dmem_req.adr_o(26) = '0' else '0';

    process(clock)
        variable a : std_logic_vector(11 downto 0);
    begin
        if rising_edge(clock) then
            box_we   <= "0000";
            rx_taken <= '0';
            a := dmem_req.adr_o(11 downto 2) & "00";

            case state is
            when idle =>
                address <= dmem_req.adr_o(25 downto 0);
                wdata   <= dmem_req.dat_o;
                sel     <= dmem_req.sel_o;
                we      <= dmem_req.we_o;
                if ram_ena = '1' then
                    if dmem_req.we_o = '0' then
                        state <= ram_read;
                    end if;
                elsif reg_ena = '1' then
                    if dmem_req.we_o = '0' then
                        state <= reg_read;
                    elsif a(11) = '1' then
                        box_we   <= dmem_req.sel_o;
                        box_addr <= a(9 downto 2);
                        box_data <= dmem_req.dat_o;
                    elsif a = X"000" then
                        -- 112 words, from 80 up to EF.
                        case ring(1 downto 0) is
                        when "00"   => box_we <= "0001";
                        when "01"   => box_we <= "0010";
                        when "10"   => box_we <= "0100";
                        when others => box_we <= "1000";
                        end case;
                        box_addr <= '1' & std_logic_vector(ring(8 downto 2));
                        box_data <= dmem_req.dat_o(7 downto 0) & dmem_req.dat_o(7 downto 0) &
                                    dmem_req.dat_o(7 downto 0) & dmem_req.dat_o(7 downto 0);
                        if ring(8 downto 0) = 447 then
                            ring <= (ring(15 downto 9) + 1) & "000000000";
                        else
                            ring <= ring + 1;
                        end if;
                    elsif a = X"030" then
                        led_i <= dmem_req.dat_o(0);
                    elsif a = X"060" then
                        gate_i <= dmem_req.dat_o(0);
                        ddr_i  <= dmem_req.dat_o(1);
                    end if;
                elsif dmem_req.ena_o = '1' then
                    state <= bridge_request;
                end if;

            when ram_read =>
                dmem_resp.dat_i <= ram_q;
                state <= idle;

            when reg_read =>
                dmem_resp.dat_i <= (others => '0');
                if address(11 downto 2) = "0000000001" then     -- always room
                    dmem_resp.dat_i(31 downto 16) <= X"FFFF";
                elsif address(11 downto 2) = "0000011000" then
                    dmem_resp.dat_i(1 downto 0) <= ddr_i & gate_i;
                elsif address(11 downto 2) = "0000011100" then
                    dmem_resp.dat_i(15 downto 8) <= rx_kind;
                    dmem_resp.dat_i(2 downto 0) <= armed_i & rx_overrun & (rx_valid and not rx_taken);
                elsif address(11 downto 2) = "0000011101" then
                    dmem_resp.dat_i <= rx_data;
                    rx_taken <= '1';
                end if;
                state <= idle;

            when bridge_request =>
                if fw_waitrequest = '0' then
                    if we = '1' then
                        settle <= 3;
                        state  <= bridge_settle;
                    else
                        state <= bridge_data;
                    end if;
                end if;

            -- What debug_select selects takes two clocks to appear.
            when bridge_settle =>
                if settle = 0 then
                    state <= idle;
                else
                    settle <= settle - 1;
                end if;

            when bridge_data =>
                if fw_readdatavalid = '1' then
                    dmem_resp.dat_i <= fw_readdata;
                    state <= idle;
                end if;
            end case;

            if reset = '1' then
                state  <= idle;
                gate_i <= '0';
                ddr_i  <= '0';
                led_i  <= '0';
                ring   <= (others => '0');
            end if;
        end if;
    end process;

    live <= status & X"000" & '0' & armed_i & ddr_i & gate_i & std_logic_vector(ring);
    i_port: entity work.jtag_port
        generic map ( g_reset_clocks => g_reset_clocks )
        port map (
            clock => clock, reset => reset, we => box_we, address => box_addr, wdata => box_data,
            status => live, rx_valid => rx_valid, rx_overrun => rx_overrun, rx_kind => rx_kind,
            rx_data => rx_data, rx_taken => rx_taken, armed => armed_i, host_reset => host_reset );
end architecture;
