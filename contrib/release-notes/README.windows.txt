ytool - Windows (x64 y x86), desde Windows 7
Recreacion open-source de xtool (Razor12911). https://github.com/YadeWira/ytool
==================================================================================

ytool.exe            el programa (precomp, decode, extract, erase, execute, find, replace, generate)
                     van dentro: plzo (LZO 2.10 reescrito, MIT: -mlzo1x, -mlzo1c,
                     -mlzo2a), zlib 1.4 (-mzlib, -mpng), lz4 1.12.0, 1.11.1,
                     1.10.0 y 1.7.5 (-mlz4*, -munity), libdeflate 1.27 (-mlibdeflate),
                     lzlib 1.16 (-mlzip), zstd 1.6.0
                     (-mzstd), fast-lzma2 1.2.1 (compresion final, -l#), FLAC (-mflac),
                     WavPack (-mwavpack), PJA 0.9.27 (JPEG, JPEG-LS, JPEG 2000: -mpja),
                     y las DLL de preflate (-mpreflate, -mpng), brunsli (-mbrunsli),
                     zpaq-std 2.28.0 sin bzip3 (compresion final -zsp), POA 0.8.3
                     (-mfsb: bancos de sonido de FMOD con Vorbis, ADPCM o PCM;
                     -mpoa: archivos .flac y Ogg), PPA 0.9.5
                     (-mppa: PNG, APNG, MNG y JNG) y PMPA 0.9.6 (-mpmpa: MP3, MP2
                     y MP1), comprimidas:
                     al usarlas las escribe en un temporal que borra al salir
ytool-gui.exe        una ventana para ytool: empaquetar, desempaquetar, analizar y las
                     herramientas; en inglés, español, portugués o ruso
zpaqstd-*.txt        las licencias de zpaq-std, que va dentro de ytool.exe
LICENSE              la licencia de ytool (MIT)
THIRD_PARTY.md       lo que lleva de otros, con su autor y su licencia
LICENSES.txt         los textos de esas licencias
poa-LICENSES.txt     las licencias de POA, que va dentro de ytool.exe
ppa-LICENSES.txt     las licencias de PPA, que va dentro de ytool.exe
pmpa-LICENSES.txt    las licencias de PMPA, que va dentro de ytool.exe

Sin una DLL, su codec no hace nada: guarda los streams tal cual, sin error.
Las DLL solo importan DLL del sistema (KERNEL32, msvcrt, y user32/oleaut32 en pja.dll, poa.dll, ppa.dll y pmpa.dll).

El paquete ytool-windows-*-plugins es el mismo ytool con FLAC, WavPack, PJA, preflate,
brunsli, zpaq-std, POA, PPA y PMPA aparte, como libFLAC_dynamic.dll, wavpackdll.dll, pja.dll,
preflate_dll.dll, brunsli.dll, zpaqstd.dll (la normal, con bzip3), poa.dll, ppa.dll y pmpa.dll junto a ytool.exe. Los dos leen y escriben los
mismos .ytp.

x86 y x64 escriben los mismos bytes (con -t1): un .ytp hecho en una se decodifica en la otra.

Con varios hilos (-t, por defecto la mitad de los nucleos) dos .ytp del mismo archivo
pueden diferir en unos bytes: un stream zlib chico que varios niveles reconstruyen igual
guarda el que se probo primero. Los dos se decodifican al mismo original. Para un .ytp
identico byte a byte en cada corrida, usa -t1.

srep NO viene incluido (SREP 3.93a es "All rights reserved"). -dd1..-dd5 lo usan si
pones srep.exe junto a ytool.exe (builds: https://github.com/YadeWira/srep-builds),
o su libreria srep.dll (3.97+), que se usa antes que el programa; sin ninguno, ytool avisa y usa la dedup en memoria (-dd). -ddo usa OSREP 1.3.2 (MIT), que va dentro de ytool: no hace falta el programa osrep.
Oodle tampoco: es propietario; si tienes oo2core/oo2ext, ponla junto a ytool.exe.

Uso (todas las opciones: ytool.exe help precomp):
  ytool.exe precomp -mzlib+zstd+pja entrada salida.ytp
  ytool.exe decode salida.ytp restaurado
