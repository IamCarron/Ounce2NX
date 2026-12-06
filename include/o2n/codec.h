#pragma once

/* Decompression and hashing used by the NSO loader. */

#include <stddef.h>
#include <stdint.h>

/* Decodes one raw LZ4 block. Returns the number of bytes written, or -1 if
 * the input is malformed or would overflow dst. */
long o2n_lz4_decompress(const uint8_t *src, size_t srclen, uint8_t *dst, size_t dstcap);

/* A SHA-256 state. On the console the streaming functions below run on the
   CPU's SHA-256 instructions through libnx's context, kept in `room`
   (codec.c); elsewhere they use the portable state. */
typedef struct {
    union {
        struct {
            uint32_t h[8];
            uint64_t total;
            uint8_t buf[64];
            size_t fill;
        };
        uint64_t room[16];
    };
} O2nSha256;

void o2n_sha256_init(O2nSha256 *c);
void o2n_sha256_update(O2nSha256 *c, const void *data, size_t len);
void o2n_sha256_final(O2nSha256 *c, uint8_t out[32]);
/* One-shot; uses the hardware SHA-256 on the console. */
void o2n_sha256(const void *data, size_t len, uint8_t out[32]);
