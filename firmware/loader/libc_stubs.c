/*
 * libc_stubs.c -- the handful of freestanding libc routines the shared code needs on
 * the bare-metal Nios build (-nostdlib). u2p_manifest.c uses memcpy/memset; the compiler
 * may also emit them for struct copy/zero. Built with -fno-builtin so these plain loops
 * are not turned back into calls to themselves.
 */
#include <stddef.h>

void *memcpy(void *dst, const void *src, size_t n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    while (n--)
        *d++ = *s++;
    return dst;
}

void *memset(void *dst, int c, size_t n)
{
    unsigned char *d = (unsigned char *)dst;
    while (n--)
        *d++ = (unsigned char)c;
    return dst;
}
