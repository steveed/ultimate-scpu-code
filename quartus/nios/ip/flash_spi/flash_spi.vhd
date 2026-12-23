library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- flash_spi : minimal, STRUCTURALLY READ-ONLY Avalon-MM SPI master for reading the
-- Ultimate-II+ Bank-1 config flash (SCPU128 persistent boot). Mode 0, MSB first.
--
-- Safety (recovery Bank 0 must never be writable/eraseable through this block):
--  * The FIRST byte after each CSn assertion is treated as the opcode and is permitted
--    ONLY if it is 0x9F (JEDEC ID) or 0x03 (read). Any other first opcode (0x06 WREN,
--    0x02 PP, 0x20/0xD8 erase, 0xC7 chip erase, status writes, ...) is REJECTED before
--    any SCK edge is produced, and sets a sticky error bit. Subsequent bytes in the
--    same CSn-low session (address/dummy/data) are unrestricted.
--  * The FLASH_SEL / FLASH_SELCK bank-select latch may change ONLY while CSn is (and
--    stays) high and SCK is low; an attempt to move it under asserted CSn is rejected
--    and sets the error bit. Good sequence: SEL=1 then SELCK 0->1, all with CSn high.
--  * The block can only shift bytes; it has no erase/program state or command path.
-- (The top level additionally clamps CSn=1/SCK=0/no SELCK edge once the handoff gate
--  opens, so runtime firmware can never reach the flash.)
--
-- One DATA write shifts one byte at clk/(2*g_half_ticks); MISO is sampled at the true
-- mid-high point. Reset outputs are inactive: CSn=1, SCK=0, MOSI=0, SEL=0, SELCK=0.
--
-- Avalon-MM slave, 32-bit, word-addressed, 0 wait / 0 read-latency:
--   word 0 CTRL   (R/W): b0 csn (1=deasserted), b1 flash_sel, b2 flash_selck
--   word 1 DATA   (W: start an 8-bit shift of writedata[7:0] when not busy & permitted;
--                  R: last received byte in [7:0])
--   word 2 STATUS (R): b0 busy, b1 err (sticky; a rejected opcode or illegal SEL move)
entity flash_spi is
generic (
    g_half_ticks : natural := 4   -- sysclks per SCK half-period (even, >= 2)
);
port (
    clock       : in  std_logic;
    reset       : in  std_logic;
    address     : in  std_logic_vector(1 downto 0);
    read        : in  std_logic;
    write       : in  std_logic;
    writedata   : in  std_logic_vector(31 downto 0);
    readdata    : out std_logic_vector(31 downto 0);
    spi_csn     : out std_logic;
    spi_sck     : out std_logic;
    spi_mosi    : out std_logic;
    spi_miso    : in  std_logic;
    flash_sel   : out std_logic;
    flash_selck : out std_logic
);
end entity;

architecture rtl of flash_spi is
    -- True mid-high sample point (Codex): rise at phase g_half_ticks, fall entering the
    -- next bit; the middle of the high half is g_half_ticks + g_half_ticks/2 - 1.
    constant SAMPLE_PHASE : integer := g_half_ticks + g_half_ticks/2 - 1;

    signal csn_r    : std_logic := '1';
    signal sel_r    : std_logic := '0';
    signal selck_r  : std_logic := '0';
    signal sck_r    : std_logic := '0';
    signal mosi_r   : std_logic := '0';

    signal busy       : std_logic := '0';
    signal err        : std_logic := '0';   -- sticky rejected-command / illegal-select
    signal first_byte : std_logic := '0';   -- next DATA byte is this session's opcode
    signal shift      : std_logic_vector(7 downto 0) := (others => '0');
    signal rx         : std_logic_vector(7 downto 0) := (others => '0');
    signal bit_cnt    : integer range 0 to 8 := 0;
    signal phase      : integer range 0 to 2*g_half_ticks-1 := 0;
begin
    -- synthesis / elaboration guard on the divider
    assert (g_half_ticks >= 2) and (g_half_ticks mod 2 = 0)
        report "flash_spi: g_half_ticks must be even and >= 2" severity failure;

    spi_csn     <= csn_r;
    spi_sck     <= sck_r;
    spi_mosi    <= mosi_r;
    flash_sel   <= sel_r;
    flash_selck <= selck_r;

    process(address, csn_r, sel_r, selck_r, rx, busy, err)
    begin
        case address is
            when "00"   => readdata <= (0 => csn_r, 1 => sel_r, 2 => selck_r, others => '0');
            when "01"   => readdata <= (others => '0');
                           readdata(7 downto 0) <= rx;
            when others => readdata <= (0 => busy, 1 => err, others => '0');
        end case;
    end process;

    process(clock)
        variable opcode_ok : boolean;
        variable sel_move  : boolean;
    begin
        if rising_edge(clock) then
            if reset = '1' then
                csn_r <= '1'; sel_r <= '0'; selck_r <= '0';
                sck_r <= '0'; mosi_r <= '0';
                busy <= '0'; err <= '0'; first_byte <= '0';
                bit_cnt <= 0; phase <= 0;
                shift <= (others => '0'); rx <= (others => '0');
            else
                -- ---- CTRL write (only while idle) --------------------------------
                if write = '1' and address = "00" and busy = '0' then
                    -- CSn: arm first_byte on a fresh assertion (deasserted -> asserted)
                    if csn_r = '1' and writedata(0) = '0' then
                        first_byte <= '1';
                    end if;
                    csn_r <= writedata(0);
                    -- SEL/SELCK may move ONLY with CSn high before and after, SCK low.
                    sel_move := (writedata(1) /= sel_r) or (writedata(2) /= selck_r);
                    if sel_move then
                        if csn_r = '1' and writedata(0) = '1' and sck_r = '0' then
                            sel_r   <= writedata(1);
                            selck_r <= writedata(2);
                        else
                            err <= '1';           -- illegal bank-select attempt
                        end if;
                    end if;
                end if;

                -- ---- DATA write: start a byte, enforcing the opcode whitelist ------
                if write = '1' and address = "01" and busy = '0' then
                    if first_byte = '1' then
                        opcode_ok := (writedata(7 downto 0) = x"9F") or
                                     (writedata(7 downto 0) = x"03");
                    else
                        opcode_ok := true;        -- address/dummy/data bytes unrestricted
                    end if;
                    if opcode_ok then
                        shift   <= writedata(7 downto 0);
                        mosi_r  <= writedata(7);
                        sck_r   <= '0';
                        bit_cnt <= 8;
                        phase   <= 0;
                        busy    <= '1';
                        first_byte <= '0';
                    else
                        err <= '1';               -- rejected opcode: NO SCK produced
                    end if;
                elsif busy = '1' then
                    if phase = g_half_ticks - 1 then
                        sck_r <= '1';                       -- SCK rising edge
                        phase <= phase + 1;
                    elsif phase = SAMPLE_PHASE then
                        rx <= rx(6 downto 0) & spi_miso;    -- sample at mid-high
                        phase <= phase + 1;
                    elsif phase = 2*g_half_ticks - 1 then
                        sck_r <= '0';                       -- end of bit
                        phase <= 0;
                        if bit_cnt = 1 then
                            bit_cnt <= 0;
                            busy <= '0';
                        else
                            bit_cnt <= bit_cnt - 1;
                            shift  <= shift(6 downto 0) & '0';
                            mosi_r <= shift(6);
                        end if;
                    else
                        phase <= phase + 1;
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;
