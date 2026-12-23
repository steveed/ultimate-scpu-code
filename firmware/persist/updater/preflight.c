/*
 * preflight.c -- see preflight.h. Order/length/bounds/CRC gate on an embedded payload,
 * evaluated before any flash op. CRC32 via the shared u2p_manifest implementation.
 */
#include "preflight.h"
#include "../u2p_manifest.h"

enum pf_result scpu_preflight(const uint8_t *start, const uint8_t *end,
                              uint32_t expect_len, uint32_t expect_crc, uint32_t region_max)
{
    uint32_t len, crc;
    uintptr_t s, e, span;

    /* Order and span are computed through uintptr_t, not relational pointer
     * comparison or pointer subtraction: start/end are independent linker
     * symbols, not elements of one array, so pointer arithmetic on them is not
     * defined by C. Reject e < s, then reject a zero or over-region span BEFORE
     * narrowing to uint32_t, so a >4 GiB span can never truncate into acceptance. */
    if (!start || !end)
        return PF_ERR_ORDER;
    s = (uintptr_t)start;
    e = (uintptr_t)end;
    if (e < s)
        return PF_ERR_ORDER;

    span = e - s;
    if (span == 0u || span > (uintptr_t)region_max)
        return PF_ERR_BOUNDS;
    len = (uint32_t)span;
    if (len != expect_len)
        return PF_ERR_LENGTH;

    u2p_crc32_init(&crc);
    u2p_crc32_update(&crc, start, len);
    if (u2p_crc32_final(crc) != expect_crc)
        return PF_ERR_CRC;

    return PF_OK;
}

const char *pf_strerror(enum pf_result r)
{
    switch (r) {
    case PF_OK:         return "ok";
    case PF_ERR_ORDER:  return "bad pointer order";
    case PF_ERR_BOUNDS: return "length zero or over region";
    case PF_ERR_LENGTH: return "length mismatch";
    case PF_ERR_CRC:    return "crc mismatch";
    default:            return "unknown";
    }
}
