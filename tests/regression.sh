#!/usr/bin/env bash
# ytool regression suite: verifies bit-exact REVERSIBILITY (decode(precomp(x))==x)
# and reports precompression ratios. It's the safety net when recreating post-0.7.9 features.
#
# Usage:
#   tests/regression.sh                 # build + synthetic corpus
#   NO_BUILD=1 tests/regression.sh      # use the already-built ./ytool binary
#   FULL=1 tests/regression.sh          # also, slice of test-files2.tar if present
#   XTOOL=path/to/ytool.exe tests/regression.sh   # override the binary path
#                                        # (e.g. Windows CI, where it's ytool.exe)
#
# Exits with code !=0 if ANY round-trip is not bit-exact.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
XTOOL="${XTOOL:-$ROOT/ytool}"
# ytool looks for srep and osrep next to itself, so that is where to check
XDIR="$(cd "$(dirname "$XTOOL")" && pwd)"
# the binary by an absolute path, for tests that run it from another folder
# (CI gives XTOOL=./ytool.exe)
XABS="$XDIR/$(basename "$XTOOL")"
WORK="$(mktemp -d)"
# Git Bash: a path like C:/x, which ytool.exe and a path written inside a python
# program both understand (only whole arguments are converted from /tmp/x)
command -v cygpath >/dev/null 2>&1 && WORK="$(cygpath -m "$WORK")"
export MSYS2_ARG_CONV_EXCL=-bd   # it took -bdC:/x for a list of paths
LINUX=0; [ "$(uname -s)" = Linux ] && LINUX=1
CORPUS="$WORK/corpus"
# Failure artifacts must live OUTSIDE $WORK: the trap below wipes $WORK on exit,
# which would delete the very evidence an intermittent failure needs.
FAILDIR="${FAILDIR:-$ROOT/regression-failures}"
trap 'rm -rf "$WORK"' EXIT

# methods to test against EVERY file (reversibility must hold for all of them)
# "-mzlib -dd" exercises deduplication (encode and decode DD path); on 23_dup_streams.bin
# it finds real duplicates, on the rest it passes through (empty dedup, still reversible).
# "-mlzo1x" exercises the lzo codec (encode+decode) on 50_lzo1x.bin if it was generated (see below).
# "-mwavpack"/"-mflac" exercise the audio codecs on 60_wav_pcm.bin (RIFF -> lossless recompression).
# "-mzlib -dd1" exercises EXTERNAL dedup (srep64/srep.exe); if the binary isn't present,
# StoreDD silently falls back to -1 (in-memory dedup) -> still reversible, just with
# less real coverage until it's generated with contrib/build-plugins-{linux,windows}.sh.
# "-mzlib -rxor"/"-r aes"/"-r rc4" exercise PrecompCrypto.pas (previously with no test):
# CryptoScan1 is a no-op, they only activate by reassigning streams already detected by another
# codec (same as "-r zstd" already did) -> real round-trip on 20_zlib_streams.bin.
# Until 0.9.9e these were written "-r zstd": the value of an option goes attached, so
# "zstd" was dropped and nothing was reassigned (the crypto codecs were never run).
# "-mpng" exercises the PNG container (61_png_min.bin, generated in situ, no dependencies).
# "-mpreflate" exercises PreflateDLL against the same streams from 20_zlib_streams.bin.
# (-mpackpng, -mpackmp3 and -mreflate were removed in 0.9.9a.)
# "-mlz4f"/"-mpja"/"-mbrunsli" depend on OPTIONAL corpus files (see gen_corpus.py:
# they require the python module "lz4" and Pillow; 64_jpeg2000.bin also needs Pillow
# built with OpenJPEG). If missing, those files aren't generated and the method runs over 0
# streams -> trivially reversible, no real coverage until the machine has them.
# NOTE "-mlz4f": the generated LZ4 frame IS detected (magic 0x184D2204) but the
# recompression doesn't reproduce the original frame byte for byte -> it falls back to the safe
# fallback (Streams 0/1, not 1/1). It's still reversible, but doesn't test the codec end to end;
# documented as a known limitation, not fixed in this pass.
# PENDING (not covered here): "-mlz4"/"-mlz4hc" (raw LZ4 block, token byte heuristic
# $F0-$F4 in PrecompLZ4.pas) would need a dedicated generator like
# tests/lzo_gen.c, not a simple frame -> left out of this coverage pass.
# "-munity" (0.9.9m) runs on 78_unity_v7.bin and 79_unity_end.bin, Unity bundles
# made with the system liblz4 (gen_corpus.py: make_unity), so it also covers
# the lz4 1.12.0, 1.10.0 and 1.7.5 copies (lz4legacy) that -mlz4/-mlz4hc fall back to.
# "-mlzma" exercises the new raw-LZMA1 codec (PrecompLZMA.pas, statically-linked LZMA
# SDK) on 63_lzma_alone.bin (stdlib 'lzma', always available -- no optional-tool
# caveat). Covers both header variants: known uncompressed size, and the
# unknown-size/end-marker form real "xz --format=lzma" output actually uses.
METHODS=("" "-mzlib" "-mzlib+zstd" "-mzlib -dd" "-mzlib -dd1" "-mzlib -rzstd" \
  "-mzlib -rxor" "-mzlib -raes" "-mzlib -rrc4" "-mlzo1x" "-mwavpack" "-mflac" \
  "-mpng" "-mpreflate" "-mlz4f" "-mzstd" "-mpja" "-mbrunsli" "-mlzma" "-mlibdeflate" "-mlzip" "-munity")
# "-mfsb" (0.9.9r) runs on 80_fsb.bin, an FSB5 bank of three Vorbis sounds made
# with ffmpeg's libvorbis (gen_corpus.py: make_fsb), through POA's library,
# libpoa.so next to ytool; without it the method is left out.
# "-mpoa" (0.9.9y): the .flac files of 81_flac_files.bin, the same library.
[ -f libpoa.so ] && METHODS+=("-mfsb" "-mpoa")
# "-mppa" (0.9.9s): the PNG files through PPA's library, libppa.so next to
# ytool; without it the method is left out.
[ -f libppa.so ] && METHODS+=("-mppa")
# "-mpmpa" (0.9.9v): the MPEG audio through PMPA's library, libpmpa.so next to
# ytool; without it the method is left out.
[ -f libpmpa.so ] && METHODS+=("-mpmpa")

fail=0; pass=0; err=0; dead=0
echo "== ytool regression =="

# 1) build (unless NO_BUILD) -------------------------------------------------
if [ "${NO_BUILD:-0}" != "1" ]; then
  echo "-- building ytool (linux) --"
  bash contrib/build-linux.sh --no-plugins || { echo "build FAILED"; exit 3; }
fi
[ -x "$XTOOL" ] || { echo "binary does not exist $XTOOL"; exit 3; }

# 2) corpus -----------------------------------------------------------------
# Some samples have to be written by the very lz4 and zstd ytool has inside:
# another version (the system's) writes other bytes. They are the libraries of
# build-plugins-linux.sh; without them (CI, a new clone), made here from the
# sources build-native-linux.sh left, and only the system's as a last resort.
REF_LZ4="$ROOT/liblz4.so"; REF_ZSTD="$ROOT/libzstd.so"; CS="$ROOT/contrib/.csrc"
if [ $LINUX = 1 ] && command -v gcc >/dev/null 2>&1; then
  if [ ! -f "$REF_LZ4" ] && [ -d "$CS/lz4/lib" ]; then
    ( cd "$CS/lz4/lib" && gcc -shared -fPIC -O2 -Wl,-Bsymbolic lz4.c lz4hc.c lz4frame.c xxhash.c \
        -o "$WORK/liblz4.so" ) && REF_LZ4="$WORK/liblz4.so"
  fi
  if [ -d "$CS/lz4-112/lib" ]; then
    ( cd "$CS/lz4-112/lib" && gcc -shared -fPIC -O2 -Wl,-Bsymbolic lz4.c lz4hc.c lz4frame.c xxhash.c \
        -o "$WORK/liblz4-112.so" ) && export LZ4_112_LIB="$WORK/liblz4-112.so"
  fi
  if [ -d "$CS/lz4-110/lib" ]; then
    ( cd "$CS/lz4-110/lib" && gcc -shared -fPIC -O2 -Wl,-Bsymbolic lz4.c lz4hc.c lz4frame.c xxhash.c \
        -o "$WORK/liblz4-110.so" ) && export LZ4_110_LIB="$WORK/liblz4-110.so"
  fi
  if [ ! -f "$REF_ZSTD" ] && [ -d "$CS/zstd-lib/lib" ]; then
    ( cd "$CS/zstd-lib/lib" && gcc -shared -fPIC -O2 -Wl,-Bsymbolic -DZSTD_DISABLE_ASM -DZSTD_MULTITHREAD -pthread \
        -I. -Icommon common/*.c compress/*.c decompress/*.c -o "$WORK/libzstd.so" ) && REF_ZSTD="$WORK/libzstd.so"
  fi
fi
[ -f "$REF_ZSTD" ] || REF_ZSTD=libzstd.so.1
# 75_lz4f_fast.bin must come from the lz4 ytool loads (see gen_corpus.py).
if [ -f "$REF_LZ4" ]; then export LZ4_LIB="$REF_LZ4"; else unset LZ4_LIB; REF_LZ4=liblz4.so.1; fi
if [ -f "$ROOT/libdeflate.so" ]; then export LIBDEFLATE_LIB="$ROOT/libdeflate.so"; else unset LIBDEFLATE_LIB; fi
if [ -f "$ROOT/liblz.so" ]; then export LZLIB_LIB="$ROOT/liblz.so"; else unset LZLIB_LIB; fi
python3 tests/gen_corpus.py "$CORPUS" >/dev/null || { echo "gen_corpus FAILED"; exit 3; }
# lzo1x: if gcc + liblzo2 are present, compiles the generator and creates a DETECTABLE
# lzo1x stream (covers the lzo codec, which previously had no test). If missing, it's skipped
# and -mlzo1x runs on the rest of the corpus (0 streams -> literal -> still reversible).
if command -v gcc >/dev/null 2>&1 && \
   gcc -O2 tests/lzo_gen.c -o "$WORK/lzo_gen" -l:liblzo2.so.2 >/dev/null 2>&1; then
  "$WORK/lzo_gen" 200000 "$CORPUS/50_lzo1x.bin" >/dev/null 2>&1 \
    && echo "-- lzo: 50_lzo1x.bin generated (lzo1x codec covered) --"
  # 0.9.9ao: the fast compressors, 16 blocks with an 8-byte header each
  "$WORK/lzo_gen" 1000000 "$CORPUS/51_lzo1x_1.bin" blocks
  "$WORK/lzo_gen" 48000 "$CORPUS/52_lzo1x_1s.bin" blocks # of 3000 bytes
  # 0.9.9ap: lzo1x_999 and lzo1x_1 in turns, data 999 packs 40 times smaller
  "$WORK/lzo_gen" 65532 "$CORPUS/53_lzo1x_mix.bin" mixed
fi
if [ "${FULL:-0}" = "1" ] && [ -f "$ROOT/test-files2.tar" ]; then
  echo "-- FULL: adding slice of test-files2.tar (300MB) --"
  head -c 300000000 "$ROOT/test-files2.tar" > "$CORPUS/40_realworld_300m.bin"
fi

# 3) round-trips ------------------------------------------------------------

# ── Cobertura real de codecs ──────────────────────────────────────────────────
# Pares (archivo, metodo) que TIENEN que procesar al menos un stream. Sin esto
# la suite no prueba nada sobre los codecs: cuando un codec no esta disponible
# o no logra recomprimir, ytool guarda el stream literal, y guardar literal es
# perfectamente reversible -- asi que los 399 casos pasan igual. Medido: con
# los 6 plugins .so borrados, la suite daba "399 OK, 0 FAIL, REGRESION: PASS".
# Tres bugs reales se escaparon exactamente asi (packjpg que no cargaba, lz4f
# que no re-encodeaba frames con checksum, y liblz4.dll que nunca se empaqueto
# para Windows dejando -mlz4/-mlz4hc/-mlz4f muertos).
#
# Son MINIMOS (>=1), no igualdades: un bump de codec puede cambiar
# legitimamente cuantos streams detecta, y un umbral exacto se rompe con una
# mejora en vez de con una regresion. Los conteos medidos hoy estan al lado
# como referencia, no como condicion.

# -mreflate NO esta en la lista de arriba, y no es un olvido: necesita
# RAW2HIF_DLL.DLL y HIF2RAW_DLL.DLL, que ningun script de este repo construye y
# de las que no hay fuente abierta conocida. Sin ellas ReflateDLL.DLLLoaded es
# falso, el codec queda deshabilitado y Scan1 sale sin mirar nada: da 0 / 0
# sobre los mismos streams deflate donde -mzlib y -mpreflate dan 6 / 6.
# Tenerlo en la lista solo agregaba 27 casos que no ejercitan nada. Esta en la
# misma categoria que jojpeg y oodle, que el README ya declara no incluidos.
#
# LIMITE CONOCIDO -- este assert NO corre en Windows. El contador de streams se
# lee de la salida de ytool, y en Windows esa salida va directo a la consola:
# no la captura ni PowerShell redirigiendo, ni cmd.exe redirigiendo a archivo
# (probadas las dos; solo se obtiene el banner). Por eso los smoke tests de
# Windows verifican engagement comparando el tamano del .ytp contra el que
# produce un codec que no puede matchear -- un almacenamiento literal pesa
# entrada+~50 bytes, uno enganchado no. Es equivalente en poder pero hay que
# hacerlo a mano; si alguien encuentra como capturar esa salida, este assert
# se puede activar tambien alla y conviene hacerlo.
# 2026-11-26: desde la CLI nueva la salida redirigida SI se captura en Windows
# (ya no va por WriteConsole), asi que este assert ya se puede activar alla.
CODEC_EXPECT="
20_zlib_streams.bin|-mzlib|6
20_zlib_streams.bin|-mpreflate|6
21_zlib_many.bin|-mzlib|200
21_zlib_many.bin|-mpreflate|200
22_raw_deflate.bin|-mzlib|1
23_dup_streams.bin|-mzlib|90
30_over_chunk_20m.bin|-mzlib|498
60_wav_pcm.bin|-mwavpack|1
60_wav_pcm.bin|-mflac|1
61_png_min.bin|-mpng|1
62_png_photo.bin|-mpng|1
63_lzma_alone.bin|-mlzma|1
70_lz4f.bin|-mlz4f|1
73_lz4f_crc.bin|-mlz4f|1
74_lz4f_64k.bin|-mlz4f|1
75_lz4f_fast.bin|-mlz4f|1
76_zstd_levels.bin|-mzstd|4
77_zstd_nocheck.bin|-mzstd|1
78_unity_v7.bin|-munity|9
79_unity_end.bin|-munity|9
85_unity_hc12.bin|-munity|9
50_lzo1x.bin|-mlzo1x|1
51_lzo1x_1.bin|-mlzo1x|14
52_lzo1x_1s.bin|-mlzo1x|14
53_lzo1x_mix.bin|-mlzo1x|12
71_jpeg_min.bin|-mpja|1
71_jpeg_min.bin|-mbrunsli|1
64_jpeg2000.bin|-mpja|2
25_libdeflate.bin|-mlibdeflate|4
26_lzip.bin|-mlzip|4
"
# 86, 87: lz4 1.12.0's lz4hc and lz4f (0.9.9ar)
[ -f "$CORPUS/86_unity_112.bin" ] && CODEC_EXPECT="${CODEC_EXPECT}86_unity_112.bin|-munity|9
87_lz4f_112.bin|-mlz4f|2
"
# 88: frames of lz4 1.10.0, and cut into jobs by 1.11.1 and 1.12.0 (0.9.9as)
[ -f "$CORPUS/88_lz4f_other.bin" ] && CODEC_EXPECT="${CODEC_EXPECT}88_lz4f_other.bin|-mlz4f|6
"
[ -f libpoa.so ] && CODEC_EXPECT="${CODEC_EXPECT}80_fsb.bin|-mfsb|3
81_flac_files.bin|-mpoa|4
82_ogg_files.bin|-mpoa|6
83_fsb_ima.bin|-mfsb|2
84_fsb_pcm.bin|-mfsb|8
89_fsb_short.bin|-mfsb|5
"
# (61_png_min.bin, 1.8 KB, PPA leaves as it is: no smaller)
[ -f libppa.so ] && CODEC_EXPECT="${CODEC_EXPECT}62_png_photo.bin|-mppa|1
"
[ -f libpmpa.so ] && CODEC_EXPECT="${CODEC_EXPECT}72_mp3_min.bin|-mpmpa|1
"

# Escape valvula para la UNICA configuracion donde no tener codecs es
# esperado: el job Windows de CI compila ytool.exe pero no cruza ninguna DLL
# de plugin. Es opt-out explicito y ruidoso a proposito -- si algun dia se
# activa por accidente, se ve en el log.
: "${ALLOW_MISSING_CODECS:=0}"
if [ "$ALLOW_MISSING_CODECS" = "1" ]; then
  echo "AVISO: ALLOW_MISSING_CODECS=1 -- no se exige que ningun codec procese streams."
  echo "       Esta corrida NO prueba que los codecs funcionen, solo reversibilidad."
fi


# Segunda señal: etapas del pipeline. CODEC_EXPECT de arriba solo ve la PRIMERA
# etapa -- "Streams: X / Y" cuenta lo que hizo el detector de streams y nada
# mas. Una etapa posterior que muera es invisible ahi: escondiendo srep64,
# "-mzlib -dd1" seguia reportando "Streams: 90 / 90", exit 0, sin una sola
# linea de error, y el .ytp cambiaba 76 bytes. El assert de arriba daba verde
# con el dedup externo muerto.
#
# La señal se encontro diferenciando una corrida sana contra una rota (metodo
# general: no adivinar cual es la señal, romperlo y mirar el diff). La linea
# de resumen de tamaños lleva una etapa por transformacion aplicada:
#   -mzlib        Size: A >> B                 -> 1
#   -mzlib -dd    Size: A >> B >> C            -> 2
#   -mzlib -dd1   Size: A >> B >> C >> D       -> 3
# Es independiente del contenido: da igual sobre datos aleatorios que sobre
# streams reales, asi que la expectativa va por metodo, no por archivo.
STAGE_EXPECT="
-mzlib -dd|2
-mzlib -dd1|3
"

expected_stages() {
  [ "$ALLOW_MISSING_CODECS" = "1" ] && { echo 0; return; }
  printf '%s\n' "$STAGE_EXPECT" | while IFS='|' read -r sm sn; do
    [ "$sm" = "$1" ] && { echo "$sn"; return; }
  done | head -1
}

# Devuelve el minimo de streams procesados exigido para (archivo, metodo), o 0.
expected_streams() {
  [ "$ALLOW_MISSING_CODECS" = "1" ] && { echo 0; return; }
  printf '%s\n' "$CODEC_EXPECT" | while IFS='|' read -r ef em en; do
    [ "$ef" = "$1" ] && [ "$em" = "$2" ] && { echo "$en"; return; }
  done | head -1
}

printf "%-26s %-14s %10s %10s %8s  %s\n" FILE METHOD IN YTP RATIO RESULT
for f in "$CORPUS"/*; do
  bn="$(basename "$f")"
  insz=$(stat -c%s "$f")
  for m in "${METHODS[@]}"; do
    pmp="$WORK/out.ytp"; outf="$WORK/out.bin"
    rm -f "$pmp" "$outf"
    # Exit codes are checked, not discarded. Without this a precomp or decode
    # that ABORTS is indistinguishable from one that produced non-reversible
    # output: both just fail the cmp below and get reported as "no reversible",
    # sending you looking for a codec bug when the real event was the run dying.
    # That ambiguity cost a full investigation once already (an intermittent
    # "-mzlib -dd1" failure that could not be reproduced afterwards, with no
    # record of whether either command had even succeeded).
    "$XTOOL" precomp $m "$f" "$pmp" >"$WORK/precomp.log" 2>&1; prc=$?
    "$XTOOL" decode "$pmp" "$outf" >"$WORK/decode.log" 2>&1; drc=$?
    pmpsz=$(stat -c%s "$pmp" 2>/dev/null || echo 0)
    # Cuantos streams proceso realmente el codec (no cuantos detecto).
    # "Streams: X / Y" -> X procesados, Y detectados.
    proc=$(grep -oE "Streams: [0-9]+ / [0-9]+" "$WORK/precomp.log" 2>/dev/null | tail -1 | awk '{print $2}')
    proc="${proc:-0}"
    need=$(expected_streams "$bn" "$m")
    need="${need:-0}"
    stg=$(grep -oE "Size:.*" "$WORK/precomp.log" 2>/dev/null | tail -1 | grep -o ">>" | wc -l)
    stg="${stg:-0}"
    needst=$(expected_stages "$m")
    needst="${needst:-0}"
    if [ "$prc" -ne 0 ] || [ "$drc" -ne 0 ]; then
      res="*** ERROR precomp=$prc decode=$drc ***"; fail=$((fail+1)); err=$((err+1))
    elif ! cmp -s "$f" "$outf"; then
      res="*** FAIL ***"; fail=$((fail+1))
    elif [ "$needst" -ge 1 ] && [ "$stg" -lt "$needst" ]; then
      # Una etapa posterior (dedup) no corrio: el .ytp sale casi igual y el
      # round-trip cierra igual, pero el trabajo no se hizo.
      res="*** ETAPA MUERTA ($stg de $needst etapas) ***"; fail=$((fail+1)); dead=$((dead+1))
    elif [ "$proc" -lt "$need" ]; then
      # Reversible pero el codec no hizo nada: guardo todo literal. Es el modo
      # de falla que dejo pasar tres bugs reales.
      res="*** CODEC MUERTO ($proc streams procesados, minimo $need) ***"; fail=$((fail+1)); dead=$((dead+1))
    else
      res="OK"; pass=$((pass+1))
    fi
    # Preserve the exact artifacts of any failure. An intermittent one is only
    # diagnosable if the .ytp that produced it still exists afterwards.
    if [ "$res" != "OK" ]; then
      fdir="$FAILDIR/$(printf '%s' "${bn}_${m:-literal}" | tr -c 'A-Za-z0-9._-' '_')"
      mkdir -p "$fdir"
      cp -f "$f" "$fdir/input.bin" 2>/dev/null
      [ -s "$pmp" ] && cp -f "$pmp" "$fdir/out.ytp" 2>/dev/null
      [ -s "$outf" ] && cp -f "$outf" "$fdir/decoded.bin" 2>/dev/null
      cp -f "$WORK/precomp.log" "$WORK/decode.log" "$fdir/" 2>/dev/null
      { echo "method: ${m:-<literal>}"; echo "precomp_rc: $prc"; echo "decode_rc: $drc"
        echo "input_size: $insz"; echo "ytp_size: $pmpsz"
        echo "date: $(date -Is)"; echo "loadavg: $(cat /proc/loadavg 2>/dev/null)"
      } > "$fdir/context.txt" 2>/dev/null
      echo "   [artefactos del fallo guardados -> $fdir]" >&2
    fi
    if [ "$insz" -gt 0 ] && [ "$pmpsz" -gt 0 ]; then
      ratio=$(awk "BEGIN{printf \"%.3f\", $pmpsz/$insz}")
    else
      ratio="-"
    fi
    printf "%-26s %-14s %10s %10s %8s  %s\n" "$bn" "${m:-<literal>}" "$insz" "$pmpsz" "$ratio" "$res"
  done
done

# --- -x / -X: extraccion de streams ------------------------------------------
# -X tiene que extraer SOLO los streams cuyo resultado FINAL fue un fallo. Antes
# extraia en cada intento de nivel fallido, asi que un stream que fallaba en l1
# y salia en l6 aparecia como "no procesado": en 24_zlib_mixed.bin daba 5
# archivos donde xtool 0.9.9 da 3. -x tiene que extraer todos los intentados.
XF="$CORPUS/24_zlib_mixed.bin"
if [ -x "$XTOOL" ] && [ -f "$XF" ]; then
  XA="$WORK/x_all"; XU="$WORK/x_unproc"; mkdir -p "$XA" "$XU"
  "$XTOOL" precomp -mzlib -x"$XA" "$XF" "$WORK/x1.ytp" > "$WORK/x1.log" 2>&1
  "$XTOOL" precomp -mzlib -X"$XU" "$XF" "$WORK/x2.ytp" > /dev/null 2>&1
  st=$(tr '\r' '\n' < "$WORK/x1.log" | grep -oE "Streams: [0-9]+ / [0-9]+" | tail -1)
  xp=$(echo "$st" | awk '{print $2}'); xt=$(echo "$st" | awk '{print $4}')
  na=$(ls "$XA" | wc -l); nu=$(ls "$XU" | wc -l)
  same=1
  for f in "$XU"/*; do cmp -s "$f" "$XA/$(basename "$f")" || same=0; done
  if [ -z "$xt" ]; then
    # Windows: la linea "Streams:" va directo a la consola y no se captura (ver
    # el LIMITE CONOCIDO de CODEC_EXPECT). Sin el conteo no hay contra que medir.
    echo "-- -x/-X: omitido, no se pudo leer 'Streams:' (salida no capturable aqui) --"
  elif [ "$xt" -eq 0 ] && [ "${ALLOW_MISSING_CODECS:-0}" = "1" ]; then
    # Sin libreria de zlib (el CI de Windows) no hay streams que extraer. Hasta
    # 2026-11-26 este caso no llegaba aqui: en Windows "Streams:" no se podia
    # capturar y la prueba se omitia arriba.
    echo "-- -x/-X: omitido, zlib no detecto nada ($st) y ALLOW_MISSING_CODECS=1 --"
  elif [ "$na" -eq "$xt" ] && [ "$nu" -eq $((xt - xp)) ] && \
     [ "$nu" -gt 0 ] && [ "$xp" -gt 0 ] && [ "$same" = 1 ]; then
    echo "-- -x/-X: $na extraidos, $nu no procesados ($st) --"; pass=$((pass+1))
  else
    echo "-- *** -x/-X: -x=$na -X=$nu con '$st' (esperado -x=Y, -X=Y-X, -X subconjunto de -x) *** --"
    fail=$((fail+1))
  fi
fi

# --- dos ytool a la vez en la misma carpeta ----------------------------------
# Hasta 0.9.9b el archivo temporal de -dd se llamaba siempre ytool-dd.tmp, en
# el directorio actual: dos precomp con -dd en una carpeta escribian uno en el
# del otro y el .ytp no decodificaba (encontrado corriendo dos suites juntas).
if [ -x "$XTOOL" ] && [ -f "$CORPUS/11_text_8m.bin" ] && [ -f "$CORPUS/23_dup_streams.bin" ]; then
  CC="$WORK/concurrent"; rm -rf "$CC"; mkdir -p "$CC"; cok=1
  ( cd "$CC" && "$XABS" precomp -mzlib -dd "$CORPUS/11_text_8m.bin" a.ytp >/dev/null 2>&1 ) &
  ( cd "$CC" && "$XABS" precomp -mzlib -dd "$CORPUS/23_dup_streams.bin" b.ytp >/dev/null 2>&1 ) &
  wait
  # decode a la vez tambien, desde la misma carpeta (ytool-vm.tmp era fijo)
  ( cd "$CC" && "$XABS" decode a.ytp a.out >/dev/null 2>&1 ) &
  ( cd "$CC" && "$XABS" decode b.ytp b.out >/dev/null 2>&1 ) &
  wait
  cmp -s "$CORPUS/11_text_8m.bin" "$CC/a.out" || cok=0
  cmp -s "$CORPUS/23_dup_streams.bin" "$CC/b.out" || cok=0
  ls "$CC"/*.tmp >/dev/null 2>&1 && cok=0
  if [ "$cok" = 1 ]; then echo "-- dos precomp/decode -dd a la vez en una carpeta: ok --"; pass=$((pass+1))
  else echo "-- *** dos precomp/decode -dd a la vez en una carpeta: fallo *** --"; fail=$((fail+1)); fi
fi

# --- comando mal escrito ----------------------------------------------------
# Hasta 0.9.9d "ytool analyce f" mostraba el banner y salia 0 sin hacer nada
# (lo reporto Wira en Windows). Tiene que decir que no existe, sugerir el
# parecido y salir 1.
if [ -x "$XTOOL" ]; then
  uo="$("$XTOOL" analyce "$CORPUS/20_zlib_streams.bin" 2>&1)"; urc=$?
  if [ "$urc" = 1 ] && echo "$uo" | grep -q "Unknown command" && echo "$uo" | grep -q "did you mean analyze"; then
    echo "-- comando mal escrito (analyce): avisa y sale 1: ok --"; pass=$((pass+1))
  else echo "-- *** comando mal escrito (analyce): exit $urc, sin aviso *** --"; fail=$((fail+1)); fi
  # 0.9.9e: un archivo que no existe se tomaba por opcion (precomp leia stdin,
  # exit 0); las opciones despues de los archivos se ignoraban; analyze -mzzz
  # no probaba nada; una opcion desconocida no avisaba.
  CL="$WORK/cli"; mkdir -p "$CL"; cok=1; why=""
  "$XTOOL" precomp -mzlib "$CL/no-existe.bin" "$CL/a.ytp" > "$CL/o1" 2>&1; r=$?
  { [ $r = 1 ] && grep -q "input not found" "$CL/o1"; } || { cok=0; why="$why entrada-inexistente($r)"; }
  "$XTOOL" precomp "$CORPUS/20_zlib_streams.bin" "$CL/b.ytp" -mzlib > "$CL/o2" 2>&1
  "$XTOOL" decode "$CL/b.ytp" "$CL/b.out" > /dev/null 2>&1
  { tr '\r' '\n' < "$CL/o2" | grep -q "Streams: 6 / 6" && cmp -s "$CORPUS/20_zlib_streams.bin" "$CL/b.out"; } || { cok=0; why="$why opcion-al-final"; }
  "$XTOOL" analyze -mzzz "$CORPUS/20_zlib_streams.bin" > "$CL/o3" 2>&1; r=$?
  { [ $r = 1 ] && grep -q "unknown codec" "$CL/o3"; } || { cok=0; why="$why analyze-mzzz($r)"; }
  # (-q: no option of ytool starts with it; -z... is -zsp, -zlib, -zstd)
  "$XTOOL" decode -qqq "$CL/b.ytp" "$CL/c.out" > "$CL/o4" 2>&1; r=$?
  { [ $r = 0 ] && grep -q "not an option of decode" "$CL/o4" && cmp -s "$CORPUS/20_zlib_streams.bin" "$CL/c.out"; } || { cok=0; why="$why opcion-desconocida($r)"; }
  # 0.9.9ao: con -s ningun .ytp se podia descomprimir; ahora se ignora con aviso.
  # Y mem no hace nada con los metodos 6 y 7 de OSREP: lo dice.
  "$XTOOL" precomp -mzlib -s -osrep:mem64mb "$CORPUS/20_zlib_streams.bin" "$CL/s.ytp" > "$CL/o5" 2>&1; r=$?
  "$XTOOL" decode "$CL/s.ytp" "$CL/s.out" > /dev/null 2>&1
  { [ $r = 0 ] && grep -q "warning: -s is ignored" "$CL/o5" && grep -q "mem64mb has no effect with m6" "$CL/o5" \
    && cmp -s "$CORPUS/20_zlib_streams.bin" "$CL/s.out"; } || { cok=0; why="$why -s-o-mem($r)"; }
  "$XTOOL" precomp -mzlib -osrep:m4:mem64mb "$CORPUS/20_zlib_streams.bin" "$CL/s.ytp" 2>&1 | grep -q "no effect" && { cok=0; why="$why aviso-mem-m4"; }
  "$XTOOL" precomp -mzlib -osrep:dup:mem64mb "$CORPUS/20_zlib_streams.bin" "$CL/s.ytp" 2>&1 | grep -q "no effect" && { cok=0; why="$why aviso-mem-dup"; }
  # 0.9.9ao: -db0 con streams que fallan daba un .ytp que decode no abria
  "$XTOOL" precomp -mzlib+lzo1x+brunsli -db0 -c1mb "$CORPUS/24_zlib_mixed.bin" "$CL/d.ytp" > "$CL/o6" 2>&1; r=$?
  "$XTOOL" decode "$CL/d.ytp" "$CL/d.out" > /dev/null 2>&1
  { [ $r = 0 ] && cmp -s "$CORPUS/24_zlib_mixed.bin" "$CL/d.out"; } || { cok=0; why="$why db0($r)"; }
  # 0.9.9f: sin la biblioteca de un codec que el .ytp usa, decode lo dice
  # antes de empezar y el error nombra la biblioteca (era "Error in the
  # method 'pja'"). ytool solo en una carpeta, sin libpreflate (PJA va
  # dentro desde 0.9.9g; preflate sigue aparte en las dos variantes).
  # Solo con plugins: la variante completa lleva preflate dentro (0.9.9g).
  gp="$ROOT/tests/golden/0.9.9e/preflate_l3.ytp"
  if [ -f "$gp" ] && [ "$(uname -s)" = Linux ] && [ "${YTOOL_PLUGINS:-0}" = 1 ]; then
    NL="$CL/nolib"; mkdir -p "$NL"; cp "$XABS" "$NL/"
    "$NL/$(basename "$XABS")" decode "$gp" "$CL/p.out" > "$CL/o5" 2>&1; r=$?
    { [ $r = 1 ] && grep -q "whose library" "$CL/o5" && grep -q "needs 'preflate'" "$CL/o5"; } || { cok=0; why="$why biblioteca-faltante($r)"; }
  fi
  if [ "$cok" = 1 ]; then echo "-- linea de comandos (entrada inexistente, opciones al final, -mzzz, opcion desconocida): ok --"; pass=$((pass+1))
  else echo "-- *** linea de comandos:$why *** --"; fail=$((fail+1)); fi
fi

# --- -c grande (0.9.9g) ------------------------------------------------------
# precomp reserva (hilos + 1) x -c de una vez. En x86, con -c128mb y los hilos
# por defecto de una maquina de muchos nucleos, eso pasaba de 4 GB: access
# violation. Ahora el ytool de 32 bits usa menos hilos (solo mas lento) o,
# con -t, dice cuantos caben. Con 64 bits no cambia nada.
if [ -x "$XTOOL" ]; then
  BC="$WORK/c-grande"; mkdir -p "$BC"; bok=1; bwhy=""
  "$XTOOL" precomp -mzlib -c32mb -t1 "$CORPUS/20_zlib_streams.bin" "$BC/ref.ytp" > /dev/null 2>&1
  if file -L "$XTOOL" | grep -q "32-bit"; then
    "$XTOOL" precomp -mzlib -c512mb -t64 "$CORPUS/20_zlib_streams.bin" "$BC/a.ytp" > "$BC/a.log" 2>&1; r=$?
    { [ $r = 1 ] && grep -q "at most -t1" "$BC/a.log"; } || { bok=0; bwhy="$bwhy -t64($r)"; }
    "$XTOOL" precomp -mzlib -c512mb "$CORPUS/20_zlib_streams.bin" "$BC/b.ytp" > "$BC/b.log" 2>&1; r=$?
    { [ $r = 0 ] && grep -q "1 thread instead" "$BC/b.log" && cmp -s "$BC/b.ytp" "$BC/ref.ytp"; } || { bok=0; bwhy="$bwhy sin-t($r)"; }
    "$XTOOL" precomp -mzlib -c1gb "$CORPUS/20_zlib_streams.bin" "$BC/c.ytp" > "$BC/c.log" 2>&1; r=$?
    { [ $r = 1 ] && grep -q "too big for this ytool, the 32-bit" "$BC/c.log" && ! grep -q "violation" "$BC/c.log"; } || { bok=0; bwhy="$bwhy -c1gb($r)"; }
  else
    # (64 bits: -c grande con varios hilos, como antes; 2 x 256 MB, no 64)
    "$XTOOL" precomp -mzlib -c256mb -t2 "$CORPUS/20_zlib_streams.bin" "$BC/a.ytp" > "$BC/a.log" 2>&1; r=$?
    { [ $r = 0 ] && cmp -s "$BC/a.ytp" "$BC/ref.ytp"; } || { bok=0; bwhy="$bwhy 64bits($r)"; }
  fi
  if [ $bok = 1 ]; then echo "-- -c grande: sin access violation (32 bits: menos hilos o error claro): ok --"; pass=$((pass+1))
  else echo "-- *** -c grande:$bwhy *** --"; fail=$((fail+1)); fi
fi

# --- stderr cerrado (issue #1, 0.9.9g) ---------------------------------------
# FreeArc con "<stdin> <stdout>" lanza el compresor con el stderr cerrado; el
# primer mensaje de ytool fallaba (217 en Linux, access violation en Windows)
# antes de leer stdin y FreeArc decia "write error (disk full?)". Ahora un
# stderr cerrado es el dispositivo nulo: precomp y decode por pipes, sin stderr.
if [ -x "$XTOOL" ]; then
  SE="$WORK/stderr-cerrado"; mkdir -p "$SE"
  "$XTOOL" precomp -mzlib - - < "$CORPUS/20_zlib_streams.bin" > "$SE/a.ytp" 2>&-; r1=$?
  "$XTOOL" decode - - < "$SE/a.ytp" > "$SE/a.out" 2>&-; r2=$?
  if [ $r1 = 0 ] && [ $r2 = 0 ] && cmp -s "$CORPUS/20_zlib_streams.bin" "$SE/a.out"; then
    echo "-- stderr cerrado (FreeArc <stdin> <stdout>): precomp y decode por pipes: ok --"; pass=$((pass+1))
  else echo "-- *** stderr cerrado: precomp exit $r1, decode exit $r2 *** --"; fail=$((fail+1)); fi
fi

# --- -t y ordenes sin archivos (Testillo, 0.9.9g) -----------------------------
# -tabc/-t0/-t-1 corrian con 1 hilo sin decir nada y -t9999 creaba 9999 hilos;
# "ytool precomp" o "replace a b" mostraban la ayuda con exit 0. Y una opcion
# mala fallaba despues de abrir la salida: un archivo existente se perdia
# (un -m desconocido o un valor malo en sus opciones, hasta 0.9.9h).
if [ -x "$XTOOL" ]; then
  TT="$WORK/opt-t"; mkdir -p "$TT"; ok=1
  for t in abc 0 -1 2.5; do
    "$XTOOL" precomp -mzlib -t$t "$CORPUS/20_zlib_streams.bin" "$TT/x.ytp" >"$TT/l" 2>&1 && ok=0
    grep -q 'give a number of threads' "$TT/l" || ok=0
  done
  # en 32 bits el tope puede no caber en memoria: entonces el error de -c/-t
  "$XTOOL" precomp -mzlib -t99999 "$CORPUS/20_zlib_streams.bin" "$TT/y.ytp" >"$TT/l" 2>&1 \
    || grep -q 'use at most -t' "$TT/l" || ok=0
  grep -q 'more threads than this machine can use' "$TT/l" || ok=0
  "$XTOOL" precomp -mzlib -t2 "$CORPUS/20_zlib_streams.bin" "$TT/x.ytp" >/dev/null 2>&1 || ok=0
  echo guardar > "$TT/keep"
  "$XTOOL" precomp -mzlib -tabc "$CORPUS/20_zlib_streams.bin" "$TT/keep" >/dev/null 2>&1
  "$XTOOL" decode -t0 "$TT/x.ytp" "$TT/keep" >/dev/null 2>&1
  # 0.9.9h: -m se revisa antes de abrir la salida. Sin ningun metodo conocido
  # cancela; un metodo u opcion desconocidos, o un valor malo (-mzlib:lx, que
  # antes era un EConvertError con la salida ya abierta), se saltan con aviso.
  "$XTOOL" precomp -mnoexiste "$CORPUS/20_zlib_streams.bin" "$TT/keep" >"$TT/l" 2>&1 && ok=0
  grep -q "Method 'noexiste' not found" "$TT/l" || ok=0
  [ "$(cat "$TT/keep" 2>/dev/null)" = guardar ] || ok=0
  "$XTOOL" precomp -mzlib+noexiste:x -mzlib:lx,noexiste "$CORPUS/20_zlib_streams.bin" "$TT/m.ytp" >"$TT/l" 2>&1 || ok=0
  grep -q "method 'noexiste' not found, skipped" "$TT/l" || ok=0
  grep -q "option 'lx' has a bad value, skipped" "$TT/l" || ok=0
  grep -q "unknown option 'noexiste', skipped" "$TT/l" || ok=0
  "$XTOOL" decode "$TT/m.ytp" "$TT/m.bin" >/dev/null 2>&1 && cmp -s "$TT/m.bin" "$CORPUS/20_zlib_streams.bin" || ok=0
  # 0.9.9ab: opciones pegadas, como las manda FreeArc con {-moption}: error,
  # sin tocar la salida (antes se perdia el segundo codec)
  for c in -mzlib-mlz4 -mzstd,l19-mzlib -mlzo1x:v1-mzlib; do
    "$XTOOL" precomp $c "$CORPUS/20_zlib_streams.bin" "$TT/keep" >"$TT/l" 2>&1 && ok=0
    grep -q "a space is missing before '-m" "$TT/l" || ok=0
  done
  [ "$(cat "$TT/keep" 2>/dev/null)" = guardar ] || ok=0
  "$XTOOL" precomp -mfsb:x -munity:zz -mzstd:l99 -mzlib "$CORPUS/20_zlib_streams.bin" "$TT/m.ytp" >"$TT/l" 2>&1 || ok=0
  [ "$(grep -c "unknown option 'x', skipped\|unknown option 'zz', skipped\|level 99 is out of" "$TT/l")" = 3 ] || ok=0
  for c in precomp decode analyze extract execute "replace a b" "find a" "erase a" "generate a b"; do
    "$XTOOL" $c >/dev/null 2>&1 && ok=0
  done
  # 0.9.9p: with files that are not there they ended with 0 and did nothing
  for c in "find no_a no_b" "erase no_a no_b" "replace no_a no_b no_c"; do
    "$XTOOL" $c >/dev/null 2>&1 && ok=0
  done
  "$XTOOL" >/dev/null 2>&1 || ok=0
  "$XTOOL" precomp -h >/dev/null 2>&1 || ok=0
  if [ $ok = 1 ]; then
    echo "-- -t validado (y tope con nota), opcion mala no borra la salida, -m desconocido se salta con aviso, orden sin archivos sale con 1: ok --"; pass=$((pass+1))
  else echo "-- *** -t / orden sin archivos: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi

# --- analyze ----------------------------------------------------------------
# Hasta 0.9.9b analyze comparaba el tamano del .ytp, que CRECE cuando un codec
# funciona (guarda los streams desempacados): sobre 200 streams deflate decia
# "No codec improved this file". Ahora compara el tamano despues de -l#. Un
# archivo de texto deflateado tiene que recomendar zlib o preflate, verificado;
# uno aleatorio, ningun codec.
if [ -x "$XTOOL" ] && [ "${ALLOW_MISSING_CODECS:-0}" != "1" ]; then
  python3 - "$WORK" <<'PYEOF'
import random, sys, zlib
random.seed(4); d = sys.argv[1]
words = [''.join(random.choice('abcdefghijklmnop') for _ in range(random.randint(3, 9))) for _ in range(3000)]
out = bytearray()
for i in range(30):
    c = zlib.compress(' '.join(random.choice(words) for _ in range(4000)).encode(), 6)
    out += b'BLOB' + len(c).to_bytes(4, 'little') + c
open(d + '/an_text.bin', 'wb').write(out)
open(d + '/an_rand.bin', 'wb').write(random.randbytes(300000))
PYEOF
  "$XTOOL" analyze -mzlib+preflate+zstd+lz4 -l1 "$WORK/an_text.bin" > "$WORK/an1.log" 2>&1; a1=$?
  "$XTOOL" analyze -mzlib+preflate+zstd+lz4 -l1 "$WORK/an_rand.bin" > "$WORK/an2.log" 2>&1; a2=$?
  if [ $a1 = 0 ] && grep -qE 'Recommended: ytool precomp -m(zlib|preflate)' "$WORK/an1.log" \
     && grep -q 'decodes back byte for byte' "$WORK/an1.log" && [ $a2 = 0 ] \
     && grep -q 'No codec makes this file smaller' "$WORK/an2.log"; then
    echo "-- analyze: recomienda zlib/preflate sobre texto deflateado (verificado), nada sobre aleatorio --"; pass=$((pass+1))
  else
    echo "-- *** analyze: recomendacion equivocada *** --"; sed 's/^/   /' "$WORK/an1.log" "$WORK/an2.log" | tail -20; fail=$((fail+1))
  fi
fi
# 0.9.9n: analyze con una carpeta ("analyze takes one file" hasta 0.9.9m), y
# una muestra que empieza donde empieza un paquete Unity: sobre TUNIC.tar
# (1,65 GB) ninguno de los 8 trozos tenia su tabla y -munity "no streams".
if [ -x "$XTOOL" ] && [ "${ALLOW_MISSING_CODECS:-0}" != "1" ] && [ -f "$WORK/an_text.bin" ]; then
  rm -rf "$WORK/an_dir"; mkdir -p "$WORK/an_dir/sub" "$WORK/an_dir/vacia"
  head -c 400000 "$WORK/an_text.bin" > "$WORK/an_dir/a.bin"
  tail -c +400001 "$WORK/an_text.bin" > "$WORK/an_dir/sub/b.bin"
  "$XTOOL" analyze -mzlib+preflate -l1 "$WORK/an_dir" > "$WORK/an3.log" 2>&1; a3=$?
  a4=0
  if [ -f "$CORPUS/78_unity_v7.bin" ]; then
    python3 - "$WORK" "$CORPUS/78_unity_v7.bin" <<'PYEOF'
import random, sys
random.seed(5); d = sys.argv[1]; u = open(sys.argv[2], 'rb').read()
# el paquete a 8,5 MB + 3: entre el 1.er trozo de 8 MB (0-8) y el 2.o (9,9-17,9)
open(d + '/an_big.bin', 'wb').write(random.randbytes(17 * 2**19 + 3) + u + random.randbytes(70 * 2**20))
PYEOF
    "$XTOOL" analyze -munity -l1 "$WORK/an_big.bin" > "$WORK/an4.log" 2>&1; a4=$?
    { [ $a4 = 0 ] && grep -q 'Unity bundles [0-9.]* MB' "$WORK/an4.log" \
      && grep -qE '^  unity +[1-9][0-9]* / ' "$WORK/an4.log"; } || a4=1
    rm -f "$WORK/an_big.bin"
  fi
  if [ $a3 = 0 ] && grep -q '(folder, 3 files' "$WORK/an3.log" \
     && grep -qE 'Recommended: ytool precomp -m(zlib|preflate)' "$WORK/an3.log" \
     && grep -q 'decodes back byte for byte' "$WORK/an3.log" && [ $a4 = 0 ]; then
    echo "-- analyze: una carpeta, y la muestra empieza en el paquete Unity --"; pass=$((pass+1))
  else
    echo "-- *** analyze: carpeta o paquete Unity en la muestra *** --"; sed 's/^/   /' "$WORK/an3.log" "$WORK/an4.log" 2>/dev/null | tail -30; fail=$((fail+1))
  fi
fi
# 0.9.9an: analyze busca donde esta cada tipo de dato en toda la entrada. Los
# 8 trozos fijos de antes se saltaban los streams juntos en un punto, y un
# stream largo salia cortado (Timberborn: "No codec makes this folder smaller",
# y preflate le quitaba el 6 %). Seis casos: streams juntos, un
# stream de 20 MB (que ademas necesita -c mayor que 16mb) y 30 MB repetidos a
# mas de 64 MB. Los tres son aleatorio salvo eso.
if [ -x "$XTOOL" ] && [ "${ALLOW_MISSING_CODECS:-0}" != "1" ]; then
  python3 - "$WORK" <<'PYEOF'
import random, sys, zlib
random.seed(7); d = sys.argv[1]; M = 1 << 20; R = random.randbytes
words = [''.join(random.choice('abcdefghijklmnop') for _ in range(random.randint(3, 9))) for _ in range(3000)]
text = lambda n: ' '.join(random.choice(words) for _ in range(n)).encode()
open(d + '/an_clus.bin', 'wb').write(R(9 * M) + b''.join(b'BLOB' + zlib.compress(text(4000), 6) for _ in range(90)) + R(100 * M))
c = zlib.compress(' '.join(random.choices(words, k=6400000)).encode(), 1)
assert 17 * M < len(c) < 31 * M, len(c)
open(d + '/an_long.bin', 'wb').write(R(30 * M) + c + R(60 * M))
r = R(30 * M)
open(d + '/an_far.bin', 'wb').write(r + R(66 * M) + r)
# streams de ~1 MB que cruzan una frontera de 1 MB: cortados, no se cuentan
o = b''.join(R(6 * M - 300000 + 7919 * i) + zlib.compress(b' '.join(R(1).hex().encode() * 9 for _ in range(270000)), 1) for i in range(12))
open(d + '/an_cross.bin', 'wb').write(o + R(2 * M))
open(d + '/an_full.bin', 'wb').write(R(5 * M) + c)
# WAV de 20 MB, mas que los 16 de precomp, entre 60 MB de ruido
import array, math, struct
a = array.array('h', (int(9000 * math.sin(i / 17) + 4000 * math.sin(i / 91.3)) + random.randrange(-40, 40) for i in range(1 << 20))).tobytes() * 10
open(d + '/an_wav.bin', 'wb').write(R(30 * M) + b'RIFF' + struct.pack('<I', 36 + len(a)) + b'WAVEfmt ' + struct.pack('<IHHIIHH', 16, 1, 2, 44100, 176400, 4, 16) + b'data' + struct.pack('<I', len(a)) + a + R(30 * M))
PYEOF
  aok=1; awhy=""
  for f in clus long far cross full; do
    { "$XTOOL" analyze -mzlib+lz4 -l1 -t2 "$WORK/an_$f.bin" > "$WORK/an_$f.log" 2>&1; echo $? > "$WORK/an_$f.rc"; } &
  done
  { "$XTOOL" analyze -mflac -l1 -t2 "$WORK/an_wav.bin" > "$WORK/an_wav.log" 2>&1; echo $? > "$WORK/an_wav.rc"; } &
  wait
  for f in clus long far cross full wav; do
    [ "$(cat "$WORK/an_$f.rc")" = 0 ] || { aok=0; awhy="$awhy $f-rc"; }
  done
  grep -qE 'deflate [0-9.]+ MB, the rest' "$WORK/an_clus.log" && grep -qE '^  zlib +(8[0-9]|90) / ' "$WORK/an_clus.log" \
    && grep -q 'Recommended: ytool precomp -mzlib' "$WORK/an_clus.log" || { aok=0; awhy="$awhy clus"; }
  grep -q 'long deflate streams' "$WORK/an_long.log" && grep -q 'Recommended: ytool precomp -mzlib -c32mb' "$WORK/an_long.log" \
    && grep -q 'decodes back byte for byte' "$WORK/an_long.log" || { aok=0; awhy="$awhy long"; }
  grep -q 'Recommended: ytool precomp -osrep' "$WORK/an_far.log" && grep -qE '  2[0-9]% of the file repeats' "$WORK/an_far.log" \
    || { aok=0; awhy="$awhy far"; }
  # la muestra los tiene enteros: lo estimado es lo real (2% de margen)
  cr=$("$XTOOL" precomp -mzlib -l1 "$WORK/an_cross.bin" - 2>/dev/null | wc -c)
  awk -v r="$cr" '/^  zlib /{ for (i = 2; i < NF; i++) if ($(i + 1) == "MB") { e = $i * 1048576; ok = (e > r * 0.98 && e < r * 1.02) } } END { exit !ok }' "$WORK/an_cross.log" \
    && grep -q 'Recommended: ytool precomp -mzlib' "$WORK/an_cross.log" || { aok=0; awhy="$awhy cross($cr)"; }
  grep -q 'Recommended: ytool precomp -mflac -c32mb' "$WORK/an_wav.log" || { aok=0; awhy="$awhy wav"; }
  # sin muestras (64 MB o menos, o -full) tambien hace falta la -c
  grep -q 'Recommended: ytool precomp -mzlib -c32mb' "$WORK/an_full.log" || { aok=0; awhy="$awhy full"; }
  if [ $aok = 1 ]; then
    echo "-- analyze: streams juntos en un punto, uno de 20 MB (-c32mb) y repetidos lejos (-osrep): los ve --"; pass=$((pass+1))
  else
    echo "-- *** analyze: no vio lo que hay ($awhy) *** --"; tail -n 12 "$WORK"/an_clus.log "$WORK"/an_long.log "$WORK"/an_far.log "$WORK"/an_cross.log "$WORK"/an_full.log "$WORK"/an_wav.log | sed 's/^/   /'; fail=$((fail+1))
  fi
  rm -f "$WORK/an_clus.bin" "$WORK/an_long.bin" "$WORK/an_far.bin" "$WORK/an_cross.bin" "$WORK/an_full.bin" "$WORK/an_wav.bin"
fi
# 0.9.9at: analyze prueba tambien -d (streams dentro de streams) y, sin codec
# que valga, la etapa final; -install:<tiempo> da la menor que descomprime en
# ese tiempo, lo dice si ninguna, y no acepta otra cosa.
if [ -x "$XTOOL" ] && [ "${ALLOW_MISSING_CODECS:-0}" != "1" ]; then
  python3 - "$WORK" <<'PYEOF'
import random, sys, zlib
R = random.Random(9); W = [bytes(R.choices(range(97, 123), k=R.randint(3, 9))) for _ in range(4000)]
t = lambda n: b' '.join(R.choices(W, k=n))
open(sys.argv[1] + '/an_deep.bin', 'wb').write(b''.join(zlib.compress(t(400) + zlib.compress(t(9000), 6) + t(400), 6) for _ in range(12)))
open(sys.argv[1] + '/an_plain.bin', 'wb').write(t(60000))
# mas de 64 MB: con muestras (la estimacion leia fuera de una lista)
open(sys.argv[1] + '/an_samp.bin', 'wb').write(b''.join(zlib.compress(t(9000), 6) for _ in range(40)) + bytes(66 << 20))
PYEOF
  { "$XTOOL" analyze -mzlib -l1 -t2 "$WORK/an_deep.bin" > "$WORK/an_t1.log" 2>&1; echo $? > "$WORK/an_t1.rc"; } &
  { "$XTOOL" analyze -mzlib -t2 -install:1h "$WORK/an_plain.bin" > "$WORK/an_t2.log" 2>&1; echo $? > "$WORK/an_t2.rc"; } &
  { "$XTOOL" analyze -mzlib -l1 -t2 -install:0.001s "$WORK/an_text.bin" > "$WORK/an_t3.log" 2>&1; echo $? > "$WORK/an_t3.rc"; } &
  { "$XTOOL" analyze -install:pronto "$WORK/an_plain.bin" > "$WORK/an_t4.log" 2>&1; echo $? > "$WORK/an_t4.rc"; } &
  { "$XTOOL" analyze -mzlib -l1 -t2 -install:1h "$WORK/an_samp.bin" > "$WORK/an_t5.log" 2>&1; echo $? > "$WORK/an_t5.rc"; } &
  wait
  aok=1; awhy=""
  { [ "$(cat "$WORK/an_t5.rc")" = 0 ] && grep -q 'tried on samples' "$WORK/an_t5.log" && grep -q 'decodes within 1h' "$WORK/an_t5.log" \
    && grep -q 'decodes in about .* on this PC' "$WORK/an_t5.log" && grep -q 'decodes back byte for byte' "$WORK/an_t5.log"; } || { aok=0; awhy="$awhy muestras"; }
  { [ "$(cat "$WORK/an_t1.rc")" = 0 ] && grep -qE 'Recommended: ytool precomp -mzlib .*-d1' "$WORK/an_t1.log" \
    && grep -q 'decodes back byte for byte' "$WORK/an_t1.log"; } || { aok=0; awhy="$awhy profundidad"; }
  { [ "$(cat "$WORK/an_t2.rc")" = 0 ] && grep -q 'only the final stage counts' "$WORK/an_t2.log" \
    && grep -qE 'Recommended: ytool precomp -' "$WORK/an_t2.log" && ! grep -q 'Recommended:.* -m' "$WORK/an_t2.log" \
    && grep -q 'smallest found that decodes within 1h' "$WORK/an_t2.log" \
    && grep -q 'decodes back byte for byte' "$WORK/an_t2.log"; } || { aok=0; awhy="$awhy sin-codec"; }
  { [ "$(cat "$WORK/an_t3.rc")" = 0 ] && grep -q 'None decodes within' "$WORK/an_t3.log" \
    && grep -q 'Recommended: ytool precomp' "$WORK/an_t3.log"; } || { aok=0; awhy="$awhy limite-imposible"; }
  { [ "$(cat "$WORK/an_t4.rc")" = 1 ] && grep -q 'install:2m' "$WORK/an_t4.log"; } || { aok=0; awhy="$awhy limite-malo"; }
  if [ $aok = 1 ]; then echo "-- analyze: -d1, la etapa final sin codec y -install --"; pass=$((pass+1))
  else echo "-- *** analyze: falla$awhy *** --"; tail -n 14 "$WORK"/an_t[1-5].log | sed 's/^/   /'; fail=$((fail+1)); fi
  rm -f "$WORK/an_deep.bin" "$WORK/an_plain.bin" "$WORK/an_samp.bin"
fi
# 0.9.9an: -l# no acababa nunca (fast-lzma2 1.2.1; arreglado en la 1.2.2) si
# 0.9.9au analyze: lo desempacado que se repite lejos no se ve en las muestras
# (un juego con 485 MB de PNG casi iguales: 607 MB estimados, 370 reales). Con
# mucho que desempacar prueba toda la entrada con -osrep: 128 streams, los 64
# ultimos casi iguales a los primeros pero comprimidos distinto. Lo estimado es
# lo real (3% de margen); si no hay tiempo, lo dice; y cancelado en plena prueba
# no deja nada. Un codec lento (ppa, con el limite bajado a 1 s) se mide en unos
# MB en vez de quedar en "too slow".
if [ -x "$XTOOL" ] && [ "${ALLOW_MISSING_CODECS:-0}" != "1" ]; then
  python3 - "$WORK" <<'PYEOF'
import random, struct, sys, zlib
from operator import sub
d = sys.argv[1]; R = random.Random(11)
body = [R.randbytes(600000).hex().encode() for _ in range(64)]
with open(d + '/an_rep.bin', 'wb') as f:
    for v in range(2):
        for i, b in enumerate(body):
            f.write(b'BLOB' + zlib.compress(b'%d-%d ' % (v, i) * (40 + 9 * v) + b, 6 - v))
# 64 streams que no comprimen mas, y los mismos otra vez: -osrep solo basta
body = [zlib.compress(R.randbytes(600000).translate(bytes(i & 127 for i in range(256)))) for _ in range(64)]
open(d + '/an_dup.bin', 'wb').write(b''.join(b'BLOB' + b for b in body + body))
W, H = 1024, 512
low = bytes(i & 7 for i in range(256))
dif = [(i + 3 if i < 8 else i - 13) & 255 for i in range(16)]   # por diferencia, de -7 a 7
ch = lambda t, x: struct.pack('>I', len(x)) + t + x + struct.pack('>I', zlib.crc32(t + x))
def row():
    n = R.randbytes(W * 3).translate(low)
    return b'\1' + n[:3] + bytes(map(dif.__getitem__, map(sub, n[3:], n)))
png = lambda: b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(b''.join(row() for _ in range(H)), 6)) + ch(b'IEND', b'')
open(d + '/an_png.bin', 'wb').write(b''.join(png() for _ in range(14)))
PYEOF
  mkdir -p "$WORK/an_tmp"
  # de uno en uno: cada analyze ya lanza varios precomp
  "$XTOOL" analyze -mzlib -l1 -t2 "$WORK/an_rep.bin" > "$WORK/an_u1.log" 2>&1; echo $? > "$WORK/an_u1.rc"
  YTOOL_ANALYZE_WHOLE=1 "$XTOOL" analyze -mzlib -l1 -t2 "$WORK/an_rep.bin" > "$WORK/an_u2.log" 2>&1; echo $? > "$WORK/an_u2.rc"
  YTOOL_ANALYZE_SLOW=1 "$XTOOL" analyze -t2 "$WORK/an_png.bin" > "$WORK/an_u3.log" 2>&1; echo $? > "$WORK/an_u3.rc"
  "$XTOOL" analyze -mzlib -t2 "$WORK/an_dup.bin" > "$WORK/an_u5.log" 2>&1; echo $? > "$WORK/an_u5.rc"
  YTOOL_ANALYZE_WHOLE=1 "$XTOOL" analyze -mzlib -l1 -t2 "$WORK/an_dup.bin" > "$WORK/an_u6.log" 2>&1; echo $? > "$WORK/an_u6.rc"
  if [ $LINUX = 1 ]; then
    TMPDIR="$WORK/an_tmp" "$XTOOL" analyze -mzlib -l1 -t2 "$WORK/an_rep.bin" > "$WORK/an_u4.log" 2>&1 & p=$!
    # el fin sin haberlo probado, o la prueba
    while kill -0 $p 2>/dev/null && ! grep -qE '^  \(no codec\) -l1' "$WORK/an_u4.log"; do sleep 0.1; done
    sleep 1; kill -TERM $p 2>/dev/null; wait $p; echo $? > "$WORK/an_u4.rc"
  fi
  aok=1; awhy=""
  rr=$("$XTOOL" precomp -mzlib -osrep -l9 -t2 "$WORK/an_rep.bin" - 2>/dev/null | wc -c)
  { [ "$(cat "$WORK/an_u1.rc")" = 0 ] && grep -qE 'Recommended: ytool precomp -mzlib .*-osrep' "$WORK/an_u1.log" \
    && grep -q 'decodes back byte for byte' "$WORK/an_u1.log" \
    && awk -v r="$rr" '/^Recommended/{ g = 1; next } g { for (i = 1; i < NF; i++) if ($(i + 1) == "MB") { e = $i * 1048576; ok = (e > r * 0.97 && e < r * 1.03); exit } } END { exit !ok }' "$WORK/an_u1.log"; } \
    || { aok=0; awhy="$awhy lejos($rr)"; }
  { [ "$(cat "$WORK/an_u2.rc")" = 0 ] && grep -q 'not tried on all of it' "$WORK/an_u2.log" \
    && grep -q 'Recommended: ytool precomp -mzlib' "$WORK/an_u2.log"; } || { aok=0; awhy="$awhy sin-tiempo"; }
  # desempacarlo no aporta nada que -osrep no quite; y sin tiempo para verlo, lo dice
  { [ "$(cat "$WORK/an_u5.rc")" = 0 ] && grep -q 'Recommended: ytool precomp -osrep' "$WORK/an_u5.log" \
    && grep -q 'decodes back byte for byte' "$WORK/an_u5.log"; } || { aok=0; awhy="$awhy repetido"; }
  { [ "$(cat "$WORK/an_u6.rc")" = 0 ] && grep -q 'hint: .*not tried on all of it' "$WORK/an_u6.log"; } \
    || { aok=0; awhy="$awhy sin-tiempo-sin-codec"; }
  if "$XTOOL" help precomp 2>&1 | grep -qE '^ +PNG +ppa *$'; then
    { [ "$(cat "$WORK/an_u3.rc")" = 0 ] && grep -qE '^  ppa +[1-9][0-9]* / .*%' "$WORK/an_u3.log" \
      && grep -qE '(measured on a few MB|counts as no codec).* ppa' "$WORK/an_u3.log"; } || { aok=0; awhy="$awhy lento"; }
  fi
  if [ $LINUX = 1 ]; then
    { [ "$(cat "$WORK/an_u4.rc")" = 130 ] && [ -z "$(ls -A "$WORK/an_tmp")" ]; } || { aok=0; awhy="$awhy cancelar"; }
  fi
  if [ $aok = 1 ]; then echo "-- analyze: lo que se repite lejos ya desempacado, un codec lento y cancelar --"; pass=$((pass+1))
  else echo "-- *** analyze: falla$awhy *** --"; tail -n 24 "$WORK"/an_u[1-6].log | sed 's/^/   /'; fail=$((fail+1)); fi
  rm -f "$WORK/an_rep.bin" "$WORK/an_png.bin" "$WORK/an_dup.bin"
fi
# 0.9.9an: -l# no acababa nunca (fast-lzma2 1.2.1, contrib/patch_flzma2.py) si
# un patron de 2 bytes repetido empezaba justo donde empieza un bloque suyo:
# con -l1, en 1 MB y luego cada 896 KB, con reinicio cada 4. El patron va en 40
# fronteras con desfase 0 a 39, para que en alguna caiga justo aunque cambie la
# cabecera del .ytp (con la 0.9.9am era 20).
if [ -x "$XTOOL" ]; then
  python3 - "$WORK/l2rep.bin" <<'PYEOF'
import random, sys
random.seed(2); C = 3801088
pos = [k // 3 * C + (1048576, 1966080, 2883584)[k % 3] - k for k in range(40)]
x = bytearray(random.randbytes(pos[-1] + (1 << 20)))
for p in pos: x[p - 1:p + 600] = b' ' + b'1 ' * 300
open(sys.argv[1], 'wb').write(x)
PYEOF
  timeout 120 "$XTOOL" precomp -c64mb -l1 -t2 "$WORK/l2rep.bin" "$WORK/l2rep.ytp" > "$WORK/l2rep.log" 2>&1; lr=$?
  if [ $lr = 0 ] && "$XTOOL" decode "$WORK/l2rep.ytp" "$WORK/l2rep.out" >> "$WORK/l2rep.log" 2>&1 \
     && cmp -s "$WORK/l2rep.bin" "$WORK/l2rep.out"; then
    echo "-- -l1: patron de 2 bytes en la frontera de un bloque: acaba y vuelve igual --"; pass=$((pass+1))
  else
    echo "-- *** -l1: patron de 2 bytes en la frontera de un bloque (precomp $lr) *** --"; tail -n 5 "$WORK/l2rep.log" | sed 's/^/   /'; fail=$((fail+1))
  fi
  rm -f "$WORK/l2rep.bin" "$WORK/l2rep.ytp" "$WORK/l2rep.out"
fi
# 0.9.9p: lz4 que ni el lz4 actual ni el viejo rehacen exacto, con parche:
# el parche se hacia contra la salida del lz4 viejo y el decode rehacia con el
# actual (precomp salia 0 y el .ytp no se descomprimia). Paquete Unity con
# bloques lz4 de aceleracion 2 y lz4hc nivel 10, hecho con el liblz4 del sistema.
if [ -x "$XTOOL" ] && [ "${ALLOW_MISSING_CODECS:-0}" != "1" ]; then
  if python3 - "$WORK/lzpatch.bin" "$(dirname "$0")" <<'PYEOF2' 2>/dev/null
import sys, ctypes, ctypes.util, struct
sys.path.insert(0, sys.argv[2])
import gen_corpus as g
L = ctypes.CDLL(ctypes.util.find_library('lz4'))
def comp(raw, hc):
    cap = len(raw) + len(raw)//255 + 64
    out = ctypes.create_string_buffer(cap)
    n = L.LZ4_compress_HC(raw, out, len(raw), cap, 10) if hc else L.LZ4_compress_fast(raw, out, len(raw), cap, 2)
    return out.raw[:n]
data = b''.join(g._discriminating_payload(1234 + i) for i in range(8))
blocks, table = [], []
for i in range(8):
    raw = data[i*131072:(i+1)*131072]
    t = 2 if i % 2 == 0 else 3
    c = comp(raw, t == 3)
    blocks.append(c); table.append(struct.pack('>IIH', len(raw), len(c), t | 0x40))
total = sum(map(len, blocks))
info = bytes(16) + struct.pack('>i', len(table)) + b''.join(table) + struct.pack('>i', 1) + struct.pack('>qqI', 0, total, 4) + b'CAB-test\0'
cinfo = comp(info, True)
head = b'UnityFS\0' + struct.pack('>I', 7) + b'5.x.x\0' + b'2020.3.17f1\0'
pre = (len(head) + 20 + 15)//16*16
hdr = head + struct.pack('>qIII', pre + len(cinfo) + total, len(cinfo), len(info), 3 | 0x40)
hdr += bytes(pre - len(hdr))
open(sys.argv[1], 'wb').write(b'\x11'*1000 + hdr + cinfo + b''.join(blocks) + b'\x22'*1000)
PYEOF2
  then
    "$XTOOL" precomp -munity -t1 -df100p -v "$WORK/lzpatch.bin" "$WORK/lzpatch.ytp" > "$WORK/lzpatch.log" 2>&1; lp=$?
    "$XTOOL" decode "$WORK/lzpatch.ytp" "$WORK/lzpatch.out" >> "$WORK/lzpatch.log" 2>&1; ld=$?
    if [ $lp = 0 ] && [ $ld = 0 ] && grep -q 'Patched' "$WORK/lzpatch.log" && cmp -s "$WORK/lzpatch.bin" "$WORK/lzpatch.out"; then
      echo "-- lz4 con parche tras el lz4 viejo: se descomprime --"; pass=$((pass+1))
    else
      echo "-- *** lz4 con parche tras el lz4 viejo: precomp=$lp decode=$ld *** --"; tail -5 "$WORK/lzpatch.log" | sed 's/^/   /'; fail=$((fail+1))
    fi
    rm -f "$WORK/lzpatch."*
  else
    echo "aviso: sin liblz4 del sistema, se omite la prueba de lz4 con parche" >&2
  fi
fi
# 0.9.9n: -nocolor, antes o despues del comando: sin codigos de color en una
# terminal (script da una), y no lo toma por el comando ni por un archivo
if [ -x "$XTOOL" ] && command -v script >/dev/null 2>&1 && [ -f "$CORPUS/20_zlib_streams.bin" ]; then
  nc1=$(script -qc "\"$XTOOL\" -nocolor precomp -t1 -mzlib \"$CORPUS/20_zlib_streams.bin\" \"$WORK/nc1.ytp\"" /dev/null | grep -c $'\e\[')
  nc2=$(script -qc "\"$XTOOL\" precomp -t1 -mzlib --no-color \"$CORPUS/20_zlib_streams.bin\" \"$WORK/nc2.ytp\"" /dev/null | grep -c $'\e\[')
  nc3=$(script -qc "\"$XTOOL\" precomp -t1 -mzlib \"$CORPUS/20_zlib_streams.bin\" \"$WORK/nc3.ytp\"" /dev/null | grep -c $'\e\[')
  "$XTOOL" -nocolor decode "$WORK/nc1.ytp" "$WORK/nc1.out" >/dev/null 2>&1
  if [ "$nc1" = 0 ] && [ "$nc2" = 0 ] && [ "$nc3" -gt 0 ] && cmp -s "$WORK/nc1.out" "$CORPUS/20_zlib_streams.bin" \
     && cmp -s "$WORK/nc1.ytp" "$WORK/nc3.ytp"; then
    echo "-- -nocolor: sin colores antes o despues del comando, mismo .ytp --"; pass=$((pass+1))
  else
    echo "-- *** -nocolor: colores $nc1/$nc2 (sin opcion: $nc3) o .ytp distinto *** --"; fail=$((fail+1))
  fi
  rm -f "$WORK"/nc*.ytp "$WORK/nc1.out"
fi
# -mlz4 sin tamano: el escaner de bloques crudos decodificaba basura sin
# limites (18 s sobre 20 KB con -t>1, mas de 10 minutos sobre 2 MB)
if [ -x "$XTOOL" ] && [ -f "$CORPUS/10_random_2m.bin" ]; then
  S0=$(date +%s); "$XTOOL" precomp -mlz4 -t4 "$CORPUS/10_random_2m.bin" "$WORK/lz4r.ytp" >/dev/null 2>&1; S1=$(date +%s)
  if [ $((S1 - S0)) -le 10 ]; then echo "-- -mlz4 sobre 2 MB aleatorios: $((S1 - S0)) s --"; pass=$((pass+1))
  else echo "-- *** -mlz4 sobre 2 MB aleatorios tardo $((S1 - S0)) s *** --"; fail=$((fail+1)); fi
fi

# --- libsrep: srep como libreria, con prioridad sobre el programa -------------
# LIBSREP=<libsrep.so de srep-builds 3.97+>. Con la libreria junto a ytool y un
# srep64 falso que siempre falla, -dd3/-dd5 tienen que funcionar (se usa la
# libreria) y dar el mismo .ytp que el programa con la misma semilla.
if [ -x "$XTOOL" ] && [ -f "${LIBSREP:-}" ] && [ -f "$XDIR/srep64" ] && [ -f "$CORPUS/23_dup_streams.bin" ]; then
  LB="$WORK/libsrep"; rm -rf "$LB"; mkdir -p "$LB/lib" "$LB/prog"; lok=1
  for d in lib prog; do cp "$XABS" "$LB/$d/ytool"; cp "$XDIR"/*.so "$LB/$d/" 2>/dev/null; rm -f "$LB/$d/libsrep.so"; done
  cp "$LIBSREP" "$LB/lib/libsrep.so"
  printf '#!/bin/sh\necho "  ERROR! the program ran instead of the library" >&2\nexit 4\n' > "$LB/lib/srep64"; chmod +x "$LB/lib/srep64"
  cp "$XDIR/srep64" "$LB/prog/srep64"
  K=0011223344556677889900112233445566778899001122334455667788990011
  for m in -dd3 -dd5; do
    for d in lib prog; do
      "$LB/$d/ytool" precomp -mzlib $m -seed$K "$CORPUS/23_dup_streams.bin" "$LB/$d$m.ytp" > "$LB/$d.log" 2>&1 \
        && "$LB/$d/ytool" decode "$LB/$d$m.ytp" "$LB/$d.out" >/dev/null 2>&1 \
        && cmp -s "$CORPUS/23_dup_streams.bin" "$LB/$d.out" || { lok=0; echo "   libsrep $d $m: $(tail -1 "$LB/$d.log")"; }
    done
    cmp -s "$LB/lib$m.ytp" "$LB/prog$m.ytp" || { lok=0; echo "   libsrep $m: the library's .ytp differs from the program's"; }
  done
  if [ "$lok" = 1 ]; then echo "-- libsrep: usada antes que el programa, mismos bytes (-dd3, -dd5) --"; pass=$((pass+1))
  else echo "-- *** libsrep: fallo *** --"; fail=$((fail+1)); fi
fi

# --- carpetas: lo que decode puede arreglar sin cambiar el formato (0.9.9f) ---
# Datos de carpeta (Word largo, nombre, Int64 tamano, datos) metidos en un .ytp
# como archivo y decodificados a una carpeta: un nombre con '\' (carpeta hecha
# en Windows) es una subcarpeta; '..' y rutas absolutas se rechazan sin
# escribir fuera; una carpeta de entrada vacia lo dice.
if [ -x "$XTOOL" ] && [ "$(uname -s)" = Linux ]; then
  FD="$WORK/folders"; rm -rf "$FD"; mkdir -p "$FD"; fok=1
  python3 - "$FD" <<'PY'
import struct, sys, os
d = sys.argv[1]
def mk(name, items):
    b = b''
    for n, data in items:
        b += struct.pack('<H', len(n)) + n + struct.pack('<q', len(data)) + data
    open(os.path.join(d, name), 'wb').write(b)
mk('win.dat', [(b'sub\\b.txt', b'hola'), (b'c.txt', b'chau')])
mk('evil.dat', [(b'ok.txt', b'x'), (b'../evil.txt', b'pwned')])
mk('abs.dat', [(b'/tmp/ytool-abs-test.txt', b'pwned')])
PY
  for f in win evil abs; do
    # from stdin: no file name in the .ytp (0.9.9i), so decode into an
    # existing folder takes the data as a folder's, as for a 0.9.9h .ytp
    "$XTOOL" precomp - "$FD/$f.ytp" < "$FD/$f.dat" >/dev/null 2>&1; mkdir -p "$FD/out_$f"
    "$XTOOL" decode "$FD/$f.ytp" "$FD/out_$f" > "$FD/$f.log" 2>&1
  done
  { [ -f "$FD/out_win/sub/b.txt" ] && [ -f "$FD/out_win/c.txt" ]; } || { fok=0; echo "-- *** carpetas: el nombre con '\\' no es una subcarpeta *** --"; }
  { grep -q "unsafe file name" "$FD/evil.log" && [ ! -e "$FD/evil.txt" ]; } || { fok=0; echo "-- *** carpetas: '..' no se rechazo *** --"; }
  { grep -q "unsafe file name" "$FD/abs.log" && [ ! -e /tmp/ytool-abs-test.txt ]; } || { fok=0; echo "-- *** carpetas: ruta absoluta no se rechazo *** --"; }
  mkdir -p "$FD/vacia"; vo="$("$XTOOL" precomp "$FD/vacia" "$FD/v.ytp" 2>&1)"   # exit 1: no pipeline (pipefail)
  echo "$vo" | grep -q "no files in" || { fok=0; echo "-- *** carpetas: carpeta vacia sin mensaje *** --"; }
  if [ "$fok" = 1 ]; then echo "-- carpetas: separador de Windows, '..' y rutas absolutas rechazadas, carpeta vacia: ok --"; pass=$((pass+1)); else fail=$((fail+1)); fi
fi

# --- carpetas y cancelacion (0.9.9k) ------------------------------------------
# Lo que la prueba de carpetas de 0.9.9j encontro: -d1 decodificaba mal un .ytp
# con varios streams (exit 0), carpetas vacias perdidas, archivos mas grandes
# que ya estaban no se recortaban, enlaces en bucle, un nombre con '\', salida
# sin permiso, temporales en el directorio actual. Y la cancelacion: Ctrl+C /
# SIGTERM borra temporales y la salida a medias (exit 130); los que dejo un
# kill -9 los borra la corrida siguiente.
if [ -x "$XTOOL" ] && [ "$(uname -s)" = Linux ]; then
  KD="$WORK/k"; rm -rf "$KD"; mkdir -p "$KD/in/sub/vacia" "$KD/in/otra_vacia"; kok=1
  G="$ROOT/tests/golden/inputs"
  cp "$G/21_zlib_many.bin" "$KD/in/a.bin"; cp "$G/20_zlib_streams.bin" "$KD/in/sub/b.bin"
  cp "$G/24_zlib_mixed.bin" "$KD/in/sub/c.bin"; echo hola > "$KD/in/t.txt"
  # -d1 con varios streams, y las carpetas vacias
  "$XTOOL" precomp -mzlib -d1 "$KD/in" "$KD/d1.ytp" >/dev/null 2>&1 &&
    "$XTOOL" decode "$KD/d1.ytp" "$KD/d1o" >/dev/null 2>&1 && diff -r "$KD/in" "$KD/d1o" >/dev/null ||
    { kok=0; echo "-- *** 0.9.9k: carpeta con -d1 (o sus carpetas vacias) no vuelve igual *** --"; }
  # sobre archivos mas grandes que ya estaban
  mkdir -p "$KD/ow/sub"; head -c 900000 /dev/zero > "$KD/ow/a.bin"; head -c 900000 /dev/zero > "$KD/ow/t.txt"
  "$XTOOL" decode "$KD/d1.ytp" "$KD/ow" >/dev/null 2>&1 && cmp -s "$KD/in/a.bin" "$KD/ow/a.bin" && cmp -s "$KD/in/t.txt" "$KD/ow/t.txt" ||
    { kok=0; echo "-- *** 0.9.9k: decode sobre archivos mas grandes deja basura al final *** --"; }
  # enlaces: bucle y roto, avisados y saltados
  mkdir -p "$KD/sl/d"; echo x > "$KD/sl/d/f"; ln -s .. "$KD/sl/d/padre"; ln -s nada "$KD/sl/roto"
  so="$(timeout 60 "$XTOOL" precomp -mzlib "$KD/sl" "$KD/sl.ytp" 2>&1)"
  { echo "$so" | grep -q "a link to a folder above it" && echo "$so" | grep -q "a link to nothing" && [ -s "$KD/sl.ytp" ]; } ||
    { kok=0; echo "-- *** 0.9.9k: enlaces en bucle o rotos *** --"; }
  # un nombre con '\': error claro, no un archivo perdido
  mkdir -p "$KD/bs"; echo x > "$KD/bs/a\\b.txt"
  bo="$("$XTOOL" precomp -mzlib "$KD/bs" "$KD/bs.ytp" 2>&1)"; brc=$?
  { [ $brc != 0 ] && echo "$bo" | grep -q 'cannot be stored' && [ ! -e "$KD/bs.ytp" ]; } ||
    { kok=0; echo "-- *** 0.9.9k: nombre con '\\' (exit $brc) *** --"; }
  # salida sin permiso: error claro, exit 1
  if [ "$(id -u)" != 0 ]; then
    mkdir -p "$KD/ro"; chmod 555 "$KD/ro"
    "$XTOOL" decode "$KD/d1.ytp" "$KD/ro" >/dev/null 2>&1 && { kok=0; echo "-- *** 0.9.9k: decode a carpeta sin permiso dio exit 0 *** --"; }
    chmod 755 "$KD/ro"
    # temporales junto a la salida: -dd desde un directorio actual de solo lectura
    mkdir -p "$KD/rocwd" "$KD/outd"; chmod 555 "$KD/rocwd"
    ( cd "$KD/rocwd" && "$XTOOL" precomp -mzlib -dd "$KD/in" "$KD/outd/x.ytp" >/dev/null 2>&1 &&
      "$XTOOL" decode "$KD/outd/x.ytp" "$KD/outd/x" >/dev/null 2>&1 ) && diff -r "$KD/in" "$KD/outd/x" >/dev/null &&
      [ -z "$(find "$KD/outd" "$KD/rocwd" -name 'ytool_*')" ] ||
      { kok=0; echo "-- *** 0.9.9k: -dd con el directorio actual de solo lectura, o quedaron temporales *** --"; }
    chmod 755 "$KD/rocwd"
  fi
  # cancelacion: SIGINT y SIGTERM a mitad de un precomp -dd
  mkdir -p "$KD/c"; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do cat "$G"/2*.bin; done > "$KD/c/big.bin"
  for sig in INT TERM; do
    rm -f "$KD/c/o.ytp"
    ( cd "$KD/c" && exec "$XTOOL" precomp -mzlib -t1 -dd big.bin o.ytp >log 2>&1 ) & cp=$!
    for i in $(seq 50); do [ -e "$KD/c/o.ytp" ] && break; sleep 0.05; done
    kill -$sig $cp 2>/dev/null; wait $cp; crc=$?
    if [ $crc = 0 ]; then echo "   (0.9.9k: cancelacion $sig: termino antes de la senal, no se prueba)"; continue; fi
    { [ $crc = 130 ] && grep -q Cancelled "$KD/c/log" && [ ! -e "$KD/c/o.ytp" ] && [ -z "$(find "$KD/c" -name 'ytool_*')" ]; } ||
      { kok=0; echo "-- *** 0.9.9k: cancelacion $sig: exit $crc, o quedaron archivos: $(ls "$KD/c" | tr '\n' ' ') *** --"; }
  done
  # lo que dejo un kill -9 (proceso que ya no existe): la corrida siguiente lo borra
  touch "$KD/outd/ytool_4194301_DEADBEEF-dd.tmp"; mkdir -p "$KD/outd/ytool_4194301_DEADBEEF-srep"
  po="$("$XTOOL" precomp -mzlib "$KD/in/t.txt" "$KD/outd/y.ytp" 2>&1)"
  { echo "$po" | grep -q "left by an earlier ytool run" && [ -z "$(find "$KD/outd" -name 'ytool_4194301*')" ]; } ||
    { kok=0; echo "-- *** 0.9.9k: no borro los temporales de una corrida muerta *** --"; }
  if [ "$kok" = 1 ]; then echo "-- 0.9.9k: carpetas (-d1, vacias, sobrescribir, enlaces, '\\', permisos, temporales) y cancelacion limpia: ok --"; pass=$((pass+1)); else fail=$((fail+1)); fi
fi

# --- 0.9.9x: salida a tuberias y enlaces, .ytp danados, -mlzma sobre ceros -----
if [ -x "$XTOOL" ] && [ "$(uname -s)" = Linux ] && command -v timeout >/dev/null; then
  XD="$WORK/x099"; mkdir -p "$XD"; xok=1; Z="$CORPUS/20_zlib_streams.bin"
  # una FIFO colgaba precomp y decode (FPC la abria antes para leer)
  mkfifo "$XD/ff"
  timeout 60 cat "$XD/ff" > "$XD/a.ytp" &
  timeout 20 "$XTOOL" precomp -mzlib "$Z" "$XD/ff" >/dev/null 2>&1 || { xok=0; echo "-- *** 0.9.9x: precomp a una FIFO *** --"; : > "$XD/ff" & }
  wait
  timeout 60 cat "$XD/ff" > "$XD/a.out" &
  timeout 20 "$XTOOL" decode "$XD/a.ytp" "$XD/ff" >/dev/null 2>&1 || { xok=0; echo "-- *** 0.9.9x: decode a una FIFO *** --"; : > "$XD/ff" & }
  wait
  cmp -s "$Z" "$XD/a.out" || { xok=0; echo "-- *** 0.9.9x: lo que paso por la FIFO no es igual *** --"; }
  # un decode que falla borraba el enlace y dejaba el archivo a medias
  "$XTOOL" precomp -mzlib "$Z" "$XD/z.ytp" >/dev/null 2>&1
  head -c $(($(stat -c %s "$XD/z.ytp") - 9)) "$XD/z.ytp" > "$XD/cut.ytp"
  echo hola > "$XD/real"; ln -s real "$XD/lnk"
  "$XTOOL" decode "$XD/cut.ytp" "$XD/lnk" >/dev/null 2>&1 && { xok=0; echo "-- *** 0.9.9x: un .ytp cortado dio exit 0 *** --"; }
  [ -L "$XD/lnk" ] || { xok=0; echo "-- *** 0.9.9x: un decode fallido borro el enlace *** --"; }
  # tamanos imposibles en la cabecera de un stream: error, nunca un crash
  for m in flac wavpack; do
    [ -f "$CORPUS/60_wav_pcm.bin" ] || continue
    "$XTOOL" precomp -m$m "$CORPUS/60_wav_pcm.bin" "$XD/$m.ytp" >/dev/null 2>&1
    bad="$(timeout 120 python3 - "$XTOOL" "$XD/$m.ytp" "$XD" <<'PYEOF'
import subprocess, sys
from concurrent.futures import ThreadPoolExecutor
y, f, d = sys.argv[1:]
b = open(f, 'rb').read()
def one(c):
    o, v = c
    n = '%s/dmg%d_%d' % (d, o, v[0] + v[3])
    open(n, 'wb').write(b[:o] + v + b[o + 4:])
    r = subprocess.run([y, 'decode', '-t1', n, n + '.out'],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
    return (o, r)
vals = (b'\xff\xff\xff\x7f', b'\x00\x00\x01\x00', b'\xff\xff\xff\xff')
with ThreadPoolExecutor(8) as ex:
    for o, r in ex.map(one, [(o, v) for o in range(60, 125) for v in vals]):
        if r not in (0, 1):
            print('offset', o, 'exit', r)
            break
PYEOF
)"
    [ -z "$bad" ] || { xok=0; echo "-- *** 0.9.9x: .ytp danado con $m: $bad *** --"; }
  done
  # cabeceras LZMA creibles seguidas de ceros o de basura: no son streams
  python3 - "$XD/lz.bin" <<'PYEOF'
import random, struct, sys
r = random.Random(7); o = b''
for i in range(300):
    o += b'\x5d' + struct.pack('<IQ', 1 << 16, 1000 + i) + b'\0' * 3000
    o += b'\x5d' + struct.pack('<IQ', 1 << 16, 1000 + i) + b'\0' + bytes(r.randrange(256) for _ in range(3000))
open(sys.argv[1], 'wb').write(o)
PYEOF
  ls="$("$XTOOL" precomp -mlzma "$XD/lz.bin" "$XD/lz.ytp" 2>&1 | grep -oE 'Streams: [0-9]+ / [0-9]+')"
  [ "$ls" = "Streams: 0 / 0" ] || { xok=0; echo "-- *** 0.9.9x: -mlzma toma ceros o basura por streams ($ls) *** --"; }
  if [ "$xok" = 1 ]; then echo "-- 0.9.9x: FIFO y enlaces como salida, .ytp danado (flac, wavpack), -mlzma sobre ceros: ok --"; pass=$((pass+1)); else fail=$((fail+1)); fi
fi

# --- -ddo: OSREP, dentro de ytool desde 0.9.9f --------------------------------
# imports/OsrepLib.pas: el OSREP de contrib/osrep corre en el proceso. ytool
# solo en una carpeta (sin el programa osrep) hace -ddo de ida y vuelta, con y
# sin -osp, y no deja temporales.
if [ -x "$XTOOL" ] && [ -f "$CORPUS/23_dup_streams.bin" ]; then
  DO="$CORPUS/23_dup_streams.bin"; dok=1
  FK="$WORK/osrepin"; rm -rf "$FK"; mkdir -p "$FK"; cp "$XABS" "$FK/"
  YK="$FK/$(basename "$XABS")"
  for o in "-ddo" "-ddo -ospm3:l64"; do
    ( cd "$FK" && "$YK" precomp -mzlib $o "$DO" do.ytp >/dev/null 2>&1 && \
      "$YK" decode do.ytp do.out >/dev/null 2>&1 ) && \
      cmp -s "$DO" "$FK/do.out" || { dok=0; echo "-- *** -ddo [$o]: fallo *** --"; }
    rm -f "$FK/do.ytp" "$FK/do.out"
  done
  left=$(ls "$FK" | grep -v "^$(basename "$XABS")$")
  [ -z "$left" ] || { dok=0; echo "-- *** -ddo: quedaron $left *** --"; }
  if [ "$dok" = 1 ]; then echo "-- -ddo: OSREP interno, ida y vuelta (con y sin -osp), sin el programa osrep --"; pass=$((pass+1)); else fail=$((fail+1)); fi
fi

# --- -p (prefetch) en el borde de 4 MB --------------------------------------
# -p8mb fallaba (access violation, exit 1, .ytp de 22 bytes): la mitad de -p es
# la cache de escritura, y con exactamente 4 MB (su bloque) TCacheWriteStream
# escribia en un almacenamiento que no habia creado. 4, 8 y 16 MB, ida y vuelta.
PF="$CORPUS/21_zlib_many.bin"
if [ -x "$XTOOL" ] && [ -f "$PF" ]; then
  pok=1
  for p in 4mb 8mb 16mb; do
    "$XTOOL" precomp -mzlib -p$p "$PF" "$WORK/pf.ytp" >/dev/null 2>&1 && \
      "$XTOOL" decode -p$p "$WORK/pf.ytp" "$WORK/pf.out" >/dev/null 2>&1 && \
      cmp -s "$PF" "$WORK/pf.out" || { pok=0; echo "-- *** -p$p: fallo *** --"; }
  done
  if [ "$pok" = 1 ]; then echo "-- -p4mb/-p8mb/-p16mb: ida y vuelta --"; pass=$((pass+1)); else fail=$((fail+1)); fi
fi

# --- reassign, plugins INI, execute, find/extract/erase/replace -------------
# Estas rutas no tenian una sola prueba y escondian bugs reales (2026-11-25):
# un plugin INI perdia todo stream a -t1 (division por cero), un codec de
# plugin por <stdin>/<stdout> daba access violation en Linux y no producia nada
# en Windows, a -t4 se colgaba (pipes heredados entre hijos), "execute" con un
# programa que no escribe nada guardaba un trozo vacio con exit 0 (datos
# perdidos), y -rA=B se ignoraba. Solo Linux: usa gcc y lee "Streams:".
p3_check() { # nombre condicion-ok
  if [ "$2" = 1 ]; then echo "-- $1: ok --"; pass=$((pass+1))
  else echo "-- *** $1: FALLA *** --"; fail=$((fail+1)); fi
}
p3_streams() { tr '\r' '\n' < "$1" | grep -oE "Streams: [0-9]+ / [0-9]+" | tail -1; }
if [ -x "$XTOOL" ] && [ "$(uname -s)" = Linux ] && command -v gcc >/dev/null; then
  P3="$WORK/p3"; mkdir -p "$P3"
  if gcc -O2 tests/helpers/rle.c -o "$P3/rle" && gcc -O2 tests/helpers/xorer.c -o "$P3/xorer"; then
    # reassign: -rzlib=preflate manda los streams de zlib a preflate (0.9.9:
    # "preflate = 6"); un destino que no puede con ellos no procesa ninguno.
    Z="$CORPUS/20_zlib_streams.bin"
    # Needs libpreflate (the CI does not build the plugins): skipped without it.
    # (a file, not /dev/null: ytool locks its output, so two suites at the
    # same time refused each other there and this check was left out)
    "$XTOOL" precomp -mpreflate -t2 "$Z" "$P3/r0.ytp" > "$P3/r0.log" 2>&1
    if [ "$(p3_streams "$P3/r0.log")" = "Streams: 6 / 6" ]; then
      "$XTOOL" precomp -mzlib -rzlib=preflate -t2 "$Z" "$P3/r1.ytp" > "$P3/r1.log" 2>&1
      "$XTOOL" decode "$P3/r1.ytp" "$P3/r1.out" > /dev/null 2>&1
      ok=0; grep -q -- "- preflate = 6 " "$P3/r1.log" && cmp -s "$Z" "$P3/r1.out" && ok=1
      p3_check "reassign -rzlib=preflate (todo a preflate)" $ok
    else
      echo "-- reassign -rzlib=preflate: omitido, preflate no disponible --"
    fi
    "$XTOOL" precomp -mzlib -rzlib=lzo1x -t2 "$Z" "$P3/r2.ytp" > "$P3/r2.log" 2>&1
    "$XTOOL" decode "$P3/r2.ytp" "$P3/r2.out" > /dev/null 2>&1
    ok=0; [ "$(p3_streams "$P3/r2.log")" = "Streams: 0 / 6" ] && cmp -s "$Z" "$P3/r2.out" && ok=1
    p3_check "reassign -rzlib=lzo1x (0 / 6, nada perdido)" $ok
    # 0.9.9au: 'none' tomaba streams comprimidos y el .ytp no se abria (precomp
    # salia con 0). Nada que rehacer: se quedan como estan.
    # (24_zlib_mixed.bin: tiene streams que zlib no rehace)
    for r in -rnone -rzlib=none; do
      ok=1
      "$XTOOL" precomp -mzlib $r -t1 "$CORPUS/24_zlib_mixed.bin" "$P3/r3.ytp" > "$P3/r3.log" 2>&1 &&
        "$XTOOL" decode "$P3/r3.ytp" "$P3/r3.out" > /dev/null 2>&1 && cmp -s "$P3/r3.out" "$CORPUS/24_zlib_mixed.bin" || ok=0
      p3_check "reassign $r (vuelve igual)" $ok
    done

    # -cfgzlib:st<n> (0.9.9): la estrategia de deflate. 24_zlib_mixed.bin tiene
    # un stream Huffman-only: con st2, 0.9.9 procesa solo ese (1 / 8). La
    # estrategia queda en el stream, asi que el decode no necesita la opcion.
    M24="$CORPUS/24_zlib_mixed.bin"
    if [ -f "$M24" ]; then
      "$XTOOL" precomp -mzlib -cfgzlib:st2 -t2 "$M24" "$P3/cf.ytp" > "$P3/cf.log" 2>&1
      "$XTOOL" decode "$P3/cf.ytp" "$P3/cf.out" > /dev/null 2>&1
      ok=0; [ "$(p3_streams "$P3/cf.log")" = "Streams: 1 / 8" ] && cmp -s "$M24" "$P3/cf.out" && ok=1
      p3_check "-cfgzlib:st2 (1 / 8, como 0.9.9)" $ok
    fi

    # -cfgzstd (0.9.9): parametros avanzados. El frame lo escribe la MISMA libzstd
    # que carga ytool (la de al lado del binario, o la del sistema), via ctypes:
    # nivel 9 con hashLog/chainLog/searchLog/minMatch que el nivel solo no da.
    ZL="$REF_ZSTD"
    if python3 - "$ZL" "$P3/zc.zst" <<'EOF'
import ctypes, sys
z = ctypes.CDLL(sys.argv[1])
z.ZSTD_createCCtx.restype = ctypes.c_void_p
z.ZSTD_CCtx_setParameter.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
z.ZSTD_compressBound.restype = ctypes.c_size_t
z.ZSTD_compressBound.argtypes = [ctypes.c_size_t]
z.ZSTD_compress2.restype = ctypes.c_size_t
z.ZSTD_compress2.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t]
z.ZSTD_isError.argtypes = [ctypes.c_size_t]
import random
r = random.Random(7)   # texto irregular: un texto muy repetitivo da el mismo frame con o sin los parametros
w = [bytes(r.choice(b"etaoinshrdlu") for _ in range(r.randint(2, 9))) for _ in range(3000)]
data = b" ".join(r.choice(w) for _ in range(60000))
c = z.ZSTD_createCCtx()
for p, v in [(100, 9), (201, 1), (102, 18), (103, 17), (104, 3), (105, 4)]:
    z.ZSTD_CCtx_setParameter(c, p, v)
cap = z.ZSTD_compressBound(len(data)); out = ctypes.create_string_buffer(cap)
n = z.ZSTD_compress2(c, out, cap, data, len(data))
sys.exit(1 if z.ZSTD_isError(n) else open(sys.argv[2], 'wb').write(out.raw[:n]) and 0)
EOF
    then
      "$XTOOL" precomp -mzstd -t2 "$P3/zc.zst" "$P3/zs0.ytp" > "$P3/zs0.log" 2>&1
      "$XTOOL" precomp -mzstd -cfgzstd:hl18:cl17:sl3:mm4 -t2 "$P3/zc.zst" "$P3/zs1.ytp" > "$P3/zs1.log" 2>&1
      "$XTOOL" decode "$P3/zs1.ytp" "$P3/zs1.out" > /dev/null 2>&1
      ok=0; [ "$(p3_streams "$P3/zs0.log")" = "Streams: 0 / 1" ] && \
        [ "$(p3_streams "$P3/zs1.log")" = "Streams: 1 / 1" ] && cmp -s "$P3/zc.zst" "$P3/zs1.out" && ok=1
      p3_check "-cfgzstd (0 / 1 sin, 1 / 1 con; decode sin la opcion)" $ok
    else
      echo "-- -cfgzstd: omitido, no se pudo escribir el frame con $ZL --"
    fi

    # -b (brute) con zstd y las claves que el formato de 0.9.9a no guardaba.
    # El frame usa los parametros del candidato 1 de la lista barajada de
    # 0.9.9 (wl23 hl27 cl16 sl8 mm4 tl1 st8, sin nivel): -b:n1 tiene que
    # imprimir esa linea exacta y no procesar nada; la linea, pasada a
    # -cfgzstd, procesa el stream (tl y st van como recurso del contenedor) y
    # el decode lo devuelve sin opciones.
    if python3 - "$ZL" "$P3/zb.zst" <<'EOF'
import ctypes, sys, random
z = ctypes.CDLL(sys.argv[1])
z.ZSTD_createCCtx.restype = ctypes.c_void_p
z.ZSTD_CCtx_setParameter.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
z.ZSTD_compressBound.restype = ctypes.c_size_t
z.ZSTD_compressBound.argtypes = [ctypes.c_size_t]
z.ZSTD_compress2.restype = ctypes.c_size_t
z.ZSTD_compress2.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t]
z.ZSTD_isError.argtypes = [ctypes.c_size_t]
r = random.Random(3)
w = [bytes(r.choice(b"abcdefghijklmnop") for _ in range(r.randint(2, 9))) for _ in range(3000)]
data = b" ".join(r.choice(w) for _ in range(30000))
c = z.ZSTD_createCCtx()
for p, v in zip(range(101, 108), (23, 27, 16, 8, 4, 1, 8)):
    z.ZSTD_CCtx_setParameter(c, p, v)
cap = z.ZSTD_compressBound(len(data)); out = ctypes.create_string_buffer(cap)
n = z.ZSTD_compress2(c, out, cap, data, len(data))
sys.exit(1 if z.ZSTD_isError(n) else open(sys.argv[2], 'wb').write(out.raw[:n]) and 0)
EOF
    then
      ZB_LINE="-cfgzstdwl23:hl27:cl16:sl8:mm4:tl1:st8"
      "$XTOOL" precomp -mzstd -b:n1 "$P3/zb.zst" "$P3/zb0.ytp" > "$P3/zb0.log" 2>&1
      ok=0; grep -qxF -- "$ZB_LINE [1]" "$P3/zb0.log" && \
        [ "$(p3_streams "$P3/zb0.log")" = "Streams: 0 / 1" ] && ok=1
      p3_check "-mzstd -b:n1 halla $ZB_LINE y no procesa nada" $ok
      "$XTOOL" precomp -mzstd "$ZB_LINE" "$P3/zb.zst" "$P3/zb1.ytp" > "$P3/zb1.log" 2>&1
      "$XTOOL" decode "$P3/zb1.ytp" "$P3/zb1.out" > /dev/null 2>&1
      ok=0; [ "$(p3_streams "$P3/zb1.log")" = "Streams: 1 / 1" ] && cmp -s "$P3/zb.zst" "$P3/zb1.out" && ok=1
      p3_check "esa linea en -cfgzstd: 1 / 1 (tl/st en un recurso), decode exacto" $ok
    else
      echo "-- -b zstd: omitido, no se pudo escribir el frame con $ZL --"
    fi

    # Frames como los escribe el CLI de zstd: con un worker (-T1, su defecto),
    # que da otros bytes que zstd de un hilo por encima de un job; y desde un
    # pipe, sin tamano en la cabecera. Ambos se guardaban tal cual. Necesitan
    # una libzstd con ZSTD_MULTITHREAD (la que construye build-plugins-linux.sh).
    if python3 - "$ZL" "$P3" <<'EOF'
import ctypes, sys, random
z = ctypes.CDLL(sys.argv[1]); d = sys.argv[2]
z.ZSTD_createCCtx.restype = ctypes.c_void_p
z.ZSTD_CCtx_setParameter.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
z.ZSTD_CCtx_setParameter.restype = ctypes.c_size_t
z.ZSTD_isError.argtypes = [ctypes.c_size_t]
z.ZSTD_compress2.restype = ctypes.c_size_t
z.ZSTD_compress2.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t]
class Buf(ctypes.Structure):
    _fields_ = [("p", ctypes.c_void_p), ("size", ctypes.c_size_t), ("pos", ctypes.c_size_t)]
z.ZSTD_compressStream2.restype = ctypes.c_size_t
z.ZSTD_compressStream2.argtypes = [ctypes.c_void_p, ctypes.POINTER(Buf), ctypes.POINTER(Buf), ctypes.c_int]
r = random.Random(11)
w = [bytes(r.choice(b"abcdefghijklmnopqrst") for _ in range(r.randint(2, 9))) for _ in range(5000)]
data = b" ".join(r.choice(w) for _ in range(400000))
c = z.ZSTD_createCCtx()
if z.ZSTD_isError(z.ZSTD_CCtx_setParameter(c, 400, 1)):
    sys.exit(2)
for p, v in ((100, 1), (201, 1)):
    z.ZSTD_CCtx_setParameter(c, p, v)
out = ctypes.create_string_buffer(len(data) + 65536)
n = z.ZSTD_compress2(c, out, len(out), data, len(data))
open(d + "/zmt.zst", "wb").write(out.raw[:n])
c = z.ZSTD_createCCtx()
for p, v in ((100, 19), (201, 1)):
    z.ZSTD_CCtx_setParameter(c, p, v)
src = ctypes.create_string_buffer(data, len(data))
o = Buf(ctypes.cast(out, ctypes.c_void_p), len(out), 0)
i = Buf(ctypes.cast(src, ctypes.c_void_p), len(data), 0)
while i.pos < i.size:
    z.ZSTD_compressStream2(c, ctypes.byref(o), ctypes.byref(i), 0)
e = Buf(None, 0, 0)
while z.ZSTD_compressStream2(c, ctypes.byref(o), ctypes.byref(e), 2) != 0:
    pass
open(d + "/zpipe.zst", "wb").write(out.raw[:o.pos])
EOF
    then
      for zf in zmt zpipe; do
        "$XTOOL" precomp -mzstd "$P3/$zf.zst" "$P3/$zf.ytp" > "$P3/$zf.log" 2>&1
        "$XTOOL" decode "$P3/$zf.ytp" "$P3/$zf.out" > /dev/null 2>&1
        ok=0; [ "$(p3_streams "$P3/$zf.log")" = "Streams: 1 / 1" ] && cmp -s "$P3/$zf.zst" "$P3/$zf.out" && ok=1
        p3_check "zstd como el CLI ($zf): 1 / 1, decode exacto" $ok
      done
    else
      echo "-- zstd -T1/pipe: omitido (libzstd sin ZSTD_MULTITHREAD o sin python) --"
    fi

    # -cfglz4 (0.9.9): ds = favorDecSpeed de lz4f (un frame de nivel 12 con
    # favorDecSpeed=1 solo sale con la opcion) y x/ac = tamano y aceleracion de
    # un bloque lz4 crudo (igual que -mlz4:s/a). Los escribe la misma liblz4.
    L4="$REF_LZ4"
    if python3 - "$L4" "$P3" <<'EOF'
import ctypes, sys, random
z = ctypes.CDLL(sys.argv[1]); r = random.Random(7)
w = [bytes(r.choice(b"etaoinshrdlu") for _ in range(r.randint(2, 9))) for _ in range(3000)]
data = b" ".join(r.choice(w) for _ in range(40000))
class FI(ctypes.Structure):
    _fields_ = [("bs", ctypes.c_int), ("bm", ctypes.c_int), ("cc", ctypes.c_int), ("ft", ctypes.c_int),
                ("csz", ctypes.c_ulonglong), ("did", ctypes.c_uint), ("bc", ctypes.c_int)]
class P(ctypes.Structure):
    _fields_ = [("fi", FI), ("lvl", ctypes.c_int), ("af", ctypes.c_uint), ("ds", ctypes.c_uint),
                ("r", ctypes.c_uint * 3)]
z.LZ4F_compressFrameBound.restype = ctypes.c_size_t
z.LZ4F_compressFrame.restype = ctypes.c_size_t
z.LZ4F_isError.argtypes = [ctypes.c_size_t]
p = P(); p.lvl = 12; p.ds = 1
cap = z.LZ4F_compressFrameBound(ctypes.c_size_t(len(data)), ctypes.byref(p))
out = ctypes.create_string_buffer(cap)
n = z.LZ4F_compressFrame(out, ctypes.c_size_t(cap), data, ctypes.c_size_t(len(data)), ctypes.byref(p))
if z.LZ4F_isError(ctypes.c_size_t(n)): sys.exit(1)
open(sys.argv[2] + "/ds.lz4", "wb").write(out.raw[:n])
blk = data[:65536]
cap = z.LZ4_compressBound(len(blk)); out = ctypes.create_string_buffer(cap)
n = z.LZ4_compress_fast(blk, out, len(blk), cap, 8)
if n <= 0: sys.exit(1)
open(sys.argv[2] + "/ac.bin", "wb").write(b"HEAD" * 100 + out.raw[:n] + b"TAIL" * 100)
# una aceleracion > 127 (no cabe en los bits de Option): la primera desde 150
# que el scan de lz4 crudo reconoce (primer byte F0..F4) y que comprime
r = random.Random(7)
w = [bytes(r.choice(b"etaoinshrdlu") for _ in range(r.randint(2, 9))) for _ in range(60)]
blk = b" ".join(r.choice(w) for _ in range(30000))[:65536]
cap = z.LZ4_compressBound(len(blk)); out = ctypes.create_string_buffer(cap)
n0 = z.LZ4_compress_fast(blk, out, len(blk), cap, 1); b0 = out.raw[:n0]
for a in range(150, 3000):
    n = z.LZ4_compress_fast(blk, out, len(blk), cap, a)
    if 0xF0 <= out.raw[0] <= 0xF4 and n < 60000 and out.raw[:n] != b0:
        open(sys.argv[2] + "/abig.bin", "wb").write(b"HEAD" * 100 + out.raw[:n] + b"TAIL" * 100)
        break
else:
    sys.exit(1)
EOF
    then
      "$XTOOL" precomp -mlz4f -t2 "$P3/ds.lz4" "$P3/l0.ytp" > "$P3/l0.log" 2>&1
      "$XTOOL" precomp -mlz4f -cfglz4:ds1 -t2 "$P3/ds.lz4" "$P3/l1.ytp" > "$P3/l1.log" 2>&1
      "$XTOOL" decode "$P3/l1.ytp" "$P3/l1.out" > /dev/null 2>&1
      ok=0; [ "$(p3_streams "$P3/l0.log")" = "Streams: 0 / 1" ] && \
        [ "$(p3_streams "$P3/l1.log")" = "Streams: 1 / 1" ] && cmp -s "$P3/ds.lz4" "$P3/l1.out" && ok=1
      p3_check "-cfglz4:ds1 (lz4f favorDecSpeed: 0 / 1 sin, 1 / 1 con)" $ok
      "$XTOOL" precomp -mlz4:s64kb -t2 "$P3/ac.bin" "$P3/a0.ytp" > "$P3/a0.log" 2>&1
      "$XTOOL" precomp -mlz4 -cfglz4:x64kb:ac8 -t2 "$P3/ac.bin" "$P3/a1.ytp" > "$P3/a1.log" 2>&1
      "$XTOOL" decode "$P3/a1.ytp" "$P3/a1.out" > /dev/null 2>&1
      ok=0; [ "$(p3_streams "$P3/a0.log")" = "Streams: 0 / 1" ] && \
        [ "$(p3_streams "$P3/a1.log")" = "Streams: 1 / 1" ] && cmp -s "$P3/ac.bin" "$P3/a1.out" && ok=1
      p3_check "-cfglz4:x64kb:ac8 (bloque lz4 crudo: 0 / 1 sin, 1 / 1 con)" $ok
      # -b (0.9.9): busqueda bruta, no procesa nada; imprime las lineas que
      # reconstruyen cada stream. Sobre los mismos ds.lz4 y ac.bin.
      "$XTOOL" precomp -mlz4f -b -t2 "$P3/ds.lz4" "$P3/b0.ytp" > "$P3/b0.log" 2>&1
      "$XTOOL" precomp -mlz4:s64kb -b -t2 "$P3/ac.bin" "$P3/b1.ytp" > "$P3/b1.log" 2>&1
      ok=0; grep -qx -- '-mlz4f:l12 -cfglz4af0:ds1 \[1\]' "$P3/b0.log" && \
        grep -qx -- '-cfglz4ac8 \[1\]' "$P3/b1.log" && \
        [ "$(p3_streams "$P3/b1.log")" = "Streams: 0 / 1" ] && ok=1
      p3_check "-b (lz4f: l12 ds1; lz4: ac8; sin procesar)" $ok
      "$XTOOL" precomp -mlz4:s64kb -b3 -t2 "$P3/ac.bin" "$P3/b2.ytp" > "$P3/b2.log" 2>&1
      ok=0; grep -qx 'No possible parameters match' "$P3/b2.log" && ok=1
      p3_check "-b3 (3 aceleraciones, 2..4: ninguna coincide)" $ok
      # lo que -b encuentra en un bloque con aceleracion > 127 se usa tal cual:
      # 0 / 1 sin la opcion, 1 / 1 con ella, y decode lo rehace (Resource)
      "$XTOOL" precomp -mlz4:s64kb -b -t2 "$P3/abig.bin" "$P3/b3.ytp" > "$P3/b3.log" 2>&1
      AC=$(grep -m1 -oE '^-cfglz4ac[0-9]+' "$P3/b3.log" | sed 's/^-cfglz4//')
      "$XTOOL" precomp -mlz4:s64kb -t2 "$P3/abig.bin" "$P3/b4.ytp" > "$P3/b4.log" 2>&1
      "$XTOOL" precomp -mlz4 -cfglz4:x64kb:$AC -t2 "$P3/abig.bin" "$P3/b5.ytp" > "$P3/b5.log" 2>&1
      "$XTOOL" decode "$P3/b5.ytp" "$P3/b5.out" > /dev/null 2>&1
      ok=0; [ -n "$AC" ] && [ "${AC#ac}" -gt 127 ] && \
        [ "$(p3_streams "$P3/b4.log")" = "Streams: 0 / 1" ] && \
        [ "$(p3_streams "$P3/b5.log")" = "Streams: 1 / 1" ] && cmp -s "$P3/abig.bin" "$P3/b5.out" && ok=1
      p3_check "-b encuentra -cfglz4$AC (> 127) y con ella 1 / 1, decode exacto" $ok
    else
      echo "-- -cfglz4: omitido, no se pudieron escribir los frames con $L4 --"
    fi

    # zipcrypto (0.8.8): un plugin INI marca un stream cifrado con la clave en
    # un archivo; descifrado, adentro hay deflate que zlib reconstruye a -d1.
    ZD="$P3/plugZ"; mkdir -p "$ZD"
    printf 'secret' > "$ZD/k.key"
    printf '[Stream1]\nName=zc\nCodec=zipcrypto:k.key\nBigEndian=0\nSignature=0x3152435A\nStructure=Signature(4),CSize(4),Stream\nCompressedSize=CSize\nDecompressedSize=CSize\n' > "$ZD/zc.ini"
    python3 - "$P3/zc.bin" "$CORPUS/11_text_8m.bin" <<'EOF'
import random, struct, sys, zlib
crc = []
for i in range(256):
    c = i
    for _ in range(8):
        c = (c >> 1) ^ 0xEDB88320 if c & 1 else c >> 1
    crc.append(c)
k = [0x12345678, 0x23456789, 0x34567890]
def upd(b):
    k[0] = (k[0] >> 8) ^ crc[(k[0] ^ b) & 0xff]
    k[1] = ((k[1] + (k[0] & 0xff)) * 134775813 + 1) & 0xffffffff
    k[2] = (k[2] >> 8) ^ crc[(k[2] ^ (k[1] >> 24)) & 0xff]
for ch in b'secret': upd(ch)
r = random.Random(7)
co = zlib.compressobj(6, zlib.DEFLATED, -15)
plain = bytes(r.getrandbits(8) for _ in range(12)) + co.compress(open(sys.argv[2], 'rb').read()[:150000]) + co.flush()
enc = bytearray()
for p in plain:
    t = (k[2] | 2) & 0xffff
    enc.append(p ^ (((t * (t ^ 1)) >> 8) & 0xff)); upd(p)
open(sys.argv[1], 'wb').write(bytes(r.getrandbits(8) for _ in range(300)) + b'ZCR1' + struct.pack('<I', len(enc)) + bytes(enc) + bytes(r.getrandbits(8) for _ in range(300)))
EOF
    "$XTOOL" precomp -mzc+zlib -d1 -bd"$ZD" -t2 "$P3/zc.bin" "$P3/zc.ytp" > "$P3/zc.log" 2>&1 </dev/null
    "$XTOOL" decode -bd"$ZD" "$P3/zc.ytp" "$P3/zc.out" > /dev/null 2>&1 </dev/null
    ok=0; [ "$(p3_streams "$P3/zc.log")" = "Streams: 2 / 2" ] && cmp -s "$P3/zc.bin" "$P3/zc.out" && ok=1
    p3_check "zipcrypto + zlib a -d1 (2 / 2)" $ok

    # plugins INI: formato de juguete TOY1 + codec externo rle en sus tres formas.
    python3 - "$P3/toy.bin" <<'EOF'
import random, struct, sys
r = random.Random(4); out = bytearray()
def rle(b):
    o = bytearray(); i = 0
    while i < len(b):
        j = i
        while j < len(b) and b[j] == b[i] and j - i < 255: j += 1
        o += bytes([j - i, b[i]]); i = j
    return bytes(o)
for k in range(5):
    raw = b''.join(bytes([r.randrange(97, 123)]) * r.randrange(20, 200) for _ in range(300))
    comp = rle(raw)
    out += bytes(r.getrandbits(8) for _ in range(300))
    out += b'TOY1' + struct.pack('<II', len(comp), len(raw)) + comp
out += bytes(r.getrandbits(8) for _ in range(300))
open(sys.argv[1], 'wb').write(out)
EOF
    for mode in "S:rle d <stdin> <stdout>:rle c <stdin> <stdout>" \
                "F:rle d [filein] [fileout]:rle c [filein] [fileout]" \
                "L:rle L d <library>:rle L c <library>"; do
      m=${mode%%:*}; rest=${mode#*:}; enc=${rest%%:*}; dec=${rest#*:}
      PD="$P3/plug$m"; mkdir -p "$PD"; cp "$P3/rle" "$PD/"
      printf '[Stream1]\nName=toy\nCodec=toyx\nBigEndian=0\nSignature=0x31594F54\nStructure=Signature(4),CSize(4),DSize(4),Stream\nCompressedSize=CSize\nDecompressedSize=DSize\n' > "$PD/toy.ini"
      printf '[toyx]\nEncode=%s\nDecode=%s\n' "$enc" "$dec" > "$PD/$(basename "$XTOOL").ini"
      for t in 1 4; do
        timeout 300 "$XTOOL" precomp -mtoy -bd"$PD" -t$t "$P3/toy.bin" "$P3/t$m$t.ytp" > "$P3/t$m$t.log" 2>&1 </dev/null
        timeout 300 "$XTOOL" decode -bd"$PD" "$P3/t$m$t.ytp" "$P3/t$m$t.out" > /dev/null 2>&1 </dev/null
        ok=0; [ "$(p3_streams "$P3/t$m$t.log")" = "Streams: 5 / 5" ] && cmp -s "$P3/toy.bin" "$P3/t$m$t.out" && ok=1
        p3_check "plugin INI modo $m -t$t (5 / 5)" $ok
      done
      ok=0; cmp -s "$P3/t${m}1.ytp" "$P3/t${m}4.ytp" && ok=1
      p3_check "plugin INI modo $m: mismo .ytp a -t1 y -t4" $ok
    done

    # 0.9.9t: plugin de biblioteca (.so) con el ejemplo del SDK, y
    # plugin-test: bien (exit 0), y uno que restaura mal (exit 1).
    PS="$P3/sdk"; mkdir -p "$PS/ok" "$PS/bad"
    if gcc -O2 -shared -fPIC -o "$PS/ok/xorblk.so" "$ROOT/contrib/plugin-sdk/example/xorblk.c" 2>/dev/null \
       && sed 's|Output(Instance, re, StreamInfo.OldSize);|re[9] ^= 1; Output(Instance, re, StreamInfo.OldSize);|' \
            "$ROOT/contrib/plugin-sdk/example/xorblk.c" > "$PS/bad.c" \
       && gcc -O2 -shared -fPIC -I "$ROOT/contrib/plugin-sdk/example" -o "$PS/bad/xorblk.so" "$PS/bad.c" 2>/dev/null; then
      python3 -c "
import os, struct, sys
r = os.urandom
out = bytearray(r(999))
for k in range(5):
    p = (b'plugin %d ' % k) * 300
    out += b'XBK1' + struct.pack('<I', len(p)) + bytes(c ^ 0x5A for c in p) + r(77)
open(sys.argv[1], 'wb').write(out)
" "$PS/xb.bin"
      for t in 1 4; do
        rm -f "$PS/xb$t.ytp" "$PS/xb$t.out"
        "$XTOOL" precomp -bd"$PS/ok" -mxorblk -t$t "$PS/xb.bin" "$PS/xb$t.ytp" > "$PS/xb$t.log" 2>&1
        "$XTOOL" decode -bd"$PS/ok" -t$t "$PS/xb$t.ytp" "$PS/xb$t.out" > /dev/null 2>&1
        ok=0; [ "$(p3_streams "$PS/xb$t.log")" = "Streams: 5 / 5" ] && cmp -s "$PS/xb.bin" "$PS/xb$t.out" && ok=1
        p3_check "plugin .so (SDK xorblk) -t$t (5 / 5)" $ok
      done
      ok=0; "$XTOOL" plugin-test "$PS/ok/xorblk.so" "$PS/xb.bin" > /dev/null 2>&1 && ok=1
      p3_check "plugin-test: el ejemplo del SDK da exit 0" $ok
      ok=0
      if ! "$XTOOL" plugin-test "$PS/bad/xorblk.so" "$PS/xb.bin" > "$PS/bad.log" 2>&1; then
        grep -q "PrecompRestore did not write" "$PS/bad.log" && ok=1
      fi
      p3_check "plugin-test: uno que restaura mal da exit 1 y lo dice" $ok
    else
      echo "-- plugin .so: omitido, no compilo el ejemplo del SDK --"
    fi

    # execute: mismo programa para ir y volver (xor). {filein}/{fileout} no le
    # pasa el nombre, asi que no escribe nada: el trozo tiene que quedar tal
    # cual, no vacio.
    cat "$CORPUS/11_text_8m.bin" "$CORPUS/10_random_2m.bin" > "$P3/ex.bin"
    cp "$P3/xorer" "$(dirname "$XTOOL")/xorer"
    for syn in "xorer {stdin} {stdout}" "xorer [filein] [fileout]" "xorer {filein} {fileout}"; do
      rm -f "$P3/ex.ytp" "$P3/ex.out"
      "$XTOOL" execute -c4mb -t2 "$P3/ex.bin" "$P3/ex.ytp" $syn > /dev/null 2>&1
      "$XTOOL" decode "$P3/ex.ytp" "$P3/ex.out" $syn > /dev/null 2>&1
      ok=0; cmp -s "$P3/ex.bin" "$P3/ex.out" && ok=1
      p3_check "execute '$syn' round-trip" $ok
    done
    rm -f "$(dirname "$XTOOL")/xorer"
    # 0.9.9ab: el ejemplo de la ayuda: el -c es de gzip, no de ytool
    rm -f "$P3/ex.ytp" "$P3/ex.out"
    "$XTOOL" execute -c4mb -t2 "$P3/ex.bin" "$P3/ex.ytp" gzip -c {stdin} {stdout} > /dev/null 2>&1
    "$XTOOL" decode "$P3/ex.ytp" "$P3/ex.out" gzip -d -c {stdin} {stdout} > /dev/null 2>&1
    ok=0; cmp -s "$P3/ex.bin" "$P3/ex.out" && ok=1
    p3_check "execute 'gzip -c {stdin} {stdout}' round-trip" $ok
    ok=0; [ "$(stat -c %s "$P3/ex.ytp")" -lt "$(stat -c %s "$P3/ex.bin")" ] && ok=1
    p3_check "execute encuentra gzip en el PATH y lo usa" $ok
    # un programa que falla en unos trozos: esos se guardan tal cual, y con
    # varios hilos decode los escribia antes que los anteriores (exit 0)
    cat > "$P3/half" <<'HALF'
#!/bin/bash
if [ "$1" = -d ]; then sleep 0.3; exec gzip -dc; fi
f=$(mktemp); cat > "$f"
if [ "$(head -c1 "$f")" = X ]; then rm "$f"; exit 1; fi
gzip -c < "$f"; rm "$f"
HALF
    chmod +x "$P3/half"
    for c in A X B X C X D X; do printf "$c$c"; head -c 4194302 "$CORPUS/11_text_8m.bin"; done > "$P3/ex.bin"
    rm -f "$P3/ex.ytp" "$P3/ex.out"
    "$XTOOL" execute -c4mb -t4 "$P3/ex.bin" "$P3/ex.ytp" "$P3/half" {stdin} {stdout} > "$P3/ex.log" 2>&1
    "$XTOOL" decode -t4 "$P3/ex.ytp" "$P3/ex.out" "$P3/half" -d {stdin} {stdout} > /dev/null 2>&1
    ok=0; cmp -s "$P3/ex.bin" "$P3/ex.out" && grep -q "failed on 4 of 8 chunks" "$P3/ex.log" && ok=1
    p3_check "execute: trozos guardados tal cual, en su orden con -t4" $ok
    # un programa que no esta: error, y la salida que habia no se toca
    echo guardar > "$P3/ex.keep"; ok=1
    "$XTOOL" execute "$P3/ex.bin" "$P3/ex.keep" noexiste_prog {stdin} {stdout} > /dev/null 2>&1 && ok=0
    [ "$(cat "$P3/ex.keep")" = guardar ] || ok=0
    p3_check "execute: programa que no existe" $ok
    # -zsp:ma:list sin archivos: la lista y exit 0, sin esperar stdin
    # (a un archivo: con pipefail, grep -q cierra la tuberia y el resultado es
    # el SIGPIPE de ytool, no el suyo)
    ok=0; timeout 10 "$XTOOL" precomp -zsp:ma:list < <(sleep 12) > "$P3/list.log" 2>&1 &&
      grep -q '^  zstd  *1-22' "$P3/list.log" && ok=1
    p3_check "-zsp:ma:list sin archivos" $ok

    # find / extract / erase / replace sobre los streams de -x del bloque anterior.
    if [ -d "${XA:-}" ] && [ -f "$XF" ]; then
      cp "$XF" "$P3/orig.bin"
      "$XTOOL" find -t1 "$XA" "$P3/orig.bin" "$P3/f1.dat" > /dev/null 2>&1
      "$XTOOL" find -t4 "$XA" "$P3/orig.bin" "$P3/f2.dat" > /dev/null 2>&1
      mkdir -p "$P3/ex_dir"
      "$XTOOL" extract "$P3/f1.dat" "$P3/orig.bin" "$P3/ex_dir" > /dev/null 2>&1
      ok=0; cmp -s "$P3/f1.dat" "$P3/f2.dat" && diff -rq "$XA" "$P3/ex_dir" > /dev/null && ok=1
      p3_check "find reproducible (-t1 == -t4) y extract == -x" $ok
      cp "$XF" "$P3/er.bin"
      "$XTOOL" erase -t2 "$XA" "$P3/er.bin" "$P3/er.dat" > /dev/null 2>&1
      e1=0; cmp -s "$XF" "$P3/er.bin" || e1=1
      "$XTOOL" decode "$P3/er.dat" "$XA" "$P3/er.bin" > /dev/null 2>&1
      ok=0; [ $e1 = 1 ] && cmp -s "$XF" "$P3/er.bin" && ok=1
      p3_check "erase blanquea y decode lo restaura" $ok
      mkdir -p "$P3/new"
      python3 -c "
import os, sys
for f in os.listdir(sys.argv[1]):
    open(os.path.join(sys.argv[2], f), 'wb').write(open(os.path.join(sys.argv[1], f), 'rb').read()[::-1])
" "$XA" "$P3/new"
      cp "$XF" "$P3/rp.bin"
      "$XTOOL" replace -t2 "$XA" "$P3/new" "$P3/rp.bin" "$P3/rp.dat" > /dev/null 2>&1
      e1=0; cmp -s "$XF" "$P3/rp.bin" || e1=1
      "$XTOOL" decode "$P3/rp.dat" "$XA" "$P3/rp.bin" > /dev/null 2>&1
      ok=0; [ $e1 = 1 ] && cmp -s "$XF" "$P3/rp.bin" && ok=1
      p3_check "replace cambia y decode lo restaura" $ok
      # 0.9.9g: decode (y extract) con mapa en un archivo de OTRO nombre: la
      # copia de "conservar el original" de ytool-gui. Antes restauraba en el
      # archivo que nombra el mapa y dejaba la copia como estaba.
      cp "$XF" "$P3/e2.bin"
      "$XTOOL" erase -t2 "$XA" "$P3/e2.bin" "$P3/e2.dat" > /dev/null 2>&1
      cp "$P3/e2.bin" "$P3/e2 (modified).bin"; cp "$P3/e2.bin" "$P3/e2.erased"
      "$XTOOL" decode "$P3/e2.dat" "$XA" "$P3/e2 (modified).bin" > /dev/null 2>&1
      rm -rf "$P3/ex2_dir"
      "$XTOOL" extract "$P3/e2.dat" "$P3/orig.bin" "$P3/ex2_dir" > /dev/null 2>&1
      ok=0; cmp -s "$XF" "$P3/e2 (modified).bin" && cmp -s "$P3/e2.bin" "$P3/e2.erased" \
        && diff -rq "$XA" "$P3/ex2_dir" > /dev/null && ok=1
      p3_check "decode/extract con mapa sobre un archivo de otro nombre" $ok
    fi
  else
    echo "-- reassign/plugins/execute: omitido, no compilaron los helpers --"
  fi
fi

# --- integridad del passthrough literal --------------------------------------
# El digest XTP1 cubria solo los streams. En un .ytp donde ningun codec engancho
# los bytes pasaban de largo sin verificacion: medido, 40 de 40 flips de un byte
# decodificaban con exit 0 y devolvian datos distintos. Un fallo silencioso.
# Este bloque exige lo contrario: un .ytp corrupto tiene que FALLAR el decode.
if [ -x "$XTOOL" ]; then
  IGP="$WORK/ig_src.bin"; IGPMP="$WORK/ig.ytp"; IGOUT="$WORK/ig.out"
  # Entrada sin streams: nada comprimido, todo passthrough literal, que es
  # exactamente el caso que no estaba cubierto.
  python3 -c "
import random, sys
random.seed(20261125)
open('$IGP','wb').write(random.randbytes(200000))
" 2>/dev/null
  if "$XTOOL" precomp -mzlib "$IGP" "$IGPMP" >/dev/null 2>&1 && [ -s "$IGPMP" ]; then
    # control: el .ytp intacto decodifica
    if "$XTOOL" decode "$IGPMP" "$IGOUT" >/dev/null 2>&1 && cmp -s "$IGP" "$IGOUT"; then
      echo "-- integridad: .ytp intacto decodifica --"
    else
      echo "-- *** integridad: el .ytp intacto NO decodifica *** --"
      fail=$((fail+1))
    fi
    # el caso: un byte cambiado en el passthrough tiene que fallar
    python3 -c "
d = bytearray(open('$IGPMP','rb').read())
# lejos de la cabecera, dentro de los datos que nadie proceso
d[len(d)//2] ^= 0xFF
open('$WORK/ig_bad.ytp','wb').write(d)
" 2>/dev/null
    rm -f "$WORK/ig_bad.out"
    # Desde XTP2 (0.9.9b) cada bloque lleva un hash de sus literales: un byte
    # cambiado ahi tiene que fallar, siempre.
    if "$XTOOL" decode "$WORK/ig_bad.ytp" "$WORK/ig_bad.out" >/dev/null 2>&1; then
      echo "-- *** integridad: .ytp corrupto decodifico con exit 0 (SILENCIOSO) *** --"
      fail=$((fail+1))
    else
      echo "-- integridad: .ytp corrupto rechazado --"
      # Ademas de rechazar, no debe dejar el archivo de salida a medias: quien lo
      # ejecute en un script no mira el exit code. Esto si se exige siempre: es
      # barato y es el comportamiento correcto una vez que el rechazo existe.
      if [ -f "$WORK/ig_bad.out" ]; then
        echo "-- *** integridad: el decode fallido dejo un archivo de salida *** --"
        fail=$((fail+1))
      fi
    fi
  else
    echo "-- integridad: (no se pudo generar el .ytp de prueba) --"
  fi
fi

# --- referencias {$L} de las unidades conservadas ----------------------------
# Existe por un fallo real: al recortar mORMot de 976 archivos a 11 se conservaron
# los .pas y se borraron los .obj que esos .pas referencian bajo
# {$ifdef MSWINDOWS}. El build de Linux seguia verde (esa rama no se compila aca)
# y la CI de Windows estuvo tres commits en rojo por dos objetos que faltaban.
# Un build local no puede avalar una rama que nunca compila; esto si.
# Se resuelve en Python porque el patron lleva "$L" literal y escaparlo en bash
# terminaba comparando la cadena equivocada.
if command -v python3 >/dev/null 2>&1; then
  MISSING_L="$(python3 - "$ROOT/contrib/mORMot" <<'PYEOF'
import os, re, sys
root = sys.argv[1]
units = ["SynCommons", "SynCrypto", "SynLZ", "SynTable", "SynKylix",
         "SynFPCTypInfo", "SynFPCLinux", "SynFPCx64MM"]
dead = ("padlock", "deflate.obj", "trees.obj", "SynEcc32O2.obj")
missing = []
for u in units:
    f = os.path.join(root, u + ".pas")
    if not os.path.exists(f):
        continue
    src = open(f, encoding="utf-8", errors="replace").read()
    for ref in re.findall(r"\{\$L\s+([^}]+)\}", src):
        base = os.path.basename(ref.replace("\\", "/"))
        if base.startswith(dead) or ref.replace("\\", "/").startswith("static/"):
            continue
        if not os.path.exists(os.path.join(root, base)):
            missing.append(base)
print(" ".join(sorted(set(missing))))
PYEOF
)"
  if [ -n "$MISSING_L" ]; then
    echo "-- *** mORMot: faltan objetos referenciados:$MISSING_L *** --"
    fail=$((fail+1))
  else
    echo "-- mORMot: objetos de carga diferida presentes --"
  fi
fi

# --- srep: reproducibilidad y metodos -------------------------------------
# La suite de arriba prueba reversibilidad; esto prueba dos propiedades que no
# se ven en un round-trip y que costaron bugs reales:
#   1. -dd<N> con un metodo fuera de rango fallaba con un .ytp de 34 bytes y
#      exit 0. Un error de linea de comandos tiene que ser un error.
#   2. El output de srep no era reproducible (clave VMAC aleatoria). Con -seed
#      dos corridas tienen que dar el MISMO .ytp; sin eso no se puede fijar un
#      archivo por hash ni comparar dos builds.
if [ -x "$XTOOL" ] && [ -f "$XDIR/srep64" -o -f "$XDIR/srep" -o -f "$XDIR/srep32" -o -f "$XDIR/srep.exe" ]; then
  SEED="$(printf 'ab%.0s' $(seq 1 32))"
  SP1="$WORK/rep1.ytp"; SP2="$WORK/rep2.ytp"; SPR="$WORK/rep.out"
  if "$XTOOL" precomp -mzlib -dd3 -seed"$SEED" "$CORPUS/23_dup_streams.bin" "$SP1" >/dev/null 2>&1 \
  && "$XTOOL" precomp -mzlib -dd3 -seed"$SEED" "$CORPUS/23_dup_streams.bin" "$SP2" >/dev/null 2>&1; then
    if cmp -s "$SP1" "$SP2"; then
      echo "-- srep: -seed reproducible --"
    else
      echo "-- srep: *** -seed NO reproducible *** --"
      fail=$((fail+1))
    fi
    if "$XTOOL" decode "$SP1" "$SPR" >/dev/null 2>&1 && cmp -s "$CORPUS/23_dup_streams.bin" "$SPR"; then
      echo "-- srep: round-trip con -seed --"
    else
      echo "-- srep: *** round-trip con -seed fallo *** --"
      fail=$((fail+1))
    fi
  else
    echo "-- srep: (sin helper o -dd3 no soportado, se omiten estas pruebas) --"
  fi
  # Un metodo fuera de rango tiene que fallar, no producir un .ytp vacio.
  if "$XTOOL" precomp -mzlib -dd9 "$CORPUS/23_dup_streams.bin" "$WORK/bad.ytp" >/dev/null 2>&1; then
    echo "-- srep: *** -dd9 (invalido) NO fallo *** --"
    fail=$((fail+1))
  else
    echo "-- srep: -dd9 rechazado --"
  fi
  # -sp: hasta 0.9.9h pasaba todo a srep; -spindex= daba exit 0 y un .ytp que
  # no se decodifica, -spm3 un index-LZ que no pasa por el pipe. Ahora se
  # saltan con aviso y lo permitido (-spl32) sigue llegando.
  SPX="$WORK/sp.ytp"
  if "$XTOOL" precomp -mzlib -dd3 -spl32:index=x.idx:m3:t2 "$CORPUS/23_dup_streams.bin" "$SPX" > "$WORK/sp.log" 2>&1 \
     && [ "$(grep -c 'is not allowed here' "$WORK/sp.log")" = 3 ] \
     && "$XTOOL" decode "$SPX" "$SPR" >/dev/null 2>&1 && cmp -s "$CORPUS/23_dup_streams.bin" "$SPR"; then
    echo "-- srep: -sp salta las opciones peligrosas con aviso y el .ytp se decodifica --"
  else
    echo "-- srep: *** -sp: opciones peligrosas no filtradas o round-trip roto *** --"; fail=$((fail+1))
  fi
  # srep que falla: hasta 2026-11-26 ytool no miraba su codigo de salida y
  # dejaba un .ytp roto con exit 0. Un srep falso (exit 4, mensaje en stderr)
  # junto a una copia de ytool tiene que dar exit != 0 y el mensaje de srep.
  if [ "$(uname -s)" = Linux ] && [ -f "$XTOOL" ]; then
    FK="$WORK/fakesrep"; rm -rf "$FK"; mkdir -p "$FK"
    cp "$XTOOL" "$FK/ytool"; cp "$XDIR"/*.so "$FK/" 2>/dev/null
    # srep64 is what a 64-bit ytool runs, srep a 32-bit one
    printf '#!/bin/sh\necho "  ERROR! simulated failure" >&2\nexit 4\n' > "$FK/srep64"
    cp "$FK/srep64" "$FK/srep"; chmod +x "$FK/srep64" "$FK/srep"
    # desde $FK: ytool_<pid>_<n>-dd.tmp (la copia que srep lee) va al directorio actual
    if ( cd "$FK" && ./ytool precomp -mzlib -dd3 "$CORPUS/23_dup_streams.bin" o.ytp > log 2>&1 ); then
      echo "-- srep: *** un srep que falla dio exit 0 *** --"; fail=$((fail+1))
    elif grep -q "simulated failure" "$FK/log"; then
      echo "-- srep: un srep que falla hace fallar a precomp, con su mensaje --"
    else
      echo "-- srep: *** fallo sin el mensaje de srep *** --"; fail=$((fail+1))
    fi
    ls "$FK"/*-dd.tmp >/dev/null 2>&1 && { echo "-- srep: *** quedo un -dd.tmp *** --"; fail=$((fail+1)); }
  fi
fi

# --- archivos de referencia de versiones publicadas ---------------------------
# tests/golden/<version>/*.ytp los hizo el binario PUBLICADO de esa version
# (tests/golden/make.sh); cada build tiene que seguir decodificandolos byte por
# byte (docs/ROADMAP-2.0.0.md, punto 4: la 2.0.0 cambia el formato y sigue
# leyendo los 0.9.9x). OSREP va dentro desde 0.9.9f; con
# ALLOW_MISSING_CODECS=1, un codec que falta salta su archivo en vez de fallar.
# Un original made/<nombre> (una carpeta, con sus vacias, o un archivo grande) lo
# hace gen_inputs.py; una carpeta se compara entera. Con @SDK@ en las opciones, el
# plugin de contrib/plugin-sdk: sin gcc para este ytool, ese archivo se salta.
if [ -x "$XTOOL" ] && [ -d "$ROOT/tests/golden" ]; then
  GD="$WORK/golden"; mkdir -p "$GD/sdk"; gok=0; gbad=0; gskip=0
  python3 "$ROOT/tests/golden/gen_inputs.py" made "$ROOT/tests/golden/inputs" "$GD" ||
    { gbad=1; echo "-- *** golden: gen_inputs.py fallo *** --"; }
  gsdk=0
  if [ $LINUX = 1 ]; then
    gm=""; file -L "$XTOOL" | grep -q "32-bit" && gm=-m32
    gcc $gm -O2 -shared -fPIC -o "$GD/sdk/xorblk.so" "$ROOT/contrib/plugin-sdk/example/xorblk.c" 2>/dev/null && gsdk=1
  fi
  for man in "$ROOT"/tests/golden/*/MANIFEST; do
    [ -f "$man" ] || continue
    gv="$(basename "$(dirname "$man")")"
    while IFS='|' read -r gname gfile gopts gst; do
      [ -n "$gname" ] || continue
      gy="$(dirname "$man")/$gname.ytp"; gi="$ROOT/tests/golden/inputs/$gfile"
      case "$gfile" in made/*) gi="$GD/$gfile" ;; esac
      gcmp="cmp -s"; [ -d "$gi" ] && gcmp="diff -r"
      gbd=()
      case "$gopts" in *@SDK@*)
        [ $gsdk = 1 ] || { gskip=$((gskip+1)); echo "   golden $gv/$gname: saltado, sin gcc para el plugin"; continue; }
        gbd=("-bd$GD/sdk") ;;
      esac
      rm -rf "$GD/o.out"
      if ( cd "$GD" && "$XABS" decode ${gbd[@]+"${gbd[@]}"} "$gy" o.out > log 2>&1 < /dev/null ) && $gcmp "$gi" "$GD/o.out" > /dev/null 2>&1; then
        gok=$((gok+1))
      elif [ "$ALLOW_MISSING_CODECS" = "1" ]; then
        gskip=$((gskip+1))
      else
        gbad=$((gbad+1)); echo "-- *** golden $gv/$gname: no decodifica igual ($(tail -1 "$GD/log" | tr -d '\r')) *** --"
      fi
    done < "$man"
  done
  if [ $gbad = 0 ] && [ $gok -gt 0 ]; then
    echo "-- archivos de referencia (0.9.9x publicados): $gok decodificados igual, $gskip saltados: ok --"; pass=$((pass+1))
  else
    echo "-- *** archivos de referencia: $gok ok, $gbad mal, $gskip saltados *** --"; fail=$((fail+1))
  fi
fi

# --- 0.9.9j: -e en Linux, compresion final que falla, .ytp igual con -t1 y -t32,
# preflate con -zsp ------------------------------------------------------------
# -e cortaba el nombre del programa a 3 letras si no terminaba en .exe y lo
# ignoraba sin avisar; un compresor final (-e, -zsp) que fallaba dejaba un .ytp
# truncado con exit 0; con -zsp, preflate cargaba la biblioteca de zpaq-std
# (mismo /proc/self/fd/<n>) y no procesaba nada; con varios hilos el .ytp
# cambiaba unos bytes entre corridas.
if [ -x "$XTOOL" ]; then
  JJ="$WORK/j099"; rm -rf "$JJ"; mkdir -p "$JJ"; jok=1; why=""
  Z="$CORPUS/20_zlib_streams.bin"
  "$XTOOL" precomp -mzlib "-ecat" "$Z" "$JJ/e.ytp" > "$JJ/l1" 2>&1 && grep -q ">>.*>>" "$JJ/l1" &&
    "$XTOOL" decode "-ecat" "$JJ/e.ytp" "$JJ/e.out" > /dev/null 2>&1 && cmp -s "$Z" "$JJ/e.out" || { jok=0; why="$why -ecat"; }
  "$XTOOL" decode "$JJ/e.ytp" "$JJ/e2.out" > "$JJ/l2" 2>&1; r=$?
  { [ $r != 0 ] && grep -q "compressed with -e" "$JJ/l2"; } || { jok=0; why="$why decode-sin-e($r)"; }
  "$XTOOL" precomp -mzlib -eno_such_prog_xyz "$Z" "$JJ/n.ytp" > "$JJ/l3" 2>&1; r=$?
  { [ $r != 0 ] && [ ! -e "$JJ/n.ytp" ] && grep -q "not next to ytool nor in PATH" "$JJ/l3"; } || { jok=0; why="$why e-inexistente($r)"; }
  FC="$JJ/failcomp"
  if [ $LINUX = 1 ]; then printf '#!/bin/sh\ncat >/dev/null; echo boom >&2; exit 3\n' > "$FC"; chmod +x "$FC"
  else FC="$FC.cmd"; printf '@more >nul\r\n@echo boom>&2\r\n@exit /b 3\r\n' > "$FC"; fi
  "$XTOOL" precomp -mzlib "-e$FC" "$Z" "$JJ/f.ytp" > "$JJ/l4" 2>&1; r=$?
  { [ $r != 0 ] && [ ! -e "$JJ/f.ytp" ] && grep -q "failed (exit 3): boom" "$JJ/l4"; } || { jok=0; why="$why e-falla($r)"; }
  "$XTOOL" precomp -mzlib+libdeflate -t1 "$CORPUS/21_zlib_many.bin" "$JJ/t1.ytp" > /dev/null 2>&1
  "$XTOOL" precomp -mzlib+libdeflate -t16 "$CORPUS/21_zlib_many.bin" "$JJ/t16.ytp" > /dev/null 2>&1
  cmp -s "$JJ/t1.ytp" "$JJ/t16.ytp" || { jok=0; why="$why t1!=t16"; }
  if "$XTOOL" precomp -mzlib -zsp "$Z" "$JJ/z0.ytp" > /dev/null 2>&1; then
    a=$("$XTOOL" precomp -mpreflate "$Z" "$JJ/p1.ytp" 2>&1 | grep -oE 'Streams: [0-9]+' | tail -1)
    b=$("$XTOOL" precomp -mpreflate -zsp "$Z" "$JJ/p2.ytp" 2>&1 | grep -oE 'Streams: [0-9]+' | tail -1)
    { [ -n "$a" ] && [ "$a" = "$b" ]; } || { jok=0; why="$why preflate-zsp($a/$b)"; }
    "$XTOOL" decode "$JJ/p2.ytp" "$JJ/p2.out" > /dev/null 2>&1 && cmp -s "$Z" "$JJ/p2.out" || { jok=0; why="$why preflate-zsp-rt"; }
  fi
  if [ $jok = 1 ]; then echo "-- 0.9.9j: -e en Linux y sus errores, .ytp igual con -t1/-t16, preflate con -zsp: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9j:$why *** --"; fail=$((fail+1)); fi
fi

# --- 0.9.9j: -srep[:m#:..] y -osrep[:m#:..] --------------------------------
# Una sola opcion elige el deduplicador y lleva sus parametros (sintaxis de
# Wira). -dd1..5/-ddo/-sp/-osp siguen (legacy) y dan el mismo .ytp; junto a la
# nueva se ignoran con un aviso. SREPBIN=<srep 4.00> prueba tambien srep.
if [ -x "$XTOOL" ]; then
  NS="$WORK/newdd"; rm -rf "$NS"; mkdir -p "$NS"; nok=1; why=""
  cp "$XABS" "$NS/ytool"; cp "$XDIR"/*.so "$NS/" 2>/dev/null; rm -f "$NS/libsrep.so" "$NS/srep"
  D="$CORPUS/23_dup_streams.bin"; K=$(printf '%064d' 7)
  pc() { "$NS/ytool" precomp -mzlib -seed$K "$@" > "$NS/log" 2>&1; }
  rtc() { "$NS/ytool" decode "$1" "$NS/rt.out" > /dev/null 2>&1 && cmp -s "$D" "$NS/rt.out"; }
  pc -ddo "$D" "$NS/o1.ytp"; pc -osrep "$D" "$NS/o2.ytp"
  cmp -s "$NS/o1.ytp" "$NS/o2.ytp" && rtc "$NS/o2.ytp" || { nok=0; why="$why osrep=ddo"; }
  pc -ddo -ospm3:l64 "$D" "$NS/o3.ytp"; pc -osrep:m3:l64 "$D" "$NS/o4.ytp"
  cmp -s "$NS/o3.ytp" "$NS/o4.ytp" && rtc "$NS/o4.ytp" || { nok=0; why="$why osrep:m3:l64"; }
  pc -osrep:m3:l64 -ddo -ospm5 "$D" "$NS/o5.ytp"
  { cmp -s "$NS/o4.ytp" "$NS/o5.ytp" && grep -q "ignored" "$NS/log"; } || { nok=0; why="$why legacy-ignorado"; }
  pc -osrep:t4:m3:l64 "$D" "$NS/o6.ytp"
  { cmp -s "$NS/o4.ytp" "$NS/o6.ytp" && grep -q "'t4' is not allowed" "$NS/log"; } || { nok=0; why="$why osrep-t4"; }
  for bad in -srep:m9 -osrep:m8 -osrep:m7:dup -srepx "-srep -osrep"; do
    rm -f "$NS/e.ytp"; pc $bad "$D" "$NS/e.ytp"; r=$?
    { [ $r != 0 ] && [ ! -e "$NS/e.ytp" ]; } || { nok=0; why="$why error[$bad]($r)"; }
  done
  if [ -n "${SREPBIN:-}" ] && [ -x "$SREPBIN" ]; then
    cp "$SREPBIN" "$NS/srep"
    pc -dd3 "$D" "$NS/s1.ytp"; pc -srep "$D" "$NS/s2.ytp"
    cmp -s "$NS/s1.ytp" "$NS/s2.ytp" && rtc "$NS/s2.ytp" || { nok=0; why="$why srep=dd3"; }
    pc -dd5 -spl64 "$D" "$NS/s3.ytp"; pc -srep:m5:l64 "$D" "$NS/s4.ytp"
    cmp -s "$NS/s3.ytp" "$NS/s4.ytp" && rtc "$NS/s4.ytp" || { nok=0; why="$why srep:m5:l64"; }
    pc -srep:m5:l64 -dd1 -spl32 "$D" "$NS/s5.ytp"
    { cmp -s "$NS/s4.ytp" "$NS/s5.ytp" && grep -q "ignored" "$NS/log"; } || { nok=0; why="$why srep-legacy-ignorado"; }
    "$NS/ytool" decode -srep:mem500mb "$NS/s4.ytp" "$NS/rt.out" > /dev/null 2>&1 && cmp -s "$D" "$NS/rt.out" || { nok=0; why="$why decode-srep:mem"; }
    # srep 4.01+: a block above 8mb decodes through the pipe; before, ytool refuses it
    if "$NS/srep" --version 2>&1 | grep -qE 'SREP (4\.0[1-9]|4\.[1-9]|[5-9]\.)'; then
      pc -srep:m3:b16mb "$D" "$NS/s6.ytp" && rtc "$NS/s6.ytp" || { nok=0; why="$why srep-b16mb"; }
    else
      rm -f "$NS/s6.ytp"; pc -srep:m3:b16mb "$D" "$NS/s6.ytp"; r=$?
      { [ $r != 0 ] && [ ! -e "$NS/s6.ytp" ] && grep -q "4.01 or later" "$NS/log"; } || { nok=0; why="$why srep-b16mb-viejo($r)"; }
    fi
  fi
  if [ $nok = 1 ]; then echo "-- 0.9.9j: -srep/-osrep = -dd#/-ddo con -sp/-osp (mismo .ytp), legacy ignorado con aviso, errores${SREPBIN:+ (con srep)}: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9j -srep/-osrep:$why *** --"; fail=$((fail+1)); fi
  # 0.9.9ak: con muy poca memoria, los bytes exactos o un error con mensaje y
  # codigo 1. Antes: 217 sin una palabra (raise tambien pide memoria) y "Access
  # violation" (tareas que no llegaron a crearse).
  if [ $LINUX = 1 ]; then
    lmok=1; why=""
    python3 - "$NS/lm.bin" <<'PY'
import random,sys,zlib
R=random.Random(5); w=[R.randbytes(R.randrange(3,9)) for _ in range(3000)]
with open(sys.argv[1],'wb') as o:
    for i in range(80): o.write(zlib.compress(b''.join(R.choices(w,k=120000)),6)+b'pad%d'%i)
PY
    "$XTOOL" precomp -mzlib -c32mb -t4 "$NS/lm.bin" "$NS/lm.ytp" > "$NS/log" 2>&1 || { lmok=0; why="$why precomp"; }
    for m in 20 30 40 50 60 80 100 110 120 125 130 135 140 150 170 200; do
      ( rm -f "$NS/lm.$m"; ulimit -v $((m*1024)); "$XTOOL" decode -t8 "$NS/lm.ytp" "$NS/lm.$m" > "$NS/lm.log$m" 2>&1; echo $? > "$NS/lm.rc$m" ) &
      [ $((m % 50)) = 0 ] && wait
    done; wait
    for m in 20 30 40 50 60 80 100 110 120 125 130 135 140 150 170 200; do
      r=$(cat "$NS/lm.rc$m")
      # 127: el sistema no pudo ni cargar el programa
      case $r in 0) cmp -s "$NS/lm.$m" "$NS/lm.bin" || { lmok=0; why="$why $m-otros-bytes"; } ;;
        1) grep -q "E[A-Za-z]*: " "$NS/lm.log$m" && ! grep -q "Access violation" "$NS/lm.log$m" || { lmok=0; why="$why $m-mensaje"; } ;;
        # 216, 217: justo en el limite de cargarlo, donde ni --version funciona
        127) ;; *) ( ulimit -v $((m*1024)); "$XTOOL" --version > /dev/null 2>&1 ) && { lmok=0; why="$why $m-codigo-$r"; } ;; esac
    done
    # precomp: sin memoria para fast-lzma2 (-l) no terminaba nunca, y con -d1 o
    # varios hilos daba "Access violation"; un error no deja la salida a medias
    lmp() { # lmp <MB> <opciones>
      local m=$1 f="$NS/lmp.$1.${2//[^a-z0-9]/}"; shift
      ( ulimit -v $((m*1024)); timeout 120 "$XTOOL" precomp -mzlib "$@" "$NS/lm.bin" "$f" > "$f.log" 2>&1; echo $? > "$f.rc" )
      r=$(cat "$f.rc")
      case $r in 0) "$XTOOL" decode "$f" - 2>/dev/null | cmp -s - "$NS/lm.bin" || echo "$m$*-otros-bytes" ;;
        1) { grep -q "E[A-Za-z]*: " "$f.log" && ! grep -q "Access violation" "$f.log" && [ ! -e "$f" ]; } || echo "$m$*-mensaje" ;;
        # as in decode above: a library of ytool-plugins may not start in a
        # window of 0.1 MB (203, 216, 217), where --version fails too
        127) ;; *) ( ulimit -v $((m*1024)); "$XTOOL" --version > /dev/null 2>&1 ) && echo "$m$*-codigo-$r" ;; esac
    }
    ( lmp 130 -l5 -t1; lmp 145 -l5 -t1; lmp 30 -d1 -t1 ) > "$NS/lm.p1" & ( lmp 400 -l5 -t8; lmp 600 -l5 -t8 ) > "$NS/lm.p2" &
    ( lmp 90 -d1 -dd -t8; lmp 155 -d1 -dd -t8; lmp 185 -d1 -dd -t8 ) > "$NS/lm.p3" & wait
    [ -z "$(cat "$NS"/lm.p?)" ] || { lmok=0; why="$why precomp: $(cat "$NS"/lm.p? | tr '\n' ' ')"; }
    rm -f "$NS"/lm.* "$NS"/lmp.*
    if [ $lmok = 1 ]; then echo "-- decode y precomp con muy poca memoria: exacto o error claro: ok --"; pass=$((pass+1))
    else echo "-- *** poca memoria:$why *** --"; fail=$((fail+1)); fi
  fi
  # 0.9.9aj: -osrep:m7, coincidencias con diferencias (parches): dos versiones
  # de un "programa" con direcciones que cambian. Tiene que ganar a m6, volver
  # igual con -t1 y -t4, y un .ytp dañado no puede dar otros bytes con codigo 0.
  m7ok=1; why=""
  python3 - "$NS/m7.bin" <<'PY'
import random,struct,sys
R=random.Random(3); a=bytearray(R.randbytes(3000000)); b=bytearray(a)
i=0
while i<len(a)-4: b[i:i+4]=struct.pack('<I',(struct.unpack('<I',a[i:i+4])[0]+4096)&0xffffffff); i+=R.randrange(200,400)
open(sys.argv[1],'wb').write(a+b)
PY
  for o in m6 m7 m7:l32; do "$XTOOL" precomp -mzlib -osrep:$o -t2 "$NS/m7.bin" "$NS/m7.$o.ytp" > "$NS/log" 2>&1 || { m7ok=0; why="$why $o"; }; done
  [ $(($(stat -c %s "$NS/m7.m7.ytp") * 4)) -lt $(($(stat -c %s "$NS/m7.m6.ytp") * 3)) ] || { m7ok=0; why="$why no-gana-a-m6"; }
  for o in m7 m7:l32; do for t in 1 4; do
    "$XTOOL" decode -t$t "$NS/m7.$o.ytp" - 2>/dev/null | cmp -s - "$NS/m7.bin" || { m7ok=0; why="$why $o-t$t"; }
  done; done
  for k in 1 2 3 4 5 6 7 8 9 10 11 12; do
    python3 -c 'import random,sys; R=random.Random(int(sys.argv[3])); d=bytearray(open(sys.argv[1],"rb").read()); p=R.randrange(len(d)); d[p]^=1<<R.randrange(8); open(sys.argv[2],"wb").write(d if R.random()<.7 else d[:p])' "$NS/m7.m7.ytp" "$NS/m7.bad" $k
    rm -f "$NS/m7.out"; "$XTOOL" decode -t4 "$NS/m7.bad" "$NS/m7.out" >/dev/null 2>&1 && ! cmp -s "$NS/m7.out" "$NS/m7.bin" && { m7ok=0; why="$why daño-$k"; }
  done
  # 0.9.9ak: -osrep:max-distance: el segundo "programa" queda a 3 MB, mas lejos
  # que 1 MB (la repeticion se pierde) y mas cerca que 8 (no se pierde)
  for o in 1 8 512kb; do "$XTOOL" precomp -mzlib -osrep:m7:max-distance=$o "$NS/m7.bin" "$NS/m7.d$o.ytp" > "$NS/log" 2>&1 \
      && "$XTOOL" decode "$NS/m7.d$o.ytp" - 2>/dev/null | cmp -s - "$NS/m7.bin" || { m7ok=0; why="$why max-distance=$o"; }; done
  { [ $(stat -c %s "$NS/m7.d8.ytp") = $(stat -c %s "$NS/m7.m7.ytp") ] && [ $(stat -c %s "$NS/m7.d1.ytp") -gt $(stat -c %s "$NS/m7.m7.ytp") ]; } || { m7ok=0; why="$why max-distance-tamaño"; }
  "$XTOOL" precomp -mzlib -osrep:m3:max-distance=8 "$NS/m7.bin" "$NS/m7.e.ytp" > "$NS/log" 2>&1 && { m7ok=0; why="$why m3:max-distance"; }
  rm -f "$NS"/m7.*
  if [ $m7ok = 1 ]; then echo "-- -osrep:m7: gana a m6 en datos casi iguales, decode exacto, 12 dañados: ok --"; pass=$((pass+1))
  else echo "-- *** -osrep:m7:$why *** --"; fail=$((fail+1)); fi
  # 0.9.9ad: -osrep:m1, m2 y dup con 2 GiB o mas daban un .ytp que no se podia
  # decodificar, con exit 0 (OSREP < 0.1.2). El archivo es casi todo hueco.
  # Necesita 2,2 GB libres: el temporal de ytool no tiene huecos.
  gok=1; why=""; G="$NS/2g.bin"
  if [ "$(df -Pk "$NS" | awk 'NR==2 {print $4}')" -lt 2500000 ]; then
  echo "-- -osrep:m1 y m2 con mas de 2 GiB: omitido (menos de 2,5 GB libres en $NS) --"
  else
  head -c 3000000 /dev/urandom > "$NS/2g.r"
  { cat "$NS/2g.r"; } > "$G"; truncate -s 2147483648 "$G"; cat "$NS/2g.r" >> "$G"
  for m in m1 m2 m3:dup m7; do
    # 0.9.9ai: tambien un ytool de 32 bits (OSREP 1.2.0 lee por partes)
    "$XTOOL" precomp -osrep:$m -t2 "$G" "$NS/2g.ytp" > "$NS/2g.log" 2>&1 &&
      "$XTOOL" decode -t2 "$NS/2g.ytp" - 2>/dev/null | cmp -s - "$G" || { gok=0; why="$why $m"; }
  done
  rm -f "$NS"/2g.*
  if [ $gok = 1 ]; then echo "-- -osrep:m1, m2, m3:dup y m7 con mas de 2 GiB: ok --"; pass=$((pass+1))
  else echo "-- *** -osrep con mas de 2 GiB:$why *** --"; fail=$((fail+1)); fi
  fi
  # 0.9.9ag: en 32 bits, un indice de 4 GiB o mas (-l32 con mas de 4 GiB)
  # acababa en "Access violation" (OSREP < 1.1.1). Se niega al empezar.
  if [ $LINUX = 1 ] && [ "$(od -An -tu1 -j4 -N1 "$XTOOL" | tr -d ' ')" = 1 ] \
     && [ "$(df -Pk "$NS" | awk 'NR==2 {print $4}')" -gt 5000000 ]; then
    truncate -s 4500000000 "$NS/4g.bin"
    "$XTOOL" precomp -osrep:m6:l32 -t2 "$NS/4g.bin" "$NS/4g.ytp" > "$NS/4g.log" 2>&1; r=$?
    if [ $r != 0 ] && [ ! -e "$NS/4g.ytp" ] && grep -q "more than a 32-bit program can have" "$NS/4g.log"; then
      echo "-- -osrep:m6:l32 de 32 bits con mas de 4 GiB: error claro: ok --"; pass=$((pass+1))
    else echo "-- *** -osrep:m6:l32 de 32 bits con mas de 4 GiB: exit $r *** --"; fail=$((fail+1)); fi
    rm -f "$NS"/4g.*
  fi
  # Salida que no se puede escribir (disco lleno): -osrep se quedaba colgado.
  if [ $LINUX = 1 ] && [ -w /dev/full ]; then
    head -c 20000000 /dev/urandom > "$NS/full.bin"
    timeout 60 "$XTOOL" precomp -osrep -t2 "$NS/full.bin" - > /dev/full 2> "$NS/log"; r=$?
    rm -f "$NS/full.bin"
    if [ $r != 0 ] && [ $r != 124 ]; then echo "-- -osrep con el disco lleno: error, sin colgarse: ok --"; pass=$((pass+1))
    else echo "-- *** -osrep con el disco lleno: exit $r *** --"; fail=$((fail+1)); fi
  fi
fi

# --- carpetas y patrones como entrada, carpeta como salida (0.9.9i) ---------
# Un patron sin comillas lo expande el shell: precomp tomaba el 1.o como
# entrada y SOBRESCRIBIA el 2.o como salida. La salida dentro de lo que se lee
# se excluye. Un .ytp de carpeta se reconstruye en una carpeta que decode crea;
# uno de archivo va a una carpeta existente con su nombre. Los .ytp de 0.9.9h
# (sin las marcas) siguen igual.
if [ -x "$XTOOL" ]; then
  FD="$WORK/folders"; rm -rf "$FD"; mkdir -p "$FD/In/sub/deep"; fok=1; why=""
  head -c 3000 "$CORPUS/21_zlib_many.bin" > "$FD/In/a.bin" 2>/dev/null || echo a > "$FD/In/a.bin"
  echo dos > "$FD/In/sub/b.txt"; : > "$FD/In/sub/deep/vacio"; echo tres > "$FD/In/c.txt"
  cp "$FD/In/c.txt" "$FD/c.bak"
  ( cd "$FD" && "$XABS" precomp -mzlib In/a.bin In/c.txt x.ytp > log 2>&1 ); r=$?
  { [ $r != 0 ] && cmp -s "$FD/In/c.txt" "$FD/c.bak" && grep -q "one input and one output" "$FD/log"; } || { fok=0; why="$why tres-nombres($r)"; }
  ( cd "$FD" && "$XABS" decode a b c > log 2>&1 ); r=$?
  { [ $r != 0 ] && [ ! -e "$FD/b" ]; } || { fok=0; why="$why decode-tres($r)"; }
  ( cd "$FD/In" && "$XABS" precomp -mzlib '*' f.ytp > /dev/null 2>&1 ) || { fok=0; why="$why patron"; }
  mv "$FD/In/f.ytp" "$FD/f.ytp" 2>/dev/null
  "$XTOOL" decode "$FD/f.ytp" "$FD/nueva/dest" > /dev/null 2>&1 || { fok=0; why="$why decode-carpeta"; }
  diff -r "$FD/In" "$FD/nueva/dest" > /dev/null 2>&1 || { fok=0; why="$why carpeta-distinta"; }
  echo x > "$FD/file"; "$XTOOL" decode "$FD/f.ytp" "$FD/file" > /dev/null 2>&1 && { fok=0; why="$why carpeta-a-archivo"; }
  [ "$(cat "$FD/file")" = x ] || { fok=0; why="$why archivo-pisado"; }
  "$XTOOL" precomp -mzlib "$FD/In/sub/b.txt" "$FD/b.ytp" > /dev/null 2>&1
  mkdir -p "$FD/od"; "$XTOOL" decode "$FD/b.ytp" "$FD/od" > /dev/null 2>&1
  cmp -s "$FD/In/sub/b.txt" "$FD/od/b.txt" || { fok=0; why="$why archivo-a-carpeta"; }
  "$XTOOL" precomp -mzlib "$FD/In/?.txt" "$FD/q.ytp" > /dev/null 2>&1 || { fok=0; why="$why interrogacion"; }
  if [ "$fok" = 1 ]; then echo "-- carpetas: nombres de mas rechazados sin tocar nada, patron, salida excluida, carpeta creada, archivo a carpeta, ?: ok --"; pass=$((pass+1))
  else echo "-- *** carpetas:$why *** --"; fail=$((fail+1)); fi
fi

# --- -chunk, -zsp y el parser (0.9.9g) --------------------------------------
# Las opciones se reconocen por prefijo: -c tomaba -chunk4gb (y -cfg...) como su
# valor. Ahora -chunk escribe partes de salida.001..., que juntas son el mismo
# .ytp, y decode las lee desde la primera o por el nombre sin numero.
if [ -x "$XTOOL" ] && [ -f "$CORPUS/21_zlib_many.bin" ]; then
  CK="$WORK/chunk"; rm -rf "$CK"; mkdir -p "$CK"; cok=1; why=""
  "$XTOOL" precomp -mzlib -c32mb -l3 "$CORPUS/21_zlib_many.bin" "$CK/w.ytp" > /dev/null 2>&1
  "$XTOOL" precomp -mzlib -c32mb -chunk4kb -l3 "$CORPUS/21_zlib_many.bin" "$CK/p.ytp" > /dev/null 2>&1
  np=$(find "$CK" -name 'p.ytp.0*' | wc -l)
  big=$(find "$CK" -name 'p.ytp.0*' -size +4k | wc -l)
  cat "$CK"/p.ytp.0* > "$CK/j.ytp" 2>/dev/null
  { [ "$np" -ge 2 ] && [ "$big" = 0 ] && cmp -s "$CK/w.ytp" "$CK/j.ytp"; } || { cok=0; why="$why partes($np,$big)"; }
  "$XTOOL" decode "$CK/p.ytp.001" "$CK/o1" > /dev/null 2>&1
  "$XTOOL" decode "$CK/p.ytp" "$CK/o2" > /dev/null 2>&1
  { cmp -s "$CORPUS/21_zlib_many.bin" "$CK/o1" && cmp -s "$CORPUS/21_zlib_many.bin" "$CK/o2"; } || { cok=0; why="$why decode"; }
  mv "$CK/p.ytp.002" "$CK/x"; ckm="$("$XTOOL" decode "$CK/p.ytp.001" "$CK/o3" 2>&1)"; ckr=$?; mv "$CK/x" "$CK/p.ytp.002"
  { [ $ckr != 0 ] && echo "$ckm" | grep -q "p.ytp.002 is missing"; } || { cok=0; why="$why parte-faltante($ckr)"; }
  ckm="$("$XTOOL" precomp -mzlib -chunk1mb "$CORPUS/21_zlib_many.bin" - 2>&1 >/dev/null)"; ckr=$?
  { [ $ckr != 0 ] && echo "$ckm" | grep -q "chunk writes parts"; } || { cok=0; why="$why chunk-stdout($ckr)"; }
  if [ "$cok" = 1 ]; then echo "-- -chunk: $np partes, unidas = .ytp entero, decode desde .001 y por nombre, parte faltante nombrada: ok --"; pass=$((pass+1))
  else echo "-- *** -chunk:$why *** --"; fail=$((fail+1)); fi
  # -zsp: dentro de la variante completa (sin bzip3, desde 0.9.9g); junto a
  # ytool-plugins, libzpaqstd.so
  if [ "${YTOOL_PLUGINS:-0}" != 1 ] || [ -f "$XDIR/libzpaqstd.so" ]; then
    zok=1; why=""
    # 0.9.9h: -zsp:ma:<algoritmo>[:<nivel>], los -ma de zpaq-std
    for zo in -zsp -zsp1 -zsp36 -zsp:ma:zstd:19 -zsp36:ma:lzma:9 -zsp:ma:lz4; do
      "$XTOOL" precomp -mzlib $zo "$CORPUS/21_zlib_many.bin" "$CK/z.ytp" > /dev/null 2>&1
      "$XTOOL" decode "$CK/z.ytp" "$CK/z.out" > /dev/null 2>&1
      cmp -s "$CORPUS/21_zlib_many.bin" "$CK/z.out" || { zok=0; why="$why $zo"; }
    done
    zm="$("$XTOOL" precomp -mzlib -zsp -l3 "$CORPUS/21_zlib_many.bin" "$CK/e.ytp" 2>&1)"
    echo "$zm" | grep -q "choose one" || { zok=0; why="$why -zsp+-l"; }
    zm="$("$XTOOL" precomp -mzlib -zsp9 "$CORPUS/21_zlib_many.bin" "$CK/e.ytp" 2>&1)"
    echo "$zm" | grep -q "the level is 0 to 5" || { zok=0; why="$why -zsp9"; }
    zm="$("$XTOOL" precomp -mzlib -zsp:ma:zstd:99 "$CORPUS/21_zlib_many.bin" "$CK/e.ytp" 2>&1)"
    echo "$zm" | grep -q "the level is 1 to 22" || { zok=0; why="$why ma-nivel"; }
    zm="$("$XTOOL" precomp -mzlib -zsp:ma:noexiste "$CORPUS/21_zlib_many.bin" "$CK/e.ytp" 2>&1)"
    echo "$zm" | grep -q "no such algorithm" || { zok=0; why="$why ma-desconocido"; }
    # -l: un nivel o una opcion que no existen son un error (hasta 0.9.9h, un
    # .ytp sin compresion final con exit 0)
    for lo in -l0 -l11 -lx -l9:dzz -l9:o99; do
      "$XTOOL" precomp -mzlib $lo "$CORPUS/21_zlib_many.bin" "$CK/e.ytp" > /dev/null 2>&1 && { zok=0; why="$why $lo"; }
    done
    ZN="$CK/nolib"; mkdir -p "$ZN"; cp "$XTOOL" "$ZN/ytool"
    if [ "${YTOOL_PLUGINS:-0}" = 1 ]; then
      zm="$( cd "$ZN" && ./ytool decode "$CK/z.ytp" o 2>&1 )"
      echo "$zm" | grep -q "libzpaqstd.so is not next to ytool" || { zok=0; why="$why sin-lib"; }
      zd="decode sin la libreria la nombra"
    else
      # dentro: ytool solo, sin nada al lado, comprime y descomprime -zsp
      ( cd "$ZN" && ./ytool precomp -mzlib -zsp2 "$CORPUS/21_zlib_many.bin" s.ytp > /dev/null 2>&1 \
          && ./ytool decode s.ytp s.out > /dev/null 2>&1 ) && cmp -s "$CORPUS/21_zlib_many.bin" "$ZN/s.out" \
        || { zok=0; why="$why solo-sin-libs"; }
      zd="va dentro: ytool solo, sin bibliotecas al lado"
    fi
    if [ "$zok" = 1 ]; then echo "-- -zsp (zpaq-std): niveles, bloque y :ma: bit a bit, -zsp con -l, -zsp9, :ma: malos y -l malos rechazados, $zd: ok --"; pass=$((pass+1))
    else echo "-- *** -zsp:$why *** --"; fail=$((fail+1)); fi
  else
    echo "-- -zsp: sin libzpaqstd.so junto a ytool, no probado --"
  fi
fi

# --- ytool solo, sin ninguna libreria al lado (0.9.9g) ------------------------
# Lo que va dentro de ytool tiene que decodificar sin nada mas: hasta 0.9.9f,
# un .ytp hecho con -l (casi todos) daba un access violation si faltaba
# libfast-lzma2. Y un codec que si necesita su libreria tiene que nombrarla
# (preflate: no hay una del sistema en la que caer; era otro access violation).
if [ -x "$XTOOL" ] && [ -d "$ROOT/tests/golden/0.9.9e" ]; then
  SO="$WORK/solo"; rm -rf "$SO"; mkdir -p "$SO"; cp "$XTOOL" "$SO/ytool"
  sok=0; sbad=""
  # FLAC, WavPack y PJA van dentro desde 0.9.9g, salvo en la variante con plugins
  # (YTOOL_PLUGINS=1, el binario de -dYTOOL_PLUGINS)
  SOLO="zlib_l3 zlib_many_t4_l3 raw_deflate_l3 libdeflate_l3 zstd_l3 lz4f_l3 lz4f_fast_l3 lzma_l3 lzip_l3 dedup_osrep_l3"
  # (y preflate y brunsli, incrustados: common/EmbeddedLib.pas)
  [ "${YTOOL_PLUGINS:-0}" = 1 ] || SOLO="$SOLO flac_l3 wavpack_l3 pja_jpeg_l3 pja_j2k_l3 png_l3 mixed_l3"
  # (preflate y brunsli faltan dentro si no se construyeron: la CI no lo hace)
  [ "${YTOOL_PLUGINS:-0}" = 1 ] || [ "$ALLOW_MISSING_CODECS" = 1 ] || SOLO="$SOLO preflate_l3 brunsli_l3"
  for gname in $SOLO; do
    gline="$(grep "^$gname|" "$ROOT/tests/golden/0.9.9e/MANIFEST")" || continue
    gi="$ROOT/tests/golden/inputs/$(echo "$gline" | cut -d'|' -f2)"
    rm -f "$SO/o.out"
    if ( cd "$SO" && ./ytool decode "$ROOT/tests/golden/0.9.9e/$gname.ytp" o.out > log 2>&1 ) && cmp -s "$gi" "$SO/o.out"; then
      sok=$((sok+1))
    else
      sbad="$sbad $gname"
    fi
  done
  # con plugins, sin libpreflate al lado: el error la nombra. La variante
  # completa no tiene ninguna que falte (LZO cae en la del sistema).
  spf=1; slog="preflate"
  if [ "${YTOOL_PLUGINS:-0}" = 1 ]; then
    ( cd "$SO" && ./ytool decode "$ROOT/tests/golden/0.9.9e/preflate_l3.ytp" o.out > log 2>&1 ); spf=$?
    slog="$(cat "$SO/log")"
  fi
  if [ -z "$sbad" ] && [ $sok -gt 0 ] && [ $spf != 0 ] && echo "$slog" | grep -q "preflate" && ! echo "$slog" | grep -q "Access violation"; then
    echo "-- ytool solo: $sok archivos de referencia con codecs incluidos (y con plugins, preflate nombra su libreria): ok --"; pass=$((pass+1))
  else
    echo "-- *** ytool solo: mal:${sbad:- (ninguno)}; preflate exit=$spf *** --"; fail=$((fail+1))
  fi
fi

# --- POA con un hilo prestado (0.9.9aa) ----------------------------------------
# Si a un hilo de -t no le queda nada que hacer, POA lo usa para su verificacion:
# cambia el tiempo, nunca los bytes.
if [ -x "$XTOOL" ] && [ -f "$CORPUS/81_flac_files.bin" ] && [ -f "$CORPUS/80_fsb.bin" ]; then
  SP="$WORK/spare"; rm -rf "$SP"; mkdir -p "$SP"; spbad=""
  for spc in "poa 81_flac_files.bin" "fsb 80_fsb.bin"; do
    spm="${spc% *}"; spf="$CORPUS/${spc#* }"
    for spt in 1 2 16; do
      "$XTOOL" precomp -m$spm -t$spt "$spf" "$SP/$spm.$spt" > "$SP/log" 2>&1 || spbad="$spbad $spm:t$spt:rc"
      grep -q '^Streams: [1-9]' "$SP/log" || spbad="$spbad $spm:t$spt:sin-streams"
      cmp -s "$SP/$spm.1" "$SP/$spm.$spt" || spbad="$spbad $spm:t$spt:distinto"
    done
    "$XTOOL" decode "$SP/$spm.16" "$SP/o" > /dev/null 2>&1 && cmp -s "$spf" "$SP/o" || spbad="$spbad $spm:rt"
  done
  if [ -z "$spbad" ]; then echo "-- POA: -t1, -t2 y -t16 dan los mismos bytes (-mpoa y -mfsb): ok --"; pass=$((pass+1))
  else echo "-- *** POA hilos:$spbad *** --"; fail=$((fail+1)); fi
fi

# --- Oodle: codecs que comparten decodificador (issue #3, 0.9.9z) ---------------
# Mermaid y Selkie escriben el mismo tipo de stream, e Hydra usa los de los demas.
# Hasta 0.9.9y, con varios pedidos a la vez todo se probaba con uno solo y los
# streams de los otros quedaban sin procesar. Con una biblioteca de mentira
# (tests/helpers/fakeoodle.c); solo x64, donde ytool busca liboo2core.so.9.
if [ -x "$XTOOL" ] && [ "$(uname -s)" = Linux ] && command -v gcc >/dev/null \
   && [ "$(od -An -tu1 -j4 -N1 "$XTOOL" | tr -d ' ')" = 2 ]; then
  OD="$WORK/oodle"; rm -rf "$OD"; mkdir -p "$OD"
  if gcc -O2 -shared -fPIC tests/helpers/fakeoodle.c -o "$OD/fake.so" 2>/dev/null \
     && python3 - "$OD/fake.so" "$OD/mix.bin" <<'PYEOF'
import ctypes,random,sys
L=ctypes.CDLL(sys.argv[1]); L.OodleLZ_Compress.restype=ctypes.c_size_t
random.seed(3)
out=b'HEAD'*16
def raw(k):
    r=b''
    while len(r)<k: r+=bytes([random.randrange(1,256)])*random.randrange(6,200)
    return r[:k-1]+b'\x07' if r[k-1]!=7 else r[:k]
seq=[8]*20+[9]*6+[11]*60+[9]*6+[11]*5+[13]*10+[12]*20
for c in seq:
    k=random.randrange(20000,90000); s=raw(k); o=ctypes.create_string_buffer(len(s)*2+4096)
    w=L.OodleLZ_Compress(c,s,ctypes.c_size_t(len(s)),o,random.choice([4,4,4,6,1]),None,None,None,None,ctypes.c_size_t(0))
    out+=o.raw[:w]+bytes(random.randrange(256) for _ in range(random.randrange(5,60)))
open(sys.argv[2],'wb').write(out)
PYEOF
  then
    odbad=""
    for odc in "mermaid 20" "selkie 65" "mermaid+selkie 85" "selkie+mermaid 85" "kraken+mermaid+selkie 117" \
               "hydra 35" "kraken+hydra 46" "kraken+mermaid+selkie+leviathan+hydra 127"; do
      odm="${odc% *}"; odn="${odc#* }"; rm -f "$OD/o.ytp" "$OD/o.out"
      odl="$("$XTOOL" precomp -m"$odm" -t4 "-oodle$OD/fake.so" "$OD/mix.bin" "$OD/o.ytp" 2>&1 | grep '^Streams:')"
      "$XTOOL" decode -t4 "-oodle$OD/fake.so" "$OD/o.ytp" "$OD/o.out" > /dev/null 2>&1
      cmp -s "$OD/mix.bin" "$OD/o.out" || odbad="$odbad $odm:rt"
      case "$odl" in "Streams: $odn / "*) ;; *) odbad="$odbad $odm:${odl#Streams: }(esperado $odn)";; esac
    done
    if [ -z "$odbad" ]; then echo "-- Oodle (biblioteca de mentira): Mermaid, Selkie, Kraken e Hydra juntos, cada stream con el suyo: ok --"; pass=$((pass+1))
    else echo "-- *** Oodle:$odbad *** --"; fail=$((fail+1)); fi
  else
    echo "-- *** Oodle: no se pudo preparar la prueba *** --"; fail=$((fail+1))
  fi
fi

# --- 0.9.9af: lo que daba un .ytp malo o incompleto sin decirlo -------------------
if [ -x "$XTOOL" ]; then
  AF="$WORK/af"; rm -rf "$AF"; mkdir -p "$AF/in/sub" "$AF/dir"; ok=1
  head -c 200000 common/Utils.pas > "$AF/f"
  if command -v zstd >/dev/null; then
    # el mismo frame de zstd dos veces, sin tamaño (de una tuberia) y con ajustes
    for l in 1 3 19; do
      zstd -q -$l -c < "$AF/f" > "$AF/z"; { cat "$AF/z"; echo mid; cat "$AF/z" "$AF/z"; } > "$AF/b"
      for o in "-t1" "-t4" "-t1 -dd" "-t1 -o"; do
        rm -f "$AF/o"; "$XTOOL" precomp $o -mzstd "$AF/b" "$AF/b.ytp" >/dev/null 2>&1
        "$XTOOL" decode "$AF/b.ytp" "$AF/o" >/dev/null 2>&1; cmp -s "$AF/b" "$AF/o" || { ok=0; echo "   zstd repetido: -$l $o"; }
      done
    done
    zstd -q -f --zstd=strategy=5,windowLog=18,hashLog=17,chainLog=18,searchLog=4,minMatch=4,targetLength=24 "$AF/f" -o "$AF/z"; cat "$AF/z" "$AF/z" > "$AF/b"; rm -f "$AF/o"
    n="$("$XTOOL" precomp -t1 -mzstd -cfgzstd:st5:wl18:hl17:cl18:sl4:mm4:tl24 "$AF/b" "$AF/b.ytp" 2>&1 | sed -n 's/^Streams: \([0-9]*\) .*/\1/p')"
    "$XTOOL" decode "$AF/b.ytp" "$AF/o" >/dev/null 2>&1; { cmp -s "$AF/b" "$AF/o" && [ "$n" = 2 ]; } || { ok=0; echo "   zstd repetido: -cfgzstd ($n)"; }
  fi
  # un frame de tuberia que solo sale con parche (nivel pedido distinto del suyo)
  if command -v zstd >/dev/null; then
    python3 -c "import base64,random,sys; r=random.Random(5); sys.stdout.buffer.write(base64.b64encode(r.randbytes(150000))+open('$AF/f','rb').read(8000))" > "$AF/r"
    for lz in "-6 l7" "-8 l9" "-4 l3" "-12 l13"; do
      zstd -q ${lz% *} -c < "$AF/r" > "$AF/z"; rm -f "$AF/o"
      "$XTOOL" precomp -t1 -mzstd:${lz#* } "$AF/z" "$AF/b.ytp" >/dev/null 2>&1; "$XTOOL" decode "$AF/b.ytp" "$AF/o" >/dev/null 2>&1
      cmp -s "$AF/z" "$AF/o" || { ok=0; echo "   zstd con parche: $lz"; }
    done
  fi
  # un frame que no cabe dejaba a zstd a medias, y el siguiente se probaba con sus ajustes
  if command -v zstd >/dev/null; then
    python3 -c "import random; r=random.Random(7); f=open('$AF/f','rb').read(); open('$AF/tiny','wb').write(f[:200]); open('$AF/noise','wb').write(r.randbytes(100000)+bytes(60)); open('$AF/mid','wb').write(f+f[1000:90000])"
    zstd -q -3 -f "$AF/tiny" -o "$AF/t.z"; zstd -q -6 --no-check -f "$AF/mid" -o "$AF/p.z"
    zstd -q -19 -f "$AF/noise" -o "$AF/n.z"
    cat "$AF/n.z" "$AF/t.z" "$AF/p.z" "$AF/n.z" "$AF/p.z" > "$AF/s3"
    # y el que fallaba con -mzstd a secas: 100000 bytes al azar, flush y 60 ceros
    python3 - "$AF" <<'PYEOF' 2>/dev/null || cp "$AF/s3" "$AF/s4"
import ctypes as C,ctypes.util,os,random,subprocess,sys
L=C.CDLL(ctypes.util.find_library('zstd') or 'libzstd.so.1'); os.chdir(sys.argv[1])
L.ZSTD_createCCtx.restype=C.c_void_p; L.ZSTD_compressStream2.restype=C.c_size_t
class B(C.Structure): _fields_=[('p',C.c_void_p),('s',C.c_size_t),('o',C.c_size_t)]
def fl(parts):
    c=C.c_void_p(L.ZSTD_createCCtx()); L.ZSTD_CCtx_setParameter(c,100,3); L.ZSTD_CCtx_setParameter(c,201,1)
    n=sum(map(len,parts)); L.ZSTD_CCtx_setPledgedSrcSize(c,C.c_ulonglong(n)); b=C.create_string_buffer(2*n+9999); o=B(C.cast(b,C.c_void_p),2*n+9999,0)
    for i,p in enumerate(parts):
        q=C.create_string_buffer(p,len(p)); x=B(C.cast(q,C.c_void_p),len(p),0)
        while L.ZSTD_compressStream2(c,C.byref(o),C.byref(x),2 if i==len(parts)-1 else 1): pass
    return b.raw[:o.o]
out=b''
for i in range(4):
    open('t%d'%i,'wb').write(b'name%d=value;'%i*16)
    out+=fl([random.Random(i).randbytes(100000),bytes(60)])+subprocess.run(['zstd','-q','-3','-c','t%d'%i],stdout=-1,check=True).stdout
open('s4','wb').write(out)
PYEOF
    cat "$AF/t.z" "$AF/t.z" "$AF/p.z" "$AF/t.z" > "$AF/s5"
    for sf in s3 s4 s5; do for o in "-mzstd:l3 -o" "-mzstd:l1" "-mzstd:l3" "-mzstd:l9" "-mzstd" "-mzstd -o" "-mzstd -pa -t4" "-mzstd:l9:b128"; do
      rm -f "$AF/o"; timeout 60 "$XTOOL" precomp -t1 $o "$AF/$sf" "$AF/b.ytp" >/dev/null 2>&1; "$XTOOL" decode "$AF/b.ytp" "$AF/o" >/dev/null 2>&1
      cmp -s "$AF/$sf" "$AF/o" || { ok=0; echo "   zstd tras uno que no cabe: $sf $o"; }
    done; done
  fi
  # niveles que no caben en el .ytp (l-3 se leia como l29): se saltan con aviso
  if command -v zstd >/dev/null; then
    zstd -q --fast=3 --no-check -f "$AF/f" -o "$AF/neg"
    for o in -mzstd:l-3 -mlz4f:l-5 -mlz4hc:l16 -mzstd:f1; do
      "$XTOOL" precomp -t1 $o "$AF/neg" "$AF/b.ytp" >"$AF/l" 2>&1; "$XTOOL" decode -t1 "$AF/b.ytp" "$AF/o" >/dev/null 2>&1
      cmp -s "$AF/neg" "$AF/o" || { ok=0; echo "   nivel fuera de rango: $o"; }
      [ "$o" = -mzstd:f1 ] || grep "is out of" "$AF/l" >/dev/null || { ok=0; echo "   nivel sin aviso: $o"; }
    done
  fi
  # parches contra menos de 512 bytes, tras otros parches (tests/zstd-tiny.py)
  if command -v zstd >/dev/null && python3 tests/zstd-tiny.py "$AF/tiny.bin" 2>/dev/null; then
    for o in "-mzstd:l3" "-mzstd:l3 -df10p" "-mzstd:l3 -df4kb"; do
      "$XTOOL" precomp -t1 $o "$AF/tiny.bin" "$AF/b.ytp" >/dev/null 2>&1; "$XTOOL" decode -t1 "$AF/b.ytp" "$AF/o" >/dev/null 2>&1
      cmp -s "$AF/tiny.bin" "$AF/o" || { ok=0; echo "   parche muy chico: $o"; }
    done
  fi
  # un codec de programa cuyo stream necesita parche: decode se caia (y la segunda copia se perdia)
  if gcc -O2 tests/helpers/rle.c -o "$AF/rle" 2>/dev/null; then
    mkdir -p "$AF/pl"; mv "$AF/rle" "$AF/pl/"
    printf '[Stream1]\nName=toy\nCodec=toyx\nBigEndian=0\nSignature=0x31594F54\nStructure=Signature(4),CSize(4),DSize(4),Stream\nCompressedSize=CSize\nDecompressedSize=DSize\n' > "$AF/pl/toy.ini"
    rx=rle; [ $LINUX = 1 ] || rx=rle.exe   # the .ini names the file as it is
    printf "[toyx]\nEncode=$rx d <stdin> <stdout>\nDecode=$rx c <stdin> <stdout>\n" > "$AF/pl/$(basename "$XTOOL" .exe).ini"
    python3 -c "
import random,struct; r=random.Random(3); c=b''; n=0
for i in range(3000):
    k=r.randrange(2,200); b=r.randrange(256); n+=k
    c+=bytes([k,b]) if i!=1500 else bytes([1,b,k-1,b])
open('$AF/toy.bin','wb').write((b'TOY1'+struct.pack('<ii',len(c),n)+c+b'xx')*2)"
    "$XTOOL" precomp -t1 -bd"$AF/pl" -mtoy "$AF/toy.bin" "$AF/b.ytp" >"$AF/l" 2>&1; "$XTOOL" decode -bd"$AF/pl" "$AF/b.ytp" "$AF/o" >/dev/null 2>&1
    { cmp -s "$AF/toy.bin" "$AF/o" && grep "Streams: 2 / 2" "$AF/l" >/dev/null; } || { ok=0; echo "   codec de programa con parche"; }
  fi
  # los parches de un hilo movian la memoria que leian otros: se perdian streams
  if command -v zstd >/dev/null; then
    python3 - "$AF/race.bin" <<'PYEOF'
import random,subprocess,sys
r=random.Random(11); T=33554432-3000; out=b''; W=[r.randbytes(r.randrange(2,9)) for _ in range(4000)]; base=b''.join(r.choice(W) for _ in range(900000)); n=0
while n<T-1000:
    k=min(r.choice([300000,1000000,3000000]),T-n); n+=k; o=r.randrange(len(base)-k//2-9)
    out+=subprocess.run(['zstd','-q','-c','-5','--no-check','--stream-size=%d'%k],input=(r.randbytes(k//2)+base[o:o+k-k//2]),stdout=-1,check=True).stdout
open(sys.argv[1],'wb').write(out)
PYEOF
    for t in 1 5 5 5; do
      "$XTOOL" precomp -mzstd:l3 -df100mb -c64mb -t$t "$AF/race.bin" "$AF/b.ytp" >"$AF/l" 2>&1; "$XTOOL" decode "$AF/b.ytp" "$AF/o" >/dev/null 2>&1
      cmp -s "$AF/race.bin" "$AF/o" || { ok=0; echo "   parches con -t$t: no decodifica"; }
      tr '\r' '\n' < "$AF/l" | grep -oE "Streams: [0-9]+ / [0-9]+" | tail -1 >> "$AF/race.st"
    done
    [ "$(sort -u "$AF/race.st" | wc -l)" = 1 ] || { ok=0; echo "   parches: streams distintos segun los hilos"; }
  fi
  # streams anidados y varios hilos: un hilo que llegaba tarde tomaba un stream del bloque siguiente
  python3 -c "
import random,zlib; r=random.Random(9); f=open('$AF/f','rb').read()
def t(n): o=r.randrange(len(f)-n); return f[o:o+n]
z=lambda d: zlib.compress(d,6)
open('$AF/nest.bin','wb').write(z(b''.join(z(b''.join(z(t(r.randrange(200,900))) for _ in range(r.randrange(1,4)))+t(50)) for _ in range(1200))))"
  "$XTOOL" precomp -mzlib -d2 -t4 "$AF/nest.bin" "$AF/b.ytp" >/dev/null 2>&1
  for t in 1 2 5 5 5 8; do
    rm -f "$AF/o"; timeout 60 "$XTOOL" decode -t$t "$AF/b.ytp" "$AF/o" >/dev/null 2>&1; cmp -s "$AF/nest.bin" "$AF/o" || { ok=0; echo "   anidados: decode -t$t"; }
  done
  # bloques de un solo stream, sin -d: los hilos entraban en el bloque siguiente
  python3 -c "
import random,zlib; r=random.Random(5); f=open('$AF/f','rb').read()
def t(n): o=r.randrange(len(f)-n); return f[o:o+n]
open('$AF/one.bin','wb').write(b''.join(zlib.compress(t(r.randrange(900,2500)),6)+t(10) for _ in range(900)))"
  "$XTOOL" precomp -mzlib -t4 -db1kb "$AF/one.bin" "$AF/b.ytp" >/dev/null 2>&1
  for t in 1 2 5 5 5 5 8 8; do
    rm -f "$AF/o"; timeout 60 "$XTOOL" decode -t$t "$AF/b.ytp" "$AF/o" >/dev/null 2>&1; cmp -s "$AF/one.bin" "$AF/o" || { ok=0; echo "   bloques de un stream: decode -t$t"; }
  done
  # anidado y dañado: con varios hilos podia salir con 0 y otros bytes
  python3 -c "
import random,zlib; r=random.Random(7); f=open('$AF/f','rb').read()
def t(n): o=r.randrange(len(f)-n); return f[o:o+n]
open('$AF/dn.bin','wb').write(b'xx'+b'yy'.join(zlib.compress(b''.join(zlib.compress(t(300+20*i+s),6)+t(20) for i in range(12)),6) for s in range(2)))"
  "$XTOOL" precomp -mzlib -d1 -t1 "$AF/dn.bin" "$AF/b.ytp" >/dev/null 2>&1
  if python3 -c "
import struct,sys; y=bytearray(open('$AF/b.ytp','rb').read()); a=y.rfind(struct.pack('<i',421))-4
if a<0: sys.exit(1)
y[a]=(y[a]-1)&255; open('$AF/dn.ytp','wb').write(y)"; then
    for i in $(seq 25); do
      rm -f "$AF/o"; timeout 20 "$XTOOL" decode -t5 "$AF/dn.ytp" "$AF/o" >/dev/null 2>&1; r=$?
      { [ $r = 0 ] || [ $r = 124 ]; } && { ok=0; echo "   anidado dañado: salida $r"; break; }
    done
  else ok=0; echo "   anidado dañado: no se pudo preparar"; fi
  # salida que no se puede escribir (disco lleno, lector que se fue): error, sin quedarse colgado
  python3 -c "
import random,zlib; r=random.Random(3); f=open('$AF/f','rb').read()
def t(n): o=r.randrange(len(f)-n); return f[o:o+n]
open('$AF/w.bin','wb').write(b''.join(zlib.compress(b''.join(zlib.compress(t(9000),6)+r.randbytes(200) for _ in range(30)),6) for _ in range(20)))"
  for o in "-d1" "-d1 -zsp1" "-osrep -zsp1" "-d1 -ecat" "-dd -ecat"; do
    d=""; case "$o" in *-ecat) d=-ecat;; esac
    # (con plugins y sin libzpaqstd al lado, como la CI de Windows, no hay -zsp)
    case "$o" in *-zsp*) [ "${YTOOL_PLUGINS:-0}" = 1 ] && [ ! -f "$XDIR/libzpaqstd.so" ] && [ ! -f "$XDIR/zpaqstd.dll" ] && continue;; esac
    "$XTOOL" precomp -mzlib $o -t4 "$AF/w.bin" "$AF/b.ytp" >/dev/null 2>&1 || { ok=0; echo "   $o: precomp"; }
    rm -f "$AF/o"; timeout 60 "$XTOOL" decode $d -t4 "$AF/b.ytp" "$AF/o" >/dev/null 2>&1; cmp -s "$AF/w.bin" "$AF/o" || { ok=0; echo "   $o: decode"; }
    [ $LINUX = 1 ] && for i in 1 2 3; do
      timeout 30 "$XTOOL" decode $d -t4 "$AF/b.ytp" /dev/full >/dev/null 2>&1; r=$?
      timeout 30 "$XTOOL" decode $d -t4 "$AF/b.ytp" - 2>/dev/null | head -c 100000 >/dev/null; r="$r ${PIPESTATUS[0]}"
      timeout 30 "$XTOOL" precomp -mzlib $o -t4 "$AF/w.bin" /dev/full >/dev/null 2>&1; r="$r $?"
      [ "$r" = "1 1 1" ] || { ok=0; echo "   $o, salida que falla: $r"; break; }
    done
  done
  # una carpeta como salida de precomp: acababa con 0 sin escribir nada
  "$XTOOL" execute tests/smoke-windows.cmd "$AF/dir" cat {stdin} {stdout} >/dev/null 2>&1 && { ok=0; echo "   salida carpeta (execute)"; }
  "$XTOOL" precomp -mzlib tests/smoke-windows.cmd "$AF/dir" >/dev/null 2>&1 && { ok=0; echo "   salida carpeta"; }
  # una subcarpeta ilegible se guardaba vacia
  echo x > "$AF/in/sub/x"; chmod 000 "$AF/in/sub"
  if ! ls "$AF/in/sub" >/dev/null 2>&1; then
    "$XTOOL" precomp -mzlib "$AF/in" "$AF/i.ytp" >/dev/null 2>&1 && { ok=0; echo "   carpeta ilegible"; }
  fi
  # un enlace a ella es solo un aviso; una carpeta sin permiso de paso, un error
  mkdir -p "$AF/ln"; echo y > "$AF/ln/y"; ln -s "$AF/in/sub" "$AF/ln/l"; rm -rf "$AF/lo"
  if ! ls "$AF/in/sub" >/dev/null 2>&1; then
    { "$XTOOL" precomp -mzlib "$AF/ln" "$AF/l.ytp" 2>&1 | grep "cannot be opened" >/dev/null && "$XTOOL" decode "$AF/l.ytp" "$AF/lo" >/dev/null 2>&1 && cmp -s "$AF/ln/y" "$AF/lo/y"; } || { ok=0; echo "   enlace a carpeta ilegible"; }
    chmod 444 "$AF/in/sub"; "$XTOOL" precomp -mzlib "$AF/in" "$AF/i.ytp" >/dev/null 2>&1 && { ok=0; echo "   carpeta sin x"; }
  fi
  chmod 755 "$AF/in/sub"
  if [ $ok = 1 ]; then echo "-- zstd repetido, con parche y tras uno que no cabe, salida que es una carpeta, carpeta ilegible: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9af: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi

# --- 0.9.9ag: el tamano en el .ytp (ytool info), BYTES en decode -bar ---------
if [ -x "$XTOOL" ]; then
  AG="$WORK/ag"; rm -rf "$AG"; mkdir -p "$AG/in/sub" "$AG/in/vacia"; ok=1
  inf() { "$XTOOL" info "$1" 2>/dev/null | tr -d '\r' | grep -E '^(type|name|size|files)=' | tr '\n' ' '; }
  python3 -c "
import zlib,random
r=random.Random(5); t=b'the quick brown fox jumps over the lazy dog '*4000
open('$AG/in/a.bin','wb').write(b''.join(zlib.compress(t[r.randrange(99):],6)+r.randbytes(5000) for _ in range(40)))"
  echo hola > "$AG/in/sub/b.txt"
  n=$(wc -c < "$AG/in/a.bin" | tr -d ' ')
  # la carpeta: por cada entrada, 2 + nombre + 8 y sus datos (a.bin, sub/b.txt, vacia/)
  f=$((n + 5 + 3*10 + 5 + 9 + 6))
  "$XTOOL" precomp -mzlib "$AG/in/a.bin" "$AG/1.ytp" >/dev/null 2>&1
  "$XTOOL" precomp -mzlib - "$AG/s.ytp" < "$AG/in/a.bin" >/dev/null 2>&1
  "$XTOOL" precomp -mzlib "$AG/in" "$AG/f.ytp" >/dev/null 2>&1
  "$XTOOL" precomp -mzlib -chunk1mb "$AG/in" "$AG/v.ytp" >/dev/null 2>&1
  [ "$(inf "$AG/1.ytp")" = "type=file name=a.bin size=$n files=1 " ] || { ok=0; echo "   info de un archivo: $(inf "$AG/1.ytp")"; }
  [ "$(inf "$AG/s.ytp")" = "type=file name= size=unknown files=1 " ] || { ok=0; echo "   info de stdin: $(inf "$AG/s.ytp")"; }
  for i in f.ytp v.ytp.001 v.ytp; do
    [ "$(inf "$AG/$i")" = "type=folder name= size=$f files=3 " ] || { ok=0; echo "   info de una carpeta ($i): $(inf "$AG/$i"), no $f"; }
  done
  # uno de una version anterior no lo dice, y no es un error
  [ "$(inf "$ROOT/tests/golden/0.9.9e/preflate_l3.ytp" | grep -c 'size=unknown')" = 1 ] || { ok=0; echo "   info de un .ytp de 0.9.9e"; }
  for i in "$AG/in/a.bin" "$AG/in" "$AG/nada.ytp"; do
    "$XTOOL" info "$i" >/dev/null 2>&1 && { ok=0; echo "   info $i: salida 0"; }
  done
  # BYTES escrito total leido total: al final, todo
  for i in f.ytp:$f 1.ytp:$n s.ytp:0 v.ytp.001:$f; do
    y="$AG/${i%%:*}"; rm -rf "$AG/o"
    "$XTOOL" decode -bar "$y" "$AG/o" 2>&1 | tr -d '\r' | grep '^BYTES ' | tail -1 > "$AG/l"
    read -r _ w t r p < "$AG/l"
    { [ "$t" = "${i##*:}" ] && [ "$r" = "$p" ] && { [ "$w" = "$t" ] || [ "$t" = 0 ]; }; } || { ok=0; echo "   BYTES de ${i%%:*}: $(cat "$AG/l")"; }
    if [ -d "$AG/o" ]; then diff -r "$AG/in" "$AG/o" >/dev/null; else cmp -s "$AG/in/a.bin" "$AG/o"; fi || { ok=0; echo "   decode de ${i%%:*}"; }
  done
  "$XTOOL" decode -cancel "$AG/1.ytp" "$AG/o2" >/dev/null 2>&1 && { ok=0; echo "   -cancel sin nombre"; }
  "$XTOOL" decode -cancel:prueba "$AG/1.ytp" "$AG/o3" >/dev/null 2>&1; cmp -s "$AG/in/a.bin" "$AG/o3" || { ok=0; echo "   -cancel:nombre"; }
  # la entrada crece mientras se lee: aviso (y nada que decir si no cambia)
  cp -r "$AG/in" "$AG/gd"; head -c 30000000 /dev/urandom > "$AG/gd/a.bin"
  for i in "$AG/gd" "$AG/gd/a.bin"; do
    "$XTOOL" precomp -mzlib -t1 "$i" "$AG/g.ytp" 2>&1 | grep "input changed" >/dev/null && { ok=0; echo "   aviso de cambio sin cambio: $i"; }
  done
  # un salto de linea en el nombre no hace otra linea
  if [ $LINUX = 1 ]; then
    n2=$'we\nsize=5'; echo x > "$AG/$n2"; "$XTOOL" precomp -mzlib "$AG/$n2" "$AG/n.ytp" >/dev/null 2>&1
    [ "$(inf "$AG/n.ytp")" = "type=file name=we?size=5 size=2 files=1 " ] || { ok=0; echo "   nombre con salto de linea"; }
  fi
  "$XTOOL" decode -cfoo "$AG/1.ytp" "$AG/o4" 2>&1 | grep "cfoo is not an option" >/dev/null || { ok=0; echo "   decode -cfoo sin aviso"; }
  # un error de lectura no es el final de la entrada (leer una carpeta como
  # si fuera stdin falla siempre): antes salia un .ytp cortado y codigo 0
  if [ $LINUX = 1 ]; then
    "$XTOOL" precomp -mzlib - "$AG/e.ytp" < "$AG/in" > "$AG/e.log" 2>&1 && { ok=0; echo "   error de lectura en stdin: codigo 0"; }
    grep "cannot read the standard input" "$AG/e.log" >/dev/null || { ok=0; echo "   error de lectura en stdin: sin mensaje"; }
    [ -e "$AG/e.ytp" ] && { ok=0; echo "   error de lectura en stdin: queda un .ytp"; }
  fi
  if [ $ok = 1 ]; then echo "-- ytool info, BYTES en decode -bar, -cancel:<nombre>: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9ag: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi

# 0.9.9ah: patrones como una carpeta (ocultas, ilegibles, enlaces en bucle), el
# disco lleno al desempaquetar una carpeta, lo que dice el programa de -e, y el
# formato .ini cuyo codec no esta
if [ $LINUX = 1 ]; then
  AH="$WORK/ah"; mkdir -p "$AH/p/a/b" "$AH/p/.oculta" "$AH/p/c" "$AH/pl"; ok=1
  echo x > "$AH/p/1.pak"; echo y > "$AH/p/a/b/2.pak"; echo z > "$AH/p/.oculta/3.pak"; echo w > "$AH/p/c/4.pak"
  ln -s .. "$AH/p/a/arriba"
  "$XTOOL" precomp -mzlib "$AH/p/*.pak" "$AH/p.ytp" > "$AH/log" 2>&1; "$XTOOL" decode "$AH/p.ytp" "$AH/d" >/dev/null 2>&1
  [ "$(cd "$AH/d" && find . -type f | LC_ALL=C sort | tr '\n' ' ')" = "./.oculta/3.pak ./1.pak ./a/b/2.pak ./c/4.pak " ] || { ok=0; echo "   patron: $(cd "$AH/d" && find . -type f | head -9 | tr '\n' ' ')"; }
  grep "arriba skipped (a link to a folder above it)" "$AH/log" >/dev/null || { ok=0; echo "   patron: enlace en bucle sin aviso"; }
  if [ "$(id -u)" != 0 ]; then
    chmod 000 "$AH/p/c"
    "$XTOOL" precomp -mzlib "$AH/p/*.pak" "$AH/q.ytp" > "$AH/log" 2>&1 && { ok=0; echo "   patron: carpeta ilegible, codigo 0"; }
    chmod 755 "$AH/p/c"; grep "cannot read the folder" "$AH/log" >/dev/null || { ok=0; echo "   patron: carpeta ilegible sin mensaje"; }
  fi
  mkfifo "$AH/p/f.pak"; rm -rf "$AH/d"; "$XTOOL" precomp -mzlib "$AH/p/?.pak" "$AH/p.ytp" > "$AH/log" 2>&1; "$XTOOL" decode "$AH/p.ytp" "$AH/d" >/dev/null 2>&1
  { [ -f "$AH/d/1.pak" ] && [ ! -e "$AH/d/f.pak" ] && grep "f.pak skipped (not a regular file" "$AH/log" >/dev/null; } || { ok=0; echo "   patron: un fifo no se salta con aviso"; }
  echo datos > "$AH/p/x\\y.pak"; "$XTOOL" precomp -mzlib "$AH/p/*.pak" "$AH/q.ytp" >/dev/null 2>&1 && { ok=0; echo '   patron: un nombre con \ no da error'; }
  head -c 9000000 /dev/urandom > "$AH/r.bin"
  "$XTOOL" precomp -mzlib '-esh -c "head -c 99999 >/dev/null; echo sin memoria >&2; exit 5"' "$AH/r.bin" "$AH/e.ytp" > "$AH/log" 2>&1 && { ok=0; echo "   -e que falla: codigo 0"; }
  grep "(sh) failed (exit 5): sin memoria" "$AH/log" >/dev/null || { ok=0; echo "   -e que falla: $(tail -n 1 "$AH/log")"; }
  "$XTOOL" precomp -mzlib '-ehead -c 1000' "$AH/r.bin" "$AH/e.ytp" > "$AH/log" 2>&1 && { ok=0; echo "   -e que no lee todo: codigo 0"; }
  [ -e "$AH/e.ytp" ] && { ok=0; echo "   -e que falla: queda un .ytp"; }
  printf '[Stream1]\nName=foo\nCodec=nadie:l3\nStructure=Signature(4),Stream\nSignature=0x04034b50\nStreamOffset=0\nCompressedSize=10\nDecompressedSize=10\n' > "$AH/pl/formato.ini"
  "$XTOOL" precomp "-bd$AH/pl" -mformato "$AH/p/1.pak" "$AH/i.ytp" 2>&1 | grep "formato: its codec 'nadie' is not known" >/dev/null || { ok=0; echo "   formato .ini sin su codec: sin aviso"; }
  printf '[Stream1]\nName=foo\nCodec=nadie+zlib\nStructure=Signature(4),Stream\nSignature=0x04034b50\nStreamOffset=0\nCompressedSize=10\nDecompressedSize=10\n' > "$AH/pl/lista.ini"
  "$XTOOL" precomp "-bd$AH/pl" -mlista "$AH/p/1.pak" "$AH/i.ytp" 2>&1 | grep "is not known" >/dev/null && { ok=0; echo "   formato .ini con un codec que si esta: aviso falso"; }
  if gcc -O2 -shared -fPIC -o "$AH/pl/resy.so" tests/resy.c 2>/dev/null; then
    python3 -c 'import struct,os,sys; open(sys.argv[1],"wb").write(b"".join(b"RSY1"+struct.pack("<ii",904,i)+os.urandom(900) for i in range(2000)))' "$AH/s.bin"
    for m in resy resy:i1 resy:i4095; do
      "$XTOOL" precomp "-bd$AH/pl" -m$m -t3 "$AH/s.bin" "$AH/s.ytp" > "$AH/log" 2>&1; "$XTOOL" decode "-bd$AH/pl" "$AH/s.ytp" "$AH/s.out" >> "$AH/log" 2>&1
      if grep "2000 / 2000" "$AH/log" >/dev/null; then cmp -s "$AH/s.bin" "$AH/s.out" || { ok=0; echo "   recursos de un plugin (-m$m): $(tail -n 1 "$AH/log")"; }
      elif [ $m = resy ]; then echo "   (plugin de recursos saltado: gcc no es de esta arquitectura)"; fi
      rm -f "$AH/s.ytp" "$AH/s.out"
    done
  fi
  if unshare -rm true 2>/dev/null; then
    mkdir "$AH/mnt" "$AH/in"; for i in 1 2; do cp "$AH/r.bin" "$AH/in/$i"; done; "$XTOOL" precomp -mzlib "$AH/in" "$AH/f.ytp" >/dev/null 2>&1
    unshare -rm bash -c 'mount -t tmpfs -o size=12m x "$2" || exit 77; "$0" decode "$1" "$2/a/b/c" 2>&1; r=$?; ls -A "$2"; exit $r' "$XTOOL" "$AH/f.ytp" "$AH/mnt" > "$AH/log" 2>&1; r=$?
    [ $r = 77 ] || { [ $r = 1 ] && grep "No space left on device" "$AH/log" >/dev/null && [ "$(tail -n 1 "$AH/log")" != a ]; } || { ok=0; echo "   disco lleno: salida $r, $(tail -n 2 "$AH/log" | tr '\n' ' ')"; }
    # la carpeta temporal llena mientras un plugin lee por adelantado: faltaban bytes, con codigo 0
    if [ -f "$AH/pl/resy.so" ] && "$XTOOL" precomp "-bd$AH/pl" -mresy "$AH/s.bin" "$AH/s.ytp" 2>&1 | grep "2000 / 2000" >/dev/null; then
      head -c 30000000 /dev/urandom > "$AH/g.bin"
      unshare -rm bash -c 'mount -t tmpfs -o size=1m x "$1" || exit 77; cd "$1"; "$0" precomp "-bd$2" -mresy:r1 -c4mb -t1 "$3" - > "$4"' "$XTOOL" "$AH/mnt" "$AH/pl" "$AH/g.bin" "$AH/g.ytp" > "$AH/log" 2>&1; r=$?
      [ $r = 1 ] || [ $r = 77 ] || { ok=0; echo "   carpeta temporal llena: codigo $r"; }
      rm -f "$AH/g.bin" "$AH/g.ytp"
    fi
    # y lo que cabe, cabe (10 archivos de 1000 bytes en 600 KB)
    mkdir "$AH/in2"; for i in 1 2 3 4 5 6 7 8 9 10; do head -c 1000 "$AH/r.bin" > "$AH/in2/$i"; done; "$XTOOL" precomp -mzlib "$AH/in2" "$AH/f2.ytp" >/dev/null 2>&1
    unshare -rm bash -c 'mount -t tmpfs -o size=600k x "$2" || exit 77; "$0" decode "$1" "$2/o" >/dev/null 2>&1 && diff -r "$3" "$2/o"' "$XTOOL" "$AH/f2.ytp" "$AH/mnt" "$AH/in2" > "$AH/log" 2>&1; r=$?
    [ $r = 0 ] || [ $r = 77 ] || { ok=0; echo "   una carpeta que cabe en el disco no se desempaqueta"; }
  fi
  if [ $ok = 1 ]; then echo "-- patrones, disco lleno en una carpeta, errores de -e, .ini sin su codec: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9ah: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi

# 0.9.9ai: decode sigue con los bloques siguientes mientras termina uno
if [ -x "$XTOOL" ]; then
  AI="$(mktemp -d)"; ok=1
  python3 - "$AI/a.bin" <<'PY'
import os,random,sys,zlib
R=random.Random(9); W=[os.urandom(5).hex().encode() for _ in range(3000)]; L=[]; o=[]
def tx(n): return b' '.join(R.choice(W) for _ in range(n//11+1))[:n]
for i in range(260):
    x=tx(R.choice([300,4000,60000,60000,900000 if i%9==0 else 9000]))
    if i%6==0: x+=zlib.compress(x[:5000],6)
    z=R.choice(L[-40:]) if L and i%5==0 else zlib.compress(x,R.choice([1,6,9])); L.append(z)
    o.append(z+os.urandom(R.choice([0,7,30000])))
open(sys.argv[1],'wb').write(b''.join(o))
PY
  for m in "" "-d1" "-dd"; do
    "$XTOOL" precomp -mzlib -c1mb $m -t4 "$AI/a.bin" "$AI/a.ytp" >/dev/null 2>&1 || { ok=0; echo "   precomp [$m] falla"; }
    for w in "" 0 1 8; do for t in 1 2 8; do
      if [ -n "$w" ]; then YTOOL_AHEAD=$w "$XTOOL" decode -t$t "$AI/a.ytp" "$AI/o" >/dev/null 2>&1; else "$XTOOL" decode -t$t "$AI/a.ytp" "$AI/o" >/dev/null 2>&1; fi
      cmp -s "$AI/a.bin" "$AI/o" || { ok=0; echo "   decode [$m] ventana=[$w] -t$t: distinto"; }
      rm -f "$AI/o"
    done; done
    # dañado: el mismo error se lea o no por adelantado, el del primer bloque
    for k in 3 5 8; do
      python3 -c 'import sys; d=bytearray(open(sys.argv[1],"rb").read()); k=int(sys.argv[3])
for p in (len(d)*k//10,len(d)*9//10): d[p]^=16
open(sys.argv[2],"wb").write(d)' "$AI/a.ytp" "$AI/b.ytp" $k
      YTOOL_AHEAD=0 "$XTOOL" decode -t4 "$AI/b.ytp" "$AI/o" > "$AI/l0" 2>&1; r0=$?
      "$XTOOL" decode -t4 "$AI/b.ytp" "$AI/o" > "$AI/l1" 2>&1; r1=$?
      e0="$(tr '\r' '\n' < "$AI/l0" | grep -E '^[A-Za-z]*(Error|Exception): ')"; e1="$(tr '\r' '\n' < "$AI/l1" | grep -E '^[A-Za-z]*(Error|Exception): ')"
      { [ $r0 = 1 ] && [ $r1 = 1 ] && [ -n "$e0" ] && [ "$e0" = "$e1" ]; } || { ok=0; echo "   dañado [$m] $k: $r0 '$e0' / $r1 '$e1'"; }
    done
  done
  rm -rf "$AI"
  if [ $ok = 1 ]; then echo "-- decode por adelantado: 36 descompresiones y 9 .ytp dañados: ok --"; pass=$((pass+1))
  else echo "-- *** decode por adelantado: FALLA *** --"; fail=$((fail+1)); fi
fi

# 0.9.9am: 32 o 64 bits en la cabecera, ytool dentro de su propia entrada, la
# causa de un -zsp dañado, y -mpreflate sin memoria (terminaba con 134 o 127)
if [ -x "$XTOOL" ]; then
  AM="$(mktemp -d)"; ok=1
  "$XTOOL" 2>&1 | grep -E '\((32|64)-bit\)' >/dev/null || { ok=0; echo "   la cabecera no dice si es de 32 o de 64 bits"; }
  XN="$(basename "$XTOOL")"; mkdir "$AM/f"; cp "$XTOOL" "$AM/f/$XN"; printf 'hola hola hola' > "$AM/f/a.bin"
  ( cd "$AM/f" && "./$XN" precomp -mzlib '*' ../y.ytp 2>&1 | grep "this ytool, is one of the input files" >/dev/null ) || { ok=0; echo "   sin aviso con ytool en la entrada"; }
  "$XTOOL" precomp -mzlib "$AM/f/a.bin" "$AM/y.ytp" 2>&1 | grep "this ytool" >/dev/null && { ok=0; echo "   aviso de ytool sin ytool en la entrada"; }
  if "$XTOOL" precomp -mzlib -zsp1 "$CORPUS/21_zlib_many.bin" "$AM/z.ytp" >/dev/null 2>&1; then
    python3 -c 'import sys; d=bytearray(open(sys.argv[1],"rb").read())
for i in range(len(d)//2,len(d)//2+40): d[i]^=0x5a
open(sys.argv[2],"wb").write(d)' "$AM/z.ytp" "$AM/b.ytp"
    "$XTOOL" decode "$AM/b.ytp" "$AM/o" > "$AM/l" 2>&1; r=$?
    { [ $r = 1 ] && grep "zpaq-std) failed (exit" "$AM/l" >/dev/null; } || { ok=0; echo "   -zsp dañado: $r, $(tail -n 1 "$AM/l")"; }
  fi
  if [ "$(uname)" = Linux ]; then
    python3 - "$AM/p.bin" <<'PY'
import random,sys,zlib
R=random.Random(4); W=[bytes(R.choices(range(97,123),k=7)) for _ in range(3000)]
open(sys.argv[1],'wb').write(b''.join(zlib.compress(b' '.join(R.choices(W,k=120000)),l) for l in (1,6,9)))
PY
    "$XTOOL" precomp -mpreflate -t4 "$AM/p.bin" "$AM/p.ytp" >/dev/null 2>&1 || { ok=0; echo "   -mpreflate falla"; }
    for v in 120 130 140 150 160 175 190 220 260 320; do
      ( ulimit -c 0; ulimit -v $((v*1024)); "$XTOOL" precomp -mpreflate -t4 "$AM/p.bin" "$AM/q.ytp" ) > "$AM/l" 2>&1; r=$?
      case $r in 0) "$XTOOL" decode "$AM/q.ytp" "$AM/o" >/dev/null 2>&1; cmp -s "$AM/p.bin" "$AM/o" || { ok=0; echo "   -mpreflate con $v MB: distinto"; };;
        1|127) ;; *) ok=0; echo "   precomp -mpreflate con $v MB: código $r";; esac
      ( ulimit -c 0; ulimit -v $((v*1024)); "$XTOOL" decode -t4 "$AM/p.ytp" "$AM/o" ) > "$AM/l" 2>&1; r=$?
      case $r in 0) cmp -s "$AM/p.bin" "$AM/o" || { ok=0; echo "   decode de -mpreflate con $v MB: distinto"; };;
        1|127) ;; *) ok=0; echo "   decode de -mpreflate con $v MB: código $r";; esac
    done
  fi
  rm -rf "$AM"
  if [ $ok = 1 ]; then echo "-- cabecera, ytool en su entrada, -zsp dañado, -mpreflate sin memoria: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9am: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi

# 0.9.9au: -p con la entrada o la salida que fallan (se quedaba esperando para
# siempre), un .ytp de ytool 2.x, y lo que se lee por delante: un plugin que lo
# hace en Process (el .ytp salia con otros datos y codigo 0) y una base .xtl
# (con -t1 y bloques de 1 MB se perdia la mitad de los streams)
if [ -x "$XTOOL" ]; then
  AU="$(mktemp -d "$WORK/au.XXXXXX")"; ok=1
  for v in 2 3 9; do
    printf 'YTP%s y lo que siga' $v > "$AU/n.ytp"
    for c in decode info; do
      if [ $c = decode ]; then "$XTOOL" decode "$AU/n.ytp" "$AU/n.out" > "$AU/l" 2>&1; r=$?; else "$XTOOL" info "$AU/n.ytp" > "$AU/l" 2>&1; r=$?; fi
      { [ $r = 1 ] && [ ! -e "$AU/n.out" ] && grep "made by a newer ytool: this file needs ytool 2.x" "$AU/l" >/dev/null; } || { ok=0; echo "   $c de YTP$v: $r, $(tail -n 1 "$AU/l")"; }
    done
  done
  printf 'YTP1 y lo que siga' > "$AU/n.ytp"
  "$XTOOL" decode "$AU/n.ytp" "$AU/n.out" > "$AU/l" 2>&1; grep "Unrecognized .ytp format" "$AU/l" >/dev/null || { ok=0; echo "   decode de YTP1: otro mensaje"; }
  if [ $LINUX = 1 ]; then
    # un archivo de /sys dice medir 4096 bytes y tiene menos: es uno que se acorta
    mkdir "$AU/d1" "$AU/d2"; S=/sys/kernel/mm/transparent_hugepage/enabled; [ -r "$S" ] || S=/sys/kernel/uevent_seqnum
    head -c 30000000 /dev/urandom > "$AU/d2/a"
    if [ -r "$S" ] && [ "$(stat -c %s "$S")" != "$(wc -c < "$S")" ]; then
      ln -s "$S" "$AU/d1/a"; ln -s "$S" "$AU/d2/b"
      for d in d1 d2; do for t in 1 4; do for x in "" -zsp1; do
        timeout 60 "$XTOOL" precomp -mzlib -t$t -p64mb $x "$AU/$d" "$AU/c.ytp" > "$AU/l" 2>&1; r=$?
        { [ $r = 1 ] && [ ! -e "$AU/c.ytp" ] && grep "changed while ytool read it" "$AU/l" >/dev/null; } || { ok=0; echo "   -p64mb $x -t$t, $d que se acorta: $r, $(tail -n 1 "$AU/l")"; }
      done; done; done
    fi
    timeout 60 "$XTOOL" precomp -mzlib -t2 -p16mb "$AU/d2/a" /dev/full > "$AU/l" 2>&1; r=$?
    { [ $r = 1 ] && grep "write error" "$AU/l" >/dev/null; } || { ok=0; echo "   precomp -p16mb a /dev/full: $r, $(tail -n 1 "$AU/l")"; }
    # decode: la tercera lectura del .ytp falla (con strace, si se puede usar)
    "$XTOOL" precomp -mzlib "$AU/d2/a" "$AU/e.ytp" >/dev/null 2>&1
    if strace -f -qq -o /dev/null true >/dev/null 2>&1; then
      for t in 1 4; do
        timeout 60 strace -f -qq -o /dev/null -P "$AU/e.ytp" -e trace=read -e inject=read:error=EIO:when=3 "$XTOOL" decode -t$t -p16mb "$AU/e.ytp" "$AU/e.out" > "$AU/l" 2>&1; r=$?
        { [ $r = 1 ] && [ ! -e "$AU/e.out" ] && grep "cannot read" "$AU/l" >/dev/null; } || { ok=0; echo "   decode -p16mb -t$t con error de lectura: $r, $(tail -n 1 "$AU/l")"; }
      done
    fi
  fi
  # lo que se lee por delante
  mkdir "$AU/pl"
  python3 - "$AU" <<'PY'
import random,struct,sys,zlib
D=sys.argv[1]+'/'; R=random.Random(9); M=65536; C=1<<20
o=bytearray(R.randbytes(60*C))
for b in range(60):
    for k in range(60 if b%6>=2 else 1):
        p=b*C+k*8000+16; o[p:p+8]=b'RAF1'+struct.pack('<i',5000)
open(D+'raf.bin','wb').write(o)
d=bytearray(R.randbytes(40*C)); at=[b*C+C-200000 for b in range(1,28)]; z=[]
for i,p in enumerate(at):
    raw=(b'%d hello '%i)*3000+R.randbytes(9000); c=zlib.compress(raw,6); d[p:p+len(c)]=c; z.append((len(c),len(raw)))
open(D+'fut.bin','wb').write(d)
# una .xtl: cada stream se da por bueno con un CRC de los 9 MB que le siguen
with open(D+'pl/fut.xtl','wb') as f:
    f.write(struct.pack('<i',0x31445458))
    for p,(a,b) in zip(at,z):
        pat=bytes(d[p:p+M])
        f.write(pat[:4]+pat[-4:]+struct.pack('<IiiIi',zlib.crc32(pat),1,9*C,zlib.crc32(bytes(d[p:p+9*C])),4)+b'zlib'+struct.pack('<iqiii',1,0,a,b,0))
PY
  for t in "-t1 -c1mb" "-t4 -c1mb" "-t3 -c4mb"; do
    "$XTOOL" precomp "-bd$AU/pl" -mfut $t "$AU/fut.bin" "$AU/f.ytp" > "$AU/l" 2>&1
    "$XTOOL" decode "-bd$AU/pl" "$AU/f.ytp" "$AU/f.out" >/dev/null 2>&1
    { grep "27 / 27" "$AU/l" >/dev/null && cmp -s "$AU/fut.bin" "$AU/f.out"; } || { ok=0; echo "   .xtl $t: $(tr '\r' '\n' < "$AU/l" | grep Streams | tail -n 1)"; }
  done
  if [ $LINUX = 1 ] && gcc -O2 -shared -fPIC -o "$AU/pl/raf.so" tests/readahead.c 2>/dev/null; then
    for i in 1 2 3; do
      "$XTOOL" precomp "-bd$AU/pl" -mraf -c1mb -t6 "$AU/raf.bin" "$AU/r.ytp" > "$AU/l" 2>&1; r=$?
      if grep "Method 'raf' not found" "$AU/l" >/dev/null; then echo "   (plugin saltado: gcc no es de esta arquitectura)"; break; fi
      "$XTOOL" decode "-bd$AU/pl" "$AU/r.ytp" "$AU/r.out" >/dev/null 2>&1
      { [ $r = 0 ] && cmp -s "$AU/raf.bin" "$AU/r.out"; } || { ok=0; echo "   plugin que lee por delante en Process: $r, $(tail -n 1 "$AU/l")"; }
    done
  fi
  rm -rf "$AU"
  if [ $ok = 1 ]; then echo "-- -p con errores de lectura y escritura, .ytp de ytool 2.x, lectura por delante: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9au: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi

# 0.9.9au fsb: los sonidos cortos de un banco que sigue después del final del
# trozo van sueltos: la tabla de un grupo no llegaba al trozo siguiente, y
# quedaban sin comprimir (issue #7)
if [ -f libpoa.so ] && [ -f "$CORPUS/90_fsb_many.bin" ] && [ -f "$CORPUS/10_random_2m.bin" ]; then
  FT=$(mktemp -d); fsbad=""
  # el trozo es de 4 MB: el banco (375 KB) empieza 224 KB antes de su final
  { cat "$CORPUS/10_random_2m.bin" "$CORPUS/10_random_2m.bin" | head -c 3970000
    cat "$CORPUS/90_fsb_many.bin" "$CORPUS/10_random_2m.bin"; } > "$FT/i"
  for fst in 1 3; do
    "$XTOOL" precomp -mfsb -c1mb -t$fst "$FT/i" "$FT/y" >"$FT/l" 2>&1 &&
      "$XTOOL" decode -t2 "$FT/y" "$FT/o" >>"$FT/l" 2>&1 && cmp -s "$FT/i" "$FT/o" &&
      [ $(($(stat -c %s "$FT/i") - $(stat -c %s "$FT/y"))) -gt 180000 ] || fsbad="$fsbad -t$fst"
  done
  # un sonido mudo (64 ceros) cada 20 dejaba sin comprimir a todo su grupo
  python3 - "$CORPUS/90_fsb_many.bin" "$FT/i" <<'PY'
import struct,sys
d=bytearray(open(sys.argv[1],'rb').read()); b=d.index(b'FSB5')
v,n,sh,nt,ds=struct.unpack_from('<5I',d,b+4); q=b+(60 if v==1 else 64); z=q+sh+nt; o=[]
for i in range(n):
    x=struct.unpack_from('<Q',d,q)[0]; q+=8; o.append((x>>7&0x7ffffff)*32); m=x&1
    while m: c=struct.unpack_from('<I',d,q)[0]; q+=4+(c>>1&0xffffff); m=c&1
o.append(ds)
for i in range(7,n,20): d[z+o[i]:z+o[i+1]]=bytes(o[i+1]-o[i])
open(sys.argv[2],'wb').write(d)
PY
  "$XTOOL" precomp -mfsb "$FT/i" "$FT/y" >"$FT/l" 2>&1 && "$XTOOL" decode "$FT/y" "$FT/o" >>"$FT/l" 2>&1 &&
    cmp -s "$FT/i" "$FT/o" && [ $(($(stat -c %s "$FT/i") - $(stat -c %s "$FT/y"))) -gt 150000 ] || fsbad="$fsbad mudos"
  if [ -z "$fsbad" ]; then echo "-- fsb: sonidos cortos después del final de un trozo: ok --"; pass=$((pass+1))
  else echo "-- *** fsb: sonidos cortos después del final de un trozo: FAIL con$fsbad *** --"; fail=$((fail+1)); fi
  rm -rf "$FT"
fi

# 0.9.9au project: LICENSES.txt con el texto de cada componente (los paquetes
# salian sin LICENSE ni los de WavPack, mORMot o la fuente de la ventana), un
# componente nuevo sin texto detiene los paquetes, y el README, la suite y los
# paquetes construyen con el mismo script (al README le faltaba build-embedded.sh)
if command -v python3 >/dev/null 2>&1; then
  ok=1; LI="$WORK/lic"; mkdir -p "$LI/out"
  for f in zpaqstd-LICENSE zpaqstd-THIRD-PARTY-LICENSES poa-LICENSES ppa-LICENSES; do echo x > "$LI/out/$f.txt"; done
  # falta pmpa-LICENSES.txt: se niega y lo nombra
  python3 contrib/collect-licenses.py "$LI/out" > "$LI/l" 2>&1; r=$?
  { [ $r = 1 ] && [ ! -e "$LI/out/LICENSES.txt" ] && grep "pmpa-LICENSES.txt is missing" "$LI/l" >/dev/null; } || { ok=0; echo "   sin pmpa-LICENSES.txt: $r, $(tail -n 1 "$LI/l")"; }
  echo x > "$LI/out/pmpa-LICENSES.txt"
  python3 contrib/collect-licenses.py "$LI/out" > "$LI/l" 2>&1 || { ok=0; echo "   collect-licenses.py: $(tail -n 3 "$LI/l")"; }
  for t in Razor12911 "David Bryant" "Arnaud Bouchez" "MOZILLA PUBLIC LICENSE" "Egbert van Nes" "UBUNTU FONT LICENCE" "Dirk Steinke\|Apache License" \
           "Xiph.Org Foundation" "Eric Biggers" "Antonio Diaz Diaz" "Brotli Authors" "Free Pascal Run-Time" "GCC RUNTIME LIBRARY EXCEPTION" "text: none. github.com/YWtheGod"; do
    grep "$t" "$LI/out/LICENSES.txt" >/dev/null 2>&1 || { ok=0; echo "   LICENSES.txt sin '$t'"; }
  done
  { cmp -s LICENSE "$LI/out/LICENSE" && cmp -s THIRD_PARTY.md "$LI/out/THIRD_PARTY.md"; } || { ok=0; echo "   LICENSE o THIRD_PARTY.md no se copian"; }
  # un componente en THIRD_PARTY.md sin su linea en COMPONENTS, y un texto que falta
  mkdir -p "$LI/t/contrib" "$LI/t/gui/fonts"
  for d in licenses ParseExpression osrep plzo; do mkdir "$LI/t/contrib/$d"; done
  cp contrib/collect-licenses.py "$LI/t/contrib/"; cp contrib/licenses/* "$LI/t/contrib/licenses/"
  for f in LICENSE THIRD_PARTY.md contrib/ParseExpression/readme.txt contrib/osrep/LICENSE contrib/plzo/LICENSE gui/fonts/UFL.txt; do cp "$f" "$LI/t/$f"; done
  python3 "$LI/t/contrib/collect-licenses.py" --check > "$LI/l" 2>&1 || { ok=0; echo "   la copia: $(tail -n 2 "$LI/l")"; }
  printf '\n| Component | Where |\n|---|---|\n| newlib 1.0 (x) | here |\n' >> "$LI/t/THIRD_PARTY.md"
  mv "$LI/t/contrib/licenses/wavpack.txt" "$LI/t/w.txt"
  python3 "$LI/t/contrib/collect-licenses.py" --check > "$LI/l" 2>&1; r=$?
  { [ $r = 1 ] && grep "newlib is in THIRD_PARTY.md but not" "$LI/l" >/dev/null && grep "cannot read contrib/licenses/wavpack.txt" "$LI/l" >/dev/null; } || { ok=0; echo "   componente sin texto: $r, $(tail -n 2 "$LI/l")"; }
  [ "$(grep -c 'collect-licenses.py" "$D"' contrib/package-release.sh)" = 2 ] || { ok=0; echo "   package-release.sh no pone las licencias en los paquetes"; }
  for f in contrib/package-release.sh README.md; do grep 'bash contrib/build-linux.sh' $f >/dev/null || { ok=0; echo "   $f no construye con build-linux.sh"; }; done
  # lo que falta para construir se dice todo junto y al principio
  if [ $LINUX = 1 ]; then
    mkdir "$LI/bin"; for p in bash dirname; do ln -s "$(command -v $p)" "$LI/bin/$p"; done
    PATH="$LI/bin" bash contrib/build-linux.sh > "$LI/l" 2>&1; r=$?
    { [ $r = 1 ] && grep "not here: fpc fpcres gcc .* zstd objcopy 7z$" "$LI/l" >/dev/null; } || { ok=0; echo "   build-linux.sh sin programas: $r, $(head -n 1 "$LI/l")"; }
  fi
  rm -rf "$LI"
  if [ $ok = 1 ]; then echo "-- licencias de los paquetes y build-linux.sh: ok --"; pass=$((pass+1))
  else echo "-- *** licencias o build-linux.sh: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi
# 0.9.9au core: argumentos de más de 255 bytes, .ytp sin nombre a una carpeta,
# URL que fallan, bloques que faltan, .ytp a medias, plugins que faltan, .xtl
# rotos, el temporal de una .xtl que lee lejos, entradas que cambian, execute
# a medias, -chunk sobre su entrada
if [ -x "$XTOOL" ]; then
  AC="$(mktemp -d "$WORK/ac.XXXX")"; ok=1
  acbad(){ ok=0; echo "   $1: $r, $(tail -n 1 "$AC/l" | cut -c1-300)"; }
  python3 - "$AC" <<'PY'
import os,random,struct,sys,zlib,lzma
D=sys.argv[1]+'/'; R=random.Random(3); C=1<<20
z=b''.join(zlib.compress(b'%d hola que tal '%i*900,6)+R.randbytes(900) for i in range(12))
open(D+'a.bin','wb').write(z)
open(D+'m.bin','wb').write(R.randbytes(20*C))
open(D+'t.txt','wb').write(b'hola mundo esto es texto de prueba\n')
open(D+'f.dir','wb').write(struct.pack('<H',5)+b'x.txt'+struct.pack('<q',4)+b'hola')
open(D+'f.cut','wb').write(struct.pack('<H',5)+b'x.txt'+struct.pack('<q',9)+b'hola')
open(D+'l.bin','wb').write(lzma.compress(z,lzma.FORMAT_ALONE,preset=6))
PY
  if [ $LINUX = 1 ]; then
    # rutas de más de 255 bytes: se escribía otro archivo, con el nombre cortado
    n=$(printf 'n%.0s' $(seq 120)); LD="$AC/$n/$n/$n"; mkdir -p "$LD"; cp "$AC/a.bin" "$LD/a.bin"
    "$XTOOL" precomp -mzlib "$LD/a.bin" "$LD/salida.ytp" > "$AC/l" 2>&1; r=$?
    { [ $r = 0 ] && [ -s "$LD/salida.ytp" ] && [ "$(find "$AC/$n" -type f | wc -l)" = 2 ]; } || acbad "ruta de más de 255 bytes"
    "$XTOOL" decode "$LD/salida.ytp" "$LD/vuelta.bin" > "$AC/l" 2>&1; r=$?
    cmp -s "$AC/a.bin" "$LD/vuelta.bin" || acbad "decode con ruta de más de 255 bytes"
  fi
  # de la entrada estándar no hay nombre: a una carpeta es un error, y breve
  mkdir "$AC/d" "$AC/d2"
  for f in t.txt a.bin f.cut m.bin; do
    "$XTOOL" precomp -mzlib - "$AC/s.ytp" < "$AC/$f" >/dev/null 2>&1
    for t in 1 4; do
      "$XTOOL" decode -t$t "$AC/s.ytp" "$AC/d" > "$AC/l" 2>&1; r=$?
      { [ $r = 1 ] && grep "does not carry a file name" "$AC/l" >/dev/null && [ "$(wc -c < "$AC/l")" -lt 2000 ] && [ -z "$(ls -A "$AC/d")" ]; } || acbad "$f sin nombre a una carpeta, -t$t"
    done
    "$XTOOL" decode "$AC/s.ytp" "$AC/o" >/dev/null 2>&1; cmp -s "$AC/$f" "$AC/o" || acbad "$f sin nombre a un archivo"
  done
  # (los datos de una carpeta, como en un .ytp anterior a la 0.9.9i, sí)
  "$XTOOL" precomp -mzlib - "$AC/s.ytp" < "$AC/f.dir" >/dev/null 2>&1
  "$XTOOL" decode "$AC/s.ytp" "$AC/d2" > "$AC/l" 2>&1; r=$?
  { [ $r = 0 ] && [ "$(cat "$AC/d2/x.txt" 2>/dev/null)" = hola ]; } || acbad "carpeta sin marca de carpeta"
  # un error no toca el archivo que había
  head -c 30000 "$AC/a.bin" > "$AC/x"; "$XTOOL" precomp -mzlib "$AC/x" "$AC/x.ytp" >/dev/null 2>&1
  python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); open(sys.argv[1],"wb").write(d[:len(d)//2])' "$AC/x.ytp"
  echo antes > "$AC/o"; "$XTOOL" decode "$AC/x.ytp" "$AC/o" > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && [ "$(cat "$AC/o" 2>/dev/null)" = antes ]; } || acbad "un .ytp a medias borró el archivo que había"
  # a medias, vacío, sin la última parte: qué archivo y qué le pasa
  "$XTOOL" precomp -mzlib "$AC/m.bin" "$AC/m.ytp" >/dev/null 2>&1
  "$XTOOL" precomp -mzlib -l3 "$AC/a.bin" "$AC/l3.ytp" >/dev/null 2>&1
  : > "$AC/vacio.ytp"
  for x in m l3; do for k in 1 5 9; do for t in 1 4; do
    [ -s "$AC/$x.ytp" ] || continue
    head -c $(($(wc -c < "$AC/$x.ytp")*k/10)) "$AC/$x.ytp" > "$AC/cut.ytp"
    "$XTOOL" decode -t$t "$AC/cut.ytp" "$AC/o2" > "$AC/l" 2>&1; r=$?
    { [ $r = 1 ] && [ ! -e "$AC/o2" ] && grep "cut.ytp ends too early" "$AC/l" >/dev/null; } || acbad "$x.ytp cortado al ${k}0%, -t$t"
  done; done; done
  for c in decode info; do
    for k in 3 12 40; do
      head -c $k "$AC/m.ytp" > "$AC/cut.ytp"
      if [ $c = decode ]; then "$XTOOL" decode "$AC/cut.ytp" "$AC/o2" > "$AC/l" 2>&1; r=$?; else "$XTOOL" info "$AC/cut.ytp" > "$AC/l" 2>&1; r=$?; fi
      { [ $r = 1 ] && grep "cut.ytp ends too early" "$AC/l" >/dev/null; } || acbad "$c de $k bytes"
    done
    if [ $c = decode ]; then "$XTOOL" decode "$AC/vacio.ytp" "$AC/o2" > "$AC/l" 2>&1; r=$?; else "$XTOOL" info "$AC/vacio.ytp" > "$AC/l" 2>&1; r=$?; fi
    { [ $r = 1 ] && grep "vacio.ytp is empty" "$AC/l" >/dev/null; } || acbad "$c de un archivo vacío"
  done
  "$XTOOL" precomp -mzlib -chunk8mb "$AC/m.bin" "$AC/p.ytp" >/dev/null 2>&1; rm -f "$AC/p.ytp.003"
  "$XTOOL" decode "$AC/p.ytp" "$AC/o2" > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && grep "p.ytp ends too early.*last part" "$AC/l" >/dev/null; } || acbad "sin la última parte de -chunk"
  # un bloque que falta o que está dos veces; y la opción de lzma fuera de la lista
  "$XTOOL" precomp -mzlib -c4mb -t1 "$AC/m.bin" "$AC/b.ytp" >/dev/null 2>&1
  "$XTOOL" precomp -mlzma "$AC/l.bin" "$AC/lz.ytp" >/dev/null 2>&1
  python3 - "$AC" <<'PY' || { ok=0; echo "   no se leen los bloques del .ytp"; }
import struct,sys
D=sys.argv[1]+'/'
d=open(D+'b.ytp','rb').read(); p=q=d.find(b'ytool:size')+10+4+16+4+1+4; B=[]
while True:
    n,=struct.unpack('<i',d[q:q+4])
    if n<0: break
    assert n==0
    s=q; q+=12; L,=struct.unpack('<I',d[q:q+4]); q+=4+L+8+4; B.append(d[s:q])
assert len(B)>2
open(D+'b-.ytp','wb').write(d[:p]+b''.join(B[:1]+B[2:])+d[q:])
open(D+'b+.ytp','wb').write(d[:p]+b''.join(B[:1]+B)+d[q:])
d=bytearray(open(D+'lz.ytp','rb').read()); p=d.find(b'ytool:size')+10+4+16+4+1+4
n,=struct.unpack('<i',d[p:p+4]); assert n==1
o=p+12+14; v,=struct.unpack('<I',d[o:o+4]); d[o:o+4]=struct.pack('<I',v|0x700)
open(D+'lz.ytp','wb').write(d)
PY
  for x in b- b+; do for t in 1 4; do
    # de menos, un error (lo que hay se queda); de más, un aviso: un .ytp de una
    # entrada que creció mientras se leía está entero
    if [ $x = b- ]; then want=1; msg="part of it is missing.*is kept"; else want=0; msg="warning: .*grew while ytool read it"; fi
    rm -f "$AC/o2"; "$XTOOL" decode -t$t "$AC/$x.ytp" "$AC/o2" > "$AC/l" 2>&1; r=$?
    { [ $r = $want ] && [ -e "$AC/o2" ] && grep "$x.ytp: .* bytes restored" "$AC/l" | grep "$msg" >/dev/null; } || acbad "un bloque de menos o de más ($x), -t$t"
  done; done
  # (pasa también con la 0.9.9at: el límite nuevo evita una lectura fuera de la
  # lista que solo a veces se nota. Los de lz4, zstd, crypto y el codec vacío son
  # iguales y no tienen prueba propia: comprobados leyendo el código)
  rm -f "$AC/o2"; "$XTOOL" decode "$AC/lz.ytp" "$AC/o2" > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && [ ! -e "$AC/o2" ] && grep "method 'lzma'" "$AC/l" >/dev/null; } || acbad "nivel de lzma fuera de la lista"
  # un .ytp de execute cortado, o de un archivo a una carpeta; uno de find
  # cortado: qué archivo es, sin salida a medias y sin tocar la que había.
  # (con un error mientras otro trozo se descomprimía, se quedaba esperando)
  command -v timeout >/dev/null && to="timeout 180" || to=
  "$XTOOL" execute -t2 -c4mb "$AC/m.bin" "$AC/e.ytp" gzip -1 -c {stdin} {stdout} > "$AC/l" 2>&1; r=$?; [ $r = 0 ] || acbad "execute"
  for k in 6 40 1000000 9000000; do
    head -c $k "$AC/e.ytp" > "$AC/cut.ytp"; rm -f "$AC/o4"
    $to "$XTOOL" decode -t2 "$AC/cut.ytp" "$AC/o4" gzip -dc {stdin} {stdout} > "$AC/l" 2>&1; r=$?
    { [ $r = 1 ] && [ ! -e "$AC/o4" ] && grep "cut.ytp ends too early" "$AC/l" >/dev/null; } || acbad "execute cortado a $k"
  done
  head -c 40 "$AC/e.ytp" > "$AC/cut.ytp"; echo antes > "$AC/o4"
  $to "$XTOOL" decode -t2 "$AC/cut.ytp" "$AC/o4" gzip -dc {stdin} {stdout} > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && [ "$(cat "$AC/o4" 2>/dev/null)" = antes ]; } || acbad "un execute a medias borró el archivo que había"
  $to "$XTOOL" decode -t2 "$AC/e.ytp" "$AC/o4" gzip -dc {stdin} {stdout} > "$AC/l" 2>&1; r=$?
  { [ $r = 0 ] && cmp -s "$AC/m.bin" "$AC/o4"; } || acbad "decode de execute"
  mkdir "$AC/d4"; $to "$XTOOL" decode -t2 "$AC/e.ytp" "$AC/d4" gzip -dc {stdin} {stdout} > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && grep "give a file name as the output.*folder data: " "$AC/l" >/dev/null && [ -z "$(ls -A "$AC/d4")" ]; } || acbad "execute de un archivo a una carpeta"
  mkdir "$AC/f1"; head -c 3000000 "$AC/m.bin" | tail -c 1000000 > "$AC/f1/trozo.bin"
  "$XTOOL" find "$AC/f1" "$AC/m.bin" "$AC/map" > "$AC/l" 2>&1
  if [ -s "$AC/map" ]; then
    head -c $(($(wc -c < "$AC/map")-5)) "$AC/map" > "$AC/cut.ytp"; cp "$AC/m.bin" "$AC/m2.bin"
    "$XTOOL" decode "$AC/cut.ytp" "$AC/f1" "$AC/m2.bin" > "$AC/l" 2>&1; r=$?
    { [ $r = 1 ] && grep "cut.ytp ends too early" "$AC/l" >/dev/null; } || acbad "un mapa de find cortado"
  else acbad "find"; fi
  # el programa de dedup o el de la última etapa es quien falla: qué archivo, y
  # lo que dijo, en una línea
  for o in -osrep -zsp1; do
    "$XTOOL" precomp -t2 -mzlib $o "$AC/m.bin" "$AC/dd.ytp" > "$AC/l" 2>&1 || { echo "   (corte con $o saltado: $(tail -n 1 "$AC/l"))"; continue; }
    n=$(wc -c < "$AC/dd.ytp"); [ $o = -osrep ] && msg="cut.ytp cannot be restored: .*(OSREP: " || msg="cut.ytp: the program that unpacks it (zpaq-std) failed"
    for k in $((n/2)) $((n-1)); do for t in 1 3; do
      head -c $k "$AC/dd.ytp" > "$AC/cut.ytp"; rm -f "$AC/o4"
      "$XTOOL" decode -t$t "$AC/cut.ytp" "$AC/o4" > "$AC/l" 2>&1; r=$?
      { [ $r = 1 ] && [ ! -e "$AC/o4" ] && tail -n 1 "$AC/l" | grep "$msg" >/dev/null; } || acbad "$o cortado a $k de $n, -t$t"
    done; done
  done
  # -chunk sobre su propia entrada: no se toca nada (la borraba)
  mkdir "$AC/k" "$AC/k/d" "$AC/k/v"; cp "$AC/m.bin" "$AC/k/g.002"; echo otro > "$AC/k/g.005"
  ck(){ # nombre, entrada, salida
    (cd "$AC/k" && "$XABS" precomp -mzlib -t2 -chunk4mb "$2" "$3" < "${4:-/dev/null}") > "$AC/l" 2>&1; r=$?
    { [ $r = 1 ] && grep "is also .*, a name -chunk gives" "$AC/l" >/dev/null && cmp -s "$AC/m.bin" "$AC/k/g.002" && [ ! -e "$AC/k/g.001" ] && [ "$(cat "$AC/k/g.005")" = otro ]; } || acbad "-chunk sobre su entrada, $1"
    cp "$AC/m.bin" "$AC/k/g.002"; rm -f "$AC/k/g.001"; echo otro > "$AC/k/g.005"
  }
  ck "por su nombre" g.002 g; ck "por otra ruta" ./d/../g.002 "$AC/k/g"
  if [ $LINUX = 1 ]; then
    ln -s ../g.002 "$AC/k/d/enlace"; ln "$AC/k/g.002" "$AC/k/d/duro"
    ck "por un enlace" d/enlace g
    ln -f "$AC/k/g.002" "$AC/k/d/duro"; ck "por un enlace duro" d/duro g
    ck "en una carpeta" d g; ck "por la entrada estándar" - g g.002
  fi
  # las partes de un .ytp, como entrada y salida
  "$XTOOL" precomp -mzlib -t2 -chunk8mb "$AC/m.bin" "$AC/k/v/p" > /dev/null 2>&1; cat "$AC/k/v"/p.0* > "$AC/junto"
  "$XTOOL" precomp -mzlib -t2 -chunk8mb "$AC/k/v/p" "$AC/k/v/p" > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && cat "$AC/k/v"/p.0* | cmp -s - "$AC/junto"; } || acbad "-chunk sobre las partes que lee"
  # un juego anterior más largo: las partes que sobran se van, y es un 0
  cp "$AC/k/v/p.001" "$AC/k/v/p.004"
  for t in "8mb 3" "12mb 2"; do
    "$XTOOL" precomp -mzlib -t2 -chunk${t% *} "$AC/m.bin" "$AC/k/v/p" > "$AC/l" 2>&1; r=$?
    { [ $r = 0 ] && [ "$(ls "$AC/k/v" | wc -l | tr -d ' ')" = ${t#* } ] && grep "of an earlier run, deleted" "$AC/l" >/dev/null; } || acbad "-chunk repetido con menos partes ($t)"
    rm -f "$AC/o4"; "$XTOOL" decode "$AC/k/v/p" "$AC/o4" >/dev/null 2>&1; cmp -s "$AC/m.bin" "$AC/o4" || acbad "las partes repetidas ($t)"
  done
  # lo que no es de un juego de ytool no se toca: tras un hueco, o sin .001 suya
  echo mia > "$AC/k/v/p.004"; cat "$AC/k/v"/p.00[12] > "$AC/junto"
  "$XTOOL" precomp -mzlib -t2 -chunk8mb "$AC/m.bin" "$AC/k/v/p" > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && grep "p.004 is in the way" "$AC/l" >/dev/null && cat "$AC/k/v"/p.00[12] | cmp -s - "$AC/junto" && [ "$(cat "$AC/k/v/p.004")" = mia ]; } || acbad "-chunk con un archivo tras un hueco"
  mkdir "$AC/k/w"
  for i in 001 002; do
    echo mia > "$AC/k/w/p.$i"; "$XTOOL" precomp -mzlib -t2 -chunk8mb "$AC/m.bin" "$AC/k/w/p" > "$AC/l" 2>&1; r=$?
    { [ $r = 1 ] && grep "p.$i is in the way" "$AC/l" >/dev/null && [ "$(ls "$AC/k/w")" = p.$i ] && [ "$(cat "$AC/k/w/p.$i")" = mia ]; } || acbad "-chunk con un p.$i ajeno"
    rm -f "$AC/k/w/p.$i"
  done
  # dentro de la carpeta que lee: lo suyo se aparta y se dice, lo ajeno no se toca
  mkdir "$AC/k/g"; cp "$AC/m.bin" "$AC/k/g/datos.bin"; echo mia > "$AC/k/g/g.001"; echo hola > "$AC/k/g/g.x86"
  (cd "$AC/k/g" && "$XABS" precomp -mzlib -t2 -chunk8mb . g) > "$AC/l" 2>&1; r=$?
  { [ $r = 1 ] && grep "g.001, a name -chunk gives" "$AC/l" >/dev/null && [ "$(cat "$AC/k/g/g.001")" = mia ] && [ ! -e "$AC/k/g/g.002" ]; } || acbad "-chunk con una g.001 de su carpeta"
  rm -f "$AC/k/g/g.001"
  for i in 1 2; do
    (cd "$AC/k/g" && "$XABS" precomp -mzlib -t2 -chunk8mb . g) > "$AC/l" 2>&1; r=$?
    rm -rf "$AC/k/go"; "$XTOOL" decode "$AC/k/g/g" "$AC/k/go" >/dev/null 2>&1
    { [ $r = 0 ] && cmp -s "$AC/m.bin" "$AC/k/go/datos.bin" && [ "$(ls "$AC/k/go" | tr '\n' ' ')" = "datos.bin g.x86 " ]; } || acbad "-chunk en la carpeta que lee, vez $i"
  done
  grep "left out of the input.*: g.001, g.002, g.003$" "$AC/l" >/dev/null || acbad "las partes que aparta, por su nombre"
  # en un solo archivo: un x.005 ajeno entra, las partes de un juego no
  mkdir "$AC/k/h"; echo hola > "$AC/k/h/x.005"; echo uno > "$AC/k/h/a"
  for i in 1 2; do
    "$XTOOL" precomp -mzlib "$AC/k/h" "$AC/k/h/x" > "$AC/l" 2>&1; r=$?
    rm -rf "$AC/k/ho"; "$XTOOL" decode "$AC/k/h/x" "$AC/k/ho" >/dev/null 2>&1
    { [ $r = 0 ] && [ "$(ls "$AC/k/ho" 2>/dev/null | tr '\n' ' ')" = "a x.005 " ]; } || acbad "x.005 de la carpeta, vez $i"
  done
  grep "left out of the input.*: x$" "$AC/l" >/dev/null || acbad "la salida que aparta, por su nombre"
  if [ $LINUX = 1 ]; then
    # un error a mitad: fuera las partes de esta vez, y solo esas
    rm -f "$AC/k/v/p.004"; mkdir "$AC/k/v/p.003"
    "$XTOOL" precomp -mzlib -t2 -chunk8mb "$AC/m.bin" "$AC/k/v/p" > "$AC/l" 2>&1; r=$?
    { [ $r = 1 ] && [ "$(ls "$AC/k/v")" = p.003 ]; } || acbad "-chunk que falla a mitad"
    rm -rf "$AC/k/v"; mkdir "$AC/k/v"
    "$XTOOL" precomp -mzlib -t2 -chunk4mb "$AC/m.bin" "$AC/k/v/p" > /dev/null 2>&1; cp "$AC/k/v/p.005" "$AC/junto"
    (ulimit -c 0; ulimit -f 10240; trap '' XFSZ; exec "$XTOOL" precomp -mzlib -t2 -chunk12mb "$AC/m.bin" "$AC/k/v/p") > "$AC/l" 2>&1; r=$?
    { [ $r = 1 ] && [ ! -e "$AC/k/v/p.001" ] && cmp -s "$AC/k/v/p.005" "$AC/junto"; } || acbad "-chunk que falla sobre un juego anterior"
    # la salida es un enlace a un archivo de la entrada, sin -chunk: lo vaciaba
    for e in "ln" "ln -s"; do
      rm -f "$AC/k/sal"; $e "$AC/k/g/datos.bin" "$AC/k/sal"
      "$XTOOL" precomp -mzlib "$AC/k/g" "$AC/k/sal" > "$AC/l" 2>&1; r=$?
      { [ $r = 1 ] && grep "sal is also the input" "$AC/l" >/dev/null && cmp -s "$AC/m.bin" "$AC/k/g/datos.bin"; } || acbad "la salida, $e a un archivo de la carpeta"
      cp "$AC/m.bin" "$AC/k/g/datos.bin"
      "$XTOOL" precomp -mzlib - "$AC/k/sal" < "$AC/k/g/datos.bin" > "$AC/l" 2>&1; r=$?
      { [ $r = 1 ] && grep "sal is also the input" "$AC/l" >/dev/null && cmp -s "$AC/m.bin" "$AC/k/g/datos.bin"; } || acbad "la salida, $e a la entrada estándar"
      cp "$AC/m.bin" "$AC/k/g/datos.bin"
    done
  fi
  # una .xtl cortada: un aviso con su nombre, y lo demás sigue
  mkdir "$AC/pl"; printf 'XTD1' > "$AC/pl/ok.xtl"
  python3 -c 'import struct,sys
r=struct.pack("<iiIiiIi",1,2,3,1,9,9,4)+b"zlib"+struct.pack("<iqiii",1,0,50,90,0)
D=sys.argv[1]+"/pl/"; m=struct.pack("<i",0x31445458)
open(D+"ok.xtl","wb").write(m+r); open(D+"rota.xtl","wb").write(m+r+r[:20])
open(D+"rota2.xtl","wb").write(m+r[:12]+struct.pack("<i",-5)+r[16:])' "$AC"
  "$XTOOL" precomp -mzlib "$AC/a.bin" "$AC/a.ytp" >/dev/null 2>&1; rm -f "$AC/o2"
  "$XTOOL" decode "-bd$AC/pl" "$AC/a.ytp" "$AC/o2" > "$AC/l" 2>&1; r=$?
  { [ $r = 0 ] && cmp -s "$AC/a.bin" "$AC/o2" && grep "rota.xtl is not used" "$AC/l" >/dev/null && grep "rota2.xtl is not used" "$AC/l" >/dev/null && ! grep "ok.xtl is not used" "$AC/l" >/dev/null; } || acbad "decode con una .xtl rota al lado"
  "$XTOOL" precomp "-bd$AC/pl" -mok "$AC/a.bin" "$AC/a2.ytp" > "$AC/l" 2>&1; r=$?; [ $r = 0 ] || acbad "la .xtl buena junto a las rotas"
  # el plugin que falta, por su nombre
  if [ $LINUX = 1 ]; then
    mkdir "$AC/ps"
    if gcc -O2 -shared -fPIC -o "$AC/ps/xorblk.so" contrib/plugin-sdk/example/xorblk.c 2>/dev/null; then
      python3 -c 'import random,struct,sys
R=random.Random(5); o=b""
for i in range(5):
    p=b"plugin %d "%i*300; o+=R.randbytes(77)+b"XBK1"+struct.pack("<I",len(p))+bytes(x^0x5A for x in p)
open(sys.argv[1],"wb").write(o)' "$AC/xb.bin"
      "$XTOOL" precomp "-bd$AC/ps" -mxorblk "$AC/xb.bin" "$AC/xb.ytp" > "$AC/l" 2>&1
      if grep -E "Streams: [1-9]" "$AC/l" >/dev/null; then
        for t in 1 4; do
          "$XTOOL" decode -t$t "$AC/xb.ytp" "$AC/o3" > "$AC/l" 2>&1; r=$?
          { [ $r = 1 ] && [ ! -e "$AC/o3" ] && grep "needs the plugin xorblk" "$AC/l" >/dev/null; } || acbad "decode sin el plugin .so, -t$t"
        done
      else echo "   (plugin .so saltado: $(tail -n 1 "$AC/l"))"; fi
    fi
    mkdir "$AC/pe"
    printf '[Stream1]\nName=toy\nCodec=toyx\nBigEndian=0\nSignature=0x31594F54\nStructure=Signature(4),CSize(4),DSize(4),Stream\nCompressedSize=CSize\nDecompressedSize=DSize\n' > "$AC/pe/toy.ini"
    printf '#!/bin/sh\nexec python3 -c "import sys,zlib; d=sys.stdin.buffer.read(); sys.stdout.buffer.write(zlib.decompress(d) if sys.argv[1]==\\"d\\" else zlib.compress(d,6))" "$1"\n' > "$AC/pe/tx"; chmod +x "$AC/pe/tx"
    printf '[toyx]\nEncode=tx d <stdin> <stdout>\nDecode=tx c <stdin> <stdout>\n' > "$AC/pe/$(basename "$XTOOL").ini"
    python3 -c 'import struct,sys,zlib
o=b""
for i in range(3):
    r=b"%d hola "%i*2000; c=zlib.compress(r,6); o+=b"TOY1"+struct.pack("<ii",len(c),len(r))+c
open(sys.argv[1],"wb").write(o)' "$AC/toy.bin"
    "$XTOOL" precomp "-bd$AC/pe" -mtoy "$AC/toy.bin" "$AC/toy.ytp" > "$AC/l" 2>&1
    grep "3 / 3" "$AC/l" >/dev/null || acbad "precomp con el plugin de un programa"
    for t in 1 4; do
      "$XTOOL" decode -t$t "$AC/toy.ytp" "$AC/o3" > "$AC/l" 2>&1; r=$?
      { [ $r = 1 ] && [ ! -e "$AC/o3" ] && grep "needs the plugin toyx" "$AC/l" >/dev/null; } || acbad "decode sin el plugin de un programa, -t$t"
    done
    # una URL que falla no es un archivo vacío
    python3 -c 'import http.server,sys,os,threading
class H(http.server.BaseHTTPRequestHandler):
    def log_message(s,*a): pass
    def do_HEAD(s): s.do_GET()
    def do_GET(s):
        d=open(sys.argv[1],"rb").read(); n=len(d); r=s.headers.get("Range")
        if s.path=="/no": s.send_response(404); s.send_header("Content-Length","0"); s.end_headers(); return
        if s.path=="/cae" and r and not r.startswith("bytes=0-"): s.send_response(503); s.send_header("Content-Length","0"); s.end_headers(); return
        if s.path=="/sin": s.send_response(200); s.end_headers(); return
        if r: a,b=map(int,r[6:].split("-")); d=d[a:b+1]
        s.send_response(206 if r else 200); s.send_header("Content-Length",str(len(d))); s.end_headers()
        if s.command=="GET": s.wfile.write(d)
h=http.server.ThreadingHTTPServer(("127.0.0.1",0),H); print(h.server_port,flush=True); threading.Timer(120,lambda: os._exit(0)).start(); h.serve_forever()' "$AC/m.bin" > "$AC/port" 2>/dev/null & HP=$!
    for i in $(seq 100); do [ -s "$AC/port" ] && break; sleep 0.1; done
    U="http://127.0.0.1:$(cat "$AC/port")"
    for u in "$U/no" "$U/cae" "$U/sin" "http://127.0.0.1:1/g.pak"; do
      "$XTOOL" precomp -mzlib "$u" "$AC/u.ytp" > "$AC/l" 2>&1; r=$?
      { [ $r = 1 ] && [ ! -e "$AC/u.ytp" ] && grep "cannot download $u" "$AC/l" >/dev/null; } || acbad "$u"
    done
    "$XTOOL" precomp -mzlib "$U/si" "$AC/u.ytp" > "$AC/l" 2>&1 && "$XTOOL" decode "$AC/u.ytp" "$AC/uo" > "$AC/l" 2>&1; r=$?
    cmp -s "$AC/m.bin" "$AC/uo" || acbad "una URL que va bien"
    kill $HP 2>/dev/null; wait $HP 2>/dev/null
    # el temporal de una .xtl que lee 9 MB por delante, con los archivos limitados
    # a 60 MB (el .ytp va a una tubería): crecía hasta el tamaño de la entrada
    mkdir "$AC/px"
    python3 - "$AC" <<'PY'
import os,random,struct,sys,zlib
D=sys.argv[1]+'/'; R=random.Random(9); C=1<<20; M=65536; N=120
d=bytearray(R.randbytes(8*C)*(N//8)); at=[b*C+C-200000 for b in range(1,N-12)]; z=[]
for i,p in enumerate(at):
    raw=(b'%d hello '%i)*3000+R.randbytes(9000); c=zlib.compress(raw,6); d[p:p+len(c)]=c; z.append((len(c),len(raw)))
open(D+'far.bin','wb').write(d)
with open(D+'px/far.xtl','wb') as f:
    f.write(struct.pack('<i',0x31445458))
    for p,(a,b) in zip(at,z):
        q=bytes(d[p:p+M])
        f.write(q[:4]+q[-4:]+struct.pack('<IiiIi',zlib.crc32(q),1,9*C,zlib.crc32(memoryview(d)[p:p+9*C]),4)+b'zlib'+struct.pack('<iqiii',1,0,a,b,0))
PY
    for t in "-t1 -c1mb" "-t3 -c4mb"; do
      ( cd "$AC" && ulimit -c 0 && ulimit -f 61440 && exec "$XABS" precomp "-bd$AC/px" -mfar $t far.bin - ) 2> "$AC/l" | cat > "$AC/far.ytp"
      r=${PIPESTATUS[0]}; "$XTOOL" decode "-bd$AC/px" "$AC/far.ytp" "$AC/far.out" >/dev/null 2>&1
      { [ $r = 0 ] && grep "107 / 107" "$AC/l" >/dev/null && cmp -s "$AC/far.bin" "$AC/far.out"; } || acbad "temporal de una .xtl, $t"
    done
    # la entrada crece mientras se lee: el .ytp dice el tamaño que tiene
    head -c 60000000 /dev/urandom > "$AC/crece"; s=
    for i in 1 2 3 4 5; do
      "$XTOOL" precomp -mzlib+lz4+lzo1x -t1 "$AC/crece" "$AC/c.ytp" > "$AC/l" 2>&1 & CP=$!
      while kill -0 $CP 2>/dev/null; do [ -s "$AC/c.ytp" ] && { echo "un poco mas" >> "$AC/crece"; break; }; sleep 0.02; done
      wait $CP; r=$?; grep "input changed" "$AC/l" >/dev/null && { s=1; break; }
    done
    if [ -n "$s" ]; then
      "$XTOOL" decode "$AC/c.ytp" "$AC/co" > "$AC/l" 2>&1; r=$?
      { [ $r = 0 ] && cmp -s "$AC/crece" "$AC/co" && "$XTOOL" info "$AC/c.ytp" 2>/dev/null | grep "^size=$(wc -c < "$AC/crece")$" >/dev/null; } || acbad "una entrada que crece mientras se lee"
    else echo "   (la entrada que crece: saltado, no se llegó a tiempo)"; fi
    # a una tubería o en partes el tamaño no se puede corregir: es un error. El
    # que lee abre la puerta: con los primeros bytes la entrada ya está medida, y
    # la tubería llena no deja que precomp la lea entera antes de que cambie
    for c in crece mengua; do
      head -c 60000000 /dev/urandom > "$AC/cam"
      { "$XTOOL" precomp -mzlib -t1 -c4mb "$AC/cam" - 2> "$AC/l"; echo $? > "$AC/rc"; } | {
        dd bs=4 count=1 2>/dev/null
        if [ $c = crece ]; then echo "un poco mas" >> "$AC/cam"; else truncate -s 50000000 "$AC/cam"; fi
        cat; } > "$AC/tub.ytp"
      r=$(cat "$AC/rc")
      { [ "$r" = 1 ] && grep "cam changed while ytool read it" "$AC/l" >/dev/null; } || acbad "precomp a una tubería, la entrada $c"
      # como los que hizo la 0.9.9at: el que creció se decodifica entero, con aviso
      rm -f "$AC/co"; "$XTOOL" decode "$AC/tub.ytp" "$AC/co" > "$AC/l" 2>&1; r=$?
      if [ $c = crece ]; then want=0; msg="warning: .*grew"; else want=1; msg="part of it is missing"; fi
      { [ $r = $want ] && cmp -s "$AC/cam" "$AC/co" && grep "$msg" "$AC/l" >/dev/null; } || acbad "decode de una entrada que $c"
    done
    s=
    for i in 1 2 3 4 5; do
      head -c 60000000 "$AC/crece" > "$AC/cam"; rm -f "$AC"/cp.0??
      "$XTOOL" precomp -mzlib+lz4+lzo1x -t1 -chunk20mb "$AC/cam" "$AC/cp" > "$AC/l" 2>&1 & CP=$!
      while kill -0 $CP 2>/dev/null; do [ -s "$AC/cp.001" ] && { echo "un poco mas" >> "$AC/cam"; break; }; sleep 0.02; done
      wait $CP; r=$?; grep -E "input changed|changed while" "$AC/l" >/dev/null && { s=1; break; }
    done
    if [ -n "$s" ]; then { [ $r = 1 ] && [ ! -e "$AC/cp.001" ] && [ ! -e "$AC/cp.002" ]; } || acbad "-chunk con una entrada que crece"
    else echo "   (-chunk con una entrada que crece: saltado, no se llegó a tiempo)"; fi
  fi
  rm -rf "$AC"
  if [ $ok = 1 ]; then echo "-- 0.9.9au core: rutas largas, sin nombre, URL, .ytp incompletos, plugins y .xtl: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9au core: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi
# 0.9.9au juntas: -chunk al lado de un archivo con el nombre de la salida (decode
# leía ese, el viejo, con código 0), execute y decode sobre su propia entrada por
# stdin, y un execute con el tamaño o el tipo de un trozo cambiado
if [ -x "$XTOOL" ] && [ -f "$CORPUS/11_text_8m.bin" ]; then
  OW="$(mktemp -d "$WORK/ow.XXXXXX")"; ok=1; owbad() { ok=0; echo "   $1: $(tail -n 1 "$OW/l" | tr -d '\r')"; }
  cp "$CORPUS/11_text_8m.bin" "$OW/in"; cp "$OW/in" "$OW/in0"
  "$XTOOL" precomp -mzlib "$OW/in" "$OW/y" > "$OW/l" 2>&1; cp "$OW/y" "$OW/y0"
  "$XTOOL" precomp -mzlib -chunk1mb "$OW/in" "$OW/y" > "$OW/l" 2>&1; r=$?
  { [ $r = 1 ] && grep "instead of the parts" "$OW/l" >/dev/null && [ ! -e "$OW/y.001" ] && cmp -s "$OW/y" "$OW/y0"; } || owbad "-chunk junto a la salida de antes"
  "$XTOOL" decode - "$OW/y" < "$OW/y" > "$OW/l" 2>&1; r=$?
  { [ $r = 1 ] && cmp -s "$OW/y" "$OW/y0"; } || owbad "decode sobre su entrada"
  if [ "$LINUX" = 1 ]; then
    "$XTOOL" execute -t2 - "$OW/in" gzip -1 -c {stdin} {stdout} < "$OW/in" > "$OW/l" 2>&1; r=$?
    { [ $r = 1 ] && cmp -s "$OW/in" "$OW/in0"; } || owbad "execute sobre su entrada"
    "$XTOOL" execute -t2 -c2mb "$OW/in" "$OW/ex" gzip -1 -c {stdin} {stdout} > "$OW/l" 2>&1
    python3 - "$OW/ex" <<'PY'
import struct,sys
d=open(sys.argv[1],'rb').read(); n=struct.unpack_from('<q',d,5)[0]; p=13+n
for k,o in (('fin',p+8),('tipo',p),('cero',12)):
    x=bytearray(d); x[o]^=128; open(sys.argv[1]+'.'+k,'wb').write(x)
PY
    "$XTOOL" decode "$OW/ex" "$OW/o" gzip -dc {stdin} {stdout} > "$OW/l" 2>&1; cmp -s "$OW/o" "$OW/in0" || owbad "decode de execute"
    for k in fin tipo cero; do
      rm -f "$OW/o"; "$XTOOL" decode -t2 "$OW/ex.$k" "$OW/o" gzip -dc {stdin} {stdout} > "$OW/l" 2>&1; r=$?
      { [ $r = 1 ] && [ ! -e "$OW/o" ] && grep "input is damaged" "$OW/l" >/dev/null; } || owbad "execute con $k cambiado"
    done
  fi
  rm -rf "$OW"
  if [ $ok = 1 ]; then echo "-- salida que es la entrada o tapa las partes, execute dañado: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9au juntas: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi

# 0.9.9au herramientas: find, erase, replace, extract, decode de un mapa, execute
# y generate cambian archivos del usuario. erase borraba lo que no estaba en la
# carpeta (de un archivo de mas de 16 MB solo miraba el principio) y antes de
# escribir el mapa; replace pisaba lo que seguia; decode daba por bueno lo que
# no habia hecho, o se colgaba con execute
if [ -x "$XTOOL" ]; then
  TO="$(mktemp -d "$WORK/to.XXXXXX")"; ok=1
  no() { ok=0; echo "   $1: $(tail -n 1 "$TO/l" | tr -d '\r')"; }
  # t <codigo> <texto que tiene que decir> <argumentos>
  t() {
    local c="$1" m="$2" r; shift 2
    timeout 120 "$XTOOL" "$@" > "$TO/l" 2>&1; r=$?
    { [ $r = "$c" ] && grep -e "$m" "$TO/l" >/dev/null; } || no "$* (exit $r, no $c con '$m')"
  }
  python3 - "$TO" <<'PY'
import os,random,struct,sys,zlib
D=sys.argv[1]+'/'; R=random.Random(56); M=1<<20
for d in ('st','new','big','big2','edge','oth','vac','one','solo','up/s'): os.makedirs(D+d)
w=lambda n,b: open(D+n,'wb').write(b)
f=[R.randbytes(3000+i*500) for i in range(6)]
for i,b in enumerate(f): w('st/f%d.z'%i,b)
g=bytearray(b'C'*200000)
for i,b in enumerate(f): g[5000+i*20000:5000+i*20000+len(b)]=b
w('g.bin',g); w('one/f0.z',f[0]); w('oth/x',R.randbytes(4000)); w('solo/tiny',b'x'*100)
for i,b in enumerate(f): w('new/f%d.z'%i,(b[::-1]+b'N'*500) if i==2 else b[:-100] if i==3 else b[::-1])
# 20 MB: en big.bin son iguales los primeros 18; en same.bin, todos
b=R.randbytes(20*M); w('big/big',b)
w('big.bin',b'x'*70000+b[:18*M]+R.randbytes(2*M)+b'y'*70000); w('same.bin',b'x'*70000+b+b'y'*70000)
w('big2/big',b[::-1])
# al borde de los bloques de 16 MB y al final
o=bytearray(R.randbytes(40*M))
for i,p in enumerate((100,16*M-100,16*M+9000,32*M-256,32*M-1)):
    e=R.randbytes(3000 if i<4 else 256)
    if i==4: p=len(o)-256
    w('edge/e%d'%i,e); o[p:p+len(e)]=e
w('edge.bin',o)
def ent(n,p,s): n=n.encode(); return bytes([len(n)])+n.ljust(255,b'\0')+struct.pack('<qi',p,s)
def mp(big,*e): return b'XTL1'+struct.pack('<i',len(big))+big.encode()+struct.pack('<i',len(e))+b''.join(e)
w('up.map',mp('g.bin',ent('../../ESC.txt',5000,3000))); w('up2.map',mp('../../g.bin',ent('f0.z',5000,3000)))
w('neg.map',b'XTL1'+struct.pack('<i',5)+b'g.bin'+struct.pack('<i',-1)); w('cut.map',b'XTL1ab'); w('junk',b'ABCDEFGH'*10)
w('far.map',mp('g.bin',ent('f0.z',199000,3000)))
w('old.map',mp('same.bin',ent('big',70000,20*M))); w('old1.map',mp('g.bin',*[ent('f%d.z'%i,5000+i*20000,len(b)) for i,b in enumerate(f)]))
w('oldrep.map',mp('same.bin',ent('big',70000,16*M)))
w('ex.bin',R.randbytes(9*M))
# otra version del mismo juego, y v1 -> v2 -> v3 con v2 mas corto
for d in ('v1','v2','v3','p1','p2','mix','half','rest','halfnew','restnew','dup','dd'): os.makedirs(D+d)
w('upd.bin',g[:500]+R.randbytes(777)+g[500:])
for i in (0,1): w('v1/f%d.z'%i,f[i]); w('v2/f%d.z'%i,R.randbytes(len(f[i])-100)); w('v3/f%d.z'%i,R.randbytes(len(f[i])-100))
for i,b in enumerate(f):
    d='half' if i<3 else 'rest'; w(d+'/f%d.z'%i,b); w(d+'new/f%d.z'%i,R.randbytes(len(b)))
w('mix/f0.z',f[0]); w('mix/f1.z',f[1][:-9]); w('p1/f0.z',R.randbytes(3000)); w('p2/f1.z',R.randbytes(3500))
c=bytearray(g); c[25000:28500]=R.randbytes(3500); w('upd1.bin',c)   # f1.z cambiado en su sitio
w('dup/f0.z',f[5][:3000])                     # el nombre de otro
c=bytearray(g); c[5000:8000]=bytes(3000); w('cutoff.bin',c)   # erase cortado tras el primero
PY
  same() { cmp -s "$1" "$2" || no "$3: distintos"; }
  differ() { cmp -s "$1" "$2" && no "$3: iguales"; true; }
  # 56: un archivo mas largo que el bloque se compara entero
  cp "$TO/big.bin" "$TO/w"
  t 0 "nothing found" find -t2 "$TO/big" "$TO/w" "$TO/w.map"; [ ! -e "$TO/w.map" ] || no "find escribe un mapa vacio"
  t 0 "nothing was changed" erase -t2 "$TO/big" "$TO/w" "$TO/w.map"; same "$TO/w" "$TO/big.bin" "erase de lo que no es igual"
  t 0 "nothing was changed" replace -t2 "$TO/big" "$TO/big2" "$TO/w"; same "$TO/w" "$TO/big.bin" "replace de lo que no es igual"
  t 0 "nothing found" generate -mzlib -t2 "$TO/big" "$TO/w" "$TO/w.xtl"
  cp "$TO/same.bin" "$TO/w"
  t 0 "1 places blanked" erase -t2 "$TO/big" "$TO/w" "$TO/s.map"; differ "$TO/w" "$TO/same.bin" "erase de 20 MB"
  t 0 "1 places restored" decode "$TO/s.map" "$TO/big" "$TO/w"; same "$TO/w" "$TO/same.bin" "erase de 20 MB y decode"
  grep "0.9.9at or older" "$TO/l" >/dev/null && no "aviso de mapa viejo en uno nuevo"
  t 0 "1 places written" replace -t2 "$TO/big" "$TO/big2" "$TO/w" "$TO/s2.map"
  t 0 "1 places restored" decode "$TO/s2.map" "$TO/big" "$TO/w"; same "$TO/w" "$TO/same.bin" "replace de 20 MB y decode"
  # mapas de versiones anteriores: valen, y se dice cuando no son de fiar
  t 0 "0.9.9at or older" decode "$TO/old.map" "$TO/big" "$TO/w"; t 0 "0.9.9at or older" decode "$TO/oldrep.map" "$TO/big" "$TO/w"
  same "$TO/w" "$TO/same.bin" "decode de un mapa viejo"
  t 0 "0.9.9at or older" extract "$TO/old.map" "$TO/same.bin" "$TO/x0"; same "$TO/x0/big" "$TO/big/big" "extract de un mapa viejo"
  t 0 "6 files written" extract "$TO/old1.map" "$TO/g.bin" "$TO/x1"; diff -r "$TO/st" "$TO/x1" >/dev/null || no "extract de un mapa viejo"
  # 62: al borde de un bloque y al final
  t 0 "5 of 5 files found" find -t1 "$TO/edge" "$TO/edge.bin" "$TO/e1.map"; t 0 "5 of 5 files found" find -t3 "$TO/edge" "$TO/edge.bin" "$TO/e3.map"
  same "$TO/e1.map" "$TO/e3.map" "find con -t1 y -t3"
  # 57: replace no pasa del final del viejo
  cp "$TO/g.bin" "$TO/r"
  t 0 "the new one is longer" replace -t2 "$TO/st" "$TO/new" "$TO/r" "$TO/r.map"
  { grep "f3.z: the new one is shorter" "$TO/l" >/dev/null && grep "6 places written" "$TO/l" >/dev/null; } || no "replace no dice lo que hizo"
  differ "$TO/r" "$TO/g.bin" "replace"
  t 0 "6 places restored" decode "$TO/r.map" "$TO/st" "$TO/r"; same "$TO/r" "$TO/g.bin" "replace con uno mas largo y decode"
  t 1 "has none of the files found" replace "$TO/st" "$TO/oth" "$TO/r"; same "$TO/r" "$TO/g.bin" "replace sin nuevos"
  # 58: primero el mapa
  cp "$TO/g.bin" "$TO/e"
  t 1 "cannot write" erase -t2 "$TO/st" "$TO/e" "$TO/nodir/e.map"; same "$TO/e" "$TO/g.bin" "erase sin poder escribir el mapa"
  t 1 "cannot write" replace -t2 "$TO/st" "$TO/new" "$TO/e" "$TO/nodir/e.map"; same "$TO/e" "$TO/g.bin" "replace sin poder escribir el mapa"
  if [ -e /dev/full ] && [ $LINUX = 1 ]; then
    for c in erase "replace"; do
      n=(); [ $c = replace ] && n=("$TO/new")
      t 1 "rror" $c -t2 "$TO/st" ${n[@]+"${n[@]}"} "$TO/e" /dev/full; same "$TO/e" "$TO/g.bin" "$c con el disco lleno"
    done
  fi
  # la carpeta de los streams dentro de la de los originales: se borraban ellos
  mkdir "$TO/in" "$TO/in/st"; cp "$TO/big/big" "$TO/in/st/big"; cp "$TO/same.bin" "$TO/in/s.bin"
  t 1 "keep the two folders apart" erase -t2 "$TO/in/st" "$TO/in" "$TO/in.map"
  same "$TO/in/st/big" "$TO/big/big" "erase con los streams dentro"; same "$TO/in/s.bin" "$TO/same.bin" "erase con los streams dentro"
  # 40, 69: el mapa no puede ser otra cosa; a uno que ya esta se le anade
  for c in find erase; do
    t 1 "is one of the files to read" $c -t2 "$TO/st" "$TO/e" "$TO/e"; cp "$TO/junk" "$TO/v"
    t 1 "was not made by ytool" $c -t2 "$TO/st" "$TO/e" "$TO/v"; same "$TO/v" "$TO/junk" "$c sobre otro archivo"
  done
  t 1 "is one of the files to read" replace -t2 "$TO/st" "$TO/new" "$TO/e" "$TO/e"; same "$TO/e" "$TO/g.bin" "mapa sobre el original"
  t 1 "was not made by ytool" generate -mzlib -t2 "$TO/st" "$TO/e" "$TO/v"; same "$TO/v" "$TO/junk" "generate sobre otro archivo"
  t 0 "map written" find -t2 "$TO/st" "$TO/e" "$TO/m1"; cp "$TO/m1" "$TO/m2"
  t 0 "0 entries (it had 6" find -t2 "$TO/st" "$TO/e" "$TO/m2"; same "$TO/m1" "$TO/m2" "find dos veces"
  t 0 "1 entries" find -t2 "$TO/one" "$TO/e" "$TO/m3"; t 0 "5 entries (it had 1" find -t2 "$TO/st" "$TO/e" "$TO/m3"
  t 0 "6 files written" extract "$TO/m3" "$TO/e" "$TO/x3"; diff -r "$TO/st" "$TO/x3" >/dev/null || no "extract de un mapa de dos find"
  t 0 "database written" generate -mzlib -t2 "$TO/st" "$TO/e" "$TO/d1.xtl"; cp "$TO/d1.xtl" "$TO/d2.xtl"
  t 0 "0 streams (6 were" generate -mzlib -t2 "$TO/st" "$TO/e" "$TO/d2.xtl"; same "$TO/d1.xtl" "$TO/d2.xtl" "generate dos veces"
  # 59, 6, 70, 71: decode de un mapa
  t 0 "6 places blanked" erase -t2 "$TO/st" "$TO/e" "$TO/e.map"; cp "$TO/e" "$TO/e0"
  t 1 "f1.z: not found" decode "$TO/e.map" "$TO/one" "$TO/e"; same "$TO/e" "$TO/e0" "decode sin todos los archivos"
  t 1 "the map says" decode "$TO/e.map" "$TO/new" "$TO/e"; same "$TO/e" "$TO/e0" "decode con archivos de otro largo"
  t 1 "typo.bin not found" decode "$TO/e.map" "$TO/st" "$TO/typo.bin"; same "$TO/e" "$TO/e0" "decode con otro nombre"
  t 1 "nofolder not found" decode "$TO/e.map" "$TO/nofolder" "$TO/e"
  t 1 "decode needs the map" decode "$TO/e.map" "$TO/st"; t 1 "decode needs the map" decode "$TO/e.map"
  t 1 "is not the file of this map" decode "$TO/far.map" "$TO/st" "$TO/e"; same "$TO/e" "$TO/e0" "decode en un archivo mas corto"
  t 0 "6 places restored" decode "$TO/e.map" "$TO/st" "$TO/e"; same "$TO/e" "$TO/g.bin" "erase y decode"
  # dos replace en un mapa: cada uno apunta el largo del que habia
  cp "$TO/g.bin" "$TO/c"; n="$TO/ch.map"
  t 0 "2 places written" replace -t2 "$TO/v1" "$TO/v2" "$TO/c" "$n"; cp "$TO/c" "$TO/c2"; t 0 "2 places written" replace -t2 "$TO/v2" "$TO/v3" "$TO/c" "$n"
  cp "$TO/c" "$TO/c3"; t 0 "2 places restored" decode "$n" "$TO/v1" "$TO/c"; same "$TO/c" "$TO/g.bin" "dos replace y decode con v1"
  t 0 "2 places restored" decode "$n" "$TO/v2" "$TO/c3"; same "$TO/c3" "$TO/c2" "dos replace y decode con v2"
  # un mapa de otra version del original no se mezcla con esta
  cp "$TO/g.bin" "$TO/u"; t 0 "6 places blanked" erase -t2 "$TO/st" "$TO/u" "$TO/u1.map"; cp "$TO/u1.map" "$TO/u2.map"; cp "$TO/upd.bin" "$TO/u"
  t 1 "does not fit u as it is now" erase -t2 "$TO/st" "$TO/u" "$TO/u2.map"; t 1 "does not fit u as it is now" replace -t2 "$TO/st" "$TO/new" "$TO/u" "$TO/u2.map"
  same "$TO/u" "$TO/upd.bin" "erase con el mapa de otra version"; same "$TO/u1.map" "$TO/u2.map" "erase con el mapa de otra version"
  t 0 "does not fit u as it is now" find -t2 "$TO/st" "$TO/u" "$TO/u2.map"
  cp "$TO/g.bin" "$TO/u"; t 0 "1 places blanked" erase -t2 "$TO/one" "$TO/u" "$TO/u3.map"; cp "$TO/u" "$TO/u0"
  t 1 "does not fit u as it is now" erase -t2 "$TO/dup" "$TO/u" "$TO/u3.map"; same "$TO/u" "$TO/u0" "erase de otro archivo del mismo nombre"
  # a uno de este si: lo que faltaba, un erase cortado, otra carpeta
  t 0 "5 places blanked" erase -t2 "$TO/st" "$TO/u" "$TO/u3.map"; t 0 "places restored" decode "$TO/u3.map" "$TO/st" "$TO/u"; same "$TO/u" "$TO/g.bin" "dos erase y decode"
  cp "$TO/cutoff.bin" "$TO/u"; t 0 "5 places blanked" erase -t2 "$TO/st" "$TO/u" "$TO/u3.map"; t 0 "places restored" decode "$TO/u3.map" "$TO/st" "$TO/u"; same "$TO/u" "$TO/g.bin" "erase cortado y seguido"
  t 0 "3 places written" replace -t2 "$TO/half" "$TO/halfnew" "$TO/u" "$TO/u4.map"; t 0 "already had 3 places" replace -t2 "$TO/rest" "$TO/restnew" "$TO/u" "$TO/u4.map"
  t 0 "places restored" decode "$TO/u4.map" "$TO/st" "$TO/u"; same "$TO/u" "$TO/g.bin" "replace de dos carpetas y decode"
  # dos parches seguidos de una carpeta, y erase tras replace: es el mismo original
  n="$TO/u6.map"; t 0 "1 places written" replace -t2 "$TO/st" "$TO/p1" "$TO/u" "$n"; t 0 "already had 1 places" replace -t2 "$TO/st" "$TO/p2" "$TO/u" "$n"
  cp "$TO/u" "$TO/u0"; cp "$n" "$TO/u7.map"; t 0 "places restored" decode "$n" "$TO/st" "$TO/u"; same "$TO/u" "$TO/g.bin" "dos parches y decode"
  cp "$TO/u0" "$TO/u"; t 0 "4 places blanked" erase -t2 "$TO/st" "$TO/u" "$TO/u7.map"; t 0 "places restored" decode "$TO/u7.map" "$TO/st" "$TO/u"; same "$TO/u" "$TO/g.bin" "dos parches, erase y decode"
  # con un stream cambiado y fuera de la carpeta, erase no sabe si el mapa vale; replace avisa
  cp "$TO/upd1.bin" "$TO/u"; cp "$TO/u1.map" "$TO/u2.map"
  t 1 "lists f1.z (3500 bytes) at 25000 of u, and it is not in the folder given" erase -t2 "$TO/one" "$TO/u" "$TO/u2.map"; same "$TO/u" "$TO/upd1.bin" "erase sin el stream del mapa"; same "$TO/u1.map" "$TO/u2.map" "erase sin el stream del mapa"
  t 1 "not in the folder given" erase -t2 "$TO/mix" "$TO/u" "$TO/u2.map"; same "$TO/u" "$TO/upd1.bin" "erase con el stream de otro largo"
  t 0 "another map name" replace -t2 "$TO/one" "$TO/p1" "$TO/u" "$TO/u2.map"
  cp "$TO/upd1.bin" "$TO/u"; t 0 "1 places blanked" erase -t2 "$TO/one" "$TO/u" "$TO/u8.map"; t 0 "1 places restored" decode "$TO/u8.map" "$TO/one" "$TO/u"; same "$TO/u" "$TO/upd1.bin" "erase con otro mapa y decode"
  cp "$TO/g.bin" "$TO/u"
  # decode con los mismos nombres que erase
  t 0 "6 places blanked" erase -t2 "$TO/st/*.z" "$TO/u" "$TO/u5.map"; t 0 "6 places restored" decode "$TO/u5.map" "$TO/st/*.z" "$TO/u"; same "$TO/u" "$TO/g.bin" "decode con un patron"
  t 1 "not found" decode "$TO/u5.map" "$TO/nofolder/*.z" "$TO/u"
  t 0 "6 files written" extract "$TO/u5.map" "$TO/u*" "$TO/x5"; diff -r "$TO/st" "$TO/x5" >/dev/null || no "extract con un patron"
  # a una entrada de una version anterior se le quita la duda al compararla
  cp "$TO/same.bin" "$TO/dd/same.bin"; cp "$TO/old.map" "$TO/dd.map"
  t 0 "1 places blanked" erase -t2 "$TO/big" "$TO/dd/same.bin" "$TO/dd.map"; t 0 "1 places restored" decode "$TO/dd.map" "$TO/big" "$TO/dd"
  grep "0.9.9at or older" "$TO/l" >/dev/null && no "aviso de mapa viejo en lo ya comparado"; same "$TO/dd/same.bin" "$TO/same.bin" "erase con un mapa viejo y decode"
  # 4, 5: extract
  mkdir -p "$TO/deep/x"
  t 1 "cannot be used" extract "$TO/up.map" "$TO/g.bin" "$TO/deep/x/out"; [ ! -e "$TO/deep/ESC.txt" ] || no "extract fuera de la carpeta"
  cp "$TO/st/f0.z" "$TO/up/s/f0.z"; mkdir -p "$TO/up/a/b"
  cp "$TO/e0" "$TO/up/g.bin"
  t 1 "cannot be used" decode "$TO/up2.map" "$TO/up/s" "$TO/up/a/b"; same "$TO/e0" "$TO/up/g.bin" "decode fuera de la carpeta"
  t 1 "typo.bin not found" extract "$TO/m1" "$TO/typo.bin" "$TO/x4"
  "$XTOOL" precomp -mzlib -t1 "$TO/g.bin" "$TO/g.ytp" >/dev/null 2>&1
  t 1 "is a .ytp, not a map" extract "$TO/g.ytp" "$TO/g.bin" "$TO/x4"; t 1 "is not a map" extract "$TO/junk" "$TO/g.bin" "$TO/x4"
  for m in cut neg; do t 1 damaged extract "$TO/$m.map" "$TO/g.bin" "$TO/x4"; t 1 damaged decode "$TO/$m.map" "$TO/st" "$TO/e"; done
  "$XTOOL" extract "$TO/m1" "$TO/g.bin" > "$TO/l" 2>&1 && no "extract sin carpeta"
  [ ! -e "$TO/x4" ] || no "extract hace la carpeta antes de tiempo"
  # 68: lo que no hizo nada lo dice
  t 0 "nothing found" find "$TO/oth" "$TO/g.bin" "$TO/n.map"
  for c in find erase "generate -mzlib"; do
    t 1 "nothing to look for" $c "$TO/vac" "$TO/g.bin" "$TO/n.map"; t 1 "nothing to look for" $c "$TO/solo" "$TO/g.bin" "$TO/n.map"
    t 1 "nothing to search" $c "$TO/st" "$TO/st/f0.z" "$TO/n.map"
  done
  t 1 "nodir not found" generate -mzlib "$TO/nodir" "$TO/g.bin" "$TO/n.map"
  t 1 "give the codec" generate "$TO/st" "$TO/g.bin" "$TO/n.map"; t 1 "'nada' not found" generate -mnada "$TO/st" "$TO/g.bin" "$TO/n.map"
  [ ! -e "$TO/n.map" ] || no "un mapa de nada"
  # 60, 61: decode de execute
  if [ $LINUX = 1 ]; then
    t 0 "" execute -c4mb -t2 "$TO/ex.bin" "$TO/ex.x" gzip -1c {stdin} {stdout}
    t 1 "gave no output for chunk 0" decode -t2 "$TO/ex.x" "$TO/ex.o" gzip -dc {stdin}; [ ! -e "$TO/ex.o" ] || no "decode de execute deja su salida"
    t 0 "" decode -t2 "$TO/ex.x" "$TO/ex.o" gzip -dc {stdin} {stdout}; same "$TO/ex.bin" "$TO/ex.o" "execute y decode"
    head -c -9 "$TO/ex.x" > "$TO/ex.c"
    for n in 1 2 4; do t 1 "ex.c ends too early" decode -t$n "$TO/ex.c" "$TO/ex.d" gzip -dc {stdin} {stdout}; [ ! -e "$TO/ex.d" ] || no "decode de execute deja media salida"; done
    # el primer trozo falla en el acto y los otros mas tarde: se colgaba siempre
    # (en decode, {filein} es data.out)
    printf '#!/bin/sh\nn=$(head -c 1 data.out | od -An -tu1); [ $n = 1 ] && exit 1; sleep 1; exit 1\n' > "$TO/slow"; chmod +x "$TO/slow"
    python3 -c 'import struct,sys
open(sys.argv[1],"wb").write(b"XTL2"+b"".join(b"\0"+struct.pack("<q",4)+bytes([i])*4 for i in (1,2,3,4))+b"\0"+struct.pack("<q",-2**63))' "$TO/slow.x"
    for n in 2 4; do t 1 "failed on chunk 0" decode -t$n "$TO/slow.x" "$TO/slow.o" "$TO/slow" {filein} {fileout}; done
  fi
  rm -rf "$TO"
  if [ $ok = 1 ]; then echo "-- find, erase, replace, extract, generate, decode de un mapa y de execute: ok --"; pass=$((pass+1))
  else echo "-- *** 0.9.9au herramientas: comportamiento equivocado *** --"; fail=$((fail+1)); fi
fi
# 0.9.9au gui: lo que ytool-gui hace con los archivos de un trabajo, sin ventana
# (gui/GuiJobs.pas): la salida que ya estaba se borraba antes de empezar, y con
# ella la entrada si era la misma; opciones con dos espacios, ventana a 200%
if [ -x "$XTOOL" ] && command -v fpc >/dev/null 2>&1; then
  AG="$(mktemp -d "$WORK/ag.XXXXXX")"; ok=1; mkdir "$AG/u" "$AG/t"
  if fpc -Mobjfpc -Sh -Fugui -Fucompat -FU"$AG/u" -o"$AG/guitest" tests/guitest.pas > "$AG/l" 2>&1; then
    "$AG/guitest" "$XABS" "$AG/t" || ok=0
  else ok=0; echo "   tests/guitest.pas no compila: $(grep -E 'Error|Fatal' "$AG/l" | head -n 1)"; fi
  # el mapa de una herramienta, despues de la copia (JobsCommit para en la primera que falla)
  awk '/^procedure TMainForm.StartTool/{t=1} t&&/O := JobCopy/{c=NR} t&&/O := JobFile\(Map/{m=NR} /^function TMainForm.DiscardOuts/{t=0} END{exit !(c&&m&&c<m)}' gui/GuiMain.pas ||
    { ok=0; echo "   GuiMain.pas: el mapa va antes que su copia"; }
  # pregunta por todo lo que se va (x, x.001...), y las partes solo son suyas con -chunk
  grep -q 'S := AllThere(OutP, Parts, N)' gui/GuiMain.pas && grep -q 'Parts := (K = jkPack) and HasChunk(A)' gui/GuiMain.pas &&
    ! grep -q 'K = jkPack)' <(grep -E 'MayReplace|JobFile|PathOk' gui/GuiMain.pas) ||
    { ok=0; echo "   GuiMain.pas: no pregunta por todos los archivos que se van"; }
  # la ventana no borra nada por su cuenta
  grep -E 'DeleteFile|RemoveDir' gui/GuiMain.pas | grep -v '//' && { ok=0; echo "   GuiMain.pas borra archivos: eso es de GuiJobs"; }
  rm -rf "$AG"
  if [ $ok = 1 ]; then echo "-- ytool-gui, salidas y entradas de un trabajo: ok --"; pass=$((pass+1))
  else echo "-- *** ytool-gui: FALLA *** --"; fail=$((fail+1)); fi
fi

echo "-- resumen: $pass OK, $fail FAIL ($err por exit code != 0, $dead por codec muerto) --"
[ "$dead" -gt 0 ] && echo "AVISO: $dead caso(s) fueron reversibles pero el codec no proceso NINGUN stream (guardo literal)."
[ "$err" -gt 0 ] && echo "AVISO: $err caso(s) abortaron; eso NO es un fallo de reversibilidad. Artefactos en $FAILDIR/"
[ "$fail" -eq 0 ] && { echo "REGRESION: PASS (reversibilidad bit-exacta en todo el corpus)"; exit 0; } \
                  || { rev=$((fail-err-dead))
       echo "REGRESION: FALLO ($rev no reversibles, $err abortados, $dead con codec muerto)"; exit 1; }
