/* rom_patch.c -- pure-C validation shared by the updater and host tests. */
#include "rom_patch.h"

/* Keep the literal patch marker unique in the updater image. The injector finds
 * the record structurally, so this validator stores its comparison bytes XORed. */
static const uint8_t k_magic_xor_a5[SCPU_ROM_PATCH_MAGIC_LEN] = {
    0xF6u, 0xE6u, 0xF5u, 0xF0u, 0x94u, 0x97u, 0x9Du, 0xF7u,
    0xEAu, 0xE8u, 0xF5u, 0xE4u, 0xF1u, 0xE6u, 0xEDu, 0x94u
};

scpu_rom_patch_result scpu_rom_patch_validate(
    const volatile scpu_rom_patch_info *info,
    uint32_t actual_appl_len)
{
    uint32_t i;

    if (!info)
        return SCPU_ROM_PATCH_ERR_MAGIC;
    for (i = 0; i < SCPU_ROM_PATCH_MAGIC_LEN; i++)
        if (info->magic[i] != (uint8_t)(k_magic_xor_a5[i] ^ 0xA5u))
            return SCPU_ROM_PATCH_ERR_MAGIC;
    if (info->version != SCPU_ROM_PATCH_VERSION)
        return SCPU_ROM_PATCH_ERR_VERSION;
    if (info->state != SCPU_ROM_PATCH_STATE_READY)
        return SCPU_ROM_PATCH_ERR_STATE;
    if (info->appl_len == 0u || info->appl_len != actual_appl_len)
        return SCPU_ROM_PATCH_ERR_LENGTH;
    if ((info->appl_crc ^ info->appl_crc_inv) != 0xFFFFFFFFu)
        return SCPU_ROM_PATCH_ERR_APPL_CRC;
    if (info->rom_len != SCPU_ROM_PATCH_ROM_LEN)
        return SCPU_ROM_PATCH_ERR_LENGTH;
    if (info->rom_crc != SCPU_ROM_PATCH_APPROVED_CRC ||
        (info->rom_crc ^ info->rom_crc_inv) != 0xFFFFFFFFu)
        return SCPU_ROM_PATCH_ERR_ROM_CRC;
    return SCPU_ROM_PATCH_OK;
}

const char *scpu_rom_patch_strerror(scpu_rom_patch_result result)
{
    switch (result) {
    case SCPU_ROM_PATCH_OK:           return "ok";
    case SCPU_ROM_PATCH_ERR_MAGIC:    return "patch record missing or damaged";
    case SCPU_ROM_PATCH_ERR_VERSION:  return "patch record version unsupported";
    case SCPU_ROM_PATCH_ERR_STATE:    return "ROM has not been injected";
    case SCPU_ROM_PATCH_ERR_LENGTH:   return "payload length invalid";
    case SCPU_ROM_PATCH_ERR_APPL_CRC: return "application CRC record damaged";
    case SCPU_ROM_PATCH_ERR_ROM_CRC:  return "ROM identity record invalid";
    default:                          return "unknown patch-record error";
    }
}
