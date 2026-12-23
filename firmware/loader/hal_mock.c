/*
 * hal_mock.c -- host implementation of hal.h for unit testing loader.c. It models the
 * Bank-1 flash as a byte-addressable image (mock_blob at APPL_FLASH_BASE), captures
 * destination writes into runtime/ROM buffers, and injects each failure the loader must
 * survive with the gate left closed.
 */
#include "hal.h"
#include "hal_mock.h"
#include "loader.h"
#include <string.h>

/* Must match loader.c's APPL_FLASH_BASE. */
#define MOCK_APPL_FLASH_BASE 0x000C0000u
#define MOCK_ROM_DEST        0x04F00000u

const uint8_t *mock_blob;
uint32_t       mock_blob_len;

int  mock_bank_select_err;
int  mock_jedec_mode;
long mock_read_fail_at;
int  mock_read_open_fail;
int  mock_ddr_fail;
int  mock_flash_idle_fail;
uint32_t mock_fw_ctrl;
uint32_t mock_fw_aux;

int      mock_gate_opened;
int      mock_illegal_write;
int      mock_csn_asserted;
long     mock_read_count;
uint8_t  mock_cap_runtime[0x8000];
uint8_t  mock_cap_rom[0x20000];
uint32_t mock_cap_runtime_hi;
uint32_t mock_cap_rom_hi;

static uint32_t s_read_addr;   /* absolute flash address of the next streamed byte */
static int      s_read_open;

void mock_reset(void)
{
    mock_bank_select_err = 0;
    mock_jedec_mode = 0;
    mock_read_fail_at = -1;
    mock_read_open_fail = 0;
    mock_ddr_fail = 0;
    mock_flash_idle_fail = 0;
    mock_fw_ctrl = FW_CTRL_RESET_STATE;   /* real fw-bridge reset: 0x38 */
    mock_fw_aux  = FW_AUX_RESET_STATE;    /* real fw-bridge reset: 0x00 */
    mock_gate_opened = 0;
    mock_illegal_write = 0;
    mock_csn_asserted = 0;
    mock_read_count = 0;
    mock_cap_runtime_hi = 0;
    mock_cap_rom_hi = 0;
    s_read_addr = 0;
    s_read_open = 0;
    memset(mock_cap_runtime, 0, sizeof(mock_cap_runtime));
    memset(mock_cap_rom, 0, sizeof(mock_cap_rom));
}

int hal_flash_select_bank1(void)
{
    return mock_bank_select_err ? 1 : 0;
}

int hal_flash_jedec(uint8_t id[3])
{
    mock_csn_asserted = 0;   /* JEDEC read asserts then deasserts CSn internally */
    switch (mock_jedec_mode) {
    case 1:  return 1;                                   /* timeout */
    case 2:  id[0] = id[1] = id[2] = 0xFFu; return 0;    /* no device */
    case 3:  id[0] = id[1] = id[2] = 0x00u; return 0;    /* bus stuck low */
    default: id[0] = 0xEFu; id[1] = 0x40u; id[2] = 0x18u; return 0; /* W25Q128 */
    }
}

int hal_flash_read_open(uint32_t addr)
{
    if (mock_read_open_fail) {
        mock_csn_asserted = 0;   /* self-close CSn on failure (matches hal_nios) */
        return 1;
    }
    s_read_addr = addr;
    s_read_open = 1;
    mock_csn_asserted = 1;
    return 0;
}

int hal_flash_read_byte(uint8_t *out)
{
    uint32_t off;
    if (mock_read_fail_at >= 0 && mock_read_count == mock_read_fail_at) {
        mock_read_count++;
        return 1;                                        /* injected SPI timeout */
    }
    mock_read_count++;
    off = s_read_addr - MOCK_APPL_FLASH_BASE;
    *out = (s_read_open && off < mock_blob_len) ? mock_blob[off] : 0xFFu;
    s_read_addr++;
    return 0;
}

void hal_flash_read_close(void)
{
    s_read_open = 0;
    mock_csn_asserted = 0;
}

int hal_flash_idle_ok(void)
{
    return mock_flash_idle_fail ? 1 : 0;
}

int hal_ddr_init(void)
{
    return mock_ddr_fail ? 1 : 0;
}

void hal_write_word(uint32_t dest, uint32_t word)
{
    uint32_t i;
    if (dest < sizeof(mock_cap_runtime)) {
        for (i = 0; i < 4u && (dest + i) < sizeof(mock_cap_runtime); i++)
            mock_cap_runtime[dest + i] = (uint8_t)(word >> (8u * i));
        if (dest + 4u > mock_cap_runtime_hi) mock_cap_runtime_hi = dest + 4u;
    } else if (dest >= MOCK_ROM_DEST && dest < MOCK_ROM_DEST + sizeof(mock_cap_rom)) {
        uint32_t d = dest - MOCK_ROM_DEST;
        for (i = 0; i < 4u && (d + i) < sizeof(mock_cap_rom); i++)
            mock_cap_rom[d + i] = (uint8_t)(word >> (8u * i));
        if (d + 4u > mock_cap_rom_hi) mock_cap_rom_hi = d + 4u;
    } else {
        mock_illegal_write = 1;
    }
}

int hal_host_idle_ok(void)
{
    return handoff_host_idle(mock_fw_ctrl, mock_fw_aux);
}

void hal_gate_open(void)
{
    mock_gate_opened++;
}
