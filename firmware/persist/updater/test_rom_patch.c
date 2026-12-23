/* test_rom_patch.c -- host checks for the updater's fail-closed patch record. */
#include "rom_patch.h"
#include <stdio.h>
#include <string.h>

static int failures;

#define CHECK(cond, name) do { \
    if (cond) printf("PASS: %s\n", name); \
    else { printf("FAIL: %s\n", name); failures++; } \
} while (0)

static scpu_rom_patch_info valid_record(void)
{
    static const uint8_t magic[SCPU_ROM_PATCH_MAGIC_LEN] = {
        'S', 'C', 'P', 'U', '1', '2', '8', 'R',
        'O', 'M', 'P', 'A', 'T', 'C', 'H', '1'
    };
    scpu_rom_patch_info info;
    memset(&info, 0, sizeof(info));
    memcpy(info.magic, magic, sizeof(magic));
    info.version = SCPU_ROM_PATCH_VERSION;
    info.state = SCPU_ROM_PATCH_STATE_READY;
    info.appl_len = 0x24000u;
    info.appl_crc = 0x12345678u;
    info.appl_crc_inv = ~info.appl_crc;
    info.rom_len = SCPU_ROM_PATCH_ROM_LEN;
    info.rom_crc = SCPU_ROM_PATCH_APPROVED_CRC;
    info.rom_crc_inv = ~info.rom_crc;
    return info;
}

int main(void)
{
    scpu_rom_patch_info info = valid_record();

    CHECK(sizeof(info) == 48u, "record wire size is stable");
    CHECK(scpu_rom_patch_validate(&info, info.appl_len) == SCPU_ROM_PATCH_OK,
          "ready personalized record passes");

    info.state = SCPU_ROM_PATCH_STATE_TEMPLATE;
    CHECK(scpu_rom_patch_validate(&info, info.appl_len) == SCPU_ROM_PATCH_ERR_STATE,
          "zero-ROM template fails closed");
    info = valid_record();
    info.magic[7] ^= 1u;
    CHECK(scpu_rom_patch_validate(&info, info.appl_len) == SCPU_ROM_PATCH_ERR_MAGIC,
          "damaged magic rejected");
    info = valid_record();
    info.version++;
    CHECK(scpu_rom_patch_validate(&info, info.appl_len) == SCPU_ROM_PATCH_ERR_VERSION,
          "unknown version rejected");
    info = valid_record();
    CHECK(scpu_rom_patch_validate(&info, info.appl_len + 1u) == SCPU_ROM_PATCH_ERR_LENGTH,
          "application length mismatch rejected");
    info = valid_record();
    info.appl_crc_inv ^= 1u;
    CHECK(scpu_rom_patch_validate(&info, info.appl_len) == SCPU_ROM_PATCH_ERR_APPL_CRC,
          "application CRC complement mismatch rejected");
    info = valid_record();
    info.rom_crc ^= 1u;
    info.rom_crc_inv = ~info.rom_crc;
    CHECK(scpu_rom_patch_validate(&info, info.appl_len) == SCPU_ROM_PATCH_ERR_ROM_CRC,
          "unapproved ROM CRC rejected");

    printf("\nrom patch tests: %s\n", failures ? "FAILED" : "PASS");
    return failures ? 1 : 0;
}
