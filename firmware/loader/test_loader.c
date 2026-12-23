/*
 * test_loader.c -- host unit test for the loader control flow (loader.c) via the mock
 * HAL. Proves the healthy path copies both segments and opens the gate exactly once, and
 * that each loader-level failure returns the right bounded LED code AND leaves the gate
 * CLOSED: SPI (bank-select, JEDEC absent/timeout, read-open failure leaving CSn deasserted,
 * read timeout), DDR-cal, manifest/policy (bad magic, truncated, wrong ROM length), CRC,
 * and the host-idle handoff predicate at the REAL fw-bridge reset state (0x38/0) with each
 * host-driving control mutated. It also unit-tests the pure handoff_host_idle() predicate.
 *
 * The generic STRUCTURAL manifest validation (illegal/overlapping dest, length/offset
 * overflow, header CRC) is covered by the shared firmware/persist/test_manifest suite,
 * which `make check` also runs. DDR phase-step timeout handling is covered by test_ddr.
 *
 * Build/run: see Makefile `check` target (native gcc).
 */
#include "loader.h"
#include "hal.h"
#include "hal_mock.h"
#include "../persist/u2p_manifest.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_fail;
#define CHECK(cond, msg) do { \
    if (cond) { printf("  PASS %s\n", (msg)); } \
    else { printf("  FAIL %s\n", (msg)); g_fail++; } } while (0)

#define HDRTAB(nseg) (U2P_HDR_BYTES + (nseg) * U2P_SEG_BYTES)
#define RT_LEN   0x101u          /* not a multiple of 4: exercises the tail word */
#define RT_ENTRY 0x10u
#define ROM_LEN  U2P_ROM_LEN     /* exactly 0x20000 */

static void wr32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
}

static uint8_t rt_pat(uint32_t i)  { return (uint8_t)(i * 7u + 3u); }
static uint8_t rom_pat(uint32_t i) { return (uint8_t)(i * 13u + 5u); }

/* Build a canonical valid 2-segment blob (runtime dest 0, ROM dest 0x04F00000). The
 * returned buffer is heap-owned and mutable so scenarios can corrupt it. */
static uint8_t *build_blob(uint32_t rt_len, uint32_t rom_len, uint32_t entry, uint32_t *len_out)
{
    uint32_t tab = HDRTAB(2);
    uint32_t total = tab + rt_len + rom_len;
    uint8_t *b = (uint8_t *)malloc(total);
    uint32_t i, crc;

    for (i = 0; i < rt_len; i++)  b[tab + i] = rt_pat(i);
    for (i = 0; i < rom_len; i++) b[tab + rt_len + i] = rom_pat(i);

    wr32(b + 0, U2P_MANIFEST_MAGIC);
    wr32(b + 4, U2P_MANIFEST_VERSION);
    wr32(b + 8, 2u);
    wr32(b + 12, entry);
    /* seg 0 = runtime */
    wr32(b + 20, U2P_RUNTIME_DEST);
    wr32(b + 24, rt_len);
    wr32(b + 28, u2p_crc32(&b[tab], rt_len));
    /* seg 1 = ROM */
    wr32(b + 32, U2P_ROM_DEST);
    wr32(b + 36, rom_len);
    wr32(b + 40, u2p_crc32(&b[tab + rt_len], rom_len));
    /* header CRC over bytes 0..15 + the whole seg table (offset 20 .. tab) */
    u2p_crc32_init(&crc);
    u2p_crc32_update(&crc, b, 16u);
    u2p_crc32_update(&crc, b + 20, tab - 20u);
    wr32(b + 16, u2p_crc32_final(crc));

    *len_out = total;
    return b;
}

/* Run loader_run() over the current mock state; report the code + gate state. */
static int run(uint32_t *entry_out)
{
    return loader_run(entry_out);
}

int main(void)
{
    uint32_t blen, entry;
    uint8_t *blob;
    int rc;
    uint32_t i;
    int ok;

    /* ---- pure handoff predicate (real fw-bridge reset state 0x38 / 0) --------- */
    CHECK(handoff_host_idle(0x38u, 0x0000u) == 0, "handoff_host_idle: 0x38/0 is idle");
    CHECK(handoff_host_idle(0x00u, 0x0000u) != 0, "handoff_host_idle: 0x00 (not reset) not idle");
    CHECK(handoff_host_idle(0x38u | 0x01u, 0x0000u) != 0, "handoff_host_idle: ENABLE set not idle");
    CHECK(handoff_host_idle(0x38u, 0x0001u) != 0, "handoff_host_idle: aux HOST_NMI set not idle");

    /* ---- healthy path -------------------------------------------------------- */
    blob = build_blob(RT_LEN, ROM_LEN, RT_ENTRY, &blen);
    mock_reset(); mock_blob = blob; mock_blob_len = blen;
    entry = 0xDEADBEEFu;
    rc = run(&entry);
    CHECK(rc == LED_OK, "healthy: returns LED_OK");
    CHECK(entry == RT_ENTRY, "healthy: entry handed back");
    CHECK(mock_gate_opened == 1, "healthy: gate opened exactly once");
    CHECK(mock_illegal_write == 0, "healthy: no writes outside runtime/ROM windows");
    ok = 1; for (i = 0; i < RT_LEN; i++) if (mock_cap_runtime[i] != rt_pat(i)) ok = 0;
    CHECK(ok, "healthy: runtime segment copied byte-exact to dest 0");
    ok = 1; for (i = 0; i < ROM_LEN; i++) if (mock_cap_rom[i] != rom_pat(i)) ok = 0;
    CHECK(ok, "healthy: ROM segment copied byte-exact to dest 0x04F00000");
    /* tail beyond RT_LEN up to the word boundary is zero-padded */
    CHECK(mock_cap_runtime[RT_LEN] == 0 && mock_cap_runtime[RT_LEN + 1] == 0 &&
          mock_cap_runtime[RT_LEN + 2] == 0, "healthy: runtime tail word zero-padded");

    /* ---- failure paths: each keeps the gate CLOSED --------------------------- */
    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_bank_select_err = 1;
    rc = run(&entry);
    CHECK(rc == LED_ERR_SPI && mock_gate_opened == 0, "bank-select err -> SPI, gate closed");

    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_jedec_mode = 1;
    rc = run(&entry);
    CHECK(rc == LED_ERR_SPI && mock_gate_opened == 0, "JEDEC timeout -> SPI, gate closed");

    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_jedec_mode = 2;
    rc = run(&entry);
    CHECK(rc == LED_ERR_SPI && mock_gate_opened == 0, "JEDEC all-FF (no device) -> SPI, gate closed");

    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_jedec_mode = 3;
    rc = run(&entry);
    CHECK(rc == LED_ERR_SPI && mock_gate_opened == 0, "JEDEC all-00 (bus stuck) -> SPI, gate closed");

    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_read_fail_at = 10; /* within header read */
    rc = run(&entry);
    CHECK(rc == LED_ERR_SPI && mock_gate_opened == 0, "read timeout in header -> SPI, gate closed");

    mock_reset(); mock_blob = blob; mock_blob_len = blen;
    mock_read_fail_at = (long)HDRTAB(2) + 50; /* 50 bytes into the runtime copy */
    rc = run(&entry);
    CHECK(rc == LED_ERR_SPI && mock_gate_opened == 0, "read timeout during copy -> SPI, gate closed");

    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_ddr_fail = 1;
    rc = run(&entry);
    CHECK(rc == LED_ERR_DDR && mock_gate_opened == 0, "DDR-cal fail -> DDR, gate closed");
    CHECK(mock_cap_runtime_hi == 0 && mock_cap_rom_hi == 0,
          "DDR-cal fail: no destination write happened");

    /* bad manifest: corrupt magic */
    mock_reset(); mock_blob = blob; mock_blob_len = blen; blob[0] ^= 0xFFu;
    rc = run(&entry);
    CHECK(rc == LED_ERR_MANIFEST && mock_gate_opened == 0, "bad magic -> MANIFEST, gate closed");
    blob[0] ^= 0xFFu;

    /* truncated: report only header+part of table available */
    mock_reset(); mock_blob = blob; mock_blob_len = 8u;
    rc = run(&entry);
    CHECK(rc == LED_ERR_MANIFEST && mock_gate_opened == 0, "truncated blob -> MANIFEST, gate closed");

    /* CRC mismatch: flip one runtime payload byte (table CRC unchanged) */
    mock_reset(); mock_blob = blob; mock_blob_len = blen; blob[HDRTAB(2) + 50] ^= 0x01u;
    rc = run(&entry);
    CHECK(rc == LED_ERR_CRC && mock_gate_opened == 0, "payload CRC mismatch -> CRC, gate closed");
    blob[HDRTAB(2) + 50] ^= 0x01u;

    /* handoff invariant: flash not idle */
    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_flash_idle_fail = 1;
    rc = run(&entry);
    CHECK(rc == LED_ERR_HANDOFF && mock_gate_opened == 0, "flash-not-idle -> HANDOFF, gate closed");

    /* handoff host-idle at the ACTUAL fw-bridge reset state: healthy is 0x38/0 (the mock
     * default). Mutating any host-driving control must reject and keep the gate closed. */
    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_fw_ctrl = 0x38u | 0x01u; /* ENABLE */
    rc = run(&entry);
    CHECK(rc == LED_ERR_HANDOFF && mock_gate_opened == 0, "FW_CTRL ENABLE -> HANDOFF, gate closed");
    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_fw_ctrl = 0x38u | 0x02u; /* SOFT_RESET */
    rc = run(&entry);
    CHECK(rc == LED_ERR_HANDOFF && mock_gate_opened == 0, "FW_CTRL SOFT_RESET -> HANDOFF, gate closed");
    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_fw_ctrl = 0x38u | 0x04u; /* HOST_STOP */
    rc = run(&entry);
    CHECK(rc == LED_ERR_HANDOFF && mock_gate_opened == 0, "FW_CTRL HOST_STOP -> HANDOFF, gate closed");
    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_fw_aux = 0x01u; /* aux HOST_NMI */
    rc = run(&entry);
    CHECK(rc == LED_ERR_HANDOFF && mock_gate_opened == 0, "FW_AUX HOST_NMI -> HANDOFF, gate closed");

    /* read-open failure: SPI error AND CSn left deasserted (not stuck low into the LED loop) */
    mock_reset(); mock_blob = blob; mock_blob_len = blen; mock_read_open_fail = 1;
    rc = run(&entry);
    CHECK(rc == LED_ERR_SPI && mock_gate_opened == 0, "read-open failure -> SPI, gate closed");
    CHECK(mock_csn_asserted == 0, "read-open failure: CSn deasserted (not stuck low)");
    free(blob);

    /* wrong ROM length -> policy rejects (distinct blob) */
    blob = build_blob(RT_LEN, 0x10000u, RT_ENTRY, &blen);
    mock_reset(); mock_blob = blob; mock_blob_len = blen;
    rc = run(&entry);
    CHECK(rc == LED_ERR_MANIFEST && mock_gate_opened == 0, "wrong ROM length -> MANIFEST(policy), gate closed");
    free(blob);

    if (g_fail == 0) { printf("ALL PASS\n"); return 0; }
    printf("FAILED (%d)\n", g_fail); return 1;
}
