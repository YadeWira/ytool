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
# Measured: 39 settings (fast acceleration 1-1000, HC 1-12, frames) x 8
# inputs, all equal to x86-64; 64-bit builds are unchanged by it.
lz4_lib32() {
  local src="$1/lib" out="$2"
  rm -rf "$out" && mkdir -p "$out" && cp "$src"/*.c "$src"/*.h "$out"/ || return 1
  sed -i 's|^#if defined(__x86_64__)$|#if 1  /* ytool: 64-bit reg_t on 32-bit too (lz4_lib32 in contrib/pin-repo.sh) */|' "$out/lz4.c"
  grep -q 'ytool: 64-bit reg_t' "$out/lz4.c" || { echo "   lz4_lib32: the reg_t line moved; check lz4.c" >&2; return 1; }
}


# build_libdeflate <out> <cc> [flags...]: libdeflate (github.com/ebiggers/
# libdeflate, MIT) as a shared library, for -mlibdeflate. Pinned: its own
# documentation says each version writes other bytes at the same level, so a
# .ytp restores only with the version that made it. v1.26 writes the same
# bytes on x86 and x86-64 (measured, levels 0-12). $CSRC must be set.
LIBDEFLATE_REF="92e6a0db9fa848d742f9eb286c92afc60f2c3dda"   # v1.26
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
# fetch_lzo: lzo 2.10 (www.oberhumer.com, GPL-2.0+), the official tarball
# checked against its SHA-256, unpacked in $CSRC/lzo-$LZO_VER. Built as a
# library shipped next to ytool on Linux too since 0.9.9f (it loaded the
# system's liblzo2.so.2), and Windows' lzo2.dll was an unchecked download.
# Not linked into ytool: LZO is GPL-2.0, ytool is MIT.
LZO_VER="2.10"
LZO_SHA256="c0f892943208266f9b6543b3ae308fab6284c5c90e627931446fb49b4221a072"
fetch_lzo() {
  local tgz="$CSRC/lzo-$LZO_VER.tar.gz" dir="$CSRC/lzo-$LZO_VER"
  if ! echo "$LZO_SHA256  $tgz" | sha256sum -c --status 2>/dev/null; then
    curl -sL -o "$tgz" "https://www.oberhumer.com/opensource/lzo/download/lzo-$LZO_VER.tar.gz"
    echo "$LZO_SHA256  $tgz" | sha256sum -c --status \
      || { rm -f "$tgz"; echo "   (lzo: descarga fallida o SHA-256 distinto)"; return 1; }
  fi
  [ -d "$dir" ] || tar xzf "$tgz" -C "$CSRC" || return 1
}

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
# fast-lzma2 1.2.0 (the -l# final stage; shipped as libfast-lzma2 until
# 0.9.9f) for linking into ytool, every global prefixed yfl2_ (its xxhash.c
# would meet xxHash's own names). One object per source: two of them include
# radix_engine.h, so they do not build as one unit. With an ld, they are
# merged into <outdir>/flzma2.<tag>.o; without ("-", mingw: ld -r breaks
# relocations there) each stays <outdir>/flzma2_<name>.<tag>.o. asm: the
# x86-64 LZMA decoder of its Makefile (sysv or ms calling convention).
FLZMA2_REF="756d1c9f0c5806873c6a4c9e59f270e3daf445c7"   # fast-lzma2-v1.2.0
build_flzma2() {
  local outdir="$1" tag="$2" cc="$3" nm="$4" objcopy="$5" ld="$6" asm="$7"; shift 7
  pin_repo https://github.com/YadeWira/ultra-fast-lzma2 "$CSRC/ultra-fast-lzma2" "$FLZMA2_REF" || return 1
  local src="$CSRC/ultra-fast-lzma2/fast-lzma2" tmp; tmp="$(mktemp -d)"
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
  prefix_globals yfl2_ "$nm" "$objcopy" "${objs[@]}" || { rm -rf "$tmp"; return 1; }
  find "$outdir" -maxdepth 1 \( -name "flzma2.$tag.o" -o -name "flzma2_*.$tag.o" \) -delete
  if [ "$ld" != "-" ]; then
    "$ld" ${LDEMU:-} -r "${objs[@]}" -o "$outdir/flzma2.$tag.o" || { rm -rf "$tmp"; return 1; }
  else
    # the {$L} list FLZMA2DLL.pas includes for this target
    echo "// generated by contrib/pin-repo.sh build_flzma2" > "$outdir/flzma2.$tag.inc"
    for f in "${objs[@]}"; do
      cp "$f" "$outdir/flzma2_$(basename "$f" .o).$tag.o"
      echo "{\$L flzma2_$(basename "$f" .o).$tag.o}" >> "$outdir/flzma2.$tag.inc"
    done
  fi
  rm -rf "$tmp"
}
