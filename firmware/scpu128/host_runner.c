#include "host_runner.h"
void trace_putc(char c);   /* defined in main.c */
void trace_putc(char c);
void trace_hex4(uint8_t v);
#include "../common/scpu_hw.h"

static uint32_t ms_now(void)
{
    return FW_MS;
}

void wait_ms(uint32_t ms)
{
    uint32_t start = ms_now();

    while ((uint32_t)(ms_now() - start) < ms) {
    }
}

/*
 * Control-register read-modify-write: the live ctrl byte is read back so
 * SOFT_RESET/ENABLE and the mode bits survive toggling HOST_STOP.
 */
static uint8_t ctrl_get(void)
{
    return (uint8_t)(FW_CTRL & 0xFFu);
}

void host_stop(void)
{
    FW_CTRL = (uint8_t)(ctrl_get() | CTRL_HOST_STOP);
}

void host_release(void)
{
    FW_CTRL = (uint8_t)(ctrl_get() & (uint8_t)~CTRL_HOST_STOP);
}

int host_wait_stopped(void)
{
    uint32_t guard;

    for (guard = 0; guard < 1000000u; guard++) {
        if (FW_STATUS & STATUS_C128_STOPPED)
            return 1;
    }
    return 0;
}

/*
 * Re-enter the parked host: assert /NMI FIRST, then release. The 6502 latches
 * the edge while halted and services it at the next instruction boundary,
 * so the host never fetches a fresh opcode from wherever it was stopped -
 * which after a cut-off run is the middle of a routine the firmware has
 * since overwritten (a jam opcode there kills the 8502 until a hardware
 * reset). The line goes back high 1 ms later; the edge has done its job.
 */
/* Bits of FW_AUX_CTRL that must survive the /NMI pulse (MMU-write pacing). */
uint32_t fw_aux_base = 0;
/* 1 = the last host_run_routine saw its DONE marker, 0 = it gave up. */
int fw_last_run_ok = 0;

static void host_nmi_reenter(void)
{
    FW_AUX_CTRL = fw_aux_base | AUX_HOST_NMI;
    host_release();
    wait_ms(1);
    FW_AUX_CTRL = fw_aux_base;
}

/*
 * Alternating routine slots (see host_runner.h). host_plant() copies a
 * routine into the other slot, patches the high byte of every absolute
 * reference into its own code (the fixup offsets) to that slot's page, and
 * points the RAM NMI vector at it. Returns the slot page.
 */
static uint8_t host_slot_page = 0x1Bu;

static uint8_t host_plant(const uint8_t *routine, uint16_t len,
                          const uint8_t *fixups, uint8_t nfixups)
{
    uint16_t i;
    uint8_t page = (host_slot_page == 0x1Bu) ? 0x1Au : 0x1Bu;
    uint16_t base = (uint16_t)page << 8;

    host_slot_page = page;
    for (i = 0; i < len; i++) {
        uint8_t b = routine[i];
        uint8_t f;

        for (f = 0; f < nfixups; f++)
            if (fixups[f] == i)
                b = page;
        host_ram_write8((uint16_t)(base + i), b);
    }
    host_ram_write8(HOST_NMI_VEC_LO, 0x00);
    host_ram_write8(HOST_NMI_VEC_HI, page);
    return page;
}

int host_run_routine(const uint8_t *routine, uint16_t len,
                     const uint8_t *fixups, uint8_t nfixups, uint32_t window_ms)
{
    int attempt;

    if (len == 0)
        return 0;
    if (!host_wait_stopped())
        return 0;

    for (attempt = 0; attempt < 4; attempt++) {
        host_ram_write8(HOST_RUN_DONE, 0x00);
        host_ram_write8(HOST_RUN_RESULT, 0x00);
        host_plant(routine, len, fixups, nfixups);

        /* No bus touches from here until the host is stopped again. */
        host_nmi_reenter();
        wait_ms(window_ms);
        host_stop();
        if (!host_wait_stopped())
            return 0;

        /* Quiet unless it FAILS. host_capture_charrom() calls this 16
         * times, and 16 "d5A" sequences were flooding the JTAG FIFO -
         * trace_putc drops characters once it is full, which swallowed the
         * kT0/kT2 column-mode marker and left the boot trace unreadable. */
        if (host_ram_read8(HOST_RUN_DONE) != HOST_RUN_DONE_MARK) {
            trace_putc('d');
            trace_hex4(host_ram_read8(HOST_RUN_DONE) >> 4);
            trace_hex4(host_ram_read8(HOST_RUN_DONE) & 0x0Fu);
        }
        if (host_ram_read8(HOST_RUN_DONE) == HOST_RUN_DONE_MARK) {
            fw_last_run_ok = 1;
            return 1;
        }
    }
    fw_last_run_ok = 0;
    return 0;
}

host_machine_t host_detect_machine(void)
{
    /* This routine is deliberately valid in both machine personalities.
     * $0318/$0319 is the RAM NMI vector on both systems, the code and result
     * area are low RAM, and a write to $FF00 is harmless RAM-under-ROM on a
     * C64. On a C128 it selects the ordinary ROM-visible configuration.
     *
     * Positive signatures are used in both directions. The C128 compatibility
     * table has JMP opcodes at $FF47/$FF4A/$FF4D; the C64 reset path executes
     * JSR $FD15 / JSR ... at $FCF8-$FCFB. An incomplete or unfamiliar ROM is
     * UNKNOWN rather than being guessed from a negative match.
     */
    static const uint8_t routine[] = {
        0x78,                         /* SEI */
        0xA9, 0x00,
        0x8D, 0x00, 0xFF,             /* LDA #$00 / STA $FF00 */
        0xA9, 0x2F,
        0x85, 0x00,                   /* CPU-port DDR */
        0xA9, 0x37,
        0x85, 0x01,                   /* ROMs and I/O visible */
        0xAD, 0x47, 0xFF,
        0x8D, 0xF1, 0x1B,
        0xAD, 0x4A, 0xFF,
        0x8D, 0xF2, 0x1B,
        0xAD, 0x4D, 0xFF,
        0x8D, 0xF3, 0x1B,
        0xAD, 0xF8, 0xFC,
        0x8D, 0xF4, 0x1B,
        0xAD, 0xF9, 0xFC,
        0x8D, 0xF5, 0x1B,
        0xAD, 0xFA, 0xFC,
        0x8D, 0xF6, 0x1B,
        0xAD, 0xFB, 0xFC,
        0x8D, 0xF7, 0x1B,
        0xA9, 0x5A,
        0x8D, 0xF0, 0x1B,             /* DONE */
        0xA2, 0xFF,
        0x9A,                         /* reset stack before parking */
        0x4C, 0x40, 0x1B              /* JMP $xx40 */
    };
    static const uint8_t fixups[] = { 66 }; /* park-JMP high byte */
    uint8_t c128_0, c128_1, c128_2;
    uint8_t c64_0, c64_1, c64_2, c64_3;

    if (!host_run_routine(routine, (uint16_t)sizeof(routine),
                          fixups, (uint8_t)sizeof(fixups), 5))
        return HOST_MACHINE_UNKNOWN;

    c128_0 = host_ram_read8(HOST_RUN_RESULT + 0u);
    c128_1 = host_ram_read8(HOST_RUN_RESULT + 1u);
    c128_2 = host_ram_read8(HOST_RUN_RESULT + 2u);
    c64_0 = host_ram_read8(HOST_RUN_RESULT + 3u);
    c64_1 = host_ram_read8(HOST_RUN_RESULT + 4u);
    c64_2 = host_ram_read8(HOST_RUN_RESULT + 5u);
    c64_3 = host_ram_read8(HOST_RUN_RESULT + 6u);

    if (c128_0 == 0x4Cu && c128_1 == 0x4Cu && c128_2 == 0x4Cu)
        return HOST_MACHINE_C128;
    if (c64_0 == 0x20u && c64_1 == 0x15u &&
        c64_2 == 0xFDu && c64_3 == 0x20u)
        return HOST_MACHINE_C64;
    return HOST_MACHINE_UNKNOWN;
}

int host_prepare_c64_mode(void)
{
    /* No MMU access is legal here: this path also runs on a native C64.
     * Keep LORAM/HIRAM high and CHAREN low so ordinary writes reach RAM under
     * $D000-$DFFF while reads retain the character-ROM view used by the
     * accepted C64 mirror path. Repeating $01 matches the proven GO64 park.
     */
    static const uint8_t routine[] = {
        0x78,                         /* SEI */
        0xA9, 0x2F,
        0x85, 0x00,
        0xA9, 0x33,
        0x85, 0x01,
        0x85, 0x01,
        0x85, 0x01,
        0xA2, 0xFF,
        0x9A,
        0xA9, 0x5A,
        0x8D, 0xF0, 0x1B,             /* DONE */
        0x4C, 0x15, 0x1B              /* JMP $xx15 */
    };
    static const uint8_t fixups[] = { 23 }; /* park-JMP high byte */

    fw_aux_base |= AUX_DMA_REL_OFF;
    FW_AUX_CTRL = fw_aux_base;

    if (!host_run_routine(routine, (uint16_t)sizeof(routine),
                          fixups, (uint8_t)sizeof(fixups), 5)) {
        fw_aux_base &= ~((uint32_t)AUX_DMA_REL_OFF |
                         (uint32_t)AUX_C64_ADDR_PREDRIVE);
        FW_AUX_CTRL = fw_aux_base;
        return 0;
    }

    fw_aux_base &= ~((uint32_t)AUX_DMA_REL_OFF |
                     (uint32_t)AUX_C64_ADDR_PREDRIVE);
    fw_aux_base |= AUX_HOST_C64 | AUX_C64_WRITE_HANDOFF;
    FW_AUX_CTRL = fw_aux_base;
    return 1;
}

/*
 * Put the REAL C128 into C64 mode, the way the machine itself does it.
 *
 * The VIC-IIe shadows the character generator over VIC-bank offset
 * $1000-$1FFF while the machine is in C128 mode, whatever bank is selected, so
 * a game whose bitmap lives in VIC bank 3 has its lower half drawn from the
 * character ROM no matter what we put in RAM. Measured: paints of $D000-$D7FF
 * in either RAM bank never reach the screen, while a paint at $C000 shows at
 * once. C64 mode restores the C64 rule, where the generator only shadows banks
 * 0 and 2.
 *
 * Writing the MMU mode register over DMA does not work: the 8722 ignores
 * cycles that do not come from the CPU (measured - after such a write, $FF00
 * still banked, so the MMU was still in C128 mode). Poking it from a planted
 * routine does switch the chip, but leaves the machine half-configured,
 * because a real GO64 is a mode change *and* a reset into the C64 KERNAL.
 *
 * So do what the C128 does: jump the real 8502 through the KERNAL's own C64
 * mode entry at $FF4D. The machine switches and boots its C64 KERNAL, which
 * takes a couple of seconds and wipes host RAM, so afterwards the shadow's
 * memory is copied back over it. Then the 8502's port is parked at $34, which
 * exposes RAM under I/O to our DMA writes; cycles that must reach the real
 * chips are marked as I/O cycles and assert /GAME instead.
 *
 * Nothing returns from the first routine, so it has no completion marker.
 */
int host_sync_c64_mode(void)
{
    static const uint8_t routine[] = {
        0x78,
        0xA9, 0x2F, 0x85, 0x00,
        0xA9, 0x33, 0x85, 0x01,
        0x85, 0x01,
        0x85, 0x01,
        0xA2, 0xFF, 0x9A,
        0xA9, 0x5A, 0x8D, 0xF0, 0x1B,
        0xA9, 0xF7, 0x8D, 0x05, 0xD5,
        0x4C, 0x1A, 0x1B
    };
    /* HOST_RUN_DONE is deliberately fixed at $1BF0. Only the parking JMP
     * follows the alternating $1A00/$1B00 code slot. Patching the DONE store
     * made every $1A00 attempt write $1AF0 while host_run_routine() checked
     * $1BF0, turning a successful launch into a retry. */
    static const uint8_t fixups[] = { 0x1C };

    /* Do not let the refresh-release window advance the parked 8502 while
     * its old loop is being replaced. The host is released normally by
     * host_run_routine(), so this only covers the short stopped intervals. */
    fw_aux_base |= AUX_DMA_REL_OFF;
    FW_AUX_CTRL = fw_aux_base;

    if (!host_run_routine(routine, (uint16_t)sizeof(routine),
                          fixups, (uint8_t)sizeof(fixups), 5)) {
        fw_aux_base &= ~((uint32_t)AUX_DMA_REL_OFF |
                         (uint32_t)AUX_C64_ADDR_PREDRIVE);
        FW_AUX_CTRL = fw_aux_base;
        return 0;
    }


    /* Tell the core the physical machine is now in C64 mode with its port
     * parked all-RAM, so mirror writes under $D000-$DFFF go out as single
     * plain cycles instead of the bank-out sequence. */
    /* Keep the address drivers released throughout PHI2-low. Hardware A/B
     * testing found that sustained C64 mirror traffic with predrive enabled
     * corrupts specific physical DRAM rows while the FPGA shadow remains
     * exact. That half-cycle belongs to the VIC, including its refresh slots.
     * Retain the AUX field as a diagnostic control, but never enable it in
     * normal C64 operation. */
    fw_aux_base &= ~((uint32_t)AUX_DMA_REL_OFF |
                     (uint32_t)AUX_C64_ADDR_PREDRIVE);
    fw_aux_base |= AUX_HOST_C64 | AUX_C64_WRITE_HANDOFF;
    FW_AUX_CTRL = fw_aux_base;

    return 1;
}

int host_sample_col80(int default_40col)
{
    /*
     * $1B00: SEI
     *        LDA #$00 / STA $FF00   ; MMU CR = 0: I/O in, so $D505 is visible
     *        LDA #$2F / STA $00     ; 8502 port DDR, as the C128 KERNAL sets it
     *        LDA #$E3 / STA $01     ; port data: CHAREN (bit 2) = 0
     *        LDA $D505              ; bit 7 = the 40/80 key sense
     *        STA $1BF1              ; result
     *        LDA #$5A / STA $1BF0   ; done
     *        LDX #$FF / TXS
     * $1B1C: JMP $1B1C              ; park
     *
     * The port write is the point of running this on the real 8502 at
     * all: only the host can write its own port latch, and bit 2 (CHAREN)
     * decides whether the VIC fetches character data from the character
     * ROM or from RAM at $1000. It powers up as RAM; the host KERNAL's
     * own init clears it. A reset released the host for ~30 ms and then
     * stopped it wherever it was, so sometimes the port was still at its
     * reset value and every glyph on the 40-column screen came from RAM
     * (striped garbage), while screen RAM and the VIC pointers were all
     * correct. The values are the C128 KERNAL's (LDA #$2F/STA $00,
     * LDA #$E3/STA $01 in the ROM image).
     */
    static const uint8_t routine[] = {
        0x78,
        0xA9, 0x00, 0x8D, 0x00, 0xFF,
        0xA9, 0x2F, 0x85, 0x00,
        0xA9, 0xE3, 0x85, 0x01,
        0xAD, 0x05, 0xD5,
        0x8D, 0xF1, 0x1B,
        0xA9, 0x5A, 0x8D, 0xF0, 0x1B,
        0xA2, 0xFF, 0x9A,
        0x4C, 0x1C, 0x1B
    };

    static const uint8_t fixups[] = { 0x1E };   /* JMP park high byte */

    if (!host_run_routine(routine, (uint16_t)sizeof(routine),
                          fixups, (uint8_t)sizeof(fixups), 5))
        return default_40col;

    /* $D505 bit 7: set = 40 columns ($B7), clear = 80 columns ($37). */
    return (host_ram_read8(HOST_RUN_RESULT) & 0x80u) ? 1 : 0;
}

/* ------------------------------------------------------------------------
 * VDC page delivery through the parked 8502 (old-repo blit protocol).
 * ---------------------------------------------------------------------- */

uint8_t vdc_shadow_register(uint8_t reg)
{
    FW_DEBUG_SELECT = (uint8_t)(0x40u | (reg & 0x3Fu));
    return (uint8_t)FW_DEBUG_DATA;
}

/*
 * Release window per page in milliseconds. The old repo measured 10 ms per
 * 256-byte page at 1 MHz; the routine now runs the 8502 at 2 MHz, so the
 * ratchet may go down to 2 ms. Failures widen it, sustained successes
 * narrow it. The whole window of one hand-off must stay under 16 ms (past
 * 16.67 ms the frozen shadow loses a 60 Hz CIA tick), which caps how many
 * pages one hand-off may carry: see host_vdc_max_pages().
 */
#define VDC_WINDOW_CAP_MS 26u
static uint8_t vdc_handoff_ms_per_page = 13u;
static uint8_t vdc_handoff_success_streak;

static void wait_page_window(uint8_t pages)
{
    while (pages--)
        wait_ms(vdc_handoff_ms_per_page);
}

uint8_t host_vdc_max_pages(void)
{
    /* cap / ms_per_page without a divide (no libgcc in this link). */
    uint8_t n = 0;
    uint8_t budget = VDC_WINDOW_CAP_MS;

    while (budget >= vdc_handoff_ms_per_page && n < 7u) {
        budget = (uint8_t)(budget - vdc_handoff_ms_per_page);
        n++;
    }
    if (n == 0)
        n = 1;
    return n;
}

static void host_vdc_record_handoff(int done)
{
    if (!done) {
        vdc_handoff_success_streak = 0;
        if (vdc_handoff_ms_per_page < VDC_WINDOW_CAP_MS)
            vdc_handoff_ms_per_page++;
    } else {
        vdc_handoff_success_streak++;
        if (vdc_handoff_success_streak >= 8u) {
            vdc_handoff_success_streak = 0;
            if (vdc_handoff_ms_per_page > 12u)   /* measured: ~11 ms per page */
                vdc_handoff_ms_per_page--;
        }
    }
}

uint8_t host_vdc_ms_per_page(void)
{
    return vdc_handoff_ms_per_page;
}

/* ------------------------------------------------------------------------
 * VDC operation replay: the host runs a tiny interpreter over a byte stream
 * staged at $1300 (see host_runner.h for the stream format).
 * ---------------------------------------------------------------------- */

int host_vdc_run_ops(const uint8_t *stream, uint16_t len, uint32_t window_ms)
{
    /*
     * $1B00: SEI / LDX #$FF / TXS
     *        LDA $D030 / STA $1BF2 / LDA #1 / STA $D030   ; 2 MHz
     *        LDA #0 / STA $1B73 / LDA #$13 / STA $1B74   ; stream ptr = $1300
     * $1B19: JSR NEXT / CMP #1 / BEQ RUN / CMP #2 / BNE DONE   ; LOOP
     *        JSR NEXT / TAX / JSR NEXT / JSR WREG / JMP LOOP   ; REG r v
     * $1B31: JSR NEXT / LDX #18 / JSR WREG                     ; RUN hi lo n d..
     *        JSR NEXT / LDX #19 / JSR WREG
     *        JSR NEXT / STA $1BF3
     *        LDA #31 / STA $D600 / BIT $D600 / BPL *-3        ; select R31 once
     * $1B51: JSR NEXT / STA $D601 / BIT $D600 / BPL *-3       ; one access per byte
     *        DEC $1BF3 / BNE $1B51 / JMP LOOP
     * $1B64: LDA $1BF2 / STA $D030 / LDA #$5A / STA $1BF0      ; DONE
     * $1B6F: JMP $1B6F                                         ; park
     * $1B72: LDA $1300 / INC $1B73 / BNE +3 / INC $1B74 / RTS  ; NEXT
     * $1B7E: STX $D600 / BIT $D600 / BPL *-3                   ; WREG
     *        STA $D601 / BIT $D600 / BPL *-3 / RTS
     * Measured (vdctime_test, 2 MHz): a register write ~17 us, a data-port
     * byte ~43 us, block fill <4 us/byte, block copy ~7 us/byte.
     */
    static const uint8_t routine[] = {
        0x78, 0xA2, 0xFF, 0x9A,
        0xAD, 0x30, 0xD0, 0x8D, 0xF2, 0x1B, 0xA9, 0x01, 0x8D, 0x30, 0xD0,
        0xA9, 0x00, 0x8D, 0x73, 0x1B, 0xA9, 0x13, 0x8D, 0x74, 0x1B,
        0x20, 0x72, 0x1B, 0xC9, 0x01, 0xF0, 0x11, 0xC9, 0x02, 0xD0, 0x40,
        0x20, 0x72, 0x1B, 0xAA, 0x20, 0x72, 0x1B, 0x20, 0x7E, 0x1B,
        0x4C, 0x19, 0x1B,
        0x20, 0x72, 0x1B, 0xA2, 0x12, 0x20, 0x7E, 0x1B,
        0x20, 0x72, 0x1B, 0xA2, 0x13, 0x20, 0x7E, 0x1B,
        0x20, 0x72, 0x1B, 0x8D, 0xF3, 0x1B,
        0xA9, 0x1F, 0x8D, 0x00, 0xD6, 0x2C, 0x00, 0xD6, 0x10, 0xFB,
        0x20, 0x72, 0x1B, 0x8D, 0x01, 0xD6, 0x2C, 0x00, 0xD6, 0x10, 0xFB,
        0xCE, 0xF3, 0x1B, 0xD0, 0xF0, 0x4C, 0x19, 0x1B,
        0xAD, 0xF2, 0x1B, 0x8D, 0x30, 0xD0, 0xA9, HOST_RUN_DONE_MARK,
        0x8D, 0xF0, 0x1B,
        0x4C, 0x6F, 0x1B,
        0xAD, 0x00, 0x13, 0xEE, 0x73, 0x1B, 0xD0, 0x03, 0xEE, 0x74, 0x1B, 0x60,
        0x8E, 0x00, 0xD6, 0x2C, 0x00, 0xD6, 0x10, 0xFB,
        0x8D, 0x01, 0xD6, 0x2C, 0x00, 0xD6, 0x10, 0xFB, 0x60
    };
    uint16_t i;
    int done;

    if (len == 0 || len > HOST_VDC_STREAM_MAX)
        return 0;
    if (!host_wait_stopped())
        return 0;

    /* Absolute references into the interpreter's own slot: the stream
     * pointer stores/incs ($xx73/$xx74), every JSR NEXT/WREG, the two JMP
     * LOOP and the park JMP. Temps at $1BFx and the stream are fixed. */
    static const uint8_t fixups[] = {
        0x13, 0x18, 0x1B, 0x26, 0x2A, 0x2D, 0x30, 0x33, 0x38, 0x3B,
        0x40, 0x43, 0x53, 0x63, 0x71, 0x77, 0x7C
    };

    host_ram_write8(HOST_RUN_DONE, 0x00);
    host_plant(routine, (uint16_t)sizeof(routine),
               fixups, (uint8_t)sizeof(fixups));
    for (i = 0; i < len; i++)
        host_ram_write8((uint16_t)(HOST_VDC_STAGE + i), stream[i]);

    /* No bus touches from here until the host is stopped again. */
    host_nmi_reenter();
    wait_ms(window_ms);
    host_stop();
    if (!host_wait_stopped())
        return 0;

    done = host_ram_read8(HOST_RUN_DONE) == HOST_RUN_DONE_MARK;
    return done;
}

/* The blit register table lives at slot+$80 of the routine's own slot. */
static uint16_t host_table_base(void)
{
    return (uint16_t)(((uint16_t)host_slot_page << 8) + 0x80u);
}

static void host_vdc_table_pair(uint8_t *offset, uint8_t reg, uint8_t value)
{
    host_ram_write8((uint16_t)(host_table_base() + *offset), reg);
    (*offset)++;
    host_ram_write8((uint16_t)(host_table_base() + *offset), value);
    (*offset)++;
}

/*
 * Register table at $1B80, (reg, value) pairs, $FF-terminated, applied by
 * the host before the copy. Text mode pins the layout the KERNAL uses
 * (display at $0000, attributes at $0800, R25 by VDC revision) and forwards
 * the cursor/scroll registers from the shadow; bitmap mode forwards the
 * shadow's full geometry. R18/R19 (update address) always come last.
 */
static void host_vdc_build_register_table(uint16_t vdc_addr, int bitmap_mode)
{
    static const uint8_t text_fwd[] = { 10, 11, 14, 15, 26 };
    static const uint8_t bitmap_fwd[] = {
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9,
        10, 11, 12, 13, 14, 15,
        20, 21, 22, 23, 24, 25, 26, 27, 28, 29,
        34, 35, 36
    };
    uint16_t i;
    uint8_t table_offset = 0;

    if (bitmap_mode) {
        for (i = 0; i < (uint16_t)sizeof(bitmap_fwd); i++)
            host_vdc_table_pair(&table_offset, bitmap_fwd[i],
                                vdc_shadow_register(bitmap_fwd[i]));
    } else {
        host_vdc_table_pair(&table_offset, 12, 0x00);
        host_vdc_table_pair(&table_offset, 13, 0x00);
        host_vdc_table_pair(&table_offset, 20, 0x08);
        host_vdc_table_pair(&table_offset, 21, 0x00);
        for (i = 0; i < (uint16_t)sizeof(text_fwd); i++)
            host_vdc_table_pair(&table_offset, text_fwd[i],
                                vdc_shadow_register(text_fwd[i]));
        host_vdc_table_pair(&table_offset, 24, 0x00);
        /* Real VDC revision from its status register (host stopped, so the
         * I/O DMA read is served): 8563 R0 wants $40, later parts $47. */
        host_vdc_table_pair(&table_offset, 25,
            (uint8_t)((bridge_read8(0x020000u + 0xD600u) & 0x1Fu) == 0 ? 0x40 : 0x47));
    }
    host_vdc_table_pair(&table_offset, 18, (uint8_t)(vdc_addr >> 8));
    host_vdc_table_pair(&table_offset, 19, (uint8_t)vdc_addr);
    host_ram_write8((uint16_t)(host_table_base() + table_offset), 0xFF);
}

int host_vdc_blit_pages(uint16_t src_off, uint16_t vdc_addr, uint8_t pages,
                        int bitmap_mode)
{
    /*
     * $1B00: SEI / LDX #$FF / TXS
     * $1B04: LDA $D030 / STA $1BF2                  ; save the 8502 clock
     *        LDA #1 / STA $D030                     ; 2 MHz for the copy
     * $1B0F: LDX #0
     * $1B11: LDA $1B80,X / CMP #$FF / BEQ copy      ; end of table
     *        STA $D600 / BIT $D600 / BPL *-3 / INX  ; select register
     *        LDA $1B80,X / STA $D601 / BIT $D600 / BPL *-3 / INX
     *        BNE $1B11
     * $1B2F: LDA #31 / STA $D600 / BIT $D600 / BPL *-3
     *        LDA #$13 / STA $1B45                   ; staging page (self-mod)
     *        LDY #0 / LDX $1B72                     ; page count
     * $1B43: LDA $1300,Y / STA $D601 / BIT $D600 / BPL *-3 / INY / BNE $1B43
     *        INC $1B45 / DEX / BNE $1B43
     *        LDA $1BF2 / STA $D030                  ; restore the clock
     *        LDA #$5A / STA $1BF0
     * $1B62: JMP $1B62                              ; park
     */
    static const uint8_t routine[] = {
        0x78,
        0xA2, 0xFF, 0x9A,
        0xAD, 0x30, 0xD0,
        0x8D, 0xF2, 0x1B,
        0xA9, 0x01,
        0x8D, 0x30, 0xD0,
        0xA2, 0x00,
        0xBD, 0x80, 0x1B,
        0xC9, 0xFF,
        0xF0, 0x17,
        0x8D, 0x00, 0xD6,
        0x2C, 0x00, 0xD6,
        0x10, 0xFB,
        0xE8,
        0xBD, 0x80, 0x1B,
        0x8D, 0x01, 0xD6,
        0x2C, 0x00, 0xD6,
        0x10, 0xFB,
        0xE8,
        0xD0, 0xE2,
        0xA9, 31, 0x8D, 0x00, 0xD6,
        0x2C, 0x00, 0xD6,
        0x10, 0xFB,
        0xA9, 0x13,
        0x8D, 0x45, 0x1B,
        0xA0, 0x00,
        0xAE, 0x72, 0x1B,
        0xB9, 0x00, 0x13,
        0x8D, 0x01, 0xD6,
        0x2C, 0x00, 0xD6,
        0x10, 0xFB,
        0xC8,
        0xD0, 0xF2,
        0xEE, 0x45, 0x1B,
        0xCA,
        0xD0, 0xEC,
        0xAD, 0xF2, 0x1B,
        0x8D, 0x30, 0xD0,
        0xA9, HOST_RUN_DONE_MARK,
        0x8D, 0xF0, 0x1B,
        0x4C, 0x62, 0x1B
    };
    uint16_t i;
    int done;

    if (pages == 0 || pages > 7)     /* staging is $1300-$19FF */
        return 0;
    if (!host_wait_stopped())
        return 0;

    /* Absolute references into the routine's own slot: table loads
     * ($xx80,X twice), the self-modified staging page ($xx45 twice), the
     * page count ($xx72) and the park JMP. */
    static const uint8_t fixups[] = { 0x13, 0x23, 0x3D, 0x42, 0x53, 0x64 };
    uint8_t page;

    host_ram_write8(HOST_RUN_DONE, 0x00);
    page = host_plant(routine, (uint16_t)sizeof(routine),
                      fixups, (uint8_t)sizeof(fixups));
    host_ram_write8((uint16_t)(((uint16_t)page << 8) + 0x72u), pages);
    host_vdc_build_register_table(vdc_addr, bitmap_mode);
    for (i = 0; i < (uint16_t)pages * 256u; i++)
        host_ram_write8((uint16_t)(HOST_VDC_STAGE + i),
                        bridge_read8(SCPU_VDC_RAM_BASE + src_off + i));

    /* No bus touches from here until the host is stopped again. */
    host_nmi_reenter();
    wait_page_window(pages);
    host_stop();
    if (!host_wait_stopped())
        return 0;

    done = host_ram_read8(HOST_RUN_DONE) == HOST_RUN_DONE_MARK;
    host_vdc_record_handoff(done);
    return done;
}
/* MMU SuperAdapter support (required for native C128 mode). */
#define VDC_PORT_SEL   (0x020000u + 0xD600u)
#define VDC_PORT_DATA  (0x020000u + 0xD601u)

static void vdc_probe_select(uint8_t reg)
{
    int spin;
    bridge_write8(VDC_PORT_SEL, reg);
    for (spin = 0; spin < 2000; spin++)
        if (bridge_read8(VDC_PORT_SEL) & 0x80u)
            break;
}

int vdc_write_probe(void)
{
    uint8_t before, want, got;

    vdc_probe_select(18u);
    before = bridge_read8(VDC_PORT_DATA);
    want   = (uint8_t)(before ^ 0xFFu);   /* complement: no stale value passes */

    vdc_probe_select(18u);
    bridge_write8(VDC_PORT_DATA, want);

    vdc_probe_select(18u);
    got = bridge_read8(VDC_PORT_DATA);

    vdc_probe_select(18u);                /* restore whatever was there */
    bridge_write8(VDC_PORT_DATA, before);

    return (got == want);
}

/* MMU SuperAdapter support (required for native C128 mode). */
void dma_arm_diag(void)
{
    uint32_t aux  = FW_AUX_CTRL & 0xFF07u;
    uint8_t  ctrl = ctrl_get();
    uint32_t end  = ms_now() + 4000u;
    int i;

    while ((int32_t)(ms_now() - end) < 0) {
        FW_CTRL = (uint8_t)(ctrl | CTRL_MIRROR_OFF);
        FW_AUX_CTRL = aux;
        for (i = 0; i < 32; i++)
            bridge_write8(0x020000u + 0xD020u, 0x00u);

        for (i = 0; i < 32; i++)
            bridge_write8(0x020000u + 0xD2FEu, 0x00u);

        FW_AUX_CTRL = aux | 0x90u;
        for (i = 0; i < 32; i++)
            bridge_write8(0x020000u + 0xD1FFu, 0x00u);

        FW_AUX_CTRL = aux;
        FW_CTRL = ctrl;
        wait_ms(2);
    }
}

/* MMU SuperAdapter support (required for native C128 mode). */
int host_probe_cpu_port(uint8_t value, uint8_t *out)
{
    static uint8_t routine[] = {
        0x78,                       /*  0  SEI                        */
        0xA5, 0x00,                 /*  1  LDA $00   original DDR     */
        0x8D, 0xF3, 0x1B,           /*  3  STA $1BF3                  */
        0xA9, 0x2B,                 /*  6  LDA #$2B  bit 2 = INPUT    */
        0x85, 0x00,                 /*  8  STA $00                    */
        0xEA, 0xEA,                 /* 10  NOP NOP   let it settle    */
        0xA5, 0x01,                 /* 12  LDA $01   reads the PIN    */
        0x8D, 0xF1, 0x1B,           /* 14  STA $1BF1                  */
        0xA5, 0x00,                 /* 17  LDA $00                    */
        0x8D, 0xF2, 0x1B,           /* 19  STA $1BF2                  */
        0xA9, 0x2F,                 /* 22  LDA #$2F  restore DDR      */
        0x85, 0x00,                 /* 24  STA $00                    */
        0xA9, 0x5A,                 /* 26  LDA #$5A                   */
        0x8D, 0xF0, 0x1B,           /* 28  STA $1BF0  DONE            */
        0xA2, 0xFF,                 /* 31  LDX #$FF                   */
        0x9A,                       /* 33  TXS                        */
        0x4C, 0x22, 0x1B            /* 34  JMP self (fixup at 36)     */
    };
    static const uint8_t fixups[] = { 36 };

    /* Drive $0001 with bit 2 SET, then see whether the pin followed. */
    bridge_write8(0x010000u + 0x0001u, value);

    if (!host_run_routine(routine, (uint16_t)sizeof(routine),
                          fixups, (uint8_t)sizeof(fixups), 40u))
        return 0;
    out[0] = host_ram_read8(HOST_RUN_RESULT);
    out[1] = host_ram_read8((uint16_t)(HOST_RUN_RESULT + 1));
    out[2] = host_ram_read8((uint16_t)(HOST_RUN_RESULT + 2));
    return 1;
}

/*
 * CAPTURE THE C128 CHARACTER ROM INTO DDR.
 *
 * Confirmed on the real 8502: with $FF00 = $01 (bank 15, I/O banked OUT,
 * HIROM = 00) the character ROM appears at $D000-$DFFF - $D000 reads
 * 3C 66 6E 6E 60 62 3C 00, the '@' glyph. Our core does not serve that
 * mapping to the shadow, so the shadow's KERNAL reads $FF and copies $FF
 * over all 4 KB of the VDC font, which is why every character renders as a
 * solid block of its attribute colour.
 *
 * The host copies it one page at a time into its own RAM at $2000-$2FFF
 * (the host is about to be parked, so that buffer is free), and we then
 * move it into the private DDR page the core reads. Sixteen host runs, once
 * per takeover.
 *
 * Returns 1 on success.
 */
int host_capture_charrom(void)
{
    static uint8_t routine[] = {
        0x78,                       /*  0  SEI                          */
        0xA9, 0x01,                 /*  1  LDA #$01   I/O out, char ROM */
        0x8D, 0x00, 0xFF,           /*  3  STA $FF00                    */
        0xA2, 0x00,                 /*  6  LDX #$00                     */
        0xBD, 0x00, 0xD0,           /*  8  LDA $D000,X  src hi at [10]  */
        0x9D, 0x00, 0x20,           /* 11  STA $2000,X  dst hi at [13]  */
        0xE8,                       /* 14  INX                          */
        0xD0, 0xF7,                 /* 15  BNE loop(8)                  */
        0xA9, 0x00,                 /* 17  LDA #$00                     */
        0x8D, 0x00, 0xFF,           /* 19  STA $FF00   I/O back in      */
        0xA9, 0x5A,                 /* 22  LDA #$5A                     */
        0x8D, 0xF0, 0x1B,           /* 24  STA $1BF0   DONE             */
        0xA2, 0xFF,                 /* 27  LDX #$FF                     */
        0x9A,                       /* 29  TXS                          */
        0x4C, 0x1E, 0x1B            /* 30  JMP self (fixup at 32)       */
    };
    static const uint8_t fixups[] = { 32 };
    uint8_t page;
    uint16_t i;

    for (page = 0; page < 16u; page++) {
        routine[10] = (uint8_t)(0xD0u + page);
        routine[13] = (uint8_t)(0x20u + page);
        if (!host_run_routine(routine, (uint16_t)sizeof(routine),
                              fixups, (uint8_t)sizeof(fixups), 40u))
            return 0;
    }

    /* $2000, NOT $4000. DMA reads of host memory above $3FFF return
     * C128 ROM rather than RAM unless RAM is banked in - a trap already
     * recorded in this project, and walked into anyway: the first attempt
     * buffered at $4000 and faithfully copied BASIC ROM into the DDR page,
     * so the shadow's font came out A8 20 CC FF instead of FF FF FF FF.
     * Below $4000 the DMA read sees RAM. */
    for (i = 0; i < 4096u; i++)
        bridge_write8(SCPU_FPGA_C64_CHAR_BASE + i,
                      host_ram_read8((uint16_t)(0x2000u + i)));
    return 1;
}

/*
 * WHERE IS THE C128 CHARACTER ROM?
 *
 * The shadow copies $FF over the whole VDC font (measured: the 'A' glyph
 * goes 18 3C 66 7E -> FF FF FF FF when the shadow boots), which is why
 * every character renders as a solid block of its attribute colour. The
 * KERNAL builds that font by banking I/O out and copying the character ROM,
 * so if that read returns $FF the font becomes $FF.
 *
 * Rather than assume which $FF00 configuration exposes it - the C64's
 * CHAREN arrangement does NOT necessarily carry over, and guessing has cost
 * enough today - this reads $D000-$D007 under a given $FF00 value on the
 * REAL 8502 and hands the bytes back. Font data is recognisable: the '@'
 * glyph at $D000 is 3C 66 6E 6E 60 62 3C 00, and any real font has mixed
 * bytes rather than 00 or FF throughout.
 *
 * Returns 1 if the routine completed; the eight bytes land in out[].
 */
int host_probe_charrom(uint8_t cfg, uint8_t *out)
{
    static uint8_t routine[] = {
        0x78,                       /*  0  SEI                        */
        0xA9, 0x01,                 /*  1  LDA #cfg   (patched)       */
        0x8D, 0x00, 0xFF,           /*  3  STA $FF00                  */
        0xA2, 0x00,                 /*  6  LDX #$00                   */
        0xBD, 0x00, 0xD0,           /*  8  LDA $D000,X   <- loop      */
        0x9D, 0xF1, 0x1B,           /* 11  STA $1BF1,X                */
        0xE8,                       /* 14  INX                        */
        0xE0, 0x08,                 /* 15  CPX #$08                   */
        0xD0, 0xF5,                 /* 17  BNE loop                   */
        0xA9, 0x00,                 /* 19  LDA #$00                   */
        0x8D, 0x00, 0xFF,           /* 21  STA $FF00   restore I/O    */
        0xA9, 0x5A,                 /* 24  LDA #$5A                   */
        0x8D, 0xF0, 0x1B,           /* 26  STA $1BF0   DONE           */
        0xA2, 0xFF,                 /* 29  LDX #$FF                   */
        0x9A,                       /* 31  TXS                        */
        0x4C, 0x20, 0x1B            /* 32  JMP self (fixup at 34)     */
    };
    static const uint8_t fixups[] = { 34 };
    uint8_t i;

    routine[2] = cfg;
    if (!host_run_routine(routine, (uint16_t)sizeof(routine),
                          fixups, (uint8_t)sizeof(fixups), 40u))
        return 0;
    for (i = 0; i < 8u; i++)
        out[i] = host_ram_read8((uint16_t)(HOST_RUN_RESULT + i));
    return 1;
}

/* MMU SuperAdapter support (required for native C128 mode). */
int dma_arm_adapter(void)
{
    uint32_t aux  = FW_AUX_CTRL & 0xFF07u;
    uint8_t  ctrl = ctrl_get();
    int      round, i;
    int      armed = 0;

    for (round = 0; round < 8 && !armed; round++) {
        /* Nothing else may write the bus between the two steps. */
        FW_CTRL = (uint8_t)(ctrl | CTRL_MIRROR_OFF);

        FW_AUX_CTRL = aux;
        for (i = 0; i < 200; i++) {
            volatile int spin;
            for (spin = 0; spin < 400; spin++)
                ;
            bridge_write8(0x020000u + 0xD2FEu, 0x00u);
        }

        FW_AUX_CTRL = aux | 0x90u;
        for (i = 0; i < 64; i++)
            bridge_write8(0x020000u + 0xD1FFu, 0x00u);

        FW_AUX_CTRL = aux;
        FW_CTRL = ctrl;

        armed = vdc_write_probe();
    }
    return armed ? (round) : 0;    /* rounds used, 0 = never armed */
}

/* MMU SuperAdapter support (required for native C128 mode). */
int host_arm_adapter(uint16_t addr)
{
    static uint8_t routine[] = {
        0x78,
        0xA9, 0x00,
        0x8D, 0x00, 0xFF,
        0x8D, 0xFE, 0xD2,
        0xA0, 0x04,
        0xA2, 0xFF,
        0x8D, 0xFF, 0xD1,
        0xCA,
        0xD0, 0xFA,
        0x88,
        0xD0, 0xF5,
        0xA9, 0x00,
        0x8D, 0x00, 0x10,
        0xA9, 0x28,
        0x85, 0x00,
        0xA9, 0x5A,
        0x8D, 0xF0, 0x1B,
        0xA2, 0xFF,
        0x9A,
        0x4C, 0x27, 0x1B
    };
    static const uint8_t fixups[] = { 41 };     /* JMP park high byte */
    int attempt;
    uint32_t saved_aux_base;
    int ran = 0;   /* lo nibble: completed.  hi nibble: ARMED. */
    uint32_t aux;

    routine[14] = (uint8_t)(addr & 0xFFu);
    routine[15] = (uint8_t)(addr >> 8);

    /* STAGE TRACE. "H00" cannot distinguish "the routine did not finish"
     * from "we never got the host stopped in the first place", and the
     * difference decides where to look next. One letter per stage:
     *   S = host_wait_stopped failed at entry (never even started)
     *   p = routine planted        r = host released and NMI'd
     *   s = re-stopped OK          x = re-stop timed out
     *   ! = DONE marker present (the routine ran to completion) */
    if (!host_wait_stopped()) {
        trace_putc('S');
        return 0;
    }

    aux = FW_AUX_CTRL & 0xFF07u;

    saved_aux_base = fw_aux_base;
    fw_aux_base |= 0x08u;

    for (attempt = 0; attempt < 4; attempt++) {
        host_ram_write8(HOST_RUN_DONE, 0x00);
        host_plant(routine, (uint16_t)sizeof(routine),
                   fixups, (uint8_t)sizeof(fixups));

        trace_putc('p');
        host_nmi_reenter();
        trace_putc('r');
        wait_ms(45);                    /* let the routine run */
        host_stop();
        FW_AUX_CTRL = aux;              /* disable the comparator */
        if (!host_wait_stopped()) {
            trace_putc('x');
            return ran;
        }
        trace_putc('s');
        if (host_ram_read8(HOST_RUN_DONE) == HOST_RUN_DONE_MARK) {
            ran |= (1 << attempt);      /* the routine COMPLETED */
            trace_putc('!');
        }
        /* A VDC write landing is the definition of armed, so we can now
         * tell completion from success per attempt instead of guessing.
         * Stop at the first real arm - further attempts would only risk
         * disturbing it - but let the failures run so the odd/even
         * control still means something when nothing arms. */
        if (vdc_write_probe()) {
            ran |= (0x10 << attempt);
            break;
        }
    }
    fw_aux_base = saved_aux_base;
    FW_AUX_CTRL = fw_aux_base;
    return ran;
}
