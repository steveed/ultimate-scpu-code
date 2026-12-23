#ifndef SCPU_HOST_RUNNER_H
#define SCPU_HOST_RUNNER_H

#include <stdint.h>

/*
 * Host 8502 runner: make the physical 8502 execute a short routine for us.
 *
 * A cartridge bus master cannot read the 8722 MMU ($D505, the 40/80 key) and
 * the VDC only honours the 8502-side R/W line, so both need the real 8502.
 * We plant a routine in host RAM, point the RAM NMI vector ($0318) at it,
 * release the host and pulse /NMI. The routine leaves its result in host RAM
 * and PARKS the 8502 (SEI / LDX #$FF / TXS / JMP *), so the host sits in a
 * known state for the next /NMI re-entry; it is never resumed (the old repo
 * found that RTI back through $0318 crashes into the monitor). Firmware then
 * waits a bounded number of MILLISECONDS, stops the host again, and only
 * then reads the DONE flag: firmware DMA is not served while the host runs.
 *
 * Ported from the proven old-repo sequence (scpu128.cc host_read_d505 and
 * the VDC blitter). Needs the RTL /NMI hook (FW_AUX_CTRL bit 0) and FW_MS.
 */

/*
 * Routines are planted alternately in two 256-byte slots, $1A00 and $1B00,
 * so a host that was stopped mid-routine (a cut-off run) always resumes
 * into its own, still intact code: with /NMI already pending it executes at
 * most one legal instruction of the old routine before vectoring to the
 * new one. Planting over the code it was running is what jammed the 8502.
 * Absolute references inside a routine are patched to its slot when it is
 * planted; the temps at $1BF0+ and the stream at $1300 are fixed.
 */
#define HOST_RUN_ADDR      0x1B00u   /* slot 1 base (slot 0 = $1A00)   */
#define HOST_VDC_STAGE     0x1300u   /* staged VDC bytes for host copy  */
#define HOST_RUN_DONE      0x1BF0u   /* completion flag, set to 0x5A    */
#define HOST_RUN_RESULT    0x1BF1u   /* routine result byte             */
#define HOST_RUN_DONE_MARK 0x5Au
#define HOST_NMI_VEC_LO    0x0318u   /* C128/C64 RAM NMI vector         */
#define HOST_NMI_VEC_HI    0x0319u

typedef enum {
    HOST_MACHINE_UNKNOWN = 0,
    HOST_MACHINE_C128,
    HOST_MACHINE_C64
} host_machine_t;

void     wait_ms(uint32_t ms);
void     host_stop(void);
void     host_release(void);
int      host_wait_stopped(void);   /* 1 = stopped, 0 = timed out */

/*
 * Run `routine` (length `len`) on the host. The host must be stopped on
 * entry and is left stopped. The routine must end by parking the 8502 and
 * must set HOST_RUN_DONE to HOST_RUN_DONE_MARK. window_ms bounds the host
 * run. Returns 1 if the host set DONE (retried up to three times).
 */
int      host_run_routine(const uint8_t *routine, uint16_t len,
                          const uint8_t *fixups, uint8_t nfixups,
                          uint32_t window_ms);

/* Identify the physical host from KERNAL ROM signatures while it is stopped.
 * UNKNOWN means the host routine did not complete or neither guarded signature
 * matched; callers must preserve the established C128 route in that case. */
host_machine_t host_detect_machine(void);

/* Park a host that is already in C64 mode at the banking state required by
 * RAM-under-I/O mirrors, then enable the physical-C64 bus path. */
int      host_prepare_c64_mode(void);

/*
 * Sample the 40/80 key by having the host read $D505 bit 7.
 * Returns 1 for 40 columns (CTRL_COL80_RELEASED must be SET), 0 for 80.
 * Returns default_40col if the host did not answer.
 */
int      host_sample_col80(int default_40col);
int      host_sync_c64_mode(void);
/* MMU SuperAdapter support (required for native C128 mode). */
int      host_arm_adapter(uint16_t addr);  /* real machine into C64 mode */
int      vdc_write_probe(void);            /* 1 = a VDC write stuck = ARMED */
int      host_probe_charrom(uint8_t cfg, uint8_t *out); /* find the char ROM */
int      host_probe_cpu_port(uint8_t value, uint8_t *out);
int      host_capture_charrom(void);       /* C128 char ROM -> DDR page */
int      dma_arm_adapter(void);            /* arm from OUR cycles; 0 = failed */
void     dma_arm_diag(void);               /* 4 s of the handshake, for a probe */

/* One VDC register of the shadow VDC model (bridge debug window $40-$7F). */
uint8_t  vdc_shadow_register(uint8_t reg);

/*
 * Copy 1..8 256-byte pages from the FPGA VDC shadow (offset src_off) to the
 * real VDC at vdc_addr by letting the parked 8502 run a $D600/$D601 writer:
 * firmware stages the bytes at HOST_VDC_STAGE and a register table at
 * $1B80 (text mode: fixed display layout + forwarded cursor/scroll regs;
 * bitmap mode: the shadow's full register set), the host applies the table
 * then streams the pages through R31. Host must be stopped on entry; left
 * stopped. Returns 1 when the host set DONE within the millisecond window
 * (10 ms per page, ratcheted 7..16 on failures/successes).
 */
int      host_vdc_blit_pages(uint16_t src_off, uint16_t vdc_addr,
                             uint8_t pages, int bitmap_mode);

/* How many pages one hand-off may carry under the 16 ms window cap at the
 * current ratcheted per-page window (1..8). */
uint8_t  host_vdc_max_pages(void);
uint8_t  host_vdc_ms_per_page(void);

/*
 * Replay a VDC operation stream on the real chip through the parked 8502.
 * Stream (staged at HOST_VDC_STAGE, at most HOST_VDC_STREAM_MAX bytes):
 *   0x00                 END
 *   0x01 hi lo n d...    RUN: R18/R19 = hi:lo, then n data bytes via R31
 *                        (n = 0 means 256)
 *   0x02 r v             REG: write v to VDC register r
 * Every register write busy-waits on the VDC status bit, so a block
 * operation started by REG 30 completes before the next one. Host must be
 * stopped on entry; left stopped. Returns 1 if the host set DONE within
 * window_ms. A failed run may have applied a prefix of the stream.
 */
#define HOST_VDC_STREAM_MAX 0x0700u   /* $1300-$19FF; $1A00+ are the slots */
int      host_vdc_run_ops(const uint8_t *stream, uint16_t len,
                          uint32_t window_ms);

#endif
