library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Passive scope-free observer for Mario's VSP sequence. A complete physical
-- $17,$16,$16,$17 D011 write pattern is correlated with the preceding target
-- D012 read and with accepted slow CPU steps. Nothing in this block feeds the
-- CPU, DMA scheduler, or slot pins.
entity vsp_irq_observer is
port (
    clock           : in  std_logic;
    reset           : in  std_logic;
    irq_n           : in  std_logic;
    phi2_fall       : in  std_logic;
    d011_write      : in  std_logic;
    d011_data       : in  std_logic_vector(7 downto 0);
    d012_read_done  : in  std_logic;
    d012_data       : in  std_logic_vector(7 downto 0);
    slow_cpu_step   : in  std_logic;
    slow_rdy_block  : in  std_logic;
    slow_ba_block   : in  std_logic;
    debug_select    : in  std_logic_vector(7 downto 0);
    debug_data      : out std_logic_vector(7 downto 0));
end entity;

architecture rtl of vsp_irq_observer is
    type t_byte4 is array (0 to 3) of unsigned(7 downto 0);
    type t_byte5 is array (0 to 4) of unsigned(7 downto 0);

    signal candidate_age        : t_byte4 := (others => X"00");
    signal candidate_d012_age   : unsigned(7 downto 0) := X"00";
    signal candidate_step_count : unsigned(7 downto 0) := X"00";
    signal candidate_d012_data  : std_logic_vector(7 downto 0) := X"00";
    signal candidate_d012_valid : std_logic := '0';
    signal candidate_rdy_seen   : std_logic := '0';
    signal candidate_ba_seen    : std_logic := '0';

    -- Index 0..4 corresponds to first physical write age 114..118. The
    -- per-age table preserves the correlation that the earlier min/max-only
    -- observer discarded.
    signal d012_age_by_age : t_byte5 := (others => X"FF");
    signal step_by_age     : t_byte5 := (others => X"FF");
    signal seen_age        : std_logic_vector(4 downto 0) := (others => '0');
    signal data35_seen     : std_logic_vector(4 downto 0) := (others => '0');
    signal data36_seen     : std_logic_vector(4 downto 0) := (others => '0');
    signal d012_age_var    : std_logic_vector(4 downto 0) := (others => '0');
    signal step_var        : std_logic_vector(4 downto 0) := (others => '0');
    signal d012_age_var_any : std_logic := '0';
    signal step_var_any     : std_logic := '0';
    signal sequence_seen   : std_logic := '0';
    signal missing_d012    : std_logic := '0';
    signal age_outside     : std_logic := '0';
    signal rdy_seen_any    : std_logic := '0';
    signal ba_seen_any     : std_logic := '0';
    signal multiple_d012   : std_logic := '0';

    signal irq_age          : unsigned(7 downto 0) := (others => '0');
    signal irq_valid        : std_logic := '0';
    signal d012_age         : unsigned(7 downto 0) := (others => '0');
    signal d012_data_q      : std_logic_vector(7 downto 0) := X"00";
    signal d012_valid       : std_logic := '0';
    signal steps_since_d012 : unsigned(7 downto 0) := (others => '0');
    signal rdy_since_d012   : std_logic := '0';
    signal ba_since_d012    : std_logic := '0';
    signal match_index      : unsigned(1 downto 0) := (others => '0');
    signal match_active     : std_logic := '0';

    signal irq_prev        : std_logic := '1';
    signal d011_meta       : std_logic := '0';
    signal d011_sync       : std_logic := '0';
    signal d011_prev       : std_logic := '0';
    signal data_meta       : std_logic_vector(7 downto 0) := (others => '0');
    signal data_sync       : std_logic_vector(7 downto 0) := (others => '0');
begin
    d012_age_var_any <= '1' when d012_age_var /= "00000" else '0';
    step_var_any <= '1' when step_var /= "00000" else '0';

    process(debug_select, d012_age_by_age, step_by_age, seen_age,
            data35_seen, data36_seen, d012_age_var_any, step_var_any,
            sequence_seen, missing_d012, age_outside, rdy_seen_any,
            ba_seen_any, multiple_d012)
    begin
        case debug_select is
        when X"70" => debug_data <= std_logic_vector(d012_age_by_age(0));
        when X"71" => debug_data <= std_logic_vector(d012_age_by_age(1));
        when X"72" => debug_data <= std_logic_vector(d012_age_by_age(2));
        when X"73" => debug_data <= std_logic_vector(d012_age_by_age(3));
        when X"74" => debug_data <= std_logic_vector(d012_age_by_age(4));
        when X"75" => debug_data <= std_logic_vector(step_by_age(0));
        when X"76" => debug_data <= std_logic_vector(step_by_age(1));
        when X"77" => debug_data <= std_logic_vector(step_by_age(2));
        when X"78" => debug_data <= std_logic_vector(step_by_age(3));
        when X"79" => debug_data <= std_logic_vector(step_by_age(4));
        when X"7A" => debug_data <= "000" & seen_age;
        when X"7B" => debug_data <= "000" & data35_seen;
        when X"7C" => debug_data <= "000" & data36_seen;
        when X"7D" => debug_data <= age_outside & missing_d012 &
                                           sequence_seen &
                                           d012_age_var_any & step_var_any &
                                           rdy_seen_any & ba_seen_any &
                                           multiple_d012;
        when X"7E" => debug_data <= X"AD";
        when others => debug_data <= X"00";
        end case;
    end process;

    process(clock)
        variable irq_fell  : boolean;
        variable age_index : integer;
    begin
        if rising_edge(clock) then
            irq_fell := irq_prev = '1' and irq_n = '0';
            irq_prev <= irq_n;

            -- The pin write-enable is generated in the 250 MHz domain and is
            -- high for most of PHI2-high. Synchronize the level and its byte,
            -- then detect one edge per physical write in this 62.5 MHz block.
            d011_meta <= d011_write;
            d011_sync <= d011_meta;
            d011_prev <= d011_sync;
            data_meta <= d011_data;
            data_sync <= data_meta;

            if reset = '1' or debug_select = X"7F" then
                candidate_age        <= (others => X"00");
                candidate_d012_age   <= X"00";
                candidate_step_count <= X"00";
                candidate_d012_data  <= X"00";
                candidate_d012_valid <= '0';
                candidate_rdy_seen   <= '0';
                candidate_ba_seen    <= '0';
                d012_age_by_age      <= (others => X"FF");
                step_by_age          <= (others => X"FF");
                seen_age             <= (others => '0');
                data35_seen          <= (others => '0');
                data36_seen          <= (others => '0');
                d012_age_var         <= (others => '0');
                step_var             <= (others => '0');
                sequence_seen        <= '0';
                missing_d012         <= '0';
                age_outside          <= '0';
                rdy_seen_any         <= '0';
                ba_seen_any          <= '0';
                multiple_d012        <= '0';
                irq_age              <= (others => '0');
                irq_valid            <= '0';
                d012_age             <= (others => '0');
                d012_data_q          <= X"00";
                d012_valid           <= '0';
                steps_since_d012     <= (others => '0');
                rdy_since_d012       <= '0';
                ba_since_d012        <= '0';
                match_index          <= (others => '0');
                match_active         <= '0';
                irq_prev             <= '1';
                d011_meta            <= '0';
                d011_sync            <= '0';
                d011_prev            <= '0';
                data_meta            <= (others => '0');
                data_sync            <= (others => '0');
            else
                if irq_fell then
                    irq_age          <= (others => '0');
                    irq_valid        <= '1';
                    d012_valid       <= '0';
                    steps_since_d012 <= (others => '0');
                    rdy_since_d012   <= '0';
                    ba_since_d012    <= '0';
                    match_index      <= (others => '0');
                    match_active     <= '0';
                elsif irq_valid = '1' and phi2_fall = '1' then
                    if irq_age /= X"FF" then
                        irq_age <= irq_age + 1;
                    end if;
                end if;

                -- Keep the latest synchronizing raster read before the VSP
                -- pattern. The observed game and reference use $35 or $36.
                if not irq_fell and irq_valid = '1' and
                   d012_read_done = '1' and
                   (d012_data = X"35" or d012_data = X"36")
                then
                    if d012_valid = '1' then
                        multiple_d012 <= '1';
                    end if;
                    d012_age    <= irq_age;
                    d012_data_q <= d012_data;
                    d012_valid  <= '1';
                    if slow_cpu_step = '1' then
                        steps_since_d012 <= X"01";
                    else
                        steps_since_d012 <= X"00";
                    end if;
                    rdy_since_d012 <= slow_rdy_block;
                    ba_since_d012  <= slow_ba_block;
                elsif d012_valid = '1' then
                    if slow_cpu_step = '1' and steps_since_d012 /= X"FF" then
                        steps_since_d012 <= steps_since_d012 + 1;
                    end if;
                    rdy_since_d012 <= rdy_since_d012 or slow_rdy_block;
                    ba_since_d012  <= ba_since_d012 or slow_ba_block;
                end if;

                if not irq_fell and d011_prev = '0' and d011_sync = '1' then
                    if irq_valid = '1' and
                       irq_age >= to_unsigned(64, irq_age'length) and
                       irq_age <= to_unsigned(192, irq_age'length)
                    then
                        if match_active = '0' then
                            if data_sync = X"17" then
                                candidate_age(0)        <= irq_age;
                                candidate_d012_age      <= d012_age;
                                candidate_step_count    <= steps_since_d012;
                                candidate_d012_data     <= d012_data_q;
                                candidate_d012_valid    <= d012_valid;
                                candidate_rdy_seen      <= rdy_since_d012;
                                candidate_ba_seen       <= ba_since_d012;
                                match_index             <= "01";
                                match_active            <= '1';
                            end if;
                        elsif match_index = "01" and data_sync = X"16" and
                              irq_age = candidate_age(0) + 1
                        then
                            candidate_age(1) <= irq_age;
                            match_index       <= "10";
                        elsif match_index = "10" and data_sync = X"16" and
                              irq_age >= candidate_age(1) + 4 and
                              irq_age <= candidate_age(1) + 8
                        then
                            candidate_age(2) <= irq_age;
                            match_index       <= "11";
                        elsif match_index = "11" and data_sync = X"17" and
                              irq_age = candidate_age(2) + 1
                        then
                            sequence_seen <= '1';
                            age_index := to_integer(candidate_age(0)) - 114;
                            if age_index >= 0 and age_index <= 4 then
                                if seen_age(age_index) = '0' then
                                    d012_age_by_age(age_index) <=
                                        candidate_d012_age;
                                    step_by_age(age_index) <=
                                        candidate_step_count;
                                else
                                    if d012_age_by_age(age_index) /=
                                       candidate_d012_age
                                    then
                                        d012_age_var(age_index) <= '1';
                                    end if;
                                    if step_by_age(age_index) /=
                                       candidate_step_count
                                    then
                                        step_var(age_index) <= '1';
                                    end if;
                                end if;
                                seen_age(age_index) <= '1';
                                if candidate_d012_data = X"35" then
                                    data35_seen(age_index) <= '1';
                                elsif candidate_d012_data = X"36" then
                                    data36_seen(age_index) <= '1';
                                end if;
                                rdy_seen_any <= rdy_seen_any or
                                                candidate_rdy_seen;
                                ba_seen_any <= ba_seen_any or
                                               candidate_ba_seen;
                            else
                                age_outside <= '1';
                            end if;

                            if candidate_d012_valid = '0' then
                                missing_d012 <= '1';
                            end if;
                            match_index  <= (others => '0');
                            match_active <= '0';
                            d012_valid   <= '0';
                        else
                            -- A mismatching $17 can be the first write of a
                            -- fresh candidate; otherwise abandon this one.
                            if data_sync = X"17" then
                                candidate_age(0)        <= irq_age;
                                candidate_d012_age      <= d012_age;
                                candidate_step_count    <= steps_since_d012;
                                candidate_d012_data     <= d012_data_q;
                                candidate_d012_valid    <= d012_valid;
                                candidate_rdy_seen      <= rdy_since_d012;
                                candidate_ba_seen       <= ba_since_d012;
                                match_index             <= "01";
                                match_active            <= '1';
                            else
                                match_index  <= (others => '0');
                                match_active <= '0';
                            end if;
                        end if;
                    elsif match_active = '1' then
                        match_index  <= (others => '0');
                        match_active <= '0';
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;
