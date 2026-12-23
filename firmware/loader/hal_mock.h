/*
 * hal_mock.h -- host test double controls for the loader HAL (hal.h). The test
 * (test_loader.c) sets the injectable-failure knobs, runs loader_run(), and checks the
 * returned LED code, that the gate was NOT opened on any failure, and that a healthy
 * run copies both segments correctly and opens the gate exactly once.
 */
#ifndef HAL_MOCK_H
#define HAL_MOCK_H

#include <stdint.h>

/* Simulated APPL blob, mapped at flash address APPL_FLASH_BASE (0x000C0000). */
extern const uint8_t *mock_blob;
extern uint32_t       mock_blob_len;

/* Injectable failures (all zero / -1 = the healthy path). */
extern int  mock_bank_select_err;  /* hal_flash_select_bank1 -> error            */
extern int  mock_jedec_mode;       /* 0 good id, 1 timeout, 2 all-FF, 3 all-00    */
extern long mock_read_fail_at;     /* -1 never; else fail the Nth read_byte call  */
extern int  mock_read_open_fail;   /* hal_flash_read_open -> error (self-closes CSn) */
extern int  mock_ddr_fail;         /* hal_ddr_init -> error                       */
extern int  mock_flash_idle_fail;  /* hal_flash_idle_ok -> not idle               */
/* Modeled fw-bridge registers for the host-idle predicate (real reset = 0x38 / 0). */
extern uint32_t mock_fw_ctrl;      /* FW_CTRL value hal_host_idle_ok() checks     */
extern uint32_t mock_fw_aux;       /* FW_AUX_CTRL value hal_host_idle_ok() checks  */

/* Observations. */
extern int      mock_gate_opened;      /* count of hal_gate_open() calls           */
extern int      mock_illegal_write;    /* a write landed outside runtime/ROM ranges*/
extern int      mock_csn_asserted;     /* flash CSn state (1 = asserted/low)       */
extern long     mock_read_count;       /* number of hal_flash_read_byte calls      */
extern uint8_t  mock_cap_runtime[0x8000];
extern uint8_t  mock_cap_rom[0x20000];
extern uint32_t mock_cap_runtime_hi;   /* highest runtime byte index+1 written     */
extern uint32_t mock_cap_rom_hi;       /* highest ROM byte index+1 written         */

void mock_reset(void);   /* clear every knob + capture (blob left intact)          */

#endif /* HAL_MOCK_H */
