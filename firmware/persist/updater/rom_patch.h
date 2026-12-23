/*
 * rom_patch.h -- validation for the offline-personalized updater record.
 *
 * The distributed updater template contains a zero-filled ROM segment and a
 * record in TEMPLATE state. The host injector fills the ROM, updates all CRCs,
 * and changes the record to READY. The updater refuses any other state before
 * flash is unlocked.
 */
#ifndef SCPU_ROM_PATCH_H
#define SCPU_ROM_PATCH_H

#include <stdint.h>

#define SCPU_ROM_PATCH_MAGIC_LEN       16u
#define SCPU_ROM_PATCH_VERSION         1u
#define SCPU_ROM_PATCH_STATE_TEMPLATE  0x00000000u
#define SCPU_ROM_PATCH_STATE_READY     0x21594C52u
#define SCPU_ROM_PATCH_ROM_LEN         0x00020000u
#define SCPU_ROM_PATCH_ZERO_CRC        0x7EE8CDCDu
#define SCPU_ROM_PATCH_APPROVED_CRC    0xF4151454u

typedef struct {
    uint8_t  magic[SCPU_ROM_PATCH_MAGIC_LEN];
    uint32_t version;
    uint32_t state;
    uint32_t appl_len;
    uint32_t appl_crc;
    uint32_t appl_crc_inv;
    uint32_t rom_len;
    uint32_t rom_crc;
    uint32_t rom_crc_inv;
} scpu_rom_patch_info;

typedef enum {
    SCPU_ROM_PATCH_OK = 0,
    SCPU_ROM_PATCH_ERR_MAGIC,
    SCPU_ROM_PATCH_ERR_VERSION,
    SCPU_ROM_PATCH_ERR_STATE,
    SCPU_ROM_PATCH_ERR_LENGTH,
    SCPU_ROM_PATCH_ERR_APPL_CRC,
    SCPU_ROM_PATCH_ERR_ROM_CRC
} scpu_rom_patch_result;

#ifdef __cplusplus
extern "C" {
#endif

scpu_rom_patch_result scpu_rom_patch_validate(
    const volatile scpu_rom_patch_info *info,
    uint32_t actual_appl_len);

const char *scpu_rom_patch_strerror(scpu_rom_patch_result result);

#ifdef __cplusplus
}
#endif

#endif
