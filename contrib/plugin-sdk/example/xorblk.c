/* xorblk: the smallest useful ytool plugin, to start from.
 *
 * Its "format": the 4 bytes "XBK1", a 32-bit little-endian length N, then N
 * bytes XORed with a key byte (0x5A, or the one given with -mxorblk:k<n>).
 * ytool precomp -mxorblk keeps the plain bytes (which a final compressor
 * then packs well); decode XORs them back.
 *
 * Build:  contrib/plugin-sdk/build-example.sh  (Linux .so, and Windows .dll
 *         if mingw is there). Try:  ytool plugin-test xorblk.so sample.bin
 */
#include <stdlib.h>
#include <string.h>
#include "../ytool_plugin.h"

#define MAGIC "XBK1"
#define HEAD 8

static uint8_t Key = 0x5A;

static uint32_t rd32(const uint8_t *p) {
  return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24);
}

YT_EXPORT const char *YT_CALL PrecompCodec(int32_t Index) {
  return Index == 0 ? "xorblk" : NULL;
}

YT_EXPORT bool YT_CALL PrecompInit(const char *Command, int32_t Count, yt_funcs *Funcs) {
  (void)Count;
  /* an option: -mxorblk:k90 sets the key to 90 */
  yt_str k = Funcs->GetParam(Command, 0, "k");
  if (k.s[0]) {
    int v = atoi(k.s);
    if (v < 0 || v > 255)
      return false;          /* ytool says the plugin refused */
    Key = (uint8_t)v;
  }
  return true;
}

YT_EXPORT void YT_CALL PrecompScan1(int32_t Instance, void *Input, intptr_t Size, intptr_t SizeEx,
                                    yt_output Output, yt_add Add, yt_funcs *Funcs) {
  const uint8_t *in = Input;
  for (intptr_t pos = 0; pos + HEAD <= Size; pos++) {
    if (memcmp(in + pos, MAGIC, 4) != 0)
      continue;
    uint32_t n = rd32(in + pos + 4);
    if (n == 0 || n > 0x7FFFFFFF - HEAD || pos + HEAD + (intptr_t)n > SizeEx)
      continue;
    uint8_t *buf = Funcs->Allocator(Instance, (int32_t)n);
    for (uint32_t i = 0; i < n; i++)
      buf[i] = in[pos + HEAD + i] ^ Key;
    Output(Instance, buf, (int32_t)n);           /* the decoded bytes */
    yt_strinfo1 si = { pos, (int32_t)(HEAD + n), (int32_t)n, 0, Key };
    Add(Instance, &si, "xorblk", NULL);          /* and where they came from */
    Funcs->LogScan1("xorblk", pos, si.OldSize, si.NewSize);
    pos += HEAD + n - 1;
  }
}

/* encode NewSize plain bytes as the original stream; returns its buffer */
static uint8_t *encode(int32_t Instance, const uint8_t *plain, int32_t n, uint8_t key, yt_funcs *Funcs) {
  uint8_t *out = Funcs->Allocator(Instance, HEAD + n);
  memcpy(out, MAGIC, 4);
  out[4] = n & 0xFF; out[5] = (n >> 8) & 0xFF; out[6] = (n >> 16) & 0xFF; out[7] = (uint32_t)n >> 24;
  for (int32_t i = 0; i < n; i++)
    out[HEAD + i] = plain[i] ^ key;
  return out;
}

YT_EXPORT bool YT_CALL PrecompProcess(int32_t Instance, void *OldInput, void *NewInput,
                                      yt_strinfo2 *StreamInfo, yt_output Output, yt_funcs *Funcs) {
  (void)Output;
  if (StreamInfo->OldSize != HEAD + StreamInfo->NewSize)
    return false;
  /* the key travels in Option, so decode does not depend on -m */
  uint8_t *re = encode(Instance, NewInput, StreamInfo->NewSize, (uint8_t)StreamInfo->Option, Funcs);
  bool same = memcmp(re, OldInput, StreamInfo->OldSize) == 0;
  Funcs->LogProcess("xorblk", "", StreamInfo->OldSize, StreamInfo->NewSize, 0, same);
  return same;
}

YT_EXPORT bool YT_CALL PrecompRestore(int32_t Instance, void *Input, void *InputExt,
                                      yt_strinfo3 StreamInfo, yt_output Output, yt_funcs *Funcs) {
  (void)InputExt;
  if (StreamInfo.OldSize != HEAD + StreamInfo.NewSize)
    return false;
  uint8_t *re = encode(Instance, Input, StreamInfo.NewSize, (uint8_t)StreamInfo.Option, Funcs);
  Output(Instance, re, StreamInfo.OldSize);
  Funcs->LogRestore("xorblk", "", StreamInfo.OldSize, StreamInfo.NewSize, 0, true);
  return true;
}
