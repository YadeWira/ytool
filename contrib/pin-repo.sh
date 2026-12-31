# Helper compartido: deja un checkout EXACTAMENTE en la revision pedida.
#
# Se sourcea desde los build-*.sh:
#   . "$(dirname "$0")/pin-repo.sh"
#   pin_repo https://github.com/lz4/lz4 "$CSRC/lz4" "$LZ4_REF"
#
# Existe porque el patron `[ -d "$dir" ] || git clone --branch <ver>` deja el
# pin como texto muerto: si el directorio ya existe a otra version, el clone
# se saltea en silencio y el build usa lo que hubiera ahi.
#
# Eso no es hipotetico. El liblz4.dll publicado en v0.9.8 se construyo desde
# lz4 1.10.0 aunque el script pedia v1.9.4, porque build-native-linux.sh
# clonaba antes al mismo $CSRC/lz4 sin --branch y ganaba la carrera. La misma
# guarda dejo contrib/.csrc/packJPG clavado en v5.0d cuando el pin ya decia
# v5.0f, y hubo que borrarlo a mano.
#
# Ese skew importa: entre lz4 1.9.4 y 1.10.0, LZ4HC_CLEVEL_MIN paso de 3 a 2
# (lib/lz4hc.h:47), asi que el nivel 2 -- el primer candidato que prueba la
# busqueda de nivel de PrecompLZ4 -- es un algoritmo distinto en cada version.
# Medido: bloques de largo identico y bytes distintos, que pasan el gate de
# tamano de PrecompLZ4.pas:599 y se escriben mal sin excepcion.
#
# Preferir un SHA sobre un tag: un tag se puede mover, un SHA no.

pin_repo() {
  pr_url="$1"; pr_dir="$2"; pr_ref="$3"
  pr_name="$(basename "$pr_dir")"

  if [ -d "$pr_dir/.git" ]; then
    pr_have="$(git -C "$pr_dir" rev-parse HEAD 2>/dev/null || echo none)"
    pr_want="$(git -C "$pr_dir" rev-parse --verify -q "${pr_ref}^{commit}" 2>/dev/null || echo none)"
    if [ "$pr_have" != none ] && [ "$pr_have" = "$pr_want" ]; then
      echo "   pin OK: $pr_name @ $pr_ref"
      return 0
    fi
    echo "   pin: $pr_name esta en ${pr_have} pero se pidio $pr_ref -- corrigiendo"
    git -C "$pr_dir" remote set-url origin "$pr_url" 2>/dev/null \
      || git -C "$pr_dir" remote add origin "$pr_url"
  else
    echo "   pin: clonando $pr_name @ $pr_ref"
    rm -rf "$pr_dir"
    mkdir -p "$pr_dir"
    git -C "$pr_dir" init -q .
    git -C "$pr_dir" remote add origin "$pr_url"
  fi

  # GitHub acepta fetch de un SHA suelto; si el servidor no lo permite,
  # caer al tag y despues a un fetch completo.
  git -C "$pr_dir" fetch -q --depth 1 origin "$pr_ref" 2>/dev/null \
    || git -C "$pr_dir" fetch -q --depth 1 origin "refs/tags/$pr_ref:refs/tags/$pr_ref" 2>/dev/null \
    || git -C "$pr_dir" fetch -q origin
  git -C "$pr_dir" checkout -q --detach FETCH_HEAD 2>/dev/null \
    || git -C "$pr_dir" checkout -q --detach "$pr_ref"

  pr_got="$(git -C "$pr_dir" rev-parse HEAD)"

  # Si el ref pedido era un SHA, verificar que efectivamente quedamos ahi.
  # Sin esto un fallback silencioso volveria a dejar el pin como sugerencia.
  case "$pr_ref" in
    *[!0-9a-f]*) : ;;                      # no es hex puro -> era un tag
    ???????*)
      case "$pr_got" in
        "$pr_ref"*) : ;;
        *) echo "   ERROR: $pr_name quedo en $pr_got, se pidio $pr_ref" >&2
           return 1 ;;
      esac ;;
  esac

  # Si el repo trae submodulos, sincronizarlos al commit pedido. No-op cuando
  # no hay .gitmodules, que es el caso de todos los deps de hoy -- brunsli se
  # clonaba con --recursive pero no declara ninguno.
  if [ -f "$pr_dir/.gitmodules" ]; then
    git -C "$pr_dir" submodule update --init --recursive --depth 1 >/dev/null 2>&1 \
      || echo "   aviso: submodulos de $pr_name no se pudieron sincronizar" >&2
  fi

  echo "   pin: $pr_name @ $pr_got"
}

# lz4_lib32 <lz4 checkout> <out dir>: a copy of lz4's lib/ for a 32-bit
# build whose fast mode writes the same bytes as a 64-bit one. lz4.c picks
# its match finder's hash by register size (LZ4_hash5 on 64-bit, LZ4_hash4
# on 32-bit), so a 32-bit lz4 does not reproduce a fast-mode stream a 64-bit
# lz4 wrote, and a .ytp made on x64 holding one failed to decode on x86.
# reg_t becomes 64 bits everywhere, as lz4 already does for the x32 ABI.
# And the hash table of blocks over 64 KB holds 32-bit offsets (byU32), not
# pointers (byPtr), as on 64-bit: until 0.9.9aq 1.11.1 kept byPtr, and an x64
# .ytp with such fast-mode blocks or frames could stop with an error on 32-bit
# (0.9.9ar). 64-bit builds are unchanged by either.
lz4_lib32() {
  local src="$1/lib" out="$2"
  rm -rf "$out" && mkdir -p "$out" && cp "$src"/*.c "$src"/*.h "$out"/ || return 1
  sed -i 's|^#if defined(__x86_64__)$|#if 1  /* ytool: 64-bit reg_t on 32-bit too (lz4_lib32 in contrib/pin-repo.sh) */|' "$out/lz4.c"
  grep -q 'ytool: 64-bit reg_t' "$out/lz4.c" || { echo "   lz4_lib32: the reg_t line moved; check lz4.c" >&2; return 1; }
  # 1.11 and later: one place. 1.10.0: five, in build_lz4_legacy. 1.7.5: only
  # its lz4hc is used, which has no such table.
  if grep -q 'tableType_t LZ4_largeInputTableType' "$out/lz4.c"; then
    sed -i 's|return ((sizeof(void\*)==4) && ((uptrval)src|return (0 \&\& ((uptrval)src|' "$out/lz4.c"
    [ "$(grep -c 'return (0 && ((uptrval)src' "$out/lz4.c")" = 1 ] || { echo "   lz4_lib32: the byPtr line moved; check lz4.c" >&2; return 1; }
  fi
}


# build_lz4_legacy <cc> <objcopy> <outdir> <suffix> <lib32:0|1> [flags...]:
# older lz4 compressors that -mlz4/-mlz4hc/-munity try after the current
# one (0.9.9m). lz4 1.11 changed the fast compressor: what 1.7.5 to 1.10.0
# wrote at acceleration 1 (the same bytes in all of them, measured) does not
# come out of 1.11.1, and that is what most lz4 data was made with (TUNIC's
# Unity bundle: 0 of its blocks with 1.11.1, all with 1.10.0). And lz4hc's
# levels 9-10 changed in 1.8.0 and 1.8.3: a Unity 2019 bundle rebuilds 66 of
# 67 blocks with 1.7.5's level 10, 30 with 1.8.3 and later. 1.11 changed
# lz4hc's levels 1-2 and 10-12 too (0.9.9ap): what 1.8.2 to 1.10.0 write at 12
# (Unity 2022's bundles) comes out of 1.10.0's; 3-9 are the same in both.
# 1.12 changed lz4hc's levels 9-10, frames of those levels included (0.9.9ar):
# 1.12.0's are tried too. Its decoders are also the ones ytool uses, for their
# fixes; what compresses stays 1.11.1's, or earlier .ytp files would not decode.
# Each is one translation unit, the lz4 source plus a wrapper, and objcopy
# keeps only the wrapper global, so the two lz4 copies do not clash with
# lz4delphi's. lib32=1: the 64-bit reg_t patch (lz4_lib32), as for the main
# 32-bit lz4. $CSRC must be set.
LZ4_112_REF="36f36d0f3e59668936da3d2b3a48e85cd1613062"   # v1.12.0
LZ4_110_REF="ebb370ca83af193212df4dcbadcc5d87bc0de2f0"   # v1.10.0
LZ4_175_REF="7bb64ff2b69a9f8367de9ab483cdadf42b4c1b65"   # v1.7.5
build_lz4_legacy() {
  local cc="$1" objcopy="$2" out="$3" sfx="$4" lib32="$5"; shift 5
  local v ref src inc sym sym2 syms keep
  for v in 112 110 175; do
    case $v in 112) ref="$LZ4_112_REF" ;; 110) ref="$LZ4_110_REF" ;; *) ref="$LZ4_175_REF" ;; esac
    src="$CSRC/lz4-$v"
    pin_repo https://github.com/lz4/lz4 "$src" "$ref" || return 1
    inc="$src/lib"
    if [ "$lib32" = 1 ]; then
      lz4_lib32 "$src" "$src-lib32" || return 1; inc="$src-lib32"
      # 1.10.0 also indexes its hash table by pointer (byPtr) on 32-bit,
      # which finds other matches in a block's first 64 KB than 64-bit's
      # byU32 (603 of 2072 TUNIC blocks differed): byU32 there too.
      if [ $v = 110 ]; then
        sed -i 's|((sizeof(void\*)==4) \&\& ((uptrval)|(0 \&\& ((uptrval)|' "$inc/lz4.c"
        [ "$(grep -c '(0 && ((uptrval)' "$inc/lz4.c")" = 5 ] || { echo "   build_lz4_legacy: the byPtr lines moved; check lz4.c" >&2; return 1; }
      fi
    fi
    if [ $v = 112 ]; then
      syms="compress_HC compressFrame decompress_safe createDecompressionContext freeDecompressionContext decompress getFrameInfo"
      syms="$(printf 'ytool_lz4v112_%s ' $syms)"
      cat > "$CSRC/lz4v112.c" <<'C112'
#include "lz4.c"
#include "lz4hc.c"
#include "lz4frame.c"
#include "xxhash.c"
int ytool_lz4v112_compress_HC(const char *s, char *d, int n, int cap, int lvl)
{ return LZ4_compress_HC(s, d, n, cap, lvl); }
size_t ytool_lz4v112_compressFrame(void *d, size_t cap, const void *s, size_t n, const LZ4F_preferences_t *p)
{ return LZ4F_compressFrame(d, cap, s, n, p); }
int ytool_lz4v112_decompress_safe(const char *s, char *d, int n, int cap)
{ return LZ4_decompress_safe(s, d, n, cap); }
size_t ytool_lz4v112_createDecompressionContext(LZ4F_dctx **c, unsigned v)
{ return LZ4F_createDecompressionContext(c, v); }
size_t ytool_lz4v112_freeDecompressionContext(LZ4F_dctx *c)
{ return LZ4F_freeDecompressionContext(c); }
size_t ytool_lz4v112_decompress(LZ4F_dctx *c, void *d, size_t *dn, const void *s, size_t *sn, const LZ4F_decompressOptions_t *o)
{ return LZ4F_decompress(c, d, dn, s, sn, o); }
size_t ytool_lz4v112_getFrameInfo(LZ4F_dctx *c, LZ4F_frameInfo_t *i, const void *s, size_t *sn)
{ return LZ4F_getFrameInfo(c, i, s, sn); }
C112
    elif [ $v = 110 ]; then
      # and its frames (0.9.9as): what the lz4 program of 1.7.5 to 1.10.0 writes
      sym=ytool_lz4v110_compress_fast; sym2=ytool_lz4v110_compress_HC
      printf '#include "lz4.c"\n#include "lz4hc.c"\n#include "lz4frame.c"\n#include "xxhash.c"\nsize_t ytool_lz4v110_compressFrame(void *d, size_t cap, const void *s, size_t n, const LZ4F_preferences_t *p)\n{ return LZ4F_compressFrame(d, cap, s, n, p); }\nint %s(const char *s, char *d, int n, int cap, int acc)\n{ return LZ4_compress_fast(s, d, n, cap, acc); }\nint %s(const char *s, char *d, int n, int cap, int lvl)\n{ return LZ4_compress_HC(s, d, n, cap, lvl); }\n' "$sym" "$sym2" > "$CSRC/lz4v$v.c"; syms="$sym $sym2 ytool_lz4v110_compressFrame"
    else
      sym=ytool_lz4v175_compress_HC; syms=$sym
      printf '#include "lz4hc.c"\nint %s(const char *s, char *d, int n, int cap, int lvl)\n{ return LZ4_compress_HC(s, d, n, cap, lvl); }\n' "$sym" > "$CSRC/lz4v$v.c"
    fi
    echo "==> lz4v$v.$sfx.o"
    "$cc" "$@" -c -O2 -I "$inc" -o "$out/lz4v$v.$sfx.o" "$CSRC/lz4v$v.c" || return 1
    # -w and the thunk pattern: gcc -m32 -fPIC's __x86.get_pc_thunk.* are
    # COMDAT globals that the linker drops if they turn local.
    keep=(); for sym in $syms; do keep+=(--keep-global-symbol="$sym" --keep-global-symbol="_$sym"); done
    "$objcopy" -w "${keep[@]}" \
      --keep-global-symbol='__x86.get_pc_thunk.*' "$out/lz4v$v.$sfx.o" || return 1
  done
}

# build_libdeflate <out> <cc> [flags...]: libdeflate (github.com/ebiggers/
# libdeflate, MIT) as a shared library, for -mlibdeflate. Pinned: its own
# documentation says each version writes other bytes at the same level, so a
# .ytp restores only with the version that made it. v1.27 (0.9.9g) writes
# what v1.26 wrote (its changelog says so; measured, 21 files x levels 0-12),
# the same bytes on x86 and x86-64. $CSRC must be set.
LIBDEFLATE_REF="d168ceba9e89e6db03f463dfb0b05e1cf5dd2cf3"   # v1.27
build_libdeflate() {
  local out="$1" cc="$2"; shift 2
  echo "==> libdeflate ($(basename "$out"))"
  pin_repo https://github.com/ebiggers/libdeflate "$CSRC/libdeflate" "$LIBDEFLATE_REF" || return 1
  ( cd "$CSRC/libdeflate" && "$cc" "$@" -shared -O2 -fvisibility=hidden -I. \
      lib/utils.c lib/deflate_compress.c lib/deflate_decompress.c lib/adler32.c \
      lib/crc32.c lib/zlib_compress.c lib/zlib_decompress.c lib/gzip_compress.c \
      lib/gzip_decompress.c lib/x86/cpu_features.c -o "$out" ) \
    && echo "   OK -> $(basename "$out")" || { echo "   (libdeflate fallo)"; return 1; }
}

# build_lzlib <out> <cc> [flags...]: lzlib (nongnu.org/lzip/lzlib.html,
# 2-clause BSD) as a shared library, for -mlzip. A release tarball (lzlib has
# no public git), checked against its SHA-256. lzlib 1.16 rebuilds byte for
# byte what lzip 1.22, 1.24 and 1.26 write at every level, on x86 and x86-64
# (measured). $CSRC must be set.
LZLIB_VER="1.16"
LZLIB_SHA256="203228de911780309dad6813e51541d7ea89469784f01cb661edba080ff1b038"
# fetch_lzlib: the checked tarball unpacked in $CSRC/lzlib-$LZLIB_VER
fetch_lzlib() {
  local tgz="$CSRC/lzlib-$LZLIB_VER.tar.gz" dir="$CSRC/lzlib-$LZLIB_VER"
  if ! echo "$LZLIB_SHA256  $tgz" | sha256sum -c --status 2>/dev/null; then
    curl -sL -o "$tgz" "https://download.savannah.gnu.org/releases/lzip/lzlib/lzlib-$LZLIB_VER.tar.gz"
    echo "$LZLIB_SHA256  $tgz" | sha256sum -c --status \
      || { rm -f "$tgz"; echo "   (lzlib: descarga fallida o SHA-256 distinto)"; return 1; }
  fi
  [ -d "$dir" ] || tar xzf "$tgz" -C "$CSRC" || return 1
}
build_lzlib() {
  local out="$1" cc="$2"; shift 2
  local dir="$CSRC/lzlib-$LZLIB_VER"
  echo "==> lzlib ($(basename "$out"))"
  fetch_lzlib || return 1
  ( cd "$dir" && "$cc" "$@" -shared -O2 lzlib.c -o "$out" ) \
    && echo "   OK -> $(basename "$out")" || { echo "   (lzlib fallo)"; return 1; }
}

# build_zstd16 <out.o> <cc> <nm> <objcopy> [cflags...]: zstd 1.6.0 (the
# version -mzstd uses, shipped as libzstd until 0.9.9f) as ONE object for
# linking into ytool: the single-file amalgamation (zstd's own
# build/single_file_libs/combine.sh) without dictBuilder, which ytool does not
# use and which pulls in fprintf/clock/qsort_r. Every global symbol gets a
# "z16_" prefix (objcopy --redefine-syms): ytool already links zstd 1.5.2
# (ZSTD4Delphi) under the plain names. ZSTD_MULTITHREAD stays on (zstd-in.c
# sets it), as in the shipped libzstd: the zstd CLI writes with one worker by
# default, and those frames are only reproduced with workers. $CSRC set.
ZSTD_LIB_REF="916e8e70b33317d469a41ee837e47317807815c8"   # v1.6.0
build_zstd16() {
  local out="$1" cc="$2" nm="$3" objcopy="$4"; shift 4
  pin_repo https://github.com/facebook/zstd "$CSRC/zstd-lib" "$ZSTD_LIB_REF" || return 1
  local sf="$CSRC/zstd-lib/build/single_file_libs"
  if [ ! -f "$sf/zstd-ytool.c" ]; then
    grep -v "dictBuilder/" "$sf/zstd-in.c" > "$sf/zstd-ytool-in.c"
    ( cd "$sf" && ./combine.sh -r ../../lib -x legacy/zstd_legacy.h -o zstd-ytool.c zstd-ytool-in.c >/dev/null ) || return 1
  fi
  local tmp="$out.tmp.o" map="$out.syms"
  "$cc" -c -O2 -DNDEBUG "$@" "$sf/zstd-ytool.c" -o "$tmp" || return 1
  # defined globals only (undefined ones are libc/OS); COFF i386 names carry
  # a leading underscore, kept in front of the prefix
  "$nm" "$tmp" | awk '$2 ~ /^[TDBRVWS]$/ {print $3}' | sort -u | \
    awk '{ if (substr($1,1,1)=="_" && ENVIRON["ZPFX_US"]=="1") print $1" _z16"$1; else print $1" z16_"$1 }' > "$map"
  "$objcopy" --redefine-syms="$map" "$tmp" "$out" || return 1
  rm -f "$tmp" "$map"
}

# prefix_globals <prefix> <nm> <objcopy> <obj...>: gives every global symbol
# DEFINED in these objects a prefix, in all of them with one map (so their
# references to each other still meet), leaving undefined ones (libc/OS)
# alone. ZPFX_US=1: COFF i386, whose names carry a leading underscore, kept
# in front of the prefix.
prefix_globals() {
  local pfx="$1" nm="$2" objcopy="$3"; shift 3
  local map; map="$(mktemp)"
  "$nm" "$@" 2>/dev/null | awk '$2 ~ /^[TDBRVWS]$/ {print $3}' | sort -u | \
    awk -v p="$pfx" '{ if (substr($1,1,1)=="_" && ENVIRON["ZPFX_US"]=="1") print $1" _"p substr($1,2); else print $1" "p$1 }' > "$map"
  local o
  for o in "$@"; do "$objcopy" --redefine-syms="$map" "$o" || { rm -f "$map"; return 1; }; done
  rm -f "$map"
}

# build_flzma2 <outdir> <tag> <cc> <nm> <objcopy> <ld|-> <asm: none|sysv|ms> [cflags...]
# fast-lzma2 1.2.1 (the -l# final stage; shipped as libfast-lzma2 until
# 0.9.9f) for linking into ytool, every global prefixed yfl2_ (its xxhash.c
# would meet xxHash's own names). One object per source: two of them include
# radix_engine.h, so they do not build as one unit. With an ld, they are
# merged into <outdir>/flzma2.<tag>.o; without ("-", mingw: ld -r breaks
# relocations there) each stays <outdir>/flzma2_<name>.<tag>.o. asm: the
# x86-64 LZMA decoder of its Makefile (sysv or ms calling convention).
FLZMA2_REF="99ae5d53cf7191366b79e32458986b8ad766fec8"   # fast-lzma2-v1.2.1
build_flzma2() {
  local outdir="$1" tag="$2" cc="$3" nm="$4" objcopy="$5" ld="$6" asm="$7"; shift 7
  pin_repo https://github.com/YadeWira/ultra-fast-lzma2 "$CSRC/ultra-fast-lzma2" "$FLZMA2_REF" || return 1
  local src tmp; tmp="$(mktemp -d)"
  # a copy, with the fix of an endless loop (0.9.9an)
  src="$tmp/src"; cp -r "$CSRC/ultra-fast-lzma2/fast-lzma2" "$src" || return 1
  python3 "$(dirname "${BASH_SOURCE[0]}")/patch_flzma2.py" "$src" || { rm -rf "$tmp"; return 1; }
  local opt="" f objs=()
  case "$asm" in
    sysv) "$cc" -c -DMS_x64_CALL=0 "$src/lzma_dec_x86_64.S" -o "$tmp/lzma_dec_x86_64.o" || return 1
          opt="-DLZMA2_DEC_OPT"; objs+=("$tmp/lzma_dec_x86_64.o") ;;
    ms)   "$cc" -c -DMS_x64_CALL=1 "$src/lzma_dec_x86_64.S" -o "$tmp/lzma_dec_x86_64.o" || return 1
          opt="-DLZMA2_DEC_OPT"; objs+=("$tmp/lzma_dec_x86_64.o") ;;
  esac
  # util.c is its command-line tool's (files, folders, printf); the library
  # only takes UTIL_countPhysicalCores from it, for a thread count of 0, which
  # ytool never asks for (FLZMA2DLL creates the Mt streams only with > 1).
  printf '%s\n' '/* ytool: stands in for fast-lzma2 util.c (contrib/pin-repo.sh) */' \
    'unsigned UTIL_countPhysicalCores(void) { return 1; }' > "$tmp/util.c"
  # printf: only in radix_engine.h's integrity checks (debug output); off,
  # so that mingw's stdio does not come along. stdio.h first, so its own
  # declaration of printf is not hit by the macro.
  printf '%s\n' '#include <stdio.h>' '#define printf(...) ((void)0)' > "$tmp/noprintf.h"
  for f in "$src"/*.c; do
    [ "$(basename "$f")" = util.c ] && f="$tmp/util.c"
    "$cc" -c -O2 -DNDEBUG $opt -include "$tmp/noprintf.h" "$@" -I "$src" "$f" -o "$tmp/$(basename "$f" .c).o" || { rm -rf "$tmp"; return 1; }
    objs+=("$tmp/$(basename "$f" .c).o")
  done
  pack_objs "$outdir" flzma2 "$tag" yfl2_ "$nm" "$objcopy" "$ld" "${objs[@]}" || { rm -rf "$tmp"; return 1; }
  rm -rf "$tmp"
}

# pack_objs <outdir> <name> <tag> <prefix> <nm> <objcopy> <ld|-> <obj...>:
# prefixes the globals the objects define (prefix_globals), then with an ld
# merges them into <outdir>/<name>.<tag>.o; without ("-", mingw: ld -r breaks
# relocations there) copies each to <outdir>/<name>_<obj>.<tag>.o and writes
# <outdir>/<name>.<tag>.inc, the {$L} list the Pascal unit includes.
pack_objs() {
  local outdir="$1" name="$2" tag="$3" pfx="$4" nm="$5" objcopy="$6" ld="$7"; shift 7
  prefix_globals "$pfx" "$nm" "$objcopy" "$@" || return 1
  find "$outdir" -maxdepth 1 \( -name "$name.$tag.o" -o -name "${name}_*.$tag.o" \) -delete
  local f
  if [ "$ld" != "-" ]; then
    "$ld" ${LDEMU:-} -r "$@" -o "$outdir/$name.$tag.o" || return 1
  else
    echo "// generated by contrib/pin-repo.sh pack_objs" > "$outdir/$name.$tag.inc"
    for f in "$@"; do
      cp "$f" "$outdir/${name}_$(basename "$f" .o).$tag.o"
      echo "{\$L ${name}_$(basename "$f" .o).$tag.o}" >> "$outdir/$name.$tag.inc"
    done
  fi
}

# build_flac / build_wavpack <outdir> <tag> <toolchain|-> <nm> <objcopy> <ld|-> <cflags> [cmake args...]
# libFLAC and WavPack (-mflac, -mwavpack) for linking into ytool (0.9.9g; the
# plugin build, YTOOL_PLUGINS, still loads them as libraries). From the pins
# and with the cmake options of the shared libraries shipped until then
# (build-plugins-*.sh), but static: the objects of the .a, every global
# prefixed (yflac_, ywv_; WavPack's are names like bitset and get_word), then
# pack_objs. <toolchain>: the mingw cmake toolchain file, "-" for the host.
FLAC_REF="b430c3a58b64b70642ab5c72c36084dd4083d165"
WAVPACK_REF="0a3e393c57cb835e24f47366894a045b84f02611"
_build_cmake_static() {
  local name="$1" pfx="$2" src="$3" lib="$4" target="$5"; shift 5
  local outdir="$1" tag="$2" tc="$3" nm="$4" objcopy="$5" ld="$6" cflags="$7"; shift 7
  local b; b="$(mktemp -d)"
  local tcarg=(); [ "$tc" != "-" ] && tcarg=(-DCMAKE_TOOLCHAIN_FILE="$tc")
  ( cd "$b" && cmake "${tcarg[@]}" -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS="$cflags" \
      -DBUILD_SHARED_LIBS=OFF "$@" "$src" >"$b/cmake.log" 2>&1 && \
    make -j"${JOBS:-4}" $target >"$b/make.log" 2>&1 ) || { echo "   ($name: cmake/make fallo, $b)"; return 1; }
  local a; a="$(find "$b" -name "$lib" | head -1)"
  [ -n "$a" ] || { echo "   ($name: no hay $lib)"; return 1; }
  mkdir -p "$b/objs"; ( cd "$b/objs" && ar x "$a" ) || return 1
  # cmake names them x.c.o (x.c.obj with mingw): x.o. Not the DLL's version
  # resource (version.rc.res): a library built in has none of its own.
  local o; for o in "$b"/objs/*; do
    case "$o" in *.rc.*) rm -f "$o"; continue ;; esac
    mv "$o" "$b/objs/$(basename "$o" | sed 's/\.c\.obj$//; s/\.c\.o$//').o"
  done
  pack_objs "$outdir" "$name" "$tag" "$pfx" "$nm" "$objcopy" "$ld" "$b"/objs/*.o || return 1
  rm -rf "$b"
}
build_flac() {
  pin_repo https://github.com/xiph/flac "$CSRC/flac" "$FLAC_REF" || return 1
  _build_cmake_static flac yflac_ "$CSRC/flac" libFLAC.a FLAC "$@" \
    -DBUILD_CXXLIBS=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF \
    -DBUILD_DOCS=OFF -DWITH_OGG=OFF -DINSTALL_MANPAGES=OFF -DINSTALL_PKGCONFIG_MODULES=OFF \
    -DINSTALL_CMAKE_CONFIG_MODULE=OFF -DENABLE_MULTITHREADING=OFF
}
build_wavpack() {
  pin_repo https://github.com/dbry/WavPack "$CSRC/wavpack" "$WAVPACK_REF" || return 1
  _build_cmake_static wavpack ywv_ "$CSRC/wavpack" libwavpack.a "" "$@" \
    -DWAVPACK_BUILD_PROGRAMS=OFF -DBUILD_TESTING=OFF -DWAVPACK_INSTALL_DOCS=OFF \
    -DWAVPACK_ENABLE_THREADS=OFF
}

# mingw_toolchain <file> <triple> <processor>: the cmake toolchain file for a
# mingw-w64 cross build (the same as build-plugins-windows*.sh write).
mingw_toolchain() {
  cat > "$1" <<TC
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR $3)
set(CMAKE_C_COMPILER $2-gcc)
set(CMAKE_CXX_COMPILER $2-g++)
set(CMAKE_RC_COMPILER $2-windres)
set(CMAKE_FIND_ROOT_PATH /usr/$2)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
TC
}

# fetch_zpaqstd <platform> <dest library> <dest folder for its licences> [nobzip3]
# libzpaqstd (zpaq-std's compressor as a library, MIT; its codecs' licences
# in THIRD-PARTY-LICENSES.txt), ytool's -zsp final compressor (0.9.9g): the
# released build, checked against the SHA-256 of its release's SHA256SUMS.
# platform: linux-x64 linux-x86 windows-x64 windows-x86. Its LICENSE and
# THIRD-PARTY-LICENSES go next to it as zpaqstd-LICENSE.txt and
# zpaqstd-THIRD-PARTY-LICENSES.txt. $CSRC set.
# nobzip3: the build without bzip3 (LGPL), the one ytool's full build carries
# inside (build-embedded.sh); the normal one goes next to ytool-plugins. Same
# -zsp archives either way: each decodes the other's (measured, 2.20.0 and
# 2.21.0). 2.21.0's -zsp archives are the same bytes as 2.20.0's (-t1), and
# each version decodes the other's, Linux and Windows, x64 and x86. Same for
# 2.22.0 against 2.21.0 (Linux, Windows 10 and 7; full and -plugins builds).
# 2.22.1 adds -progress (the final stage's bar, 0.9.9m); without it the same
# bytes and API as 2.22.0.
# 2.22.2 adds -mem<MiB> (threads by memory, c and d; same bytes).
# 2.22.3: d -mem reads the first block's header instead of decoding it
# alone first (2.22.2 doubled the time with fewer blocks than threads).
# 2.23.0 adds -ma:lz6hc2 and newer codecs (lz6, zxc write other bytes; the
# levels and the rest the same as 2.22.3).
# 2.26.1: lz5 1.5.8, a crash of its 32-bit builds with a block in the first 4 MB
# of memory; the same bytes as 2.26.0.
# 2.27.0: changes only in its archiver (-sa); the library writes the same bytes.
# 2.28.0 (with 2.27.1): LZ4 1.12.0 (lz4 and lz4hc levels 9 and 10 write other
# bytes, the format is the same) and LZMA 26.07 in -ma; the rest is its archiver.
ZPAQSTD_VER="2.28.0"
fetch_zpaqstd() {
  local plat="$1" dest="$2" lic="$3" var="${4:-}" sha sfx=""
  [ "$var" = nobzip3 ] && sfx="-nobzip3"
  case "$plat$sfx" in
    linux-x64)           sha=95c835a5b08efa4e8470dece2848f4e35b7afd1a762832b5ce83e7c2dbf11de3 ;;
    linux-x86)           sha=e6941509fd52e38adb76f5137f692086d85155c30950e48be4311054af2d291c ;;
    windows-x64)         sha=8b7b6d3a459f9dab5d68c94fcac2ce872651da9bde83612aa9396cf861fadc50 ;;
    windows-x86)         sha=358a004c5470f9e0b12bccd9382ac2efc9d8a8eb478f241e508d93123d61d26a ;;
    linux-x64-nobzip3)   sha=3cf2a87222d1e40fe83c1675651f4c3cb15693d83c08dda0f1f53524ec727559 ;;
    linux-x86-nobzip3)   sha=6e1c89eef238e0734bdadb8b786711a3eed7b5b8f94e58e18d552e14e165ba1b ;;
    windows-x64-nobzip3) sha=c510a89f621dd0887bd155aaf2e264309e9e4cdc61f2b9082c913e2206cef338 ;;
    windows-x86-nobzip3) sha=97a8efb1402d2b424ed0ba8c0df567ff84c2696e1ae91b5a8c8c0104eb07b65c ;;
    *) echo "   (zpaq-std: unknown platform $plat$sfx)"; return 1 ;;
  esac
  local name="zpaq-std-v${ZPAQSTD_VER}-${plat}-lib${sfx}"
  local asset="$name.zip" d="$CSRC/zpaqstd-lib-$plat$sfx"
  echo "==> zpaq-std ${ZPAQSTD_VER}${sfx} ($(basename "$dest"))"
  if { [ -f "$CSRC/$asset" ] && echo "$sha  $CSRC/$asset" | sha256sum -c --status; } \
     || { curl -sfL -o "$CSRC/$asset" \
            "https://github.com/YadeWira/zpaq-std/releases/download/v${ZPAQSTD_VER}/$asset" \
          && echo "$sha  $CSRC/$asset" | sha256sum -c --status; }; then
    rm -rf "$d" && mkdir -p "$d" && ( cd "$d" && unzip -q -o "$CSRC/$asset" ) || return 1
    local src="$d/$name"
    cp "$src"/*zpaqstd.* "$dest" \
      && cp "$src/LICENSE" "$lic/zpaqstd-LICENSE.txt" \
      && cp "$src/THIRD-PARTY-LICENSES.txt" "$lic/zpaqstd-THIRD-PARTY-LICENSES.txt" \
      && echo "   OK -> $(basename "$dest")"
  else
    rm -f "$CSRC/$asset"; echo "   (zpaq-std: descarga fallida o SHA-256 distinto)"; return 1
  fi
}

# fetch_poa <platform> <dest library> <dest folder for its licences>
# POA's library (github.com/YadeWira/POA, MIT; -mfsb, 0.9.9r; -mpoa, 0.9.9y), from its
# release, SHA-256 checked. Its licences (POA's and those of what it carries:
# PPA, PJA, libopus BSD, libdeflate MIT, zopfli Apache 2.0) go into one
# file, poa-LICENSES.txt. platform: linux-x64 linux-x86 windows-x64 windows-x86.
POA_VER="0.8.3"
fetch_poa() {
  local plat="$1" dest="$2" lic="$3" sha pp ext
  case "$plat" in
    linux-x64)   pp=linux-x86_64; ext=tar.gz; sha=bb21f1109ad9a6b91df3c3e5ad0a4644c2df6b5488f63ce5e136a8dc2126db01 ;;
    linux-x86)   pp=linux-x86;    ext=tar.gz; sha=320fa6f7d6137134cb6c411f35c9ed99fcad7da72cb550a44fb444bbcbd123ad ;;
    windows-x64) pp=windows-x64;  ext=zip;    sha=56466e3142b2a82a23d16e5fb6d096c6edac250f31e1f9771c39d533e011a750 ;;
    windows-x86) pp=windows-x86;  ext=zip;    sha=64cdd62eb2532a3a0f9317ab1b72156903991754524abbc9205e8d411b9fdeaa ;;
    *) echo "   (POA: unknown platform $plat)"; return 1 ;;
  esac
  local name="poa-${POA_VER}-lib-$pp" asset d="$CSRC/poa-lib-$plat"
  asset="$name.$ext"
  echo "==> POA ${POA_VER} ($(basename "$dest"))"
  if { [ -f "$CSRC/$asset" ] && echo "$sha  $CSRC/$asset" | sha256sum -c --status; } \
     || { curl -sfL -o "$CSRC/$asset" \
            "https://github.com/YadeWira/POA/releases/download/v${POA_VER}/$asset" \
          && echo "$sha  $CSRC/$asset" | sha256sum -c --status; }; then
    rm -rf "$d" && mkdir -p "$d" || return 1
    if [ "$ext" = zip ]; then ( cd "$d" && unzip -q -o "$CSRC/$asset" ) || return 1
    else tar xzf "$CSRC/$asset" -C "$d" || return 1; fi
    local src="$d/$name" f
    cp "$src"/poa.so "$dest" 2>/dev/null || cp "$src"/poa.dll "$dest" || return 1
    { for f in LICENSE NOTICE LICENSE-PPA NOTICE-PPA LICENSE-PJA NOTICE-PJA \
               LICENSE-libopus LICENSE-libdeflate LICENSE-zopfli; do
        [ -f "$src/$f" ] || continue
        printf '==== %s (POA %s) ====\n\n' "$f" "$POA_VER"; cat "$src/$f"; printf '\n'
      done
      # NOTICE names these two (POA's doc/), and the package does not have them
      for f in LICENSE-libtheora LICENSE-libspeex; do
        [ -f "$src/$f" ] && d="$src/$f" || d="$(dirname "${BASH_SOURCE[0]}")/poa/$f"
        printf '==== %s ====\n\n' "$f"; cat "$d"; printf '\n'
      done; } > "$lic/poa-LICENSES.txt"
    echo "   OK -> $(basename "$dest")"
  else
    rm -f "$CSRC/$asset"; echo "   (POA: descarga fallida o SHA-256 distinto)"; return 1
  fi
}

# fetch_ppa <platform> <dest library> <dest folder for its licences>
# PPA's library (github.com/YadeWira/PPA, MIT; -mppa, 0.9.9s), from its
# release, SHA-256 checked. Its licences (PPA's and those of what it carries:
# PJA MIT, libdeflate MIT, zopfli Apache 2.0) go into one file,
# ppa-LICENSES.txt. platform: linux-x64 linux-x86 windows-x64 windows-x86.
PPA_VER="0.9.5"
fetch_ppa() {
  local plat="$1" dest="$2" lic="$3" sha pp ext
  case "$plat" in
    linux-x64)   pp=linux-x86_64; ext=tar.gz; sha=3b2ea9141e3ef4ef418a27d4b6eec8bbfcc52cf49cc75c7a92ea9f7383890c80 ;;
    linux-x86)   pp=linux-x86;    ext=tar.gz; sha=c6bdaa8a507b8f61b583bb0cfe7eb1d0594de35c2cec6467d4d5365c95b62869 ;;
    windows-x64) pp=windows-x64;  ext=zip;    sha=4f4e69cfc37afb8fd2b386522a73a33f7d86655372605910e24cacf5fa06d7df ;;
    windows-x86) pp=windows-x86;  ext=zip;    sha=28565e4570dd003635d504090b1368a8ab87d4dcc6ccf7e87c7fe7d47026d9cb ;;
    *) echo "   (PPA: unknown platform $plat)"; return 1 ;;
  esac
  local name="ppa-${PPA_VER}-lib-$pp" asset d="$CSRC/ppa-lib-$plat"
  asset="$name.$ext"
  echo "==> PPA ${PPA_VER} ($(basename "$dest"))"
  if { [ -f "$CSRC/$asset" ] && echo "$sha  $CSRC/$asset" | sha256sum -c --status; } \
     || { curl -sfL -o "$CSRC/$asset" \
            "https://github.com/YadeWira/PPA/releases/download/v${PPA_VER}/$asset" \
          && echo "$sha  $CSRC/$asset" | sha256sum -c --status; }; then
    rm -rf "$d" && mkdir -p "$d" || return 1
    if [ "$ext" = zip ]; then ( cd "$d" && unzip -q -o "$CSRC/$asset" ) || return 1
    else tar xzf "$CSRC/$asset" -C "$d" || return 1; fi
    local src="$d/$name" f
    cp "$src"/ppa.so "$dest" 2>/dev/null || cp "$src"/ppa.dll "$dest" || return 1
    { for f in LICENSE NOTICE LICENSE-PPA NOTICE-PPA LICENSE-PJA NOTICE-PJA \
               LICENSE-libopus LICENSE-libdeflate LICENSE-zopfli; do
        [ -f "$src/$f" ] || continue
        printf '==== %s (PPA %s) ====\n\n' "$f" "$PPA_VER"; cat "$src/$f"; printf '\n'
      done; } > "$lic/ppa-LICENSES.txt"
    echo "   OK -> $(basename "$dest")"
  else
    rm -f "$CSRC/$asset"; echo "   (PPA: descarga fallida o SHA-256 distinto)"; return 1
  fi
}

# fetch_pmpa <platform> <dest library> <dest folder for its licences>
# PMPA's library (github.com/YadeWira/PMPA, MIT; -mpmpa, 0.9.9v), from its
# release, SHA-256 checked. Its licences (PMPA's and those of what it carries
# for the covers: PJA, PPA, libdeflate, zlib-ng, zopfli) go into one file,
# pmpa-LICENSES.txt. platform: linux-x64 linux-x86 windows-x64 windows-x86.
PMPA_VER="0.9.5"
fetch_pmpa() {
  local plat="$1" dest="$2" lic="$3" sha pp ext
  case "$plat" in
    linux-x64)   pp=linux-x86_64; ext=tar.gz; sha=7717f628995a1626860cc5c43b2c2575a5341f3900ca94ea909d414c3b77f8cd ;;
    linux-x86)   pp=linux-x86;    ext=tar.gz; sha=55b357a89fc6e53f3bca0af3bb75a601e6d4a6e92ad94c7db33ef3e81aba157e ;;
    windows-x64) pp=windows-x64;  ext=zip;    sha=48f8a12d199a7ae251a12b411660e6a123937c7055ec44fa7b703ff83dcfc9f1 ;;
    windows-x86) pp=windows-x86;  ext=zip;    sha=5027302559a95ec80b812373c02a2159d9b8401f0ee354c70b0f48f2b96dff5d ;;
    *) echo "   (PMPA: unknown platform $plat)"; return 1 ;;
  esac
  local name="pmpa-${PMPA_VER}-lib-$pp" asset d="$CSRC/pmpa-lib-$plat"
  asset="$name.$ext"
  echo "==> PMPA ${PMPA_VER} ($(basename "$dest"))"
  if { [ -f "$CSRC/$asset" ] && echo "$sha  $CSRC/$asset" | sha256sum -c --status; } \
     || { curl -sfL -o "$CSRC/$asset" \
            "https://github.com/YadeWira/PMPA/releases/download/v${PMPA_VER}/$asset" \
          && echo "$sha  $CSRC/$asset" | sha256sum -c --status; }; then
    rm -rf "$d" && mkdir -p "$d" || return 1
    if [ "$ext" = zip ]; then ( cd "$d" && unzip -q -o "$CSRC/$asset" ) || return 1
    else tar xzf "$CSRC/$asset" -C "$d" || return 1; fi
    local src="$d/$name" f
    cp "$src"/pmpa.so "$dest" 2>/dev/null || cp "$src"/pmpa.dll "$dest" || return 1
    { for f in LICENSE NOTICE LICENSE-PPA NOTICE-PPA LICENSE-PJA NOTICE-PJA \
               LICENSE-libdeflate LICENSE-zlib-ng LICENSE-zopfli; do
        [ -f "$src/$f" ] || continue
        printf '==== %s (PMPA %s) ====\n\n' "$f" "$PMPA_VER"; cat "$src/$f"; printf '\n'
      done; } > "$lic/pmpa-LICENSES.txt"
    echo "   OK -> $(basename "$dest")"
  else
    rm -f "$CSRC/$asset"; echo "   (PMPA: descarga fallida o SHA-256 distinto)"; return 1
  fi
}
