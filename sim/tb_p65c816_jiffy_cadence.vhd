library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_p65c816_jiffy_cadence is
end entity;

architecture sim of tb_p65c816_jiffy_cadence is
    signal clock   : std_logic := '0';
    signal reset_n : std_logic := '0';
    signal d_in    : std_logic_vector(7 downto 0);
    signal d_out   : std_logic_vector(7 downto 0);
    signal address : std_logic_vector(23 downto 0);
    signal we      : std_logic;
    signal vda     : std_logic;
    signal vpa     : std_logic;
    signal stopped : boolean := false;
    signal dd00_read_index : natural range 0 to 6 := 0;
    signal dd00_data : std_logic_vector(7 downto 0) := X"00";
    signal result_seen : boolean := false;

    type t_ram is array (0 to 65535) of std_logic_vector(7 downto 0);
    signal ram : t_ram := (others => X"00");

    function program_byte(a : unsigned(15 downto 0)) return std_logic_vector is
    begin
        case to_integer(a) is
        -- CMD DOS 2.04 receive cadence from $E468 onward, with the initial
        -- PLA replaced by LDA #$00 so the sequence is self-contained.
        when 16#0200# => return X"A9"; -- LDA #$00
        when 16#0201# => return X"00";
        when 16#0202# => return X"8D"; -- STA $DD00
        when 16#0203# => return X"00";
        when 16#0204# => return X"DD";
        when 16#0205# => return X"85"; -- STA $A4
        when 16#0206# => return X"A4";
        when 16#0207# => return X"09"; -- ORA #$20
        when 16#0208# => return X"20";
        when 16#0209# => return X"48"; -- PHA
        when 16#020A# => return X"EA"; -- NOP
        when 16#020B# => return X"EA"; -- NOP
        when 16#020C# => return X"0D"; -- ORA $DD00
        when 16#020D# => return X"00";
        when 16#020E# => return X"DD";
        when 16#020F# => return X"4A"; -- LSR A
        when 16#0210# => return X"4A";
        when 16#0211# => return X"EA"; -- NOP
        when 16#0212# => return X"0D"; -- ORA $DD00
        when 16#0213# => return X"00";
        when 16#0214# => return X"DD";
        when 16#0215# => return X"4A";
        when 16#0216# => return X"4A";
        when 16#0217# => return X"45"; -- EOR $A4
        when 16#0218# => return X"A4";
        when 16#0219# => return X"4D"; -- EOR $DD00
        when 16#021A# => return X"00";
        when 16#021B# => return X"DD";
        when 16#021C# => return X"4A";
        when 16#021D# => return X"4A";
        when 16#021E# => return X"45"; -- EOR $A4
        when 16#021F# => return X"A4";
        when 16#0220# => return X"4D"; -- EOR $DD00
        when 16#0221# => return X"00";
        when 16#0222# => return X"DD";
        when 16#0223# => return X"85"; -- STA $A4
        when 16#0224# => return X"A4";
        when 16#0225# => return X"68"; -- PLA
        when 16#0226# => return X"2C"; -- BIT $DD00
        when 16#0227# => return X"00";
        when 16#0228# => return X"DD";
        when 16#0229# => return X"8D"; -- STA $DD00
        when 16#022A# => return X"00";
        when 16#022B# => return X"DD";
        when 16#022C# => return X"DB"; -- STP
        when 16#FFFC# => return X"00";
        when 16#FFFD# => return X"02";
        when others   => return X"00";
        end case;
    end function;
begin
    clock <= not clock after 8 ns;

    with dd00_read_index select dd00_data <=
        X"00" when 0,
        X"40" when 1,
        X"80" when 2,
        X"C0" when 3,
        X"00" when others;

    d_in <= dd00_data when address(15 downto 0) = X"DD00" else
            program_byte(unsigned(address(15 downto 0)))
                when unsigned(address(15 downto 0)) >= X"0200" or
                     unsigned(address(15 downto 0)) >= X"FFFC" else
            ram(to_integer(unsigned(address(15 downto 0))));

    i_cpu: entity work.P65C816
        port map (
            CLK => clock, RST_N => reset_n, CE => '1', RDY_IN => '1',
            NMI_N => '1', IRQ_N => '1', ABORT_N => '1',
            D_IN => d_in, D_OUT => d_out, A_OUT => address, WE => we,
            RDY_OUT => open, VPA => vpa, VDA => vda, MLB => open,
            VPB => open, OPFETCH => open, DEBUG_IR => open, DEBUG_PC => open,
            DEBUG_SP => open, DEBUG_PCLOAD_MODE => open,
            DEBUG_PCLOAD_PC => open, DEBUG_PCLOAD_DIN => open,
            DEBUG_PCLOAD_DR => open, DEBUG_PREV_PCLOAD_MODE => open,
            DEBUG_PREV_PCLOAD_PC => open, DEBUG_PREV_PCLOAD_IR => open,
            DEBUG_PREV_PCLOAD_SRC_PC => open, DEBUG_STATE => open);

    process(clock)
        variable cpu_cycle  : natural := 0;
        variable last_dd00  : natural := 0;
        variable dd00_count : natural := 0;
        variable delta      : natural;
    begin
        if rising_edge(clock) then
            if reset_n = '1' then
                cpu_cycle := cpu_cycle + 1;
                if vda = '1' and we = '0' then
                    ram(to_integer(unsigned(address(15 downto 0)))) <= d_out;
                    if address(15 downto 0) = X"00A4" and
                       dd00_read_index = 4
                    then
                        assert d_out = X"E4"
                            report "reconstructed byte was " & to_hstring(d_out) &
                                   ", expected E4"
                            severity failure;
                        result_seen <= true;
                    end if;
                end if;
                if vda = '1' and address(15 downto 0) = X"DD00" then
                    dd00_count := dd00_count + 1;
                    if dd00_count > 1 then
                        delta := cpu_cycle - last_dd00;
                        report "DD00 interval " & integer'image(dd00_count - 1) &
                               " = " & integer'image(delta) severity note;
                    end if;
                    last_dd00 := cpu_cycle;
                    if we = '1' and dd00_read_index < 6 then
                        dd00_read_index <= dd00_read_index + 1;
                    end if;
                    if dd00_count = 7 then
                        stopped <= true;
                    end if;
                end if;
            end if;
        end if;
    end process;

    process
    begin
        wait for 80 ns;
        wait until rising_edge(clock);
        reset_n <= '1';
        wait until stopped;
        wait for 1 ns;
        assert result_seen
            report "final reconstructed byte was not stored" severity failure;
        report "tb_p65c816_jiffy_cadence PASS" severity note;
        wait;
    end process;
end architecture;
