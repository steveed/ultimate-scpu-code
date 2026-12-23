#include "../common/scpu_hw.h"
#include "host_runner.h"
#include "c64_chargen.h"
#include "cold_patch.h"
extern int fw_last_run_ok;

#ifndef MMU_STALL_CLOCKS
#define MMU_STALL_CLOCKS 24u   /* calibrated 2026-09-03: C128 40-col TI loop 43 unpaced, 56 at 62, 48 at 24 (= real card); tune with make -B EXTRA_CFLAGS=-DMMU_STALL_CLOCKS=n */
#endif
extern uint32_t fw_aux_base;

static void delay(unsigned count)
{
    volatile unsigned i;

    for (i = 0; i < count; i++) {
    }
}

/*
 * Non-blocking trace on the JTAG UART: one or two characters per event so
 * a terminal, when attached, shows what the service loop is doing. With no
 * terminal the FIFO fills and characters are dropped after a short wait,
 * so the trace can never stall delivery.
 */

void trace_putc(char c)
{
    unsigned guard;

    for (guard = 0; guard < 2000u; guard++) {
        if ((JTAG_UART_CONTROL & 0xFFFF0000u) != 0) {
            JTAG_UART_DATA = (uint8_t)c;
            return;
        }
    }
}

void trace_hex4(uint8_t v)
{
    v &= 0x0Fu;
    trace_putc((char)(v < 10u ? (uint8_t)('0' + v) : (uint8_t)('A' + v - 10u)));
}

static void wait_for_ddr(void)
{
    while ((FW_STATUS & STATUS_DDR_INIT_DONE) == 0) {
        delay(1000);
    }

    delay(1000);
}

static void wait_for_host_stop(void)
{
    while ((FW_STATUS & STATUS_C128_STOPPED) == 0) {
        delay(1000);
    }
}

static void seed_vdc_shadow(void)
{
    uint32_t i;

    for (i = 0; i < SCPU_VDC_TEXT_PLANE_BYTES; i++)
        bridge_write8(SCPU_VDC_RAM_BASE + i, 0x20);

    for (i = 0; i < SCPU_VDC_TEXT_PLANE_BYTES; i++)
        bridge_write8(SCPU_VDC_RAM_BASE + SCPU_VDC_TEXT_PLANE_BYTES + i, 0x0F);
}

/* ------------------------------------------------------------------------
 * VDC DELIVERY. The shadow's VDC writes never reach the real chip (it only
 * honours the 8502-side R/W line), so the core captures them into a VDC
 * model plus a dirty-page bitmap, and this service hands dirty 256-byte
 * pages to the real VDC through the parked 8502, one page per pass, with
 * millisecond release windows and requeue on failure (old-repo protocol).
 * Text pages are diffed against what was last sent so a dirty bit caused
 * by an identical rewrite costs no hand-off. Display-state registers
 * (24/25/26/28) are polled; a change queues page 0 so the register table
 * is re-sent.
 * ---------------------------------------------------------------------- */

static uint16_t pending_vdc_pages[16];
#define VDC_TEXT_CACHE_BYTES (SCPU_VDC_TEXT_PLANE_BYTES * 2u)
static uint8_t sent_vdc_text[VDC_TEXT_CACHE_BYTES];
/* Registers whose change alone must reach the real VDC: cursor mode and
 * position (R10/R11/R14/R15: the KERNAL hides the cursor during output and
 * an Enter on an empty line dirties no byte) and the display state
 * (R24/R25/R26/R28). R25 bit 7 also tells bitmap mode. */
static const uint8_t vdc_display_state_regs[] = { 10, 11, 14, 15, 24, 25, 26, 28 };
#define VDC_DISPLAY_R25_INDEX 5u
static uint8_t vdc_display_state[sizeof(vdc_display_state_regs)];

/* MMU SuperAdapter support (required for native C128 mode). */
static int adapter_armed;
static uint8_t vdc_next_page;   /* round-robin cursor over the 256 pages */
static uint32_t vdc_queue_idle_ms;
static uint8_t vdc_last_bitmap_mode;
static uint8_t vdc_display_state_valid;
static uint8_t vdc_force_text;
static uint8_t vdc_drop_stale_bitmap_pages;

/* Latch and read one 4K group of the dirty-page bitmap ($80-$8F latches,
 * $90 bit 0 = snapshot done, $91/$92 = the sixteen page bits). */
static uint16_t read_vdc_dirty_group(uint8_t group)
{
    uint32_t guard;
    uint8_t lo, hi;

    FW_DEBUG_SELECT = (uint8_t)(0x80u | (group & 0x0Fu));
    for (guard = 0; guard < 10000u; guard++) {
        FW_DEBUG_SELECT = 0x90u;
        if ((FW_DEBUG_DATA & 0x01u) != 0)
            break;
    }
    FW_DEBUG_SELECT = 0x91u;
    lo = (uint8_t)FW_DEBUG_DATA;
    FW_DEBUG_SELECT = 0x92u;
    hi = (uint8_t)FW_DEBUG_DATA;
    return (uint16_t)lo | ((uint16_t)hi << 8);
}

static uint8_t scan_vdc_dirty_pages(void)
{
    uint8_t group;
    uint8_t fresh_bitmap_pages = 0;

    for (group = 0; group < 16u; group++) {
        uint16_t dirty = read_vdc_dirty_group(group);

        if (group != 0 && vdc_drop_stale_bitmap_pages)
            continue;
        pending_vdc_pages[group] |= dirty;
        if (group != 0 && dirty != 0)
            fresh_bitmap_pages = 1;
    }
    vdc_drop_stale_bitmap_pages = 0;
    return fresh_bitmap_pages;
}

static int vdc_page_pending(uint8_t page)
{
    return (pending_vdc_pages[page >> 4] & (uint16_t)(1u << (page & 0x0Fu))) != 0;
}

static void vdc_page_clear(uint8_t page)
{
    pending_vdc_pages[page >> 4] &= (uint16_t)~(uint16_t)(1u << (page & 0x0Fu));
}

static void vdc_page_set(uint8_t page)
{
    pending_vdc_pages[page >> 4] |= (uint16_t)(1u << (page & 0x0Fu));
}

/*
 * Take the next run of contiguous pending pages, round-robin from where the
 * last run ended so a continuous scroll (which dirties every page faster
 * than one page per pass can be delivered) cannot starve the high pages.
 * Text mode only looks at the first 4K (16 pages); bitmap mode at all 256.
 * The run is bounded by what one hand-off may carry under the window cap.
 */
static int take_pending_vdc_run(uint8_t *first, uint8_t *count, int bitmap_mode)
{
    uint8_t span = bitmap_mode ? 255u : 15u;   /* highest page number */
    uint8_t max = host_vdc_max_pages();
    uint16_t tries;
    uint8_t page = vdc_next_page;

    if (!bitmap_mode)
        page &= 0x0Fu;

    for (tries = 0; tries <= span; tries++) {
        if (vdc_page_pending(page)) {
            uint8_t n = 0;

            *first = page;
            while (n < max && page <= span && vdc_page_pending(page)) {
                vdc_page_clear(page);
                n++;
                if (page == span)
                    break;
                page++;
            }
            *count = n;
            vdc_next_page = (uint8_t)(page == span ? 0u : page);
            if (!bitmap_mode)
                vdc_next_page &= 0x0Fu;
            return 1;
        }
        page = (uint8_t)(page == span ? 0u : page + 1u);
    }
    return 0;
}

static void requeue_vdc_run(uint8_t first, uint8_t count)
{
    while (count--)
        vdc_page_set((uint8_t)(first + count));
}

static int vdc_text_page_has_diff(uint16_t address)
{
    uint16_t end = (uint16_t)(address + 256u);
    uint16_t off;

    for (off = address; off < end; off++) {
        if (bridge_read8(SCPU_VDC_RAM_BASE + off) != sent_vdc_text[off])
            return 1;
    }
    return 0;
}

/*
 * Deliver a run of text pages. Pages identical to what was last sent are
 * trimmed from the ends of the run; if nothing differs no hand-off runs.
 */
static int service_vdc_text_run(uint8_t first, uint8_t count, int *did_handoff)
{
    uint16_t address;
    uint16_t off, end;

    while (count > 0 && !vdc_text_page_has_diff((uint16_t)first << 8)) {
        first++;
        count--;
    }
    while (count > 0 &&
           !vdc_text_page_has_diff((uint16_t)(first + count - 1u) << 8))
        count--;
    if (count == 0)
        return 1;

    address = (uint16_t)first << 8;
    *did_handoff = 1;
    if (!host_vdc_blit_pages(address, address, count, 0)) {
        requeue_vdc_run(first, count);
        return 0;
    }
    end = (uint16_t)(address + (uint16_t)count * 256u);
    for (off = address; off < end; off++)
        sent_vdc_text[off] = bridge_read8(SCPU_VDC_RAM_BASE + off);
    return 1;
}

/* Is the shadow driving the IEC bus right now?
 *
 * A VDC hand-off STOPS THE HOST for tens of milliseconds. JiffyDOS is a
 * bit-banged, cycle-counted protocol on CIA2, so a hand-off landing inside
 * a byte destroys the transfer - corrupt DIRECTORY, phantom FILE NOT
 * FOUND, gibberish from a bare @. The core already holds a 250 ms window
 * after any $DD00 access; it just had no way to tell us, because
 * iec_active_out is wired to 'open' at the top level. It is now carried on
 * debug select $A, bit 7.
 */
static int iec_busy(void)
{
    FW_DEBUG_SELECT = 0x0Au;
    return (FW_DEBUG_DATA & 0x80u) != 0u;
}

/* One service pass: at most one hand-off. Returns 1 if a hand-off ran. */
static int service_vdc_once(void)
{
    uint8_t first, count;
    uint8_t display_before[sizeof(vdc_display_state_regs)];
    uint8_t display_i;
    uint8_t fresh_bitmap_pages;
    uint8_t r25;
    int display_dirty = !vdc_display_state_valid;
    int bitmap_mode;
    int did_handoff = 0;
    int ok = 1;

    /* Never interrupt an IEC transfer. The screen can wait; the drive
     * cannot - it is counting cycles. */
    if (iec_busy())
        return 0;

    for (display_i = 0; display_i < (uint8_t)sizeof(vdc_display_state_regs);
         display_i++) {
        display_before[display_i] =
            vdc_shadow_register(vdc_display_state_regs[display_i]);
        if (vdc_display_state_valid &&
            display_before[display_i] != vdc_display_state[display_i])
            display_dirty = 1;
    }
    fresh_bitmap_pages = scan_vdc_dirty_pages();

    /*
     * The register table rides on EVERY hand-off, so a display or cursor
     * change only needs a dedicated hand-off when no page is pending (an
     * Enter on an empty line): then page 0 carries it. While pages are
     * pending the next run carries it anyway. Restarting the rotation at
     * page 0 on every cursor move would starve the high pages during a
     * scroll, which moves the cursor on every line.
     */
    if (display_dirty) {
        int any = 0;

        for (display_i = 0; display_i < 16u; display_i++)
            if (pending_vdc_pages[display_i] != 0)
                any = 1;
        if (!any) {
            vdc_page_set(0);
            sent_vdc_text[0] = (uint8_t)~sent_vdc_text[0];   /* force the diff */
            vdc_next_page = 0;
        }
    }

    /* R25 bit 7 = bitmap mode in the shadow's register set. */
    r25 = display_before[VDC_DISPLAY_R25_INDEX];
    if ((r25 & 0x80u) == 0)
        vdc_force_text = 0;
    else if (vdc_force_text && fresh_bitmap_pages)
        vdc_force_text = 0;
    bitmap_mode = ((r25 & 0x80u) != 0) && !vdc_force_text;

    if (take_pending_vdc_run(&first, &count, bitmap_mode)) {
        if (bitmap_mode) {
            uint16_t address = (uint16_t)first << 8;

            did_handoff = 1;
            ok = host_vdc_blit_pages(address, address, count, 1);
            if (!ok)
                requeue_vdc_run(first, count);
        } else {
            ok = service_vdc_text_run(first, count, &did_handoff);
        }
        /* Trace: ok/Fail, first page, pages, window ms, e.g. ".0 3 A" */
        if (did_handoff) {
            trace_putc(ok ? '.' : 'F');
            trace_hex4(first);
            trace_hex4(count);
            trace_hex4(host_vdc_ms_per_page());
            trace_putc(' ');
        }
    }
    /* A cursor/display change with nothing else to send (a space typed over
     * a space trims to nothing): page 0 goes anyway, carrying the table. */
    if (display_dirty && !did_handoff) {
        if (bitmap_mode) {
            did_handoff = 1;
            ok = host_vdc_blit_pages(0, 0, 1, 1);
        } else {
            sent_vdc_text[0] = (uint8_t)~sent_vdc_text[0];
            ok = service_vdc_text_run(0, 1, &did_handoff);
        }
        if (did_handoff)
            trace_putc(ok ? 'c' : 'C');
    }

    if (did_handoff && ok && display_dirty) {
        int stable = 1;

        for (display_i = 0; display_i < (uint8_t)sizeof(vdc_display_state_regs);
             display_i++) {
            if (vdc_shadow_register(vdc_display_state_regs[display_i]) !=
                display_before[display_i])
                stable = 0;
        }
        if (stable) {
            for (display_i = 0;
                 display_i < (uint8_t)sizeof(vdc_display_state_regs);
                 display_i++)
                vdc_display_state[display_i] = display_before[display_i];
            vdc_display_state_valid = 1;
        }
    }

    return did_handoff;
}

/* Forget everything sent so far: every text page is resent after the next
 * takeover, and the register table is rebuilt. */
static void reset_vdc_delivery(void)
{
    uint16_t i;

    for (i = 0; i < VDC_TEXT_CACHE_BYTES; i++)
        sent_vdc_text[i] = 0xFF;
    for (i = 0; i < 16u; i++)
        pending_vdc_pages[i] = 0;
    vdc_display_state_valid = 0;
    vdc_force_text = 0;
    vdc_drop_stale_bitmap_pages = 0;
    vdc_next_page = 0;
    FW_VDCQ_STATUS = VDCQ_CLEAR;
    vdc_queue_idle_ms = 0;
    vdc_last_bitmap_mode = 0;
}

/* ------------------------------------------------------------------------
 * VDC OPERATION REPLAY (text mode). The core queues every VDC operation the
 * shadow performs (data byte, block fill, block copy) in order; each pass
 * drains the queue into a stream for the host interpreter and replays it
 * on the real VDC. A scroll becomes ~25 register-level block copies that
 * the 8563 executes internally, instead of 4K bytes through its data port.
 * The sent-cache is kept in step by applying the same operations to it, so
 * the page path can verify and repair when the queue is idle, after an
 * overflow, or after a failed run (which may have applied only a prefix).
 * ---------------------------------------------------------------------- */

static uint8_t vdc_stream[HOST_VDC_STREAM_MAX];
static uint16_t vdc_stream_len;
static uint32_t vdc_stream_us;
static uint8_t vdc_run_open;
static uint16_t vdc_run_len_pos;
static uint16_t vdc_run_next;
static uint8_t vdc_run_n;

static void stream_put(uint8_t b)
{
    if (vdc_stream_len < HOST_VDC_STREAM_MAX)
        vdc_stream[vdc_stream_len++] = b;
}

/*
 * Second, buffered run. The KERNAL prints by alternating a character byte
 * at $00xx with an attribute byte at $08xx, which would make every byte its
 * own run (three register writes of setup each). Two open runs turn that
 * into two sequential runs per batch. Writes to different addresses may be
 * reordered; block operations close both runs first, so nothing that reads
 * or fills those addresses can slip between them.
 */
static uint8_t vdc_runb_open;
static uint16_t vdc_runb_addr;
static uint16_t vdc_runb_next;
static uint8_t vdc_runb_n;
static uint8_t vdc_runb_data[255];

#define VDC_US_REG   35u    /* measured: two VDC register accesses */
#define VDC_US_BYTE  90u    /* measured data-port byte incl. interpreter overhead */
#define VDC_US_RUN   100u   /* R18/R19 + selecting R31 */

/* Text pages (first 4K) touched by the stream being built: a failed run may
 * have applied any prefix, so only these need the page-path repair. */
static uint16_t vdc_stream_touched;

static void touch_range(uint16_t addr, uint16_t count)
{
    uint16_t end;
    uint8_t p;

    if (count == 0 || addr >= VDC_TEXT_CACHE_BYTES)
        return;
    end = (uint16_t)(addr + count - 1u);
    if (end >= VDC_TEXT_CACHE_BYTES || end < addr)
        end = VDC_TEXT_CACHE_BYTES - 1u;
    for (p = (uint8_t)(addr >> 8); p <= (uint8_t)(end >> 8); p++)
        vdc_stream_touched |= (uint16_t)(1u << p);
}

/* After a failed run: page-path repair of the touched pages only. */
static void vdc_repair_touched(void)
{
    uint8_t p;
    uint16_t i;

    for (p = 0; p < 16u; p++) {
        if (vdc_stream_touched & (uint16_t)(1u << p)) {
            for (i = 0; i < 256u; i++)
                sent_vdc_text[((uint16_t)p << 8) + i] = 0xFF;
            vdc_page_set(p);
        }
    }
}

static void stream_close_run(void)
{
    uint8_t i;

    if (vdc_run_open) {
        vdc_stream[vdc_run_len_pos] = vdc_run_n;   /* 0 encodes 256 */
        vdc_run_open = 0;
    }
    if (vdc_runb_open) {
        stream_put(1);
        stream_put((uint8_t)(vdc_runb_addr >> 8));
        stream_put((uint8_t)vdc_runb_addr);
        stream_put(vdc_runb_n);
        for (i = 0; i < vdc_runb_n; i++)
            stream_put(vdc_runb_data[i]);
        vdc_runb_open = 0;
    }
}

static void stream_reg(uint8_t reg, uint8_t value)
{
    stream_close_run();
    stream_put(2);
    stream_put(reg);
    stream_put(value);
    vdc_stream_us += VDC_US_REG;
}

static void stream_byte(uint16_t addr, uint8_t data)
{
    touch_range(addr, 1);
    if (vdc_run_open && addr == vdc_run_next && vdc_run_n < 255u) {
        stream_put(data);
        vdc_run_n++;
        vdc_run_next++;
    } else if (vdc_runb_open && addr == vdc_runb_next && vdc_runb_n < 255u) {
        vdc_runb_data[vdc_runb_n++] = data;
        vdc_runb_next++;
    } else if (vdc_run_open && !vdc_runb_open) {
        vdc_runb_addr = addr;
        vdc_runb_next = (uint16_t)(addr + 1u);
        vdc_runb_data[0] = data;
        vdc_runb_n = 1;
        vdc_runb_open = 1;
        vdc_stream_us += VDC_US_RUN;
    } else {
        stream_close_run();
        stream_put(1);
        stream_put((uint8_t)(addr >> 8));
        stream_put((uint8_t)addr);
        vdc_run_len_pos = vdc_stream_len;
        stream_put(0);
        stream_put(data);
        vdc_run_n = 1;
        vdc_run_next = (uint16_t)(addr + 1u);
        vdc_run_open = 1;
        vdc_stream_us += VDC_US_RUN;
    }
    vdc_stream_us += VDC_US_BYTE;
}

static void stream_begin(void)
{
    vdc_stream_len = 0;
    vdc_stream_us = 0;
    vdc_run_open = 0;
    vdc_runb_open = 0;
    vdc_stream_touched = 0;
}

/* Mirror an operation into the sent-cache (first 4K only). */
static void cache_byte(uint16_t addr, uint8_t data)
{
    if (addr < VDC_TEXT_CACHE_BYTES)
        sent_vdc_text[addr] = data;
}

static void cache_fill(uint16_t dst, uint16_t count, uint8_t value)
{
    while (count--) {
        cache_byte(dst, value);
        dst++;
    }
}

static void cache_copy(uint16_t dst, uint16_t src, uint16_t count)
{
    while (count--) {
        if (src < VDC_TEXT_CACHE_BYTES)
            cache_byte(dst, sent_vdc_text[src]);
        else
            cache_byte(dst, (uint8_t)~sent_vdc_text[dst & (VDC_TEXT_CACHE_BYTES - 1u)]);
        dst++;
        src++;
    }
}

/* Every text page pending and the cache invalid: the page path resends all. */
static void vdc_resync_text(void)
{
    uint16_t i;

    for (i = 0; i < VDC_TEXT_CACHE_BYTES; i++)
        sent_vdc_text[i] = 0xFF;
    pending_vdc_pages[0] = 0xFFFFu;
    vdc_next_page = 0;
}

/* Pop the second word of a fill/copy; the core pushes it one clock later. */
static uint32_t vdcq_pop_second(void)
{
    uint32_t guard;

    for (guard = 0; guard < 1000u; guard++)
        if ((FW_VDCQ_STATUS & VDCQ_COUNT_MASK) != 0)
            return FW_VDCQ_POP;
    return 0xC0000000u;
}

/* Text-mode register table as REG ops (same content as the blit table). */
static void stream_text_table(uint8_t r24_base)
{
    static const uint8_t text_fwd[] = { 10, 11, 14, 15, 26 };
    uint8_t i;

    stream_reg(12, 0x00);
    stream_reg(13, 0x00);
    stream_reg(20, 0x08);
    stream_reg(21, 0x00);
    for (i = 0; i < (uint8_t)sizeof(text_fwd); i++)
        stream_reg(text_fwd[i], vdc_shadow_register(text_fwd[i]));
    stream_reg(24, r24_base);
    stream_reg(25, (uint8_t)((bridge_read8(0x020000u + 0xD600u) & 0x1Fu) == 0 ? 0x40 : 0x47));
}

/*
 * One replay pass. Returns 1 if a hand-off ran, 0 if the queue was empty.
 */
static int service_vdc_queue(void)
{
    uint32_t status = FW_VDCQ_STATUS;
    uint8_t r24_base = (uint8_t)(vdc_shadow_register(24) & 0x7Fu);
    uint16_t ops = 0;
    int ok;

    if (status & VDCQ_OVERFLOW) {
        FW_VDCQ_STATUS = VDCQ_CLEAR;
        vdc_resync_text();
        trace_putc('O');
        return 0;
    }
    if ((status & VDCQ_COUNT_MASK) == 0)
        return 0;

    stream_begin();
    stream_text_table(r24_base);

    while ((FW_VDCQ_STATUS & VDCQ_COUNT_MASK) != 0 &&
           vdc_stream_us < 7000u &&
           vdc_stream_len < (HOST_VDC_STREAM_MAX - 300u)) {
        uint32_t w = FW_VDCQ_POP;
        uint8_t type = VDCQ_TYPE(w);
        uint16_t addr = VDCQ_ADDR(w);
        uint8_t low = VDCQ_LOW(w);

        ops++;
        /* Text mode only mirrors the first 4K (screen + attributes). The
         * KERNAL also copies the character set to $2000+ at boot, but the
         * shadow reads that ROM from a region the takeover does not fill,
         * so replaying it would wipe the real VDC's glyphs. Skip it: the
         * real chip keeps the set its own KERNAL loaded. */
        if (type == 0) {
            if (addr < VDC_TEXT_CACHE_BYTES) {
                stream_byte(addr, low);
                cache_byte(addr, low);
            }
        } else if (type == 1 || type == 2) {
            uint32_t w2 = vdcq_pop_second();
            uint16_t count = (low == 0) ? 256u : (uint16_t)low;

            if (addr >= VDC_TEXT_CACHE_BYTES) {
                (void)w2;
                continue;
            }

            if (type == 1) {
                uint8_t value = VDCQ_LOW(w2);

                stream_byte(addr, value);
                if (count > 1u)
                    stream_reg(30, (uint8_t)(count - 1u));
                vdc_stream_us += (uint32_t)count << 2;   /* block fill */
                touch_range(addr, count);
                cache_fill(addr, count, value);
            } else {
                uint16_t src = VDCQ_ADDR(w2);

                touch_range(addr, count);
                stream_reg(32, (uint8_t)(src >> 8));
                stream_reg(33, (uint8_t)src);
                stream_reg(18, (uint8_t)(addr >> 8));
                stream_reg(19, (uint8_t)addr);
                stream_reg(24, (uint8_t)(r24_base | 0x80u));
                stream_reg(30, low);
                stream_reg(24, r24_base);
                vdc_stream_us += ((uint32_t)count << 3) - count;   /* block copy */
                cache_copy(addr, src, count);
            }
        }
        /* type 3 on its own: a stray second word, skip it */
    }
    stream_close_run();
    stream_put(0);

    ok = host_vdc_run_ops(vdc_stream, vdc_stream_len,
                          (vdc_stream_us >> 10) + 6u);
    trace_putc(ok ? 'q' : 'Q');
    trace_hex4((uint8_t)(ops >> 4));
    trace_hex4((uint8_t)ops);
    if (!ok) {
        /* estimated us (>>8) and the first 12 stream bytes after the table */
        uint16_t k;

        trace_putc('/');
        trace_hex4((uint8_t)(vdc_stream_us >> 12));
        trace_hex4((uint8_t)(vdc_stream_us >> 8));
        trace_putc('/');
        for (k = 33; k < 45u && k < vdc_stream_len; k++) {
            trace_hex4(vdc_stream[k] >> 4);
            trace_hex4(vdc_stream[k]);
        }
        vdc_repair_touched();
    }
    trace_putc(' ');
    return 1;
}

/*
 * Text-mode service: replay queued operations; when the queue has been
 * idle for a while, verify dirty pages against the cache through the page
 * path (repairs anything lost). Bitmap mode keeps the page path and drops
 * the queue, since the cache only covers the first 4K.
 */
static int service_vdc_text_mode(void)
{
    uint8_t first, count;
    uint8_t before[sizeof(vdc_display_state_regs)];
    uint8_t i;
    int display_dirty = !vdc_display_state_valid;
    int did_handoff = 0;

    /* A host VDC hand-off stops the shadow CPU for milliseconds.  Never
     * start one while a cycle-counted IEC transfer is in progress. */
    if (iec_busy())
        return 0;

    /* Cursor mode/position and display state: register writes are not in
     * the queue, they travel with the table on every hand-off. */
    for (i = 0; i < (uint8_t)sizeof(vdc_display_state_regs); i++) {
        before[i] = vdc_shadow_register(vdc_display_state_regs[i]);
        if (vdc_display_state_valid && before[i] != vdc_display_state[i])
            display_dirty = 1;
    }

    if (service_vdc_queue()) {
        vdc_queue_idle_ms = 0;
        did_handoff = 1;
    } else if (display_dirty) {
        /* Nothing queued but the cursor moved: table-only hand-off. */
        stream_begin();
        stream_text_table((uint8_t)(vdc_shadow_register(24) & 0x7Fu));
        stream_close_run();
        stream_put(0);
        trace_putc(host_vdc_run_ops(vdc_stream, vdc_stream_len, 3) ? 'c' : 'C');
        did_handoff = 1;
    }
    if (did_handoff) {
        for (i = 0; i < (uint8_t)sizeof(vdc_display_state_regs); i++)
            vdc_display_state[i] = before[i];
        vdc_display_state_valid = 1;
        return 1;
    }

    if (vdc_queue_idle_ms < 60u) {
        vdc_queue_idle_ms += 20u;     /* the caller idles ~20 ms per empty pass */
        return 0;
    }
    scan_vdc_dirty_pages();
    if (take_pending_vdc_run(&first, &count, 0)) {
        service_vdc_text_run(first, count, &did_handoff);
        if (did_handoff) {
            trace_putc('v');
            trace_hex4(first);
            trace_hex4(count);
            trace_putc(' ');
        }
    }
    return did_handoff;
}

/* MMU SuperAdapter support (required for native C128 mode). */
static uint8_t takeover(void)
{
    uint8_t col80 = CTRL_COL80_RELEASED;
    host_machine_t host_machine;
    int c64_route = 0;

    FW_CTRL = CTRL_SOFT_RESET | CTRL_HOST_STOP | CTRL_TURBO | CTRL_JIFFY |
              CTRL_COL80_RELEASED;
    wait_for_host_stop();
    adapter_armed = 0;

    host_machine = host_detect_machine();
    trace_putc('M');
    trace_putc(host_machine == HOST_MACHINE_C128 ? '8' :
               host_machine == HOST_MACHINE_C64 ? '6' : '?');

    if (host_machine == HOST_MACHINE_C64) {
        if (host_prepare_c64_mode()) {
            c64_route = 1;
            trace_putc('P');
        } else {
            trace_putc('p');
        }
    }

    if (!c64_route) {
        /* The 40/80 key, read by the real 8502 from its own MMU ($D505 bit 7)
         * through one /NMI hand-off; a cartridge master gets refused by the
         * 8722. The shadow KERNAL samples the bit once, early in its boot, so
         * it has to be right before ENABLE. Falls back to 40 columns. */
        col80 = host_sample_col80(1) ? CTRL_COL80_RELEASED : 0;

        seed_vdc_shadow();
    }

    {
        volatile uint32_t *img         = (volatile uint32_t *)0x04F00000u;
        volatile uint32_t *sh_c128     = (volatile uint32_t *)0x06FC0000u;
        volatile uint32_t *sh_c64      = (volatile uint32_t *)0x06FD0000u;
        uint32_t i;

        /* A direct C64 startup must run CMD's cold spine, not the warm $01A7
         * shortcut. The real first-cold branch sizes a physical SIMM and is
         * incompatible with our fixed DDR geometry, so use the guarded,
         * checksum-preserving redirect already validated against DOS 2.04.
         * Fail stopped if a different ROM is supplied rather than mutating an
         * unrecognized image or releasing the core into a partial cold map. */
        if (c64_route && !cold_patch_image(img)) {
            trace_putc('X');
            for (;;) {
            }
        }

        for (i = 0; i < 65536u/4u; i++) {
            sh_c128[i] = img[(65536u/4u) + i];
            sh_c64[i]  = img[i];
        }
    }

    bridge_write8(SCPU_FPGA_RAM0_BASE + 0x0A02u, 0x00);

    reset_vdc_delivery();

    if (!c64_route) {
        int arm;
        trace_putc(vdc_write_probe() ? 'V' : 'v');
        arm = host_arm_adapter(0xD1FFu);
        adapter_armed = (arm & 0xF0u) ? 1 : 0;
        trace_putc('H');
        trace_hex4((uint8_t)(arm >> 4));
        trace_hex4((uint8_t)(arm & 0x0Fu));
        trace_putc(vdc_write_probe() ? 'W' : 'w');

        if (!adapter_armed && (arm & 0x0Fu) == 0x0Fu) {
            if (host_sync_c64_mode()) {
                c64_route = 1;
                col80 = CTRL_COL80_RELEASED;
                trace_putc('6');
            } else {
                trace_putc('8');
            }
        }

        /* CAPTURE THE CHARACTER ROM before the shadow boots.
         * The sweep found it: $FF00 = $01 exposes it at $D000-$DFFF, where
         * $D000 reads 3C 66 6E 6E 60 62 3C 00 - the '@' glyph. The core now
         * serves that mapping to the shadow from this DDR page, so the
         * KERNAL's font copy reads real glyphs instead of $FF. Must happen
         * while the host still runs, and before CTRL_ENABLE. */
        if (!c64_route)
            trace_putc(host_capture_charrom() ? 'R' : 'r');
    }

    /* C64 CHARACTER SET, embedded. A C128 capture above supplies the upper
     * half; an already-C64 host deliberately skips that C128-only operation.
     * The core's C64 branch always selects this verified 901225-01 image. */
    {
        uint32_t ci;
        for (ci = 0; ci < sizeof(c64_chargen); ci++)
            bridge_write8(SCPU_FPGA_C64_CHAR_BASE + 0x1000u + ci,
                          c64_chargen[ci]);
        trace_putc('c');
    }


    /* The pre-shadow diagnostics are gone - captured-glyph readback,
     * R28 + glyph, attribute dump. They did their job (the DDR page
     * holds correct glyphs; the decode fix was the answer) and they
     * were flooding the JTAG FIFO, which drops characters once full. */

    /* C128's established warm takeover still enters $F8:01A7. C64 must keep
     * the ROM's original $FE00 reset vector so bootmap executes the complete
     * cold initialization before the animation. */
    if (!c64_route) {
        static const uint8_t tramp[5] = { 0x78, 0x5C, 0xA7, 0x01, 0xF8 };
        uint8_t k;
        for (k = 0; k < sizeof(tramp); k++)
            bridge_write8(SCPU_FPGA_RAM0_BASE + 0x02A7u + k, tramp[k]);
        bridge_write8(SCPU_FPGA_ROM_SHADOW_BASE + 0xFFFCu, 0xA7);
        bridge_write8(SCPU_FPGA_ROM_SHADOW_BASE + 0xFFFDu, 0x02);
        trace_putc('A');
    } else {
        if (bridge_read8(SCPU_FPGA_C64_SHADOW_BASE + 0xFFFCu) != 0x00u ||
            bridge_read8(SCPU_FPGA_C64_SHADOW_BASE + 0xFFFDu) != 0xFEu) {
            trace_putc('x');
            for (;;) {
            }
        }
        trace_putc('B');
    }

    /* Publish the physical-host personality while SOFT_RESET is still
     * asserted. The core samples host_c64 in its reset branch, so the first
     * reset-vector fetch below is unambiguously from the selected shadow. */
    fw_aux_base = AUX_MMU_STALL(MMU_STALL_CLOCKS) |
                  (c64_route ? (AUX_HOST_C64 | AUX_C64_WRITE_HANDOFF) : 0u);
    FW_AUX_CTRL = fw_aux_base;

    FW_DEBUG_SELECT = 0;
    delay(10000);
    FW_CTRL = CTRL_ENABLE | CTRL_HOST_STOP | CTRL_TURBO | CTRL_JIFFY | col80;
    /* MMU-write pacing: the real SuperCPU 128 runs MMU register writes as
     * 1 MHz host cycles. Calibrated so the C128 40-col TI loop matches the
     * real card (48); C64 mode has no MMU writes and stays at 32. */
    trace_putc(fw_last_run_ok ? 'k' : 'K');
    trace_putc('T');
    trace_hex4(col80 >> 4);
    trace_putc(' ');
    return col80;
}

/*
 * C128 RESET handling, after the old firmware's scpu_poll_reset: once the
 * line has been seen held, wait here for the release so a short press can
 * never fall between two service-loop polls (the old edge-detect needed the
 * button pressed twice). Bounded only against a line stuck low.
 */
static int host_c64_done = 0;
static int saw_c128 = 0;

static void wait_reset_release(void)
{
    uint32_t guard;

    for (guard = 0; guard < 20000000u; guard++)
        if ((FW_STATUS & STATUS_RESET_IN) == 0)
            break;
}

int main(void)
{
    uint8_t col80;

    wait_for_ddr();

    for (;;) {
        /* BEFORE the takeover, not after. A reset puts the physical machine
         * back in C128 mode with I/O banked in, and the takeover mirrors
         * through $D000-$DFFF while it seeds the shadow. If the core still
         * believed the host was in C64 mode it would send those as plain
         * cycles, which then land on the VIC, SID and CIA registers instead
         * of the RAM beneath them - measured as a scrambled character set
         * and a hand-off that never completes, so the 40/80 key is missed
         * too. */
        host_c64_done = 0;
        saw_c128 = 0;
        /* Both bits describe the previous physical-C64 session. In
         * particular, never carry address predrive into the next C128
         * takeover; host_sync_c64_mode() enables it at the transition. */
        fw_aux_base &= ~((uint32_t)AUX_HOST_C64 |
                         (uint32_t)AUX_C64_WRITE_HANDOFF |
                         (uint32_t)AUX_C64_ADDR_PREDRIVE);
        FW_AUX_CTRL = fw_aux_base;

        col80 = takeover();
        

#ifdef RESETSIM
        /* Reproduce the post-reset sequence deterministically: release the
         * host exactly as the reset path does, let it run, then take over
         * again. Lets the hand-off be traced without needing the button. */
        {
            static int simmed = 0;
            if (!simmed) {
                simmed = 1;
                trace_putc('X');
                FW_CTRL = CTRL_TURBO | CTRL_JIFFY | CTRL_COL80_RELEASED;
                wait_ms(1200);
                col80 = takeover();
                trace_putc('Y');
            }
        }
#endif

        /*
         * Service loop. Nothing in here may write FW_CTRL directly; the VDC
         * delivery toggles HOST_STOP through host_runner only. In 80-column
         * mode (COL80 clear) hand dirty VDC pages to the real chip; in
         * 40-column mode the VIC mirror already drives the screen, and in
         * C64 mode nothing reads the VDC, so just idle.
         */
        while ((FW_STATUS & STATUS_RESET_IN) == 0) {
            /* The real machine has to follow the shadow into C64 mode, or
             * the VIC-IIe keeps shadowing the character generator over VIC
             * bank offset $1000-$1FFF and every bank-1/3 bitmap loses half
             * its picture. Done once per takeover, from the real 8502. */
            /* Trigger on the transition, not merely the condition. Require
             * C128 mode to have been observed during this takeover so a reset
             * following an earlier C64 session cannot switch the physical
             * machine while the shadow is booting C128.
             *
             * Do not debounce STATUS_C64_MODE: it is a one-way hardware latch
             * cleared only by reset, so it cannot be transient. The former
             * 200-pass delay let C64 startup mirrors overwrite the parked host
             * loop while refresh windows advanced the 8502, intermittently
             * leaving it unable to take the handoff NMI. */
            if ((FW_STATUS & STATUS_C64_MODE) == 0) {
                saw_c128 = 1;
            }
            if ((FW_STATUS & STATUS_C64_MODE) != 0 &&
                saw_c128 && !host_c64_done) {
                if (host_sync_c64_mode()) {
                    host_c64_done = 1;
                    trace_putc('g');
                } else {
                    /* host_run_routine() already made four attempts. Further
                     * releases cannot recover an 8502 that no longer accepts
                     * NMI and only let it disturb the physical machine. Mark
                     * this takeover failed; reset is the recovery boundary. */
                    host_c64_done = -1;
                    trace_putc('G');
                }
            }
            /* ALL GRAPHICS DIAGNOSTICS REMOVED, and this matters for
             * the measurement rather than for tidiness.
             *
             * The "migration disabled" control run was not a control: with
             * the copy switched off, this loop still read physical $D011 on
             * every pass, scanned 1000 colour-RAM cells a second and dumped
             * host RAM twice a second. Those are DMA and physical-I/O
             * cycles, and a raster-driven split screen is exactly the thing
             * they can disrupt - so GRAPHIC 2,1 freezing with the migration
             * off proved nothing about the migration. Codex caught it.
             *
             * With these gone the loop touches nothing per-frame, so the
             * next GRAPHIC 2,1 test is clean. Non-intrusive IRQ counters
             * already exist if we need them: debug $03 physical /IRQ
             * falling edges, $04 all CPU vectors plus live /IRQ, $0E
             * IRQ-qualified vectors.
             *
             * The matrix migration itself is gone with them for now; it
             * should be driven off BASIC's shadow GRAPHM state rather than
             * by polling the physical VIC every pass. */

            /* NON-INTRUSIVE IRQ WATCH, once a second. These are Nios
             * register reads of counters the RTL already keeps - no DMA, no
             * physical I/O, nothing that can disturb a raster split. That
             * is the whole point after the last "control" turned out to be
             * hammering the bus.
             *
             *   E = physical /IRQ falling edges      ($03)
             *   V = all CPU vectors + live /IRQ      ($04)
             *   Q = IRQ-qualified CPU vectors        ($0E)
             *
             * E climbing with Q flat  -> the real VIC is interrupting and
             *                            the shadow never takes the vector
             * E and Q both racing     -> an IRQ storm: the handler runs but
             *                            never acknowledges, which is what a
             *                            frozen machine with a drawn screen
             *                            looks like
             * E flat                  -> no raster interrupt at all */
            /* EVERY BANKING STATE THE SHADOW EVER SELECTS, accumulated.
             *
             * p is sampled once a second and reads $65 at the menu - I/O
             * banked in - but the bitmap is drawn ONCE, during loading, so
             * that sample says nothing about what the port was at the
             * moment the writes happened. This ORs a bit for each low-3-bit
             * value seen, polled every pass off the shadow's DDR image, so
             * it costs no host cycles at all.
             *
             *   bit 4 ($x4) or bit 0 ($x0) set -> the game DOES bank I/O out
             *      to write under the window, and we are failing to follow it
             *   neither ever set -> the game writes $D000-$DF3F with I/O
             *      mapped, which would fail on a real C64 too, and the
             *      picture must be getting there some other way */
            /* Accumulate the EFFECTIVE map, not the raw latch. is_io_address()
             * uses port_map = data | ~ddr, so any port bit the game leaves as
             * an INPUT reads back as 1 - and a 1 in CHAREN or LORAM/HIRAM is
             * what turns a bitmap write into an I/O cycle. Watching the raw
             * latch alone would show %011 occurring and hide the fact that the
             * core never saw it that way.
             *
             * E is the same accumulator over the effective value:
             *   bit 3 set   -> the core DID see %011, writes under $D000
             *                  should have gone to the shadow's own DRAM, and
             *                  the loss is somewhere past the classifier
             *   bit 3 clear -> the effective map never banks I/O out, every
             *                  $D000-$DF3F write is an I/O cycle, and that is
             *                  why the shadow's memory there is empty too */
            /* THE C64 HALF-SCREEN INSTRUMENTATION LIVED HERE AND IS GONE.
             *
             * It answered its question - a 16-bit saturating counter read
             * exactly $1000, so all 4096 writes into $D000-$DFFF are made
             * with I/O banked out and the loss is in physical delivery, not
             * classification - and then it broke something else.
             *
             * Every pass it did up to a thousand host reads for the block
             * compare, a sixty-four read burst on $D011, and a sixteen byte
             * write-and-read-back probe at a SID mirror. Those are host bus
             * cycles at arbitrary moments, and JiffyDOS counts cycles: a
             * transfer that has a millisecond of bus stolen from the middle
             * of a byte decodes that byte wrongly. C128-mode JiffyDOS broke
             * as soon as this firmware was flashed, which is exactly what
             * that looks like.
             *
             * The lesson is not "remove the probes when finished" but
             * "a probe that touches the host bus is not passive". Anything
             * added here later should read Nios registers, which cost
             * nothing, and treat a host access as a change to the machine
             * rather than an observation of it.
             *
             * The RTL counters it read are still there and still count;
             * only the firmware that sampled them is removed. Their debug
             * selects ($03, $04, $06, $07, $08, $0B) remain repurposed and
             * should be handed back on the next RTL build.
             */

            /* IS THE RASTER INTERRUPT EVEN ARMED? Once every five seconds,
             * so three bus cycles per five seconds - nothing like the 1000
             * reads a second that spoiled the earlier control.
             *
             * /IRQ counts sat at ~64/s during GRAPHIC 2,1, identical to the
             * text-mode baseline. That is one interrupt per frame - the CIA
             * jiffy - where a working split needs two. So the VIC raster
             * interrupt never fires, and the split handler never runs, which
             * is why the keyboard is never scanned.
             *
             *   A = $D01A  VIC interrupt enable, bit 0 = raster
             *   R = $D012  raster compare value
             *   B = $D011  bit 7 is raster bit 8, bit 5 is bitmap mode
             *
             * A with bit 0 clear means BASIC's enable never reached the
             * chip. A set with a sane compare means it is armed and the
             * chip is not asserting, which points at the /IRQ path. */
            /* THE A/R/B VIC PROBE IS GONE, and this is a fix, not tidying.
             * It did three bridge_read8(0x020000 + $D0xx) every five seconds,
             * and each of those is a REAL DMA cycle that stops the host.
             * JiffyDOS is bit-banged and cycle-counted on CIA2, so one of
             * them landing inside a byte corrupts the transfer - regardless
             * of Turbo or Normal, and regardless of screen blanking, which
             * is exactly the symptom set. It was instrumentation for the
             * GRAPHIC 2,1 question, and that is closed as inherited
             * behaviour.
             *
             * The E/V/Q counters above are safe and stay: they read
             * FW_DEBUG_SELECT/FW_DEBUG_DATA, which are Nios registers, not
             * bus cycles.
             *
             * Caught by codex 2026-09-05.
             */

            if (col80 == 0 && !adapter_armed
                && (FW_STATUS & STATUS_C64_MODE) == 0) {
                uint8_t bitmap = (uint8_t)((vdc_shadow_register(25) & 0x80u) != 0);
                int did;

#ifdef NO_VDCQ
                /* Build for an FPGA without the operation queue: page path. */
                bitmap = 1;
#endif
                if (bitmap) {
                    /* Page path only; the queue is not used in bitmap mode. */
                    FW_VDCQ_STATUS = VDCQ_CLEAR;
                    did = service_vdc_once();
                } else {
                    if (vdc_last_bitmap_mode) {
                        /* Back to text: the cache is stale, start clean. */
                        FW_VDCQ_STATUS = VDCQ_CLEAR;
                        vdc_resync_text();
                    }
                    did = service_vdc_text_mode();
                }
                vdc_last_bitmap_mode = bitmap;
                if (!did)
                    delay(20000);
            } else {
                delay(100000);
            }
        }

        /*
         * The C128 has been reset: the line already parked and reset the
         * shadow, and the real 8502 has been reset too. Release the host so
         * the 8502 runs its own reset init (a shadow reboot alone leaves the
         * host-side chips uninitialised: garbled character set), then take
         * it over again from the top.
         */
        wait_reset_release();
        trace_putc('R');
        trace_putc(' ');
        FW_CTRL = CTRL_TURBO | CTRL_JIFFY | CTRL_COL80_RELEASED;
        /* Let the machine finish its own reset before taking it back.
         * 30 ms covers the port, MMU and IOINIT but leaves the KERNAL
         * mid-initialisation, and the takeover hand-off - which reads the
         * 40/80 key and writes the processor port for CHAREN - then fails
         * on a host that is not ready. Both symptoms followed: the column
         * key ignored (the sample falls back to 40) and a scrambled
         * character set (the port write never happened). The hand-off has
         * always worked after a firmware load, where the host has been
         * running for a long time; this makes a reset look the same. */
        wait_ms(1200);
    }
}
