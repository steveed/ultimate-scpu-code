/*
 * verify_app.c -- host tool: validate a packed SCPU128 APPL blob exactly as the
 * on-FPGA loader will (generic structural parse + SCPU target policy + per-segment
 * payload CRC), and reject trailing/short files. Exit 0 = valid target image.
 *
 *   verify_app <file.app>
 */
#include <stdio.h>
#include <stdlib.h>
#include "u2p_manifest.h"

#define VERIFY_MAX_FILE (U2P_APPL_MAX)   /* an APPL image can never exceed the slot */

int main(int argc, char **argv)
{
    FILE *f;
    long n;
    size_t got;
    uint32_t flen, hdrtab_len;
    unsigned char *buf;
    u2p_view v;
    u2p_result r;
    uint32_t i;

    if (argc != 2) { fprintf(stderr, "usage: verify_app <file.app>\n"); return 2; }
    f = fopen(argv[1], "rb");
    if (!f) { fprintf(stderr, "verify_app: cannot open %s\n", argv[1]); return 2; }
    if (fseek(f, 0, SEEK_END) != 0) { fprintf(stderr, "verify_app: seek failed\n"); fclose(f); return 2; }
    n = ftell(f);
    if (n < 0) { fprintf(stderr, "verify_app: ftell failed\n"); fclose(f); return 2; }
    if (fseek(f, 0, SEEK_SET) != 0) { fprintf(stderr, "verify_app: seek failed\n"); fclose(f); return 2; }
    if ((unsigned long)n == 0) { fprintf(stderr, "verify_app: %s is empty\n", argv[1]); fclose(f); return 1; }
    if ((unsigned long)n > VERIFY_MAX_FILE) {
        fprintf(stderr, "verify_app: %s is %ld bytes > APPL slot 0x%x\n", argv[1], n, VERIFY_MAX_FILE);
        fclose(f); return 1;
    }
    flen = (uint32_t)n;
    buf = (unsigned char *)malloc(flen);
    if (!buf) { fprintf(stderr, "verify_app: out of memory\n"); fclose(f); return 2; }
    got = fread(buf, 1, flen, f);
    fclose(f);
    if (got != flen) { fprintf(stderr, "verify_app: short read\n"); free(buf); return 2; }

    hdrtab_len = (flen < U2P_MAX_HDRTAB) ? flen : U2P_MAX_HDRTAB;
    r = u2p_parse_header(buf, hdrtab_len, &v);
    if (r != U2P_OK) { printf("%s: REJECT (%s)\n", argv[1], u2p_strerror(r)); free(buf); return 1; }
    r = u2p_check_scpu_policy(&v);
    if (r != U2P_OK) { printf("%s: REJECT (%s)\n", argv[1], u2p_strerror(r)); free(buf); return 1; }
    if (flen != v.total_size) {
        printf("%s: REJECT (file %u bytes != manifest total %u -- trailing/short)\n",
               argv[1], flen, v.total_size);
        free(buf); return 1;
    }
    r = u2p_check_payload_crcs(buf, flen, &v);
    if (r != U2P_OK) { printf("%s: REJECT (%s)\n", argv[1], u2p_strerror(r)); free(buf); return 1; }

    printf("%s: OK (%u bytes, entry 0x%08x, %u segments)\n", argv[1], flen, v.entry, v.seg_count);
    for (i = 0; i < v.seg_count; i++)
        printf("    seg %u: dest 0x%08x len %u crc 0x%08x off %u\n",
               i, v.segs[i].dest, v.segs[i].length, v.segs[i].crc32, v.segs[i].offset);
    free(buf);
    return 0;
}
