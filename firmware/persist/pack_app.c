/*
 * pack_app.c -- host tool: build an SCPU128 APPL payload blob (u2p_manifest.h) from
 * destination:file segments, self-validate it against the SCPU target policy, and
 * publish atomically (temp then rename). Refuses to emit anything the loader would
 * reject.
 *
 *   pack_app <out.app> --entry <hex> <dest_hex>:<file> [<dest_hex>:<file> ...]
 *
 * e.g. pack_app scpu128.app --entry 0x0 0x0:runtime.bin 0x04f00000:scpu_rom.bin
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <limits.h>
#ifdef _WIN32
#include <windows.h>   /* MoveFileExA for an atomic same-volume replace */
#endif
#include "u2p_manifest.h"

static int parse_u32(const char *s, uint32_t *out)
{
    char *end;
    unsigned long val;
    if (!s || !*s) return -1;
    /* strtoul silently accepts a leading sign and leading whitespace ("-0" -> 0);
     * reject both so a malformed address/entry can never be published. */
    if (*s == '-' || *s == '+') return -1;
    if (*s == ' ' || *s == '\t' || *s == '\n' ||
        *s == '\r' || *s == '\v' || *s == '\f') return -1;
    errno = 0;
    val = strtoul(s, &end, 0);
    if (errno != 0 || end == s || *end != '\0') return -1;
#if ULONG_MAX > 0xFFFFFFFFUL
    if (val > 0xFFFFFFFFUL) return -1;
#endif
    *out = (uint32_t)val;
    return 0;
}

/* Read a whole file (1..cap bytes). Returns malloc'd buffer; *len set. NULL on error. */
static unsigned char *read_file(const char *path, uint32_t cap, uint32_t *len)
{
    FILE *f = fopen(path, "rb");
    long n; size_t got; unsigned char *buf;
    if (!f) { fprintf(stderr, "pack_app: cannot open %s\n", path); return NULL; }
    if (fseek(f, 0, SEEK_END) != 0 || (n = ftell(f)) < 0 || fseek(f, 0, SEEK_SET) != 0) {
        fprintf(stderr, "pack_app: seek/tell failed on %s\n", path); fclose(f); return NULL;
    }
    if (n == 0) { fprintf(stderr, "pack_app: %s is empty\n", path); fclose(f); return NULL; }
    if ((unsigned long)n > cap) { fprintf(stderr, "pack_app: %s is %ld > cap %u\n", path, n, cap); fclose(f); return NULL; }
    buf = (unsigned char *)malloc((size_t)n);
    if (!buf) { fprintf(stderr, "pack_app: out of memory\n"); fclose(f); return NULL; }
    got = fread(buf, 1, (size_t)n, f);
    if (fclose(f) != 0) { fprintf(stderr, "pack_app: close failed on %s\n", path); free(buf); return NULL; }
    if (got != (size_t)n) { fprintf(stderr, "pack_app: short read on %s\n", path); free(buf); return NULL; }
    *len = (uint32_t)n;
    return buf;
}

static void wr32(unsigned char *p, uint32_t v)
{ p[0]=(unsigned char)v; p[1]=(unsigned char)(v>>8); p[2]=(unsigned char)(v>>16); p[3]=(unsigned char)(v>>24); }

int main(int argc, char **argv)
{
    uint32_t entry = 0, n = 0, i, table_bytes, total, off;
    int have_entry = 0;
    uint32_t dest[U2P_MANIFEST_MAX_SEGS], plen[U2P_MANIFEST_MAX_SEGS];
    unsigned char *pay[U2P_MANIFEST_MAX_SEGS];
    const char *out = NULL;
    unsigned char *blob = NULL;
    char *tmp = NULL;
    FILE *f;
    u2p_view v;
    u2p_result r;
    int rc = 2;

    for (i = 1; (int)i < argc; i++) {
        if (strcmp(argv[i], "--entry") == 0) {
            if ((int)i + 1 >= argc || parse_u32(argv[++i], &entry) != 0) {
                fprintf(stderr, "pack_app: bad --entry\n"); goto done; }
            have_entry = 1;
        } else if (!out) {
            out = argv[i];
        } else {
            char *colon = strchr(argv[i], ':');
            if (!colon || n >= U2P_MANIFEST_MAX_SEGS) {
                fprintf(stderr, "pack_app: bad segment '%s'\n", argv[i]); goto done; }
            *colon = '\0';
            if (parse_u32(argv[i], &dest[n]) != 0) {
                fprintf(stderr, "pack_app: bad destination '%s'\n", argv[i]); goto done; }
            pay[n] = read_file(colon + 1, U2P_APPL_MAX, &plen[n]);
            if (!pay[n]) goto done;
            n++;
        }
    }
    if (!out || n == 0 || !have_entry) {
        fprintf(stderr, "usage: pack_app <out.app> --entry <hex> <dest>:<file> ...\n");
        rc = 2; goto done;
    }

    /* size + overflow-safe layout */
    table_bytes = n * U2P_SEG_BYTES;
    total = U2P_HDR_BYTES + table_bytes;
    for (i = 0; i < n; i++) {
        if (total + plen[i] < total) { fprintf(stderr, "pack_app: size overflow\n"); goto done; }
        total += plen[i];
    }
    if (total > U2P_APPL_MAX) {
        fprintf(stderr, "pack_app: image %u > APPL slot 0x%x\n", total, U2P_APPL_MAX); goto done; }

    blob = (unsigned char *)malloc(total);
    if (!blob) { fprintf(stderr, "pack_app: out of memory\n"); goto done; }
    wr32(blob + 0, U2P_MANIFEST_MAGIC);
    wr32(blob + 4, U2P_MANIFEST_VERSION);
    wr32(blob + 8, n);
    wr32(blob + 12, entry);
    /* seg table + payloads */
    off = U2P_HDR_BYTES + table_bytes;
    for (i = 0; i < n; i++) {
        unsigned char *st = blob + U2P_HDR_BYTES + i * U2P_SEG_BYTES;
        wr32(st + 0, dest[i]);
        wr32(st + 4, plen[i]);
        wr32(st + 8, u2p_crc32(pay[i], plen[i]));
        memcpy(blob + off, pay[i], plen[i]);
        off += plen[i];
    }
    /* header crc over [0,16) + seg table */
    { uint32_t c; u2p_crc32_init(&c);
      u2p_crc32_update(&c, blob, 16u);
      u2p_crc32_update(&c, blob + U2P_HDR_BYTES, table_bytes);
      wr32(blob + 16, u2p_crc32_final(c)); }

    /* SELF-VALIDATE the completed target image before publishing */
    r = u2p_parse_header(blob, (total < U2P_MAX_HDRTAB) ? total : U2P_MAX_HDRTAB, &v);
    if (r == U2P_OK) r = u2p_check_scpu_policy(&v);
    if (r == U2P_OK && v.total_size != total) r = U2P_ERR_OVERFLOW;
    if (r == U2P_OK) r = u2p_check_payload_crcs(blob, total, &v);
    if (r != U2P_OK) {
        fprintf(stderr, "pack_app: built image FAILS validation (%s) -- not written\n", u2p_strerror(r));
        goto done;
    }

    /* publish: write <out>.tmp then rename */
    tmp = (char *)malloc(strlen(out) + 5);
    if (!tmp) { fprintf(stderr, "pack_app: out of memory\n"); goto done; }
    sprintf(tmp, "%s.tmp", out);
    f = fopen(tmp, "wb");
    if (!f) { fprintf(stderr, "pack_app: cannot write %s\n", tmp); goto done; }
    if (fwrite(blob, 1, total, f) != total) { fprintf(stderr, "pack_app: write failed\n"); fclose(f); remove(tmp); goto done; }
    if (fclose(f) != 0) { fprintf(stderr, "pack_app: close failed\n"); remove(tmp); goto done; }
    /* Atomic same-volume replace: never remove the prior good image before the new one
     * is in place. POSIX rename() replaces atomically; Windows rename() does not, so
     * use MoveFileExA(REPLACE_EXISTING|WRITE_THROUGH). */
#ifdef _WIN32
    if (!MoveFileExA(tmp, out, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        fprintf(stderr, "pack_app: replace of %s failed\n", out); remove(tmp); goto done; }
#else
    if (rename(tmp, out) != 0) {
        fprintf(stderr, "pack_app: rename to %s failed\n", out); remove(tmp); goto done; }
#endif

    printf("pack_app: wrote %s (%u bytes, %u segments, entry 0x%08x)\n", out, total, n, entry);
    for (i = 0; i < n; i++)
        printf("  seg %u: dest 0x%08x  len %u\n", i, dest[i], plen[i]);
    rc = 0;

done:
    for (i = 0; i < n; i++) free(pay[i]);
    free(blob);
    free(tmp);
    return rc;
}
