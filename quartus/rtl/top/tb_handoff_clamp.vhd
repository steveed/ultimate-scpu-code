library ieee;
use ieee.std_logic_1164.all;
use std.env.stop;

-- Executable specification + assertions for the SCPU128 persistent-boot handoff clamp.
--
-- This is a CLAMP-UNIT proof: `handoff_clamp` below DUPLICATES the inline clamp equations
-- from ultimate_scpu128_top.vhd (search "gate_open") and instantiates the SAME real
-- `oc_pusher` entity the top uses, so it exercises the true final physical-pin stage (not a
-- one-level-early proxy). It proves (a) closed-gate isolation -- while the gate is closed the
-- clamp forces BUFFER_ENn=1 and releases EXROM/GAME/DMA/NMI to Z regardless of the raw terms
-- -- and (b) the safe opening transition -- opening the gate with the raw terms released
-- leaves those control lines Z while the flash pins clamp inactive.
-- It is NOT an integration-level proof that the PRODUCTION raw drivers are idle, and it does
-- NOT model the ADDR/DATA/RW output enables behind SLOT_BUFFER_ENn. (The equations are
-- duplicated because the top keeps them inline for timing; keep the two in sync.)
--
--   gate_open = nios_gate and not ddr_reset  (reset closes COMBINATIONALLY)
--
--   CLOSED (gate_open='0' - reset default / loader / heartbeat):
--     SLOT_BUFFER_ENn='1'; SLOT_EXROMn=SLOT_GAMEn='Z';
--     SLOT_DMAn=SLOT_NMIn='Z' at the PHYSICAL pin (regardless of oc_pusher state, incl.
--       its one-cycle active-high release push and its power-up state);
--     LED_CARTn = not nios_led; FLASH_* pass the Nios flash_spi outputs (live).
--   OPEN (gate_open='1' - runtime):
--     SLOT_BUFFER_ENn='0'; SLOT_EXROMn/SLOT_GAMEn follow their raw terms;
--     SLOT_DMAn/SLOT_NMIn follow the real oc_pusher; LED_CARTn=speed_led;
--     FLASH clamped inactive (CSn='1', SCK/MOSI/SEL/SELCK='0').

entity handoff_clamp is
    port (
        clock            : in  std_logic;   -- oc_pusher clock (= sys_clock in the top)
        nios_gate        : in  std_logic;   -- from gate_pio
        ddr_reset        : in  std_logic;   -- power/DDR reset
        exrom_assert_i   : in  std_logic;
        port_write_qual  : in  std_logic;
        slot_game_oe     : in  std_logic;
        dma_pin_n        : in  std_logic;   -- raw pusher input (NOT gated)
        host_nmi_pin_n   : in  std_logic;   -- raw pusher input (NOT gated)
        speed_led        : in  std_logic;
        nios_led         : in  std_logic;
        flash_csn_i      : in  std_logic;
        flash_sck_i      : in  std_logic;
        flash_mosi_i     : in  std_logic;
        flash_sel_i      : in  std_logic;
        flash_selck_i    : in  std_logic;
        -- final physical-pin outputs
        SLOT_BUFFER_ENn  : out std_logic;
        SLOT_EXROMn      : out std_logic;
        SLOT_GAMEn       : out std_logic;
        SLOT_DMAn        : out std_logic;
        SLOT_NMIn        : out std_logic;
        LED_CARTn        : out std_logic;
        FLASH_CSn        : out std_logic;
        FLASH_SCK        : out std_logic;
        FLASH_MOSI       : out std_logic;
        FLASH_SEL        : out std_logic;
        FLASH_SELCK      : out std_logic);
end entity;

architecture spec of handoff_clamp is
    signal gate_open      : std_logic;
    signal dma_oc_out     : std_logic;
    signal host_nmi_oc_out : std_logic;
begin
    gate_open <= nios_gate and not ddr_reset;

    SLOT_BUFFER_ENn <= '0' when gate_open = '1' else '1';

    SLOT_EXROMn <= 'Z' when gate_open = '0' else
                   '0' when exrom_assert_i = '1' or port_write_qual = '1'
                   else 'Z';

    SLOT_GAMEn  <= 'Z' when gate_open = '0' else
                   '0' when slot_game_oe = '1' else 'Z';

    -- real oc_pusher fed by the raw signal; physical pin forced Z while gate closed
    i_dma_pin: entity work.oc_pusher
        port map (clock => clock, sig_in => dma_pin_n, oc_out => dma_oc_out);
    SLOT_DMAn <= dma_oc_out when gate_open = '1' else 'Z';

    i_nmi_pin: entity work.oc_pusher
        port map (clock => clock, sig_in => host_nmi_pin_n, oc_out => host_nmi_oc_out);
    SLOT_NMIn <= host_nmi_oc_out when gate_open = '1' else 'Z';

    LED_CARTn <= speed_led when gate_open = '1' else (not nios_led);

    FLASH_CSn   <= flash_csn_i   when gate_open = '0' else '1';
    FLASH_SCK   <= flash_sck_i   when gate_open = '0' else '0';
    FLASH_MOSI  <= flash_mosi_i  when gate_open = '0' else '0';
    FLASH_SEL   <= flash_sel_i   when gate_open = '0' else '0';
    FLASH_SELCK <= flash_selck_i when gate_open = '0' else '0';
end architecture;


library ieee;
use ieee.std_logic_1164.all;
use std.env.stop;

entity tb_handoff_clamp is
end entity;

architecture sim of tb_handoff_clamp is
    signal clock           : std_logic := '0';
    signal nios_gate       : std_logic := '0';
    signal ddr_reset       : std_logic := '1';
    signal exrom_assert_i  : std_logic := '0';
    signal port_write_qual : std_logic := '0';
    signal slot_game_oe    : std_logic := '0';
    signal dma_pin_n       : std_logic := '1';
    signal host_nmi_pin_n  : std_logic := '1';
    signal speed_led       : std_logic := '0';
    signal nios_led        : std_logic := '0';
    signal flash_csn_i     : std_logic := '0';
    signal flash_sck_i     : std_logic := '0';
    signal flash_mosi_i    : std_logic := '0';
    signal flash_sel_i     : std_logic := '0';
    signal flash_selck_i   : std_logic := '0';

    signal buf_enn, exromn, gamen, dman, nmin, ledn : std_logic;
    signal fcsn, fsck, fmosi, fsel, fselck          : std_logic;
    signal running : boolean := true;
begin
    clk: process begin
        while running loop clock <= '0'; wait for 10 ns; clock <= '1'; wait for 10 ns; end loop;
        wait;
    end process;

    dut: entity work.handoff_clamp
        port map (
            clock=>clock, nios_gate=>nios_gate, ddr_reset=>ddr_reset,
            exrom_assert_i=>exrom_assert_i, port_write_qual=>port_write_qual,
            slot_game_oe=>slot_game_oe, dma_pin_n=>dma_pin_n, host_nmi_pin_n=>host_nmi_pin_n,
            speed_led=>speed_led, nios_led=>nios_led,
            flash_csn_i=>flash_csn_i, flash_sck_i=>flash_sck_i, flash_mosi_i=>flash_mosi_i,
            flash_sel_i=>flash_sel_i, flash_selck_i=>flash_selck_i,
            SLOT_BUFFER_ENn=>buf_enn, SLOT_EXROMn=>exromn, SLOT_GAMEn=>gamen,
            SLOT_DMAn=>dman, SLOT_NMIn=>nmin, LED_CARTn=>ledn,
            FLASH_CSn=>fcsn, FLASH_SCK=>fsck, FLASH_MOSI=>fmosi,
            FLASH_SEL=>fsel, FLASH_SELCK=>fselck);

    process
        variable fails : integer := 0;
        procedure chk(cond : boolean; msg : string) is
        begin
            if cond then report "  PASS " & msg;
            else report "  FAIL " & msg severity error; fails := fails + 1; end if;
        end procedure;
    begin
        -- ============ 1. RESET OVERRIDE is COMBINATIONAL (no clock edge needed) ============
        -- Force the would-be-open case (nios_gate=1) but hold reset; every host output must
        -- be safe purely combinationally. Also drive all raw terms asserting to prove they
        -- are ignored.
        nios_gate <= '1'; ddr_reset <= '1';
        exrom_assert_i<='1'; port_write_qual<='1'; slot_game_oe<='1';
        dma_pin_n<='0'; host_nmi_pin_n<='0'; nios_led<='1';
        wait for 3 ns;   -- << one clock half-period; no rising edge crosses here from t=0
        chk(buf_enn='1', "reset override: SLOT_BUFFER_ENn=1");
        chk(exromn='Z',  "reset override: SLOT_EXROMn released (Z)");
        chk(gamen ='Z',  "reset override: SLOT_GAMEn released (Z)");
        chk(dman ='Z',   "reset override: SLOT_DMAn physical Z");
        chk(nmin ='Z',   "reset override: SLOT_NMIn physical Z");
        chk(ledn ='0',   "reset override: LED = not nios_led (nios_led=1)");

        -- ============ 2. CLOSED (reset=0, gate=0): pusher cannot reach the pin ============
        ddr_reset<='0'; nios_gate<='0';
        dma_pin_n<='0'; host_nmi_pin_n<='0';       -- assert both raw inputs
        for i in 0 to 4 loop wait until rising_edge(clock); end loop;  -- clock the pushers
        chk(dman='Z', "closed: SLOT_DMAn stays Z though pusher input asserted across clocks");
        chk(nmin='Z', "closed: SLOT_NMIn stays Z though pusher input asserted across clocks");
        chk(buf_enn='1', "closed: SLOT_BUFFER_ENn=1");
        -- flash live: pins follow Nios
        flash_csn_i<='1'; flash_sck_i<='0'; flash_mosi_i<='1'; flash_sel_i<='0'; flash_selck_i<='1';
        wait for 1 ns;
        chk(fcsn='1' and fsck='0' and fmosi='1' and fsel='0' and fselck='1',
            "closed: FLASH pins pass Nios outputs (live)");
        nios_led<='0'; wait for 1 ns; chk(ledn='1', "closed: LED = not nios_led (0 -> 1)");

        -- ============ 3. PUSH-HIGH RACE: close the gate as the pusher would push high =====
        -- Open, assert then release /DMA so the pusher enters its 1-cycle active-high push,
        -- then close the gate in that same window: the physical pin must be Z, not high.
        nios_gate<='1'; ddr_reset<='0';            -- open
        dma_pin_n<='0'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(dman='0', "open: /DMA actively driven low when asserted");
        dma_pin_n<='1';                            -- release -> pusher pushes high next edge
        wait until rising_edge(clock);             -- now dma_oc_out is being driven '1'
        nios_gate<='0'; wait for 1 ns;             -- close the gate right in the push window
        chk(dman='Z', "push-high race: closing gate forces /DMA to Z (never active-high)");

        -- ============ 4. OPEN (runtime): normal drivers + flash clamped ============
        nios_gate<='1'; ddr_reset<='0'; wait for 1 ns;
        chk(buf_enn='0', "open: SLOT_BUFFER_ENn=0 (normal bus)");
        -- flash clamped inactive regardless of Nios values
        flash_csn_i<='0'; flash_sck_i<='1'; flash_mosi_i<='1'; flash_sel_i<='1'; flash_selck_i<='1';
        wait for 1 ns;
        chk(fcsn='1', "open: FLASH_CSn clamped deasserted (1)");
        chk(fsck='0' and fmosi='0' and fsel='0' and fselck='0',
            "open: FLASH_SCK/MOSI/SEL/SELCK clamped low (only a falling SELCK edge, no relatch)");
        -- EXROM/GAME follow raw terms
        exrom_assert_i<='1'; port_write_qual<='0'; wait for 1 ns; chk(exromn='0', "open: EXROMn asserts on exrom_assert_i");
        exrom_assert_i<='0'; port_write_qual<='1'; wait for 1 ns; chk(exromn='0', "open: EXROMn asserts on port_write_qual");
        exrom_assert_i<='0'; port_write_qual<='0'; wait for 1 ns; chk(exromn='Z', "open: EXROMn released when neither term");
        slot_game_oe<='1'; wait for 1 ns; chk(gamen='0', "open: GAMEn asserts on slot_game_oe");
        slot_game_oe<='0'; wait for 1 ns; chk(gamen='Z', "open: GAMEn released otherwise");
        -- /DMA follows the real pusher: driven low on assert, released to Z after settling
        dma_pin_n<='0'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(dman='0', "open: /DMA driven low on assert");
        dma_pin_n<='1';
        for i in 0 to 2 loop wait until rising_edge(clock); end loop;
        chk(dman='Z', "open: /DMA released to Z after the pusher settles");
        host_nmi_pin_n<='0'; wait until rising_edge(clock); wait until rising_edge(clock);
        chk(nmin='0', "open: /NMI driven low on assert");
        host_nmi_pin_n<='1';
        for i in 0 to 2 loop wait until rising_edge(clock); end loop;
        chk(nmin='Z', "open: /NMI released to Z after the pusher settles");
        -- LED = speed
        speed_led<='0'; wait for 1 ns; chk(ledn='0', "open: LED = speed_led (0)");
        speed_led<='1'; wait for 1 ns; chk(ledn='1', "open: LED = speed_led (1)");

        -- ============ 5. SAFE OPENING SEQUENCE (the transition the loader relies on) =======
        -- Begin CLOSED with every raw term released, let both pushers settle, then OPEN the
        -- gate: /DMA, /NMI, /GAME, /EXROM must remain Z and the flash pins clamp inactive --
        -- i.e. opening the gate from the released state never momentarily drives a host line.
        nios_gate<='0'; ddr_reset<='0';
        exrom_assert_i<='0'; port_write_qual<='0'; slot_game_oe<='0';
        dma_pin_n<='1'; host_nmi_pin_n<='1';        -- all raw terms released
        for i in 0 to 4 loop wait until rising_edge(clock); end loop;  -- settle both pushers
        chk(dman='Z' and nmin='Z' and exromn='Z' and gamen='Z',
            "closed+released: all host control lines Z");
        nios_gate<='1'; wait for 1 ns;               -- OPEN the gate
        chk(gamen='Z',  "safe open: /GAME stays Z (raw released)");
        chk(exromn='Z', "safe open: /EXROM stays Z (raw released)");
        chk(dman='Z',   "safe open: /DMA stays Z (pusher settled released)");
        chk(nmin='Z',   "safe open: /NMI stays Z (pusher settled released)");
        chk(fcsn='1' and fsck='0' and fmosi='0' and fsel='0' and fselck='0',
            "safe open: flash pins clamp inactive");

        if fails = 0 then report "ALL PASS"; else report "FAILED" severity error; end if;
        running <= false;
        stop;
    end process;
end architecture;
