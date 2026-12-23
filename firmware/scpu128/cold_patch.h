#ifndef SCPU_COLD_PATCH_H
#define SCPU_COLD_PATCH_H

#include <stdint.h>

/*
 * Keep CMD's cold-start initialization but avoid its physical-SIMM sizing
 * loop, which cannot describe this implementation's fixed DDR geometry.
 *
 * The stock detector branches to $0751 when the writable ROM shadow does not
 * match. Redirect both detector outcomes to $016C, then make that path store
 * zero at $D20C so the startup animation runs. The lower-ROM checksum is the
 * little-endian byte sum of $0004-$FFFF and is checked by the ROM itself.
 */
static inline uint32_t cold_lower_checksum(volatile uint32_t *img)
{
    uint32_t i;
    uint32_t sum = 0u;

    for (i = 1u; i <= 0x3FFFu; i++) {
        uint32_t w = img[i];
        sum += (w & 0xFFu) + ((w >> 8) & 0xFFu) +
               ((w >> 16) & 0xFFu) + ((w >> 24) & 0xFFu);
    }
    return sum & 0xFFFFu;
}

static inline int cold_patch_image(volatile uint32_t *img)
{
    uint32_t w164 = img[0x164u >> 2];
    uint32_t w168 = img[0x168u >> 2];
    uint32_t w16c = img[0x16Cu >> 2];
    uint32_t w170 = img[0x170u >> 2];
    uint8_t b166 = (uint8_t)(w164 >> 16);
    uint8_t b167 = (uint8_t)(w164 >> 24);
    uint8_t b168 = (uint8_t)w168;
    uint8_t b16c = (uint8_t)w16c;
    uint8_t b16d = (uint8_t)(w16c >> 8);
    uint8_t b16e = (uint8_t)(w16c >> 16);
    uint8_t b16f = (uint8_t)(w16c >> 24);
    uint8_t b170 = (uint8_t)w170;
    uint32_t sum;
    uint32_t w0;

    if (b166 != 0x4Cu || b16c != 0xA9u || b16e != 0x8Du ||
        b16f != 0x0Cu || b170 != 0xD2u)
        return 0;

    if (b167 == 0x51u && b168 == 0x07u && b16d == 0xFFu) {
        img[0x164u >> 2] = (w164 & 0x00FFFFFFu) | (0x6Cu << 24);
        img[0x168u >> 2] = (w168 & 0xFFFFFF00u) | 0x01u;
        img[0x16Cu >> 2] = w16c & 0xFFFF00FFu;

        sum = cold_lower_checksum(img);
        w0 = img[0];
        img[0] = (w0 & 0xFFFF0000u) | sum;

        if (((img[0x164u >> 2] >> 24) & 0xFFu) != 0x6Cu ||
            (img[0x168u >> 2] & 0xFFu) != 0x01u ||
            ((img[0x16Cu >> 2] >> 8) & 0xFFu) != 0x00u ||
            (img[0] & 0xFFFFu) != sum)
            return 0;
        return 1;
    }

    if (b167 == 0x6Cu && b168 == 0x01u && b16d == 0x00u)
        return (img[0] & 0xFFFFu) == cold_lower_checksum(img);

    return 0;
}

#endif
