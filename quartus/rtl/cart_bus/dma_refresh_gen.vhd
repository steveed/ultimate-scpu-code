-------------------------------------------------------------------------------
-- Sub-cycle /DMA release window, for C128 DRAM refresh.
--
-- MEASURED BEHAVIOUR, not theory: on a real Commodore 128, holding /DMA
-- asserted continuously stops DRAM refresh and memory decays -- screen memory
-- visibly rots within tens of seconds, with retention onset between roughly 5
-- and 7 ms. Releasing /DMA for ~286 ns at each PHI2 FALLING edge restores it
-- (255 of 256 oracle cells preserved over 60 s). The release is sub-cycle, so
-- the 8502 never completes a bus cycle and stays parked.
--
-- Note this contradicts the C128 service manual and schematic 310378, which
-- predict that holding /DMA cannot block refresh. The measurement stands.
--
-- Do NOT replace this with a duty-cycle or per-raster-line schedule. Every
-- per-line window failed at every width tested, because its period aliases
-- with the VIC's free-running refresh counter: the same rows sit under the
-- window on every sweep and are permanently starved. Narrowing the window only
-- reduces how many rows die.
--
-- Source: .tmp/scpu-emu/Docs/SuperCPU128/c128-dma-refresh-findings.md
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dma_refresh_gen is
generic (
    g_clock_freq : natural := 62_500_000 );
port (
    clock       : in  std_logic;
    reset       : in  std_logic;

    -- One-clock pulse at the PHI2 falling edge.
    phi2_fall   : in  std_logic;

    -- High while /DMA may be released. Registered, so there is no
    -- combinational path from the PHI2 pin to the /DMA pin.
    dma_rel_win : out std_logic := '0' );
end entity;

architecture rtl of dma_refresh_gen is
    -- 286 ns in clocks, written to avoid overflowing a 32-bit integer
    -- (g_clock_freq * 286 does not fit).
    --   62.5 MHz -> 18 clocks = 288.0 ns
    --   50.0 MHz -> 14 clocks = 280.0 ns
    constant c_release : natural := (((g_clock_freq / 500_000) * 143) + 500) / 1000;

    signal cnt : natural range 0 to 63 := 63;
    signal win : std_logic := '0';
begin
    dma_rel_win <= win;

    process(clock)
    begin
        if rising_edge(clock) then
            if phi2_fall = '1' then
                cnt <= 0;
                win <= '0';
            else
                if cnt /= 63 then
                    cnt <= cnt + 1;
                end if;

                -- Opens two clocks after the falling edge. That skew is the
                -- interlock with a DMA write's data hold: the slot timing
                -- clears the data-out enable at the falling edge but
                -- re-registers the output one clock later for hold time, so
                -- the data drivers can still be live 16 ns into PHI1.
                if cnt = 1 then
                    win <= '1';
                elsif cnt = 1 + c_release then
                    win <= '0';
                end if;
            end if;

            if reset = '1' then
                cnt <= 63;
                win <= '0';
            end if;
        end if;
    end process;
end architecture;
