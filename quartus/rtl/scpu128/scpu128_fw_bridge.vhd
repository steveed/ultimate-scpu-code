library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.mem_bus_pkg.all;
use work.dma_bus_pkg.all;
use work.io_bus_pkg.all;

entity scpu128_fw_bridge is
generic (
    g_clock_hz         : natural := 62_500_000 );
port (
    clock              : in  std_logic;
    reset              : in  std_logic;

    fw_waitrequest     : out std_logic;
    fw_readdata        : out std_logic_vector(31 downto 0);
    fw_readdatavalid   : out std_logic;
    fw_burstcount      : in  std_logic_vector(0 downto 0);
    fw_writedata       : in  std_logic_vector(31 downto 0);
    fw_address         : in  std_logic_vector(25 downto 0);
    fw_write           : in  std_logic;
    fw_read            : in  std_logic;
    fw_byteenable      : in  std_logic_vector(3 downto 0);
    fw_debugaccess     : in  std_logic;

    mem_req            : out t_mem_req_32 := c_mem_req_32_init;
    mem_resp           : in  t_mem_resp_32;

    ddr_io_req         : out t_io_req := c_io_req_init;
    ddr_io_resp        : in  t_io_resp := c_io_resp_stub;

    dma_req            : out t_dma_req := c_dma_req_init;
    dma_resp           : in  t_dma_resp := c_dma_resp_init;

    ddr_init_done      : in  std_logic;
    ddr_cal_done       : in  std_logic;
    ddr_idle           : in  std_logic;
    c128_stopped       : in  std_logic;
    c64_mode           : in  std_logic;
    request_stop       : in  std_logic;
    active             : in  std_logic;
    host_owned         : in  std_logic;
    core_running       : in  std_logic;
    core_heartbeat     : in  std_logic;
    core_halted        : in  std_logic;
    reset_in           : in  std_logic;

    vdcq_data          : in  std_logic_vector(31 downto 0) := (others => '0');
    vdcq_we            : in  std_logic := '0';

    host_nmi           : out std_logic;
    dma_rel_off        : out std_logic;   -- AUX bit 1: disable the refresh release window (experiment)
    -- AUX bits 7..3: post-cycle hold length. Bit 7 enables the override,
    -- bits 6..3 are the value in clocks; with bit 7 clear the slot master
    -- keeps its built-in default, so power-on behaviour is unchanged.
    wr_tail            : out std_logic_vector(4 downto 0);
    debug_data         : in  std_logic_vector(7 downto 0);

    enable_scpu        : out std_logic;
    soft_reset         : out std_logic;
    host_stop          : out std_logic;
    turbo              : out std_logic;
    jiffy              : out std_logic;
    col80              : out std_logic;
    mirror_off         : out std_logic;
    mmu_stall          : out std_logic_vector(7 downto 0);   -- AUX bits 15..8: MMU-write pacing, clocks per write
    host_c64           : out std_logic;   -- AUX bit 2: the PHYSICAL machine is in C64 mode
    irq_mask           : out std_logic;
    debug_select       : out std_logic_vector(7 downto 0) );
end entity;

architecture rtl of scpu128_fw_bridge is
    type t_state is (
        state_idle,
        state_reg_read,
        state_mem_wait_rack,
        state_mem_wait_dack,
        state_ddr_io_wait_ack,
        state_dma_wait_rack,
        state_dma_wait_dack);

    constant c_tag_mem : std_logic_vector(7 downto 0) := X"F0";

    signal state       : t_state := state_idle;
    signal mem_req_i   : t_mem_req_32 := c_mem_req_32_init;
    signal ddr_io_req_i: t_io_req := c_io_req_init;
    signal dma_req_i   : t_dma_req := c_dma_req_init;
    signal readdata_i  : std_logic_vector(31 downto 0) := (others => '0');
    signal readdv_i    : std_logic := '0';

    signal ctrl        : std_logic_vector(7 downto 0) := X"38";
    signal aux_ctrl    : std_logic_vector(15 downto 0) := X"0000";
    signal host_nmi_seen : std_logic := '0';
    signal ms_div      : unsigned(15 downto 0) := (others => '0');
    -- HOST-ACCESS WATCHDOG. The slot master lives in the C128's reset domain
    -- and this bridge does not, so a reset while one of the firmware's host
    -- accesses is in flight destroys the acknowledge it is waiting for. The
    -- Avalon transfer then never completes, waitrequest stays asserted, and
    -- the Nios hangs for ever on that single load or store: measured as the
    -- firmware going silent after a C128 reset, with the debugger reporting
    -- "pausing target processor: not responding" and nothing short of
    -- reprogramming the FPGA bringing it back. Give the access a deadline and
    -- finish it with $FF, which is what an unanswered bus read gives anyway.
    signal dma_wd : unsigned(13 downto 0) := (others => '0');
    signal ms_counter  : unsigned(31 downto 0) := (others => '0');

    -- VDC operation queue (see scpu128_core vdcq_*): 1024 words, popped by
    -- firmware at +0x1C; +0x18 reads the count and the sticky overflow flag,
    -- writing bit 0 there clears the queue.
    type t_vdcq_ram is array (0 to 1023) of std_logic_vector(31 downto 0);
    signal vdcq_ram      : t_vdcq_ram;
    signal vdcq_wr_ptr   : unsigned(9 downto 0) := (others => '0');
    signal vdcq_rd_ptr   : unsigned(9 downto 0) := (others => '0');
    signal vdcq_count    : unsigned(10 downto 0) := (others => '0');
    signal vdcq_head     : std_logic_vector(31 downto 0) := (others => '0');
    signal vdcq_overflow : std_logic := '0';
    signal vdcq_pop      : std_logic := '0';
    signal vdcq_clear    : std_logic := '0';
    signal debug_sel   : std_logic_vector(7 downto 0) := X"00";
    signal pending_low : unsigned(1 downto 0) := "00";

    function status_word(
        ddr_init  : std_logic;
        ddr_cal   : std_logic;
        ddr_free  : std_logic;
        stopped   : std_logic;
        mode64    : std_logic;
        stop_req  : std_logic;
        is_active : std_logic;
        owned     : std_logic;
        running   : std_logic;
        heart     : std_logic;
        halted    : std_logic;
        reset_in  : std_logic;
        host_nmi_level  : std_logic;
        host_nmi_sticky : std_logic) return std_logic_vector is
        variable r : std_logic_vector(31 downto 0) := (others => '0');
    begin
        r(0)  := ddr_init;
        r(1)  := ddr_cal;
        r(2)  := ddr_free;
        r(3)  := stopped;
        r(4)  := mode64;
        r(5)  := stop_req;
        r(6)  := is_active;
        r(7)  := owned;
        r(8)  := running;
        r(9)  := heart;
        r(10) := halted;
        r(11) := reset_in;
        r(12) := host_nmi_level;
        r(13) := host_nmi_sticky;
        return r;
    end function;

    function read_byte(data : std_logic_vector(31 downto 0);
                       lane : unsigned(1 downto 0)) return std_logic_vector is
    begin
        case lane is
        when "00" => return data(7 downto 0);
        when "01" => return data(15 downto 8);
        when "10" => return data(23 downto 16);
        when others => return data(31 downto 24);
        end case;
    end function;

    function byte_word(data : std_logic_vector(7 downto 0);
                       lane : unsigned(1 downto 0)) return std_logic_vector is
        variable r : std_logic_vector(31 downto 0) := (others => '0');
    begin
        case lane is
        when "00" => r(7 downto 0) := data;
        when "01" => r(15 downto 8) := data;
        when "10" => r(23 downto 16) := data;
        when others => r(31 downto 24) := data;
        end case;
        return r;
    end function;

    -- Byte accesses arrive word-aligned with the lane in fw_byteenable
    -- (address bits 1:0 are zero on this master). Derive the effective lane
    -- from the address when nonzero, else from the byteenable.
    function eff_lane(a : unsigned(1 downto 0);
                      be : std_logic_vector(3 downto 0)) return unsigned is
    begin
        if a /= "00" then
            return a;
        end if;
        case be is
        when "0010" => return "01";
        when "0100" => return "10";
        when "1000" => return "11";
        when others => return "00";
        end case;
    end function;
begin
    mem_req          <= mem_req_i;
    ddr_io_req       <= ddr_io_req_i;
    dma_req          <= dma_req_i;
    fw_waitrequest   <= '1' when state /= state_idle else '0';
    fw_readdata      <= readdata_i;
    fw_readdatavalid <= readdv_i;

    enable_scpu  <= ctrl(0);
    soft_reset   <= ctrl(1);
    host_stop    <= ctrl(2);
    turbo        <= ctrl(3);
    jiffy        <= ctrl(4);
    col80        <= ctrl(5);
    mirror_off   <= ctrl(6);
    irq_mask     <= ctrl(7);
    host_nmi     <= aux_ctrl(0);
    dma_rel_off  <= aux_ctrl(1);
    wr_tail      <= aux_ctrl(7 downto 3);
    mmu_stall    <= aux_ctrl(15 downto 8);
    host_c64     <= aux_ctrl(2);

    p_vdcq: process(clock)
        variable push : std_logic;
        variable pop  : std_logic;
    begin
        if rising_edge(clock) then
            push := vdcq_we and not vdcq_count(10);
            if vdcq_pop = '1' and vdcq_count /= 0 then
                pop := '1';
            else
                pop := '0';
            end if;
            if vdcq_we = '1' and vdcq_count(10) = '1' then
                vdcq_overflow <= '1';
            end if;
            if push = '1' then
                vdcq_ram(to_integer(vdcq_wr_ptr)) <= vdcq_data;
                vdcq_wr_ptr <= vdcq_wr_ptr + 1;
            end if;
            if pop = '1' then
                vdcq_rd_ptr <= vdcq_rd_ptr + 1;
            end if;
            if push = '1' and pop = '0' then
                vdcq_count <= vdcq_count + 1;
            elsif push = '0' and pop = '1' then
                vdcq_count <= vdcq_count - 1;
            end if;
            vdcq_head <= vdcq_ram(to_integer(vdcq_rd_ptr));
            if vdcq_clear = '1' or reset = '1' then
                vdcq_wr_ptr   <= (others => '0');
                vdcq_rd_ptr   <= (others => '0');
                vdcq_count    <= (others => '0');
                vdcq_overflow <= '0';
            end if;
        end if;
    end process;
    debug_select <= debug_sel;

    process(clock)
        variable addr_u : unsigned(25 downto 0);
        variable lane_v : unsigned(1 downto 0);
        variable rdata  : std_logic_vector(31 downto 0);
    begin
        if rising_edge(clock) then
            addr_u := unsigned(fw_address);
            lane_v := eff_lane(addr_u(1 downto 0), fw_byteenable);
            readdv_i <= '0';
            vdcq_pop <= '0';
            vdcq_clear <= '0';

            case state is
            when state_idle =>
                mem_req_i <= c_mem_req_32_init;
                ddr_io_req_i <= c_io_req_init;
                dma_req_i <= c_dma_req_init;

                if fw_write = '1' then
                    if addr_u(25 downto 8) = 0 then
                        case addr_u(7 downto 2) is
                        when "000000" =>
                            ctrl <= fw_writedata(7 downto 0);
                        when "000010" =>
                            debug_sel <= fw_writedata(7 downto 0);
                        when "000100" =>
                            aux_ctrl <= fw_writedata(15 downto 0);
                            if fw_writedata(0) = '1' then
                                host_nmi_seen <= '1';
                            end if;
                        when "000110" =>
                            vdcq_clear <= fw_writedata(0);
                        when others =>
                            null;
                        end case;
                    elsif addr_u >= to_unsigned(16#100#, addr_u'length) and
                          addr_u <= to_unsigned(16#10F#, addr_u'length) then
                        ddr_io_req_i.write   <= '1';
                        ddr_io_req_i.address <= resize(addr_u(3 downto 2) & lane_v, ddr_io_req_i.address'length);
                        ddr_io_req_i.data    <= read_byte(fw_writedata, lane_v);
                        state                <= state_ddr_io_wait_ack;
                    elsif addr_u(25 downto 16) = X"01" or
                          addr_u(25 downto 16) = X"02" then
                        dma_req_i.request     <= '1';
                        dma_req_i.read_writen <= '0';
                        dma_req_i.io_cycle    <= addr_u(17);
                        dma_req_i.address     <= addr_u(15 downto 2) & lane_v;
                        dma_req_i.data        <= read_byte(fw_writedata, lane_v);
                        state                 <= state_dma_wait_rack;
                    else
                        mem_req_i.request     <= '1';
                        mem_req_i.read_writen <= '0';
                        mem_req_i.tag         <= c_tag_mem;
                        mem_req_i.address     <= addr_u;
                        mem_req_i.address(1 downto 0) <= "00";
                        mem_req_i.byte_en     <= fw_byteenable;
                        mem_req_i.data        <= fw_writedata;
                        state                 <= state_mem_wait_rack;
                    end if;
                elsif fw_read = '1' then
                    if addr_u(25 downto 8) = 0 then
                        rdata := (others => '0');
                        case addr_u(7 downto 2) is
                        when "000000" =>
                            rdata(7 downto 0) := ctrl;
                        when "000001" =>
                            rdata := status_word(
                                ddr_init_done, ddr_cal_done, ddr_idle,
                                c128_stopped, c64_mode, request_stop,
                                active, host_owned, core_running,
                                core_heartbeat, core_halted,
                                reset_in, aux_ctrl(0), host_nmi_seen);
                        when "000010" =>
                            rdata(7 downto 0) := debug_sel;
                        when "000011" =>
                            rdata(7 downto 0) := debug_data;
                        when "000100" =>
                            rdata(7 downto 0) := aux_ctrl(7 downto 0);
                            rdata(8) := host_nmi_seen;
                            rdata(23 downto 16) := aux_ctrl(15 downto 8);
                        when "000101" =>
                            rdata := std_logic_vector(ms_counter);
                        when "000110" =>
                            rdata(10 downto 0) := std_logic_vector(vdcq_count);
                            rdata(16) := vdcq_overflow;
                        when "000111" =>
                            rdata := vdcq_head;
                            vdcq_pop <= '1';
                        when others =>
                            null;
                        end case;
                        readdata_i <= rdata;
                        state <= state_reg_read;
                    elsif addr_u >= to_unsigned(16#100#, addr_u'length) and
                          addr_u <= to_unsigned(16#10F#, addr_u'length) then
                        ddr_io_req_i.read    <= '1';
                        ddr_io_req_i.address <= resize(addr_u(3 downto 2) & lane_v, ddr_io_req_i.address'length);
                        pending_low          <= lane_v;
                        state                <= state_ddr_io_wait_ack;
                    elsif addr_u(25 downto 16) = X"01" or
                          addr_u(25 downto 16) = X"02" then
                        dma_req_i.request     <= '1';
                        dma_req_i.read_writen <= '1';
                        dma_req_i.io_cycle    <= addr_u(17);
                        dma_req_i.address     <= addr_u(15 downto 2) & lane_v;
                        dma_req_i.data        <= X"00";
                        pending_low           <= lane_v;
                        state                 <= state_dma_wait_rack;
                    else
                        mem_req_i.request     <= '1';
                        mem_req_i.read_writen <= '1';
                        mem_req_i.tag         <= c_tag_mem;
                        mem_req_i.address     <= addr_u;
                        mem_req_i.address(1 downto 0) <= "00";
                        mem_req_i.byte_en     <= fw_byteenable;
                        state                 <= state_mem_wait_rack;
                    end if;
                end if;

            when state_reg_read =>
                readdv_i <= '1';
                state <= state_idle;

            when state_mem_wait_rack =>
                if mem_resp.rack = '1' and mem_resp.rack_tag = c_tag_mem then
                    mem_req_i.request <= '0';
                    if mem_req_i.read_writen = '1' then
                        if mem_resp.dack_tag = c_tag_mem then
                            readdata_i <= mem_resp.data;
                            readdv_i   <= '1';
                            state      <= state_idle;
                        else
                            state <= state_mem_wait_dack;
                        end if;
                    else
                        state <= state_idle;
                    end if;
                end if;

            when state_mem_wait_dack =>
                mem_req_i.request <= '0';
                if mem_resp.dack_tag = c_tag_mem then
                    readdata_i <= mem_resp.data;
                    readdv_i   <= '1';
                    state      <= state_idle;
                end if;

            when state_ddr_io_wait_ack =>
                if ddr_io_resp.ack = '1' then
                    if ddr_io_req_i.read = '1' then
                        readdata_i <= byte_word(ddr_io_resp.data, pending_low);
                        readdv_i   <= '1';
                    end if;
                    ddr_io_req_i <= c_io_req_init;
                    state        <= state_idle;
                end if;

            when state_dma_wait_rack =>
                if dma_wd(13) = '1' then
                    dma_req_i.request <= '0';
                    if dma_req_i.read_writen = '1' then
                        readdata_i <= (others => '1');
                        readdv_i   <= '1';
                    end if;
                    state <= state_idle;
                elsif dma_resp.rack = '1' then
                    dma_req_i.request <= '0';
                    if dma_req_i.read_writen = '1' then
                        if dma_resp.dack = '1' then
                            readdata_i <= byte_word(dma_resp.data, pending_low);
                            readdv_i <= '1';
                            state <= state_idle;
                        else
                            state <= state_dma_wait_dack;
                        end if;
                    else
                        state <= state_idle;
                    end if;
                end if;

            when state_dma_wait_dack =>
                dma_req_i.request <= '0';
                if dma_wd(13) = '1' then
                    readdata_i <= (others => '1');
                    readdv_i   <= '1';
                    state <= state_idle;
                elsif dma_resp.dack = '1' then
                    readdata_i <= byte_word(dma_resp.data, pending_low);
                    readdv_i <= '1';
                    state <= state_idle;
                end if;
            end case;

            if state = state_dma_wait_rack or state = state_dma_wait_dack then
                dma_wd <= dma_wd + 1;
            else
                dma_wd <= (others => '0');
            end if;

            -- Free-running millisecond counter (sys_clock / 1000) for the
            -- firmware's hand-off windows.
            if ms_div = to_unsigned(g_clock_hz / 1000 - 1, ms_div'length) then
                ms_div <= (others => '0');
                ms_counter <= ms_counter + 1;
            else
                ms_div <= ms_div + 1;
            end if;

            if reset = '1' then
                state      <= state_idle;
                mem_req_i  <= c_mem_req_32_init;
                ddr_io_req_i <= c_io_req_init;
                dma_req_i  <= c_dma_req_init;
                readdata_i <= (others => '0');
                readdv_i   <= '0';
                ctrl       <= X"38";
                aux_ctrl   <= X"0000";
                host_nmi_seen <= '0';
                ms_div     <= (others => '0');
                ms_counter <= (others => '0');
                debug_sel  <= X"00";
            end if;
        end if;
    end process;
end architecture;
