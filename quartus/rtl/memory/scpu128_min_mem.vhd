library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.mem_bus_pkg.all;

entity scpu128_min_mem is
    generic (
        g_rom_base       : unsigned(25 downto 0) := to_unsigned(16#0F00000#, 26);
        g_c128_ram0_base : unsigned(25 downto 0) := to_unsigned(16#2FB0000#, 26);
        g_c128_rom_base  : unsigned(25 downto 0) := to_unsigned(16#2FC0000#, 26));
    port (
        clock            : in  std_logic;
        reset            : in  std_logic;
        mem_req          : in  t_mem_req_32;
        mem_resp         : out t_mem_resp_32;
        vector_seen      : out std_logic;
        loop_seen        : out std_logic;
        screen_write_cnt : out unsigned(7 downto 0));
end entity;

architecture rtl of scpu128_min_mem is
    constant c_reset_vector_word : unsigned(25 downto 0) := g_c128_rom_base + to_unsigned(16#0FFFC#, 26);
    constant c_loop_word0        : unsigned(25 downto 0) := g_c128_rom_base + to_unsigned(16#08000#, 26);
    constant c_loop_word1        : unsigned(25 downto 0) := g_c128_rom_base + to_unsigned(16#08004#, 26);
    constant c_screen_word       : unsigned(25 downto 0) := g_c128_ram0_base + to_unsigned(16#00400#, 26);

    signal resp_i        : t_mem_resp_32 := c_mem_resp_32_init;
    signal screen_byte   : std_logic_vector(7 downto 0) := X"20";
    signal vector_seen_i : std_logic := '0';
    signal loop_seen_i   : std_logic := '0';
    signal write_cnt_i   : unsigned(7 downto 0) := (others => '0');

    function read_word(addr : unsigned(25 downto 0);
                       screen_value : std_logic_vector(7 downto 0))
        return std_logic_vector is
    begin
        if addr = c_reset_vector_word then
            -- $FFFC/$FFFD = $8000, duplicated into the adjacent IRQ vector bytes.
            return X"80008000";
        elsif addr = c_loop_word0 then
            -- $8000: INC $0400 / JMP $8000
            return X"4C0400EE";
        elsif addr = c_loop_word1 then
            return X"EAEA8000";
        elsif addr = c_screen_word then
            return X"000000" & screen_value;
        end if;

        -- Keep accidental fetches harmless and visible.
        return X"EAEAEAEA";
    end function;
begin
    mem_resp <= resp_i;
    vector_seen <= vector_seen_i;
    loop_seen <= loop_seen_i;
    screen_write_cnt <= write_cnt_i;

    process(clock)
    begin
        if rising_edge(clock) then
            resp_i <= c_mem_resp_32_init;

            if mem_req.request = '1' then
                resp_i.rack     <= '1';
                resp_i.rack_tag <= mem_req.tag;
                resp_i.dack_tag <= mem_req.tag;

                if mem_req.read_writen = '1' then
                    resp_i.data <= read_word(mem_req.address, screen_byte);

                    if mem_req.address = c_reset_vector_word then
                        vector_seen_i <= '1';
                    end if;
                    if mem_req.address = c_loop_word0 then
                        loop_seen_i <= '1';
                    end if;
                elsif mem_req.address = c_screen_word and mem_req.byte_en(0) = '1' then
                    screen_byte <= mem_req.data(7 downto 0);
                    write_cnt_i <= write_cnt_i + 1;
                end if;
            end if;

            if reset = '1' then
                resp_i <= c_mem_resp_32_init;
                screen_byte <= X"20";
                vector_seen_i <= '0';
                loop_seen_i <= '0';
                write_cnt_i <= (others => '0');
            end if;
        end if;
    end process;
end architecture;
