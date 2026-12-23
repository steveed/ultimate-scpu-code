/*
 * loader.c -- SCPU128 persistent-flash boot loader control flow. Depends only on
 * hal.h + the shared u2p_manifest validator, so it is exercised on the host with a
 * mock HAL (test_loader.c) and compiled unchanged for the Nios target.
 *
 * Sequence (any failure returns an LED code and leaves the gate CLOSED; the gate is
 * opened exactly once, last, only after every check passes):
 *   1. Select Bank 1, read JEDEC id, reject an absent device.
 *   2. Read the header+table into a small buffer; validate structure + SCPU policy
 *      BEFORE any destination write.
 *   3. Calibrate DDR2 (needed before the ROM segment is written).
 *   4. Stream each segment from flash, folding CRC32, writing LE words to its dest;
 *      compare CRC to the manifest.
 *   5. Verify the handoff invariant (flash idle, host lines idle).
 *   6. Open the gate; return the validated entry for the caller to jump to.
 */
#include "loader.h"
#include "hal.h"
#include "../persist/u2p_manifest.h"

/* APPL payload base in Bank-1 flash (FLASH_ID_APPL, w25q_flash.cc / design.md). */
#define APPL_FLASH_BASE 0x000C0000u

int handoff_host_idle(uint32_t fw_ctrl, uint32_t fw_aux_ctrl)
{
    if (fw_ctrl != FW_CTRL_RESET_STATE)
        return 1;
    if (fw_aux_ctrl != FW_AUX_RESET_STATE)
        return 1;
    return 0;
}

/* Stream one segment: read seg->length bytes from its flash offset, fold CRC32, and
 * write little-endian 32-bit words to seg->dest (a final partial word is zero-padded
 * past the payload; the CRC covers only the real bytes). Returns an LED code. */
static int copy_segment(const u2p_seg *seg)
{
    uint32_t crc;
    uint32_t acc = 0;
    unsigned nb = 0;      /* bytes accumulated into the current word (0..3) */
    uint32_t widx = 0;    /* word index into dest */
    uint32_t i;

    if (hal_flash_read_open(APPL_FLASH_BASE + seg->offset) != 0)
        return LED_ERR_SPI;

    u2p_crc32_init(&crc);
    for (i = 0; i < seg->length; i++) {
        uint8_t b;
        if (hal_flash_read_byte(&b) != 0) {
            hal_flash_read_close();
            return LED_ERR_SPI;
        }
        u2p_crc32_update(&crc, &b, 1u);
        acc |= (uint32_t)b << (8u * nb);
        if (++nb == 4u) {
            hal_write_word(seg->dest + widx * 4u, acc);
            widx++;
            nb = 0;
            acc = 0;
        }
    }
    if (nb != 0u)                                   /* flush zero-padded tail word */
        hal_write_word(seg->dest + widx * 4u, acc);
    hal_flash_read_close();

    if (u2p_crc32_final(crc) != seg->crc32)
        return LED_ERR_CRC;
    return LED_OK;
}

int loader_run(uint32_t *entry_out)
{
    uint8_t hdrtab[U2P_MAX_HDRTAB];
    u2p_view view;
    uint8_t id[3];
    unsigned s;
    uint32_t i;

    /* 1. Bank-1 select + device presence (0x9F). */
    if (hal_flash_select_bank1() != 0)
        return LED_ERR_SPI;
    if (hal_flash_jedec(id) != 0)
        return LED_ERR_SPI;
    if ((id[0] == 0x00u && id[1] == 0x00u && id[2] == 0x00u) ||
        (id[0] == 0xFFu && id[1] == 0xFFu && id[2] == 0xFFu))
        return LED_ERR_SPI;                         /* no device / bus stuck */

    /* 2. Header + table -> structural + SCPU-policy validation (before any write). */
    if (hal_flash_read_open(APPL_FLASH_BASE) != 0)
        return LED_ERR_SPI;
    for (i = 0; i < (uint32_t)U2P_MAX_HDRTAB; i++) {
        if (hal_flash_read_byte(&hdrtab[i]) != 0) {
            hal_flash_read_close();
            return LED_ERR_SPI;
        }
    }
    hal_flash_read_close();
    if (u2p_parse_header(hdrtab, (uint32_t)U2P_MAX_HDRTAB, &view) != U2P_OK)
        return LED_ERR_MANIFEST;
    if (u2p_check_scpu_policy(&view) != U2P_OK)
        return LED_ERR_MANIFEST;

    /* 3. DDR2 up before the ROM segment is written. */
    if (hal_ddr_init() != 0)
        return LED_ERR_DDR;

    /* 4. Stream + CRC + copy each segment (policy already bounded every dest/len). */
    for (s = 0; s < view.seg_count; s++) {
        int rc = copy_segment(&view.segs[s]);
        if (rc != LED_OK)
            return rc;
    }

    /* 5. Handoff invariant: flash idle (CSn high, not busy, no err) + host lines idle. */
    if (hal_flash_idle_ok() != 0)
        return LED_ERR_HANDOFF;
    if (hal_host_idle_ok() != 0)
        return LED_ERR_HANDOFF;

    /* 6. Open the gate (sole opener, once) and hand back the validated entry. */
    hal_gate_open();
    *entry_out = view.entry;
    return LED_OK;
}
