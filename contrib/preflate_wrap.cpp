// Wrapper C que expone decode/reencode con la firma que espera el plugin
// preflate_dll de ytool (imports/PreflateDLL.pas), puenteando a la API de
// vectores de preflate upstream.
#include <vector>
#include <cstring>
#include <cstdint>
#include "preflate_decoder.h"
#include "preflate_reencoder.h"

#define EXPORT extern "C" __attribute__((visibility("default")))

// decode: deflate (src) -> dst1 = datos crudos, dst2 = info de reconstruccion.
// *dst1Capacity / *dst2Capacity entran como capacidad y salen como tamano real.
EXPORT bool decode(const void* src, int srcSize, void* dst1, int* dst1Capacity,
                   void* dst2, int* dst2Capacity) try {
  if (srcSize < 0) return false;
  std::vector<unsigned char> deflate_raw(
      (const unsigned char*)src, (const unsigned char*)src + srcSize);
  std::vector<unsigned char> unpacked, diff;
  // 0.9.9j: 1 MB meta blocks (what xtool passed, P_HIFSIZE). With the default
  // (INT32_MAX) a stream was one meta block and preflate ran it on one thread,
  // ~2 MB/s: a 22 MB zip entry took 12 s both ways. Meta blocks are what
  // preflate's task pool spreads over threads, here and in reencode (which
  // follows whatever the diff says, so older .ytp files decode as before).
  // wonky.zip: precomp 13.3 -> 3.0 s, decode 12.2 -> 1.8 s, +119 bytes.
  if (!preflate_decode(unpacked, diff, deflate_raw, (size_t)1 << 20)) return false;
  if ((int)unpacked.size() > *dst1Capacity) return false;
  if ((int)diff.size() > *dst2Capacity) return false;
  if (!unpacked.empty()) memcpy(dst1, unpacked.data(), unpacked.size());
  if (!diff.empty()) memcpy(dst2, diff.data(), diff.size());
  *dst1Capacity = (int)unpacked.size();
  *dst2Capacity = (int)diff.size();
  return true;
} catch (...) {   // 0.9.9am: no memory; it ended ytool (exit code 134)
  return false;
}

// reencode: src1 = datos crudos, src2 = info de reconstruccion -> dst = deflate
// original (reconstruccion bit-exacta). *dstCapacity entra capacidad, sale tamano.
EXPORT bool reencode(const void* src1, int src1Size, const void* src2,
                     int src2Size, void* dst, int* dstCapacity) try {
  if (src1Size < 0 || src2Size < 0) return false;
  std::vector<unsigned char> unpacked(
      (const unsigned char*)src1, (const unsigned char*)src1 + src1Size);
  std::vector<unsigned char> diff(
      (const unsigned char*)src2, (const unsigned char*)src2 + src2Size);
  std::vector<unsigned char> deflate_raw;
  if (!preflate_reencode(deflate_raw, diff, unpacked)) return false;
  if ((int)deflate_raw.size() > *dstCapacity) return false;
  if (!deflate_raw.empty()) memcpy(dst, deflate_raw.data(), deflate_raw.size());
  *dstCapacity = (int)deflate_raw.size();
  return true;
} catch (...) {
  return false;
}

// shutdown_pool: stops and joins preflate's worker threads (0.9.9j). ytool
// calls it before unloading the library: on Windows, joining them later, in
// DLL_PROCESS_DETACH, deadlocks on the loader lock (contrib/patch_preflate.py).
#include "support/task_pool.h"
EXPORT void shutdown_pool(void) {
  globalTaskPool.shutdown();
}
