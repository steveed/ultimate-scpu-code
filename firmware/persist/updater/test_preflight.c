/*
 * test_preflight.c -- host unit test for scpu_preflight(): a healthy payload passes, and
 * every way an embedded payload can be wrong (bad order, zero/over-region length, length
 * mismatch, single-byte corruption) is rejected with the right code. The updater only
 * flashes on PF_OK, so a rejection here means zero flash writes downstream.
 */
#include "preflight.h"
#include "../u2p_manifest.h"
#include <stdio.h>
#include <string.h>

static int g_fail, g_total;
#define CHECK(c, m) do { g_total++; if (c) printf("  PASS %s\n", m); else { printf("  FAIL %s\n", m); g_fail++; } } while (0)

int main(void)
{
    static unsigned char payload[4096];
    uint32_t i, len = 3000u, crc;
    const uint8_t *start = payload;
    const uint8_t *end;

    for (i = 0; i < len; i++) payload[i] = (unsigned char)(i * 37u + 11u);
    end = payload + len;
    crc = u2p_crc32(payload, len);

    CHECK(scpu_preflight(start, end, len, crc, 0x140000u) == PF_OK, "healthy payload -> OK");

    CHECK(scpu_preflight(0, end, len, crc, 0x140000u) == PF_ERR_ORDER, "null start -> ORDER");
    CHECK(scpu_preflight(start, 0, len, crc, 0x140000u) == PF_ERR_ORDER, "null end -> ORDER");
    CHECK(scpu_preflight(end, start, len, crc, 0x140000u) == PF_ERR_ORDER, "end < start -> ORDER");

    CHECK(scpu_preflight(start, start, 0u, crc, 0x140000u) == PF_ERR_BOUNDS, "zero length -> BOUNDS");
    CHECK(scpu_preflight(start, end, len, crc, len - 1u) == PF_ERR_BOUNDS, "length > region_max -> BOUNDS");
    /* exactly fits region_max is allowed */
    CHECK(scpu_preflight(start, end, len, crc, len) == PF_OK, "length == region_max -> OK");

    /* Fabricated >4 GiB span whose low 32 bits (0x100) would fit region_max: computing the
     * span through uintptr_t must reject it on BOUNDS rather than truncating into acceptance.
     * Integers are cast to pointers and never dereferenced (BOUNDS returns before any read). */
    if (sizeof(uintptr_t) > 4u) {
        const uint8_t *fs = (const uint8_t *)(uintptr_t)0x1000u;
        const uint8_t *fe = (const uint8_t *)((uintptr_t)0x1000u + (uintptr_t)0x100000100ull);
        CHECK(scpu_preflight(fs, fe, 0x100u, 0u, 0x140000u) == PF_ERR_BOUNDS,
              "fabricated >4GiB span -> BOUNDS (no truncation)");
    }

    CHECK(scpu_preflight(start, end, len + 1u, crc, 0x140000u) == PF_ERR_LENGTH, "expected length mismatch -> LENGTH");

    CHECK(scpu_preflight(start, end, len, crc ^ 0x1u, 0x140000u) == PF_ERR_CRC, "wrong expected crc -> CRC");

    /* single-byte corruption anywhere is caught by the CRC */
    payload[len / 2] ^= 0x01u;
    CHECK(scpu_preflight(start, end, len, crc, 0x140000u) == PF_ERR_CRC, "corrupt payload byte -> CRC");
    payload[len / 2] ^= 0x01u;
    CHECK(scpu_preflight(start, end, len, crc, 0x140000u) == PF_OK, "restored payload -> OK");

    if (g_fail == 0) { printf("ALL PASS (%d checks)\n", g_total); return 0; }
    printf("FAILED (%d of %d)\n", g_fail, g_total); return 1;
}
