/*
 * u2p_manifest.h -- SCPU128 persistent-flash APPL payload manifest.
 *
 * The APPL slot (Bank #1 @0x0C0000, has_header=0) is written raw, so our APPL blob
 * carries its own bounded manifest. Our on-FPGA loader lives in a small (4-8 KiB)
 * boot RAM and CANNOT hold runtime + 128 KiB ROM at once, so validation is TWO-STAGE:
 *
 *   1. u2p_parse_header() -- validates the fixed header + bounded segment table from
 *      a SMALL buffer (<= 20 + 8*12 = 116 bytes). It decodes every segment field with
 *      rd32 into caller-owned records (no raw cast over the blob), computes the total
 *      bounded flash span, and applies generic structural safety. It never needs the
 *      payloads.
 *   2. The loader then STREAMS each segment from SPI, folding a running CRC32 while it
 *      copies to the destination, and compares the final CRC to the segment's crc32.
 *      The host verify_app does the same over a resident file (u2p_check_payload_crcs).
 *
 * u2p_check_scpu_policy() adds the target-specific rules (used by BOTH host and loader):
 * exactly two nonempty segments, runtime at 0x00000000 (1..0x8000), ROM at 0x04F00000
 * (exactly 0x20000), entry inside the runtime segment, no overlap, total <= APPL slot.
 *
 * Blob layout (little-endian):
 *   u2p_hdr_raw  20 bytes: magic, format_ver, seg_count, entry, hdr_crc
 *   seg table    12 bytes each: dest, length, crc32   (seg_count entries)
 *   payloads     each `length` bytes, concatenated in table order
 * hdr_crc covers the header bytes 0..15 + the whole seg table (not itself, not payloads).
 *
 * Only <stdint.h>; shared by the host tools and the Nios loader.
 */
#ifndef U2P_MANIFEST_H
#define U2P_MANIFEST_H

#include <stdint.h>

/* Wire magic is the ASCII bytes 'S','C','P','1' in file order. As a little-endian
 * uint32 that is 0x31504353. (Tests assert the raw output bytes so endianness of the
 * build host cannot hide a mistake.) */
#define U2P_MAGIC_B0 0x53u /* 'S' */
#define U2P_MAGIC_B1 0x43u /* 'C' */
#define U2P_MAGIC_B2 0x50u /* 'P' */
#define U2P_MAGIC_B3 0x31u /* '1' */
#define U2P_MANIFEST_MAGIC 0x31504353u   /* LE serialization of "SCP1" */
#define U2P_MANIFEST_VERSION 1u
#define U2P_MANIFEST_MAX_SEGS 8u

/* Header/table byte geometry. */
#define U2P_HDR_BYTES 20u
#define U2P_SEG_BYTES 12u
#define U2P_MAX_HDRTAB (U2P_HDR_BYTES + U2P_MANIFEST_MAX_SEGS * U2P_SEG_BYTES) /* 116 */

/* SCPU target policy (Bank #1 APPL image). */
#define U2P_RUNTIME_DEST   0x00000000u
#define U2P_RUNTIME_LEN_MIN 1u
#define U2P_RUNTIME_LEN_MAX 0x00008000u   /* 32 KiB on-chip RAM @0 */
#define U2P_ROM_DEST       0x04F00000u
#define U2P_ROM_LEN        0x00020000u    /* exactly 128 KiB */
#define U2P_APPL_MAX       0x00140000u    /* FLASH_ID_APPL max_length (1.25 MiB) */

typedef struct {
    uint32_t dest;     /* destination base address */
    uint32_t length;   /* payload length in bytes */
    uint32_t crc32;    /* expected crc32 of this segment's payload */
    uint32_t offset;   /* payload offset within the APPL blob (from blob start) */
} u2p_seg;

typedef struct {
    uint32_t seg_count;
    uint32_t entry;
    uint32_t total_size;                    /* header + table + all payloads */
    u2p_seg  segs[U2P_MANIFEST_MAX_SEGS];   /* decoded, value-owned */
} u2p_view;

typedef enum {
    U2P_OK = 0,
    U2P_ERR_TOO_SMALL,     /* buffer smaller than the fixed header */
    U2P_ERR_MAGIC,
    U2P_ERR_VERSION,
    U2P_ERR_SEG_COUNT,     /* 0 or > MAX_SEGS */
    U2P_ERR_NEED_TABLE,    /* buffer too small to hold the declared seg table */
    U2P_ERR_HDR_CRC,
    U2P_ERR_SEG_EMPTY,     /* a segment has length 0 */
    U2P_ERR_OVERFLOW,      /* dest+len or offset+len or total-size overflow */
    U2P_ERR_SEG_OVERLAP,   /* two segments' destination ranges overlap */
    U2P_ERR_ENTRY_UNLOADED,/* entry not inside any loaded segment */
    U2P_ERR_SEG_CRC,       /* payload crc mismatch (payload stage) */
    /* policy */
    U2P_ERR_POLICY_SEGS,   /* not exactly two segments */
    U2P_ERR_POLICY_RUNTIME,/* runtime seg wrong dest/length */
    U2P_ERR_POLICY_ROM,    /* rom seg wrong dest/length */
    U2P_ERR_POLICY_ENTRY,  /* entry not inside the runtime segment */
    U2P_ERR_POLICY_APPL_OVERSIZE /* total > APPL slot */
} u2p_result;

/* ---- CRC32 (zlib, poly 0xEDB88320) ------------------------------------------ */
uint32_t u2p_crc32(const uint8_t *data, uint32_t len);      /* one-shot */
void     u2p_crc32_init(uint32_t *ctx);                     /* -> streaming */
void     u2p_crc32_update(uint32_t *ctx, const uint8_t *data, uint32_t len);
uint32_t u2p_crc32_final(uint32_t ctx);

/* ---- Stage 1: header + table (small buffer; no payloads needed) -------------- */
/* Validates structure of `buf` (>= header + declared table). Fills `*view` (cleared
 * on entry; only published on success). Generic safety: magic/version/bounded count,
 * header CRC, nonempty segments, overflow-safe dest/offset/total, no overlapping
 * destinations, entry inside some loaded segment. */
u2p_result u2p_parse_header(const uint8_t *buf, uint32_t buf_len, u2p_view *view);

/* ---- SCPU target policy (host + loader) -------------------------------------- */
u2p_result u2p_check_scpu_policy(const u2p_view *view);

/* ---- Stage 2 helper for a RESIDENT blob (host verify_app) -------------------- */
/* Requires the whole blob resident (blob_len >= view->total_size). The Nios loader
 * does NOT call this; it streams+CRCs each segment from SPI instead. */
u2p_result u2p_check_payload_crcs(const uint8_t *blob, uint32_t blob_len,
                                  const u2p_view *view);

const char *u2p_strerror(u2p_result r);

#endif /* U2P_MANIFEST_H */
