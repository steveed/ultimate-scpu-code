/*
 * preflight.h -- validate an embedded updater payload BEFORE the first flash erase.
 *
 * Each payload (.swp / .app) is embedded in the updater image between two linker symbols.
 * Before touching flash, the updater checks pointer order, that the actual embedded length
 * equals the build-time expected length and fits its region, and that the payload's CRC32
 * matches the build-time expected CRC. A corrupt or truncated embedded payload therefore
 * fails preflight and NO flash write happens. Pure C (reuses u2p_crc32); host-tested.
 */
#ifndef SCPU_PREFLIGHT_H
#define SCPU_PREFLIGHT_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum pf_result {
    PF_OK = 0,
    PF_ERR_ORDER,   /* null pointers or end < start */
    PF_ERR_BOUNDS,  /* zero length, or length > region_max */
    PF_ERR_LENGTH,  /* actual length != build-time expected length */
    PF_ERR_CRC      /* crc32(payload) != build-time expected crc */
};

/*
 * Validate the payload in [start, end): end >= start (and non-null); actual length end-start
 * is in [1, region_max] and equals expect_len; crc32 over those bytes equals expect_crc.
 * Returns PF_OK only if every check passes. Performs no side effects.
 */
enum pf_result scpu_preflight(const uint8_t *start, const uint8_t *end,
                              uint32_t expect_len, uint32_t expect_crc, uint32_t region_max);

const char *pf_strerror(enum pf_result r);

#ifdef __cplusplus
}
#endif

#endif /* SCPU_PREFLIGHT_H */
