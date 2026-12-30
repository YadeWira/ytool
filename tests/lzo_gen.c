/* tests/lzo_gen.c — genera un stream lzo1x DETERMINISTA que el scanner de ytool
 * (PrecompLZO.GetLZO1XSI) detecta de forma fiable.
 *
 * Requisitos que satisface el stream producido (ver GetLZO1XSI):
 *   - primer word != 0           (PWord(InBuff)^ = 0 -> exit)
 *   - termina en $11 $00 $00     (end-marker lzo1x; BinarySearch lo localiza)
 *   - tamano comprimido > 256    (MinSize; si no, Result nunca se pone True)
 *
 * Usa lzo1x_999_compress de liblzo2 (la MISMA familia 999 que reproduce
 * LZOProcess via lzo1x_999_compress_level con busqueda de nivel l1..l9), de modo
 * que la reproduccion bit-exacta del re-encode es alcanzable.
 *
 * Build (cabeceras no requeridas; enlazamos contra liblzo2.so.2):
 *   gcc -O2 tests/lzo_gen.c -o tests/lzo_gen -l:liblzo2.so.2
 *
 * Uso:  tests/lzo_gen <raw_len> <salida.lzo>
 *       tests/lzo_gen <raw_len> <salida.lzo> blocks   (0.9.9ao: 16 bloques de los
 *       compresores rapidos lzo1x_1, _1_15, _1_11 y _1_12, cada uno tras una
 *       cabecera de 8 bytes: tamano original y comprimido)
 *       tests/lzo_gen <raw_len> <salida.lzo> mixed    (0.9.9ap: 12 bloques, uno de
 *       lzo1x_999 y otro de lzo1x_1, de datos en los que el 999 deja 40 veces
 *       menos: que lo que da uno no descarte los del otro)
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

typedef unsigned long lzo_uint;
extern int lzo1x_999_compress(const unsigned char *src, lzo_uint src_len,
                              unsigned char *dst, lzo_uint *dst_len, void *wrkmem);
typedef int (*comp_fn)(const unsigned char *, lzo_uint, unsigned char *, lzo_uint *, void *);
extern int lzo1x_1_compress(const unsigned char *, lzo_uint, unsigned char *, lzo_uint *, void *);
extern int lzo1x_1_15_compress(const unsigned char *, lzo_uint, unsigned char *, lzo_uint *, void *);
extern int lzo1x_1_11_compress(const unsigned char *, lzo_uint, unsigned char *, lzo_uint *, void *);
extern int lzo1x_1_12_compress(const unsigned char *, lzo_uint, unsigned char *, lzo_uint *, void *);
extern int lzo1x_decompress_safe(const unsigned char *src, lzo_uint src_len,
                                 unsigned char *dst, lzo_uint *dst_len, void *wrkmem);

/* LZO1X_999_MEM_COMPRESS = 14 * 16384 * sizeof(lzo_uint) ; holgado */
#define WRK (14 * 16384 * 8)

static uint64_t xs;
static unsigned char nb(void) { xs ^= xs << 13; xs ^= xs >> 7; xs ^= xs << 17; return (unsigned char)xs; }

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "uso: lzo_gen <raw_len> <salida.lzo>\n"); return 2; }
    int rawlen = atoi(argv[1]);
    if (rawlen < 1024) rawlen = 1024;  /* asegura comp > 256 */
    unsigned char *raw = malloc(rawlen);
    xs = 0xC0FFEEULL;  /* semilla fija -> determinista */
    /* texto semi-repetitivo: lzo encuentra matches pero el stream es de tamano util */
    const char *w[] = {"the ", "quick ", "brown ", "fox ", "jumps ", "lazy ", "dog ", "lorem "};
    int p = 0;
    while (p < rawlen) {
        const char *s = w[nb() & 7]; int l = strlen(s);
        if (p + l > rawlen) l = rawlen - p;
        memcpy(raw + p, s, l); p += l;
    }
    unsigned char *out = malloc((size_t)rawlen * 2 + 512);
    lzo_uint outlen = (lzo_uint)rawlen * 2 + 512;
    void *wrk = malloc(WRK);
    if (argc > 3 && !strcmp(argv[3], "mixed")) {
        FILE *b = fopen(argv[2], "wb"); if (!b) { perror("fopen"); return 1; }
        for (int i = 0; i < 12; i++) {
            unsigned char a[40];
            for (p = 0; p < 40; p++) a[p] = i * 4 + (nb() & 3);
            for (p = 0; p < rawlen; p++) raw[p] = a[p / 6 % 40];
            outlen = (lzo_uint)rawlen * 2 + 512;
            if ((i & 1 ? lzo1x_1_compress : lzo1x_999_compress)(raw, rawlen, out, &outlen, wrk) != 0) return 1;
            fwrite(out, 1, outlen, b);
        }
        fclose(b); return 0;
    }
    if (argc > 3) {
        comp_fn fns[4] = { lzo1x_1_compress, lzo1x_1_15_compress, lzo1x_1_11_compress, lzo1x_1_12_compress };
        FILE *b = fopen(argv[2], "wb"); if (!b) { perror("fopen"); return 1; }
        /* texto con ruido, para que las cuatro variantes den bytes distintos */
        for (p = 0; p < rawlen; p += 1 + nb() % 24) raw[p] = nb();
        int n = rawlen / 16;
        for (int i = 0; i < 16; i++) {
            outlen = (lzo_uint)rawlen * 2 + 512;
            if (fns[i & 3](raw + i * n, n, out, &outlen, wrk) != 0) return 1;
            uint32_t h[2] = { (uint32_t)n, (uint32_t)outlen };
            fwrite(h, 4, 2, b); fwrite(out, 1, outlen, b);
        }
        fclose(b); return 0;
    }
    if (lzo1x_999_compress(raw, rawlen, out, &outlen, wrk) != 0) { fprintf(stderr, "compress fail\n"); return 1; }
    /* aserciones del contrato del scanner */
    if (out[0] == 0 && out[1] == 0) { fprintf(stderr, "ERR: primer word = 0\n"); return 1; }
    if (!(out[outlen-3]==0x11 && out[outlen-2]==0x00 && out[outlen-1]==0x00)) { fprintf(stderr, "ERR: sin end-marker\n"); return 1; }
    if (outlen <= 256) { fprintf(stderr, "ERR: comp <= 256\n"); return 1; }
    FILE *f = fopen(argv[2], "wb"); if (!f) { perror("fopen"); return 1; }
    fwrite(out, 1, outlen, f); fclose(f);
    fprintf(stderr, "lzo_gen: raw=%d comp=%lu (first2=%02x%02x last3=%02x%02x%02x)\n",
            rawlen, outlen, out[0], out[1], out[outlen-3], out[outlen-2], out[outlen-1]);
    return 0;
}
