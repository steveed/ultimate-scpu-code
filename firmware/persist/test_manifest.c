/*
 * test_manifest.c -- host unit tests for the hardened SCPU128 manifest.
 * Covers generic structural rejects, the SCPU target policy (incl. the five holes the
 * review found: zero-length, overlap, entry-unloaded, wide/wrong ROM, wrong dest),
 * payload CRC, the streaming-CRC identity, a known CRC32 vector, and the raw magic
 * bytes. Build/run on the host (gcc): `make check`.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "u2p_manifest.h"

typedef struct { uint32_t dest, len; } segdef;

static void wr32(unsigned char *p, uint32_t v)
{ p[0]=(unsigned char)v; p[1]=(unsigned char)(v>>8); p[2]=(unsigned char)(v>>16); p[3]=(unsigned char)(v>>24); }

/* recompute hdr_crc over [0,16) + seg table for `count` segments */
static void fix_hdr_crc(unsigned char *b, uint32_t count)
{
    uint32_t c;
    u2p_crc32_init(&c);
    u2p_crc32_update(&c, b, 16u);
    u2p_crc32_update(&c, b + U2P_HDR_BYTES, count * U2P_SEG_BYTES);
    wr32(b + 16, u2p_crc32_final(c));
}

/* build a valid-structure blob with the given segments + entry */
static unsigned char *build(const segdef *s, uint32_t count, uint32_t entry, uint32_t *out_len)
{
    uint32_t table = count * U2P_SEG_BYTES, total = U2P_HDR_BYTES + table, off, i, k;
    unsigned char *b;
    for (i = 0; i < count; i++) total += s[i].len;
    b = (unsigned char *)calloc(total, 1);
    wr32(b + 0, U2P_MANIFEST_MAGIC);
    wr32(b + 4, U2P_MANIFEST_VERSION);
    wr32(b + 8, count);
    wr32(b + 12, entry);
    off = U2P_HDR_BYTES + table;
    for (i = 0; i < count; i++) {
        unsigned char *st = b + U2P_HDR_BYTES + i * U2P_SEG_BYTES;
        for (k = 0; k < s[i].len; k++) b[off + k] = (unsigned char)(0xA0 + i + (k & 0x1f));
        wr32(st + 0, s[i].dest);
        wr32(st + 4, s[i].len);
        wr32(st + 8, u2p_crc32(b + off, s[i].len));
        off += s[i].len;
    }
    fix_hdr_crc(b, count);
    *out_len = total;
    return b;
}

static int fails = 0;
static void expect(const char *name, u2p_result got, u2p_result want)
{
    if (got == want) printf("  PASS  %-26s -> %s\n", name, u2p_strerror(got));
    else { printf("  FAIL  %-26s -> got '%s', want '%s'\n", name, u2p_strerror(got), u2p_strerror(want)); fails++; }
}
static void expect_i(const char *name, int got, int want)
{
    if (got == want) printf("  PASS  %-26s\n", name);
    else { printf("  FAIL  %-26s (got %d want %d)\n", name, got, want); fails++; }
}

/* parse (generic) then, if OK, SCPU policy -- what verify_app/loader do up to CRC. */
static u2p_result parse_and_policy(const unsigned char *b, uint32_t len, u2p_view *v)
{
    uint32_t htl = (len < U2P_MAX_HDRTAB) ? len : U2P_MAX_HDRTAB;
    u2p_result r = u2p_parse_header(b, htl, v);
    if (r != U2P_OK) return r;
    return u2p_check_scpu_policy(v);
}

int main(void)
{
    uint32_t len;
    u2p_view v;
    segdef ok2[2] = { { U2P_RUNTIME_DEST, 64u }, { U2P_ROM_DEST, U2P_ROM_LEN } };
    unsigned char *good = build(ok2, 2, 0u, &len);

    printf("u2p_manifest hardened tests (good blob %u bytes):\n", len);

    /* ---- CRC32 known-answer vector + streaming identity ---- */
    expect_i("crc32(\"123456789\")==0xCBF43926",
             (int)(u2p_crc32((const uint8_t *)"123456789", 9u) == 0xCBF43926u), 1);
    { uint32_t c; u2p_crc32_init(&c);
      u2p_crc32_update(&c, (const uint8_t *)"12345", 5u);
      u2p_crc32_update(&c, (const uint8_t *)"6789", 4u);
      expect_i("crc32 streaming==one-shot", (int)(u2p_crc32_final(c) == 0xCBF43926u), 1); }

    /* ---- raw on-wire magic bytes are 'S','C','P','1' ---- */
    expect_i("magic bytes S C P 1",
             (int)(good[0]=='S' && good[1]=='C' && good[2]=='P' && good[3]=='1'), 1);

    /* ---- valid image ---- */
    expect("valid parse", u2p_parse_header(good, len, &v), U2P_OK);
    expect("valid policy", u2p_check_scpu_policy(&v), U2P_OK);
    expect("valid payload crcs", u2p_check_payload_crcs(good, len, &v), U2P_OK);

    /* ---- generic structural rejects ---- */
    expect("too_small", u2p_parse_header(good, 12u, &v), U2P_ERR_TOO_SMALL);
    { unsigned char *b=malloc(len); memcpy(b,good,len); b[0]^=0xFF;
      expect("bad_magic", u2p_parse_header(b,len,&v), U2P_ERR_MAGIC); free(b); }
    { unsigned char *b=malloc(len); memcpy(b,good,len); wr32(b+4,99u);
      expect("bad_version", u2p_parse_header(b,len,&v), U2P_ERR_VERSION); free(b); }
    { unsigned char *b=malloc(len); memcpy(b,good,len); wr32(b+8,0u);
      expect("seg_count_zero", u2p_parse_header(b,len,&v), U2P_ERR_SEG_COUNT); free(b); }
    { unsigned char *b=malloc(len); memcpy(b,good,len); wr32(b+8,U2P_MANIFEST_MAX_SEGS+1u);
      expect("seg_count_over_max", u2p_parse_header(b,len,&v), U2P_ERR_SEG_COUNT); free(b); }
    expect("need_table", u2p_parse_header(good, 30u, &v), U2P_ERR_NEED_TABLE);
    { unsigned char *b=malloc(len); memcpy(b,good,len); b[12]^=0x01; /* corrupt entry, don't fix crc */
      expect("bad_hdr_crc", u2p_parse_header(b,len,&v), U2P_ERR_HDR_CRC); free(b); }

    /* zero-length segment (review hole #1) */
    { segdef s[2]={{U2P_RUNTIME_DEST,64u},{U2P_ROM_DEST,U2P_ROM_LEN}}; uint32_t l;
      unsigned char *b=build(s,2,0u,&l); wr32(b+U2P_HDR_BYTES+4,0u); fix_hdr_crc(b,2);
      expect("zero_length_seg", u2p_parse_header(b,l,&v), U2P_ERR_SEG_EMPTY); free(b); }

    /* overlapping destinations (review hole #2) */
    { segdef s[2]={{0x00000000u,0x100u},{0x00000080u,0x100u}}; uint32_t l;
      unsigned char *b=build(s,2,0u,&l);
      expect("overlap_dest", u2p_parse_header(b,l,&v), U2P_ERR_SEG_OVERLAP); free(b); }

    /* entry not inside any loaded segment (review hole #3, generic) */
    { segdef s[2]={{0x00001000u,64u},{U2P_ROM_DEST,U2P_ROM_LEN}}; uint32_t l;
      unsigned char *b=build(s,2,0x00000000u,&l);   /* entry 0, runtime loaded at 0x1000 */
      expect("entry_unloaded", u2p_parse_header(b,l,&v), U2P_ERR_ENTRY_UNLOADED); free(b); }

    /* dest+len overflow */
    { segdef s[1]={{0xFFFFFF00u,0x200u}}; uint32_t l;
      unsigned char *b=build(s,1,0xFFFFFF00u,&l);
      expect("dest_overflow", u2p_parse_header(b,l,&v), U2P_ERR_OVERFLOW); free(b); }

    /* bad payload crc */
    { unsigned char *b=malloc(len); memcpy(b,good,len); b[U2P_HDR_BYTES+2u*U2P_SEG_BYTES]^=0x80;
      u2p_parse_header(b,len,&v);
      expect("bad_seg_crc", u2p_check_payload_crcs(b,len,&v), U2P_ERR_SEG_CRC); free(b); }

    /* ---- SCPU policy rejects (parse OK, policy fails) ---- */
    { segdef s[1]={{U2P_RUNTIME_DEST,64u}}; uint32_t l;
      unsigned char *b=build(s,1,0u,&l);
      expect("policy_not_two_segs", parse_and_policy(b,l,&v), U2P_ERR_POLICY_SEGS); free(b); }
    { segdef s[2]={{0x00000100u,64u},{U2P_ROM_DEST,U2P_ROM_LEN}}; uint32_t l;
      unsigned char *b=build(s,2,0x00000100u,&l);
      expect("policy_runtime_dest", parse_and_policy(b,l,&v), U2P_ERR_POLICY_RUNTIME); free(b); }
    { segdef s[2]={{U2P_RUNTIME_DEST,0x00009000u},{U2P_ROM_DEST,U2P_ROM_LEN}}; uint32_t l;
      unsigned char *b=build(s,2,0u,&l);   /* runtime too big (>0x8000) */
      expect("policy_runtime_len", parse_and_policy(b,l,&v), U2P_ERR_POLICY_RUNTIME); free(b); }
    /* wide/wrong ROM (review hole #4) */
    { segdef s[2]={{U2P_RUNTIME_DEST,64u},{0x050f0000u,U2P_ROM_LEN}}; uint32_t l;
      unsigned char *b=build(s,2,0u,&l);
      expect("policy_rom_dest(widerom)", parse_and_policy(b,l,&v), U2P_ERR_POLICY_ROM); free(b); }
    { segdef s[2]={{U2P_RUNTIME_DEST,64u},{U2P_ROM_DEST,0x00040000u}}; uint32_t l;
      unsigned char *b=build(s,2,0u,&l);   /* rom length wrong */
      expect("policy_rom_len", parse_and_policy(b,l,&v), U2P_ERR_POLICY_ROM); free(b); }
    /* entry inside ROM (a loaded seg -> passes generic) but not runtime -> policy */
    { segdef s[2]={{U2P_RUNTIME_DEST,64u},{U2P_ROM_DEST,U2P_ROM_LEN}}; uint32_t l;
      unsigned char *b=build(s,2,U2P_ROM_DEST,&l);
      expect("policy_entry_in_rom", parse_and_policy(b,l,&v), U2P_ERR_POLICY_ENTRY); free(b); }
    /* APPL oversize -- exercised via a hand-built policy-conformant view */
    { u2p_view w; memset(&w,0,sizeof(w)); w.seg_count=2; w.entry=0; w.total_size=U2P_APPL_MAX+1u;
      w.segs[0].dest=U2P_RUNTIME_DEST; w.segs[0].length=0x100u;
      w.segs[1].dest=U2P_ROM_DEST;     w.segs[1].length=U2P_ROM_LEN;
      expect("policy_appl_oversize", u2p_check_scpu_policy(&w), U2P_ERR_POLICY_APPL_OVERSIZE); }

    free(good);
    printf(fails ? "\nFAILED (%d)\n" : "\nALL PASS\n", fails);
    return fails ? 1 : 0;
}
