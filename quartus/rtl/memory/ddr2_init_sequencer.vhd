library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.io_bus_pkg.all;

entity ddr2_init_sequencer is
    port (
        clock   : in  std_logic;
        reset   : in  std_logic;
        io_req  : out t_io_req;
        done    : out std_logic);
end entity;

architecture rtl of ddr2_init_sequencer is
    type t_state is (
        s_enable,
        s_power_wait,
        s_precharge_0_addr_l,
        s_precharge_0_addr_h,
        s_precharge_0_cmd,
        s_emr2_addr_l,
        s_emr2_addr_h,
        s_emr2_cmd,
        s_emr3_addr_l,
        s_emr3_addr_h,
        s_emr3_cmd,
        s_emrocd_addr_l,
        s_emrocd_addr_h,
        s_emrocd_cmd,
        s_dllrst_addr_l,
        s_dllrst_addr_h,
        s_dllrst_cmd,
        s_precharge_1_addr_l,
        s_precharge_1_addr_h,
        s_precharge_1_cmd,
        s_refresh_0,
        s_refresh_1,
        s_refresh_2,
        s_refresh_3,
        s_mr_addr_l,
        s_mr_addr_h,
        s_mr_cmd,
        s_emr_addr_l,
        s_emr_addr_h,
        s_emr_cmd,
        s_read_mode,
        s_mark_done,
        s_done);

    signal state : t_state := s_enable;
    signal gap   : unsigned(9 downto 0) := (others => '0');
    signal req_i : t_io_req := c_io_req_init;

    constant c_gap_short : unsigned(gap'range) := to_unsigned(32, gap'length);
    constant c_gap_power : unsigned(gap'range) := to_unsigned(1000, gap'length);

    procedure write_reg(signal r : out t_io_req; addr : natural; data : std_logic_vector(7 downto 0)) is
    begin
        r <= c_io_req_init;
        r.write <= '1';
        r.address <= to_unsigned(addr, r.address'length);
        r.data <= data;
    end procedure;

    function next_state(s : t_state) return t_state is
    begin
        case s is
        when s_enable             => return s_power_wait;
        when s_power_wait         => return s_precharge_0_addr_l;
        when s_precharge_0_addr_l => return s_precharge_0_addr_h;
        when s_precharge_0_addr_h => return s_precharge_0_cmd;
        when s_precharge_0_cmd    => return s_emr2_addr_l;
        when s_emr2_addr_l        => return s_emr2_addr_h;
        when s_emr2_addr_h        => return s_emr2_cmd;
        when s_emr2_cmd           => return s_emr3_addr_l;
        when s_emr3_addr_l        => return s_emr3_addr_h;
        when s_emr3_addr_h        => return s_emr3_cmd;
        when s_emr3_cmd           => return s_emrocd_addr_l;
        when s_emrocd_addr_l      => return s_emrocd_addr_h;
        when s_emrocd_addr_h      => return s_emrocd_cmd;
        when s_emrocd_cmd         => return s_dllrst_addr_l;
        when s_dllrst_addr_l      => return s_dllrst_addr_h;
        when s_dllrst_addr_h      => return s_dllrst_cmd;
        when s_dllrst_cmd         => return s_precharge_1_addr_l;
        when s_precharge_1_addr_l => return s_precharge_1_addr_h;
        when s_precharge_1_addr_h => return s_precharge_1_cmd;
        when s_precharge_1_cmd    => return s_refresh_0;
        when s_refresh_0          => return s_refresh_1;
        when s_refresh_1          => return s_refresh_2;
        when s_refresh_2          => return s_refresh_3;
        when s_refresh_3          => return s_mr_addr_l;
        when s_mr_addr_l          => return s_mr_addr_h;
        when s_mr_addr_h          => return s_mr_cmd;
        when s_mr_cmd             => return s_emr_addr_l;
        when s_emr_addr_l         => return s_emr_addr_h;
        when s_emr_addr_h         => return s_emr_cmd;
        when s_emr_cmd            => return s_read_mode;
        when s_read_mode          => return s_mark_done;
        when s_mark_done          => return s_done;
        when s_done               => return s_done;
        end case;
    end function;
begin
    io_req <= req_i;
    done <= '1' when state = s_done else '0';

    process(clock)
    begin
        if rising_edge(clock) then
            req_i <= c_io_req_init;
            if reset = '1' then
                state <= s_enable;
                gap <= (others => '0');
            elsif gap /= 0 then
                gap <= gap - 1;
            else
                case state is
                when s_enable =>
                    write_reg(req_i, 16#0C#, X"07");
                    gap <= c_gap_power;

                when s_precharge_0_addr_l | s_precharge_1_addr_l =>
                    write_reg(req_i, 16#00#, X"00");
                    gap <= c_gap_short;
                when s_precharge_0_addr_h | s_precharge_1_addr_h =>
                    write_reg(req_i, 16#01#, X"04");
                    gap <= c_gap_short;
                when s_precharge_0_cmd | s_precharge_1_cmd =>
                    write_reg(req_i, 16#02#, X"02");
                    gap <= c_gap_short;

                when s_emr2_addr_l =>
                    write_reg(req_i, 16#00#, X"00");
                    gap <= c_gap_short;
                when s_emr2_addr_h =>
                    write_reg(req_i, 16#01#, X"80");
                    gap <= c_gap_short;
                when s_emr2_cmd =>
                    write_reg(req_i, 16#02#, X"00");
                    gap <= c_gap_short;

                when s_emr3_addr_l =>
                    write_reg(req_i, 16#00#, X"00");
                    gap <= c_gap_short;
                when s_emr3_addr_h =>
                    write_reg(req_i, 16#01#, X"C0");
                    gap <= c_gap_short;
                when s_emr3_cmd =>
                    write_reg(req_i, 16#02#, X"00");
                    gap <= c_gap_short;

                when s_emrocd_addr_l =>
                    write_reg(req_i, 16#00#, X"88");
                    gap <= c_gap_short;
                when s_emrocd_addr_h =>
                    write_reg(req_i, 16#01#, X"47");
                    gap <= c_gap_short;
                when s_emrocd_cmd =>
                    write_reg(req_i, 16#02#, X"00");
                    gap <= c_gap_short;

                when s_dllrst_addr_l =>
                    write_reg(req_i, 16#00#, X"00");
                    gap <= c_gap_short;
                when s_dllrst_addr_h =>
                    write_reg(req_i, 16#01#, X"01");
                    gap <= c_gap_short;
                when s_dllrst_cmd =>
                    write_reg(req_i, 16#02#, X"00");
                    gap <= c_gap_short;

                when s_refresh_0 | s_refresh_1 | s_refresh_2 | s_refresh_3 =>
                    write_reg(req_i, 16#02#, X"01");
                    gap <= c_gap_short;

                when s_mr_addr_l =>
                    write_reg(req_i, 16#00#, X"32");
                    gap <= c_gap_short;
                when s_mr_addr_h =>
                    write_reg(req_i, 16#01#, X"02");
                    gap <= c_gap_short;
                when s_mr_cmd =>
                    write_reg(req_i, 16#02#, X"00");
                    gap <= c_gap_short;

                when s_emr_addr_l =>
                    write_reg(req_i, 16#00#, X"4A");
                    gap <= c_gap_short;
                when s_emr_addr_h =>
                    write_reg(req_i, 16#01#, X"44");
                    gap <= c_gap_short;
                when s_emr_cmd =>
                    write_reg(req_i, 16#02#, X"00");
                    gap <= c_gap_short;

                when s_read_mode =>
                    write_reg(req_i, 16#08#, X"07");
                    gap <= c_gap_short;
                when s_mark_done =>
                    write_reg(req_i, 16#0C#, X"87");
                    gap <= c_gap_short;

                when s_power_wait | s_done =>
                    null;
                end case;

                state <= next_state(state);
            end if;
        end if;
    end process;
end architecture;
