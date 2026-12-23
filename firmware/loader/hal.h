/*
 * hal.h -- hardware abstraction the loader core (loader.c) depends on. Two
 * implementations exist:
 *   - hal_nios.c : real MMIO on the Nios II (flash_spi, DDR2 via the fw bridge, PIOs).
 *   - hal_mock.c : host test double with injectable failures (see test_loader.c).
 *
 * Every flash/DDR call returns 0 on success and nonzero on error/timeout, and every
 * blocking wait in the real implementation is bounded by a finite guard count.
 */
#ifndef LOADER_HAL_H
#define LOADER_HAL_H

#include <stdint.h>

/* ---- Bank-1 config flash over the read-only flash_spi block ------------------ */

/* Latch the Bank-1 select (FLASH_SEL=1 then FLASH_SELCK 0->1, all with CSn high).
 * Returns 0 on success, nonzero if the block flagged an illegal move (err). */
int  hal_flash_select_bank1(void);

/* Read the 3-byte JEDEC id (opcode 0x9F). 0 on success (id[] filled), nonzero on
 * timeout/err. The caller rejects an absent device (all-00 / all-FF). */
int  hal_flash_jedec(uint8_t id[3]);

/* Begin a continuous read (opcode 0x03 + 24-bit address); CSn stays asserted until
 * hal_flash_read_close(). 0 on success, nonzero on timeout/err. */
int  hal_flash_read_open(uint32_t addr);

/* Read the next streamed byte. 0 on success, nonzero on timeout. */
int  hal_flash_read_byte(uint8_t *out);

/* End the current read (deassert CSn). */
void hal_flash_read_close(void);

/* Handoff invariant on the flash side: CSn deasserted (high), not busy, err clear.
 * 0 = idle/ok. */
int  hal_flash_idle_ok(void);

/* ---- DDR2 -------------------------------------------------------------------- */

/* Wait (bounded) for DDR init, then run the firmware-owned mode-register init +
 * read-clock calibration and assert cal_done. 0 on success, nonzero on timeout/fail. */
int  hal_ddr_init(void);

/* ---- Destination writes ------------------------------------------------------ */

/* Write one 32-bit little-endian word to an absolute Nios destination address
 * (on-chip runtime RAM at 0, or DDR-backed ROM at 0x04F00000). */
void hal_write_word(uint32_t dest, uint32_t word);

/* ---- Handoff / gate ---------------------------------------------------------- */

/* Handoff invariant on the host side: the two fw-bridge control registers (FW_CTRL,
 * FW_AUX_CTRL) are still at their exact pre-runtime reset state (0x38 / 0), i.e. the
 * runtime has not started. This observes ONLY those two registers -- NOT the physical/raw
 * host-driver pins; those are held released by the gate clamp while the gate is closed.
 * 0 = idle/ok. (See handoff_host_idle() in loader.h.) */
int  hal_host_idle_ok(void);

/* Open the fail-closed slot gate (gate_pio=1). The loader is the SOLE caller and
 * calls this exactly once, only after every check has passed. */
void hal_gate_open(void);

#endif /* LOADER_HAL_H */
