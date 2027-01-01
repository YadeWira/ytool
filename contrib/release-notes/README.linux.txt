ytool - Linux (x86-64 y x86)
Recreacion open-source de xtool (Razor12911). https://github.com/YadeWira/ytool
==================================================================================

ytool        el programa (precomp, decode, extract, erase, execute, find, replace, generate)
ytool-gui    una ventana para ytool (solo x64; necesita GTK2): empaquetar, desempaquetar,
             analizar y las herramientas; en inglés, español, portugués o ruso
zpaqstd-*.txt  las licencias de zpaq-std 2.28.0, que va dentro (la compresion final -zsp)
LICENSE            la licencia de ytool (MIT)
THIRD_PARTY.md     lo que lleva de otros, con su autor y su licencia
LICENSES.txt       los textos de esas licencias
poa-LICENSES.txt  las licencias de POA 0.8.3, que va dentro (-mfsb, -mpoa)
ppa-LICENSES.txt  las licencias de PPA 0.9.5, que va dentro (-mppa)
pmpa-LICENSES.txt  las licencias de PMPA 0.9.6, que va dentro (-mpmpa)

Van dentro de ytool: plzo (LZO 2.10 reescrito, MIT: -mlzo1x, -mlzo1c, -mlzo2a), zlib
1.4 (-mzlib, -mpng), lz4 1.12.0, 1.11.1, 1.10.0 y 1.7.5 (-mlz4*, -munity), libdeflate 1.27
(-mlibdeflate), lzlib 1.16 (-mlzip), zstd 1.6.0 (-mzstd), fast-lzma2 1.2.2 (la
compresion final, -l#), FLAC (-mflac), WavPack (-mwavpack), PJA 0.9.27 (JPEG,
JPEG-LS y JPEG 2000, -mpja), y comprimidas dentro del programa las bibliotecas de
preflate (-mpreflate, -mpng), brunsli (-mbrunsli), zpaq-std 2.28.0 sin bzip3 (la
compresion final -zsp) POA 0.8.3 (-mfsb: bancos de sonido de FMOD con Vorbis, ADPCM o PCM; -mpoa: archivos .flac y Ogg)
PPA 0.9.5 (-mppa: PNG, APNG, MNG y JNG) y PMPA 0.9.6 (-mpmpa: MP3, MP2 y MP1),
que carga de memoria al usarlas.

El paquete ytool-linux-*-plugins es el mismo ytool con FLAC, WavPack, PJA, preflate,
brunsli, zpaq-std, POA, PPA y PMPA aparte, como libFLAC.so, libwavpack.so, libpja.so, libpreflate.so,
libbrunsli.so, libzpaqstd.so (la normal, con bzip3), libpoa.so, libppa.so y libpmpa.so junto al programa. Los dos escriben y leen los mismos .ytp. Dentro y fijadas a proposito: el .ytp guarda el nivel, no el
stream, y cada version de un codec puede comprimir distinto; con otra version un .ytp
podria no restaurarse en otra maquina.

No usa ninguna biblioteca de codecs del sistema: las que faltan arriba van dentro.

Con varios hilos (-t, por defecto la mitad de los nucleos) dos .ytp del mismo archivo
pueden diferir en unos bytes: un stream zlib chico que varios niveles reconstruyen igual
guarda el que se probo primero. Los dos se decodifican al mismo original. Para un .ytp
identico byte a byte en cada corrida, usa -t1.

srep NO viene incluido (SREP 3.93a es "All rights reserved"). -dd1..-dd5 lo usan si
pones srep64 junto a ytool (builds: https://github.com/YadeWira/srep-builds), o su
libreria libsrep.so (3.97+), que se usa antes que el programa; sin ninguno,
ytool avisa y usa la dedup en memoria (-dd). -ddo usa OSREP 1.3.2 (MIT), que va dentro de ytool: no hace falta el programa osrep.
Oodle tampoco viene (es propietario): -mkraken, -mmermaid... la usan si pones
liboo2corelinux64.so.9 (la que traen los juegos de Unreal) o liboo2core.so.9 junto a ytool
(x64), o con -oodle<ruta>.

Uso (todas las opciones: ./ytool help precomp):
  ./ytool precomp -mzlib+zstd+pja entrada salida.ytp
  ./ytool decode salida.ytp restaurado
