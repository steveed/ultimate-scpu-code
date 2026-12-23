/*
 * loader.h -- SCPU128 persistent-flash boot loader (runs in the 8 KiB Nios boot RAM
 * at 0x00020000). It reads the APPL payload from Bank-1 config flash over the
 * read-only flash_spi block, validates the bounded manifest + SCPU policy, calibrates
 * DDR2, streams+CRCs each segment into its destination (runtime -> on-chip @0, ROM ->
 * DDR @0x04F00000), checks the handoff invariant, opens the fail-closed slot gate, and
 * hands the validated entry back to the caller to jump to.
 *
 * The control flow lives in loader.c and depends ONLY on the hal_* interface (hal.h),
 * so the whole sequence -- validation, copy, CRC, timeouts, gate invariant, LED codes --
 * is unit-testable on a host with a mock HAL that injects each failure (see
 * test_loader.c). On the target, hal_nios.c binds the same calls to real MMIO.
 */
#ifndef LOADER_H
#define LOADER_H

#include <stdint.h>

/*
 * Bounded LED failure codes = the number of LED blinks in the repeating pattern the
 * caller shows on failure. 0 = success (the loader jumps; the LED is never a code).
 * Every failure path leaves the fail-closed gate CLOSED and returns one of these.
 */
enum loader_led {
    LED_OK           = 0,
    LED_ERR_SPI      = 1,  /* flash bank-select / JEDEC / read timeout / no device   */
    LED_ERR_DDR      = 2,  /* DDR2 init or calibration failed                        */
    LED_ERR_MANIFEST = 3,  /* header/table structure or SCPU policy invalid          */
    LED_ERR_CRC      = 4,  /* a segment's streamed payload CRC did not match          */
    LED_ERR_HANDOFF  = 5   /* pre-gate handoff invariant (flash/host idle) failed     */
};

/*
 * Run the loader once. On success returns LED_OK and writes the runtime entry address
 * to *entry_out; the gate has already been opened, and the caller then transfers to
 * *entry_out. On any failure returns the (nonzero) LED code and the gate stays CLOSED;
 * the caller must NOT jump -- it shows the LED code and halts.
 */
int loader_run(uint32_t *entry_out);

/*
 * Pure host-side handoff predicate (shared + directly tested). The runtime has NOT started
 * iff the firmware-control registers are still at their scpu128_fw_bridge.vhd reset values:
 *   FW_CTRL    reset = 0x38 (CTRL_TURBO|CTRL_JIFFY|CTRL_COL80_RELEASED)  -- benign config
 *   FW_AUX_CTRL reset = 0x0000
 * The loader never writes them, so ANY deviation -- in particular any host-driving request
 * (ENABLE/SOFT_RESET/HOST_STOP, or aux HOST_NMI) -- means the handoff is unsafe. Returns 0
 * if idle/ok, nonzero otherwise. This predicate observes ONLY these two registers to confirm
 * the runtime has not begun; it does NOT observe the physical/raw host-driver pins. Those are
 * held released by the gate CLAMP while the gate is closed (tb_handoff_clamp proves that
 * closed-gate isolation and the safe opening transition). The exact 0x38/0 pre-runtime state
 * itself leaves enable_scpu/soft_reset/host_stop/host_nmi inactive with the slot master idle
 * and no DMA request -- a reviewed construction, not a pin-level assertion.
 */
#define FW_CTRL_RESET_STATE 0x00000038u
#define FW_AUX_RESET_STATE  0x00000000u
int handoff_host_idle(uint32_t fw_ctrl, uint32_t fw_aux_ctrl);

#endif /* LOADER_H */
