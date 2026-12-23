/*
 * u2p_manifest.c -- portable manifest validator + crc32 (host tools + Nios loader).
 * Only <stdint.h> (via the header). Every read is bounds-checked; overflow is checked
 * before it can wrap; `*view` is cleared on entry and only re-published on success.
 */
#include "u2p_manifest.h"

/* ---- CRC32 (zlib) ----------------------------------------------------------- */
void u2p_crc32_init(uint32_t *ctx) { *ctx = 0xFFFFFFFFu; }

void u2p_crc32_update(uint32_t *ctx, const uint8_t *data, uint32_t len)
{
    uint32_t crc = *ctx, i, b;
    for (i = 0; i < len; i++) {
        crc ^= data[i];
        for (b = 0; b < 8; b++)
            crc = (crc >> 1) ^ (0xEDB88320u & (uint32_t)(-(int32_t)(crc & 1u)));
    }
    *ctx = crc;
}

uint32_t u2p_crc32_final(uint32_t ctx) { return ctx ^ 0xFFFFFFFFu; }

uint32_t u2p_crc32(const uint8_t *data, uint32_t len)
{
    uint32_t c;
    u2p_crc32_init(&c);
    u2p_crc32_update(&c, data, len);
    return u2p_crc32_final(c);
}

static uint32_t rd32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

/* [a,a+alen) and [b,b+blen) overlap?  Both ranges assumed overflow-checked. */
static int ranges_overlap(uint32_t a, uint32_t alen, uint32_t b, uint32_t blen)
{
    uint32_t aend = a + alen, bend = b + blen;
    return (a < bend) && (b < aend);
}

u2p_result u2p_parse_header(const uint8_t *buf, uint32_t buf_len, u2p_view *view)
{
    u2p_view v;
    uint32_t seg_count, table_bytes, fixed_and_table, off, i, j, c;
    int entry_loaded;

    /* zero-init the working view (and clear the caller's on entry) */
    {
        uint32_t k;
        v.seg_count = 0; v.entry = 0; v.total_size = 0;
        for (k = 0; k < U2P_MANIFEST_MAX_SEGS; k++) {
            v.segs[k].dest = v.segs[k].length = v.segs[k].crc32 = v.segs[k].offset = 0;
        }
        if (view) *view = v;
    }

    if (buf_len < U2P_HDR_BYTES)          return U2P_ERR_TOO_SMALL;
    if (rd32(buf + 0) != U2P_MANIFEST_MAGIC)   return U2P_ERR_MAGIC;
    if (rd32(buf + 4) != U2P_MANIFEST_VERSION) return U2P_ERR_VERSION;

    seg_count = rd32(buf + 8);
    v.entry   = rd32(buf + 12);
    /* hdr_crc at buf+16 */

    if (seg_count == 0u || seg_count > U2P_MANIFEST_MAX_SEGS)
        return U2P_ERR_SEG_COUNT;

    table_bytes     = seg_count * U2P_SEG_BYTES;          /* <= 96 */
    fixed_and_table = U2P_HDR_BYTES + table_bytes;
    if (buf_len < fixed_and_table)
        return U2P_ERR_NEED_TABLE;

    /* header crc = crc32 over bytes [0,16) + seg table [20, 20+table_bytes) */
    u2p_crc32_init(&c);
    u2p_crc32_update(&c, buf, 16u);
    u2p_crc32_update(&c, buf + U2P_HDR_BYTES, table_bytes);
    if (u2p_crc32_final(c) != rd32(buf + 16))
        return U2P_ERR_HDR_CRC;

    /* decode segments; compute payload offsets + total size (overflow-checked) */
    off = fixed_and_table;
    v.seg_count = seg_count;
    for (i = 0; i < seg_count; i++) {
        const uint8_t *st = buf + U2P_HDR_BYTES + i * U2P_SEG_BYTES;
        uint32_t dest = rd32(st + 0);
        uint32_t len  = rd32(st + 4);
        if (len == 0u)               return U2P_ERR_SEG_EMPTY;
        if (dest + len < dest)       return U2P_ERR_OVERFLOW;   /* dest range wraps */
        if (off + len  < off)        return U2P_ERR_OVERFLOW;   /* offset wraps */
        v.segs[i].dest   = dest;
        v.segs[i].length = len;
        v.segs[i].crc32  = rd32(st + 8);
        v.segs[i].offset = off;
        off += len;
    }
    v.total_size = off;

    /* no two destination ranges may overlap */
    for (i = 0; i < seg_count; i++)
        for (j = i + 1u; j < seg_count; j++)
            if (ranges_overlap(v.segs[i].dest, v.segs[i].length,
                               v.segs[j].dest, v.segs[j].length))
                return U2P_ERR_SEG_OVERLAP;

    /* entry must fall inside a segment that is actually loaded */
    entry_loaded = 0;
    for (i = 0; i < seg_count; i++)
        if (v.entry >= v.segs[i].dest &&
            v.entry <  v.segs[i].dest + v.segs[i].length)
            entry_loaded = 1;
    if (!entry_loaded)
        return U2P_ERR_ENTRY_UNLOADED;

    if (view) *view = v;
    return U2P_OK;
}

u2p_result u2p_check_scpu_policy(const u2p_view *view)
{
    const u2p_seg *rt, *rom;
    if (view->seg_count != 2u)
        return U2P_ERR_POLICY_SEGS;
    rt  = &view->segs[0];
    rom = &view->segs[1];
    if (rt->dest != U2P_RUNTIME_DEST ||
        rt->length < U2P_RUNTIME_LEN_MIN || rt->length > U2P_RUNTIME_LEN_MAX)
        return U2P_ERR_POLICY_RUNTIME;
    if (rom->dest != U2P_ROM_DEST || rom->length != U2P_ROM_LEN)
        return U2P_ERR_POLICY_ROM;
    /* entry must lie inside the runtime segment's loaded bytes (0 is expected) */
    if (view->entry < rt->dest || view->entry >= rt->dest + rt->length)
        return U2P_ERR_POLICY_ENTRY;
    if (view->total_size > U2P_APPL_MAX)
        return U2P_ERR_POLICY_APPL_OVERSIZE;
    return U2P_OK;
}

u2p_result u2p_check_payload_crcs(const uint8_t *blob, uint32_t blob_len,
                                  const u2p_view *view)
{
    uint32_t i;
    if (blob_len < view->total_size)
        return U2P_ERR_TOO_SMALL;
    for (i = 0; i < view->seg_count; i++) {
        const u2p_seg *s = &view->segs[i];
        if (u2p_crc32(blob + s->offset, s->length) != s->crc32)
            return U2P_ERR_SEG_CRC;
    }
    return U2P_OK;
}

const char *u2p_strerror(u2p_result r)
{
    switch (r) {
    case U2P_OK:                    return "ok";
    case U2P_ERR_TOO_SMALL:         return "buffer smaller than header";
    case U2P_ERR_MAGIC:             return "bad magic";
    case U2P_ERR_VERSION:           return "bad format version";
    case U2P_ERR_SEG_COUNT:         return "bad segment count";
    case U2P_ERR_NEED_TABLE:        return "buffer too small for segment table";
    case U2P_ERR_HDR_CRC:           return "header crc mismatch";
    case U2P_ERR_SEG_EMPTY:         return "zero-length segment";
    case U2P_ERR_OVERFLOW:          return "address/offset overflow";
    case U2P_ERR_SEG_OVERLAP:       return "overlapping destination segments";
    case U2P_ERR_ENTRY_UNLOADED:    return "entry not inside a loaded segment";
    case U2P_ERR_SEG_CRC:           return "segment payload crc mismatch";
    case U2P_ERR_POLICY_SEGS:       return "policy: not exactly two segments";
    case U2P_ERR_POLICY_RUNTIME:    return "policy: runtime dest/length wrong";
    case U2P_ERR_POLICY_ROM:        return "policy: rom dest/length wrong";
    case U2P_ERR_POLICY_ENTRY:      return "policy: entry not inside runtime";
    case U2P_ERR_POLICY_APPL_OVERSIZE: return "policy: total exceeds APPL slot";
    default:                        return "unknown";
    }
}
