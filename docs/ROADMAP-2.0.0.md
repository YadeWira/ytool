# ytool 2.0.0: nota de planificación

> **2026-12-20 (Wira): todo lo planeado para la 1.0.0 pasa a la 2.0.0.** Las decisiones de abajo
> que decían "1.0.0" ya dicen 2.0.0 (y "1.1", 2.1).

Borrador del 2026-11-27, escrito sobre la 0.9.9e. Es una propuesta para que Wira decida qué entra;
nada de esto está comprometido todavía. Las prioridades marcadas como suyas vienen de lo que él pidió.

**Decidido por Wira (2026-11-27): la 2.0.0 es el congelamiento del formato.** Lo que tenga que cambiar
el `.ytp` (zpaq-std, la variante de biblioteca por stream) entra antes de 2.0.0 o espera a un formato
nuevo; las features que no tocan el formato pueden seguir en 2.x.

Entran también, por pedido de Wira: **trabajar con carpetas y con varios archivos** (punto 2), **descomprimir solo con el
binario** (punto 3), un **formato nuevo que sigue leyendo los `.ytp` de 0.9.9x** (punto 4) y
**mejorar el formato de los plugins** (punto 5).

## Qué significaría "2.0.0"

La serie 0.9.9x fue de recreación (xtool 0.7.9 → 0.9.9 en abierto) y luego de corrección. Una 2.0.0
debería prometer estabilidad, no solo sumar features:

- **Formato congelado.** Todo `.ytp` hecho con 2.0.0 decodifica con cualquier 2.x. Hoy el contenedor
  es XTP2 (desde 0.9.9b) y los números de codec no se mueven (los nuevos se agregan al final), pero
  no hay una prueba que lo garantice: faltan archivos de referencia por versión (ver más abajo).
- **Línea de comandos estable.** Comandos y opciones documentados que no cambian de significado en 2.x.
  La 0.9.9e ya rechaza comandos y archivos inexistentes y avisa de opciones desconocidas.
- **Plataformas declaradas y probadas:** Linux x86/x64 y Windows x86/x64 (Windows 7 o posterior).
- **Datos dañados siempre fallan** con un mensaje (fuzzing del decodificador desde 0.9.9d).

## Candidatos a entrar

### 1. zpaq-std como compresor final (prioridad de Wira)

Es la razón por la que se pospusieron los plugins de juegos. ytool usaría zpaq-std como etapa final
sobre el flujo ya precomprimido, como hoy `-l#` (fast-lzma2) o `-e` (programa externo).

- **Formato:** un valor nuevo del byte `Compressed` del `.ytp`, que hoy vale 0 (nada), 1 (fast-lzma2)
  o 2 (`-e`).
- **Biblioteca:** la prepara el agente zpaq-std, con
  `zpaqstd_run(argc, argv, in, out, err)` y `zpaqstd_version()`, cdecl. Se enchufa con
  `TProcessStream.RegisterInProcess`, igual que libsrep.
- **Requisitos que le pasé:** flujo ZPAQ estándar, secuencial (sin seek), bit-exacto y determinista;
  runtime estático en Windows; probado con muchas llamadas en un mismo proceso bajo LSan.
- **Estado (2026-11-27):** hay un prototipo para Linux x64 en
  `/mnt/IA_LAB/agentes/ZPAQ-STD/int/lib219/`, todavía no estable. Faltan Windows x64/x86, Linux x86,
  los `-ma` y el decode multihilo.
- **Por decidir:** nombre de la opción (`-z#`, `-mz`…), si se distribuye la biblioteca en los
  paquetes, y si reemplaza a fast-lzma2 por defecto o queda como alternativa.

### 2. Trabajar con carpetas y con varios archivos (pedido de Wira, 2026-11-27)

Hoy ytool se usa con archivos. Por debajo ya existe algo heredado de xtool: `precomp` acepta una carpeta
(`TDirInputStream`) y `decode` a una carpeta existente la reconstruye (`TDirOutputStream`). Probado en
Linux: una carpeta con subcarpetas vuelve idéntica (`diff -r`). Pero no está a la altura de una 2.0.0:

- **Formato mínimo y sin marca.** Por archivo: longitud del nombre (Integer), nombre relativo, tamaño
  (Int64) y datos, todo dentro del flujo que se precomprime. Nada dice que el `.ytp` contiene una
  carpeta: `decode` a una ruta que no existe escribe **un solo archivo** con todo concatenado, sin aviso.
- **Separador del sistema en los nombres.** Una carpeta comprimida en Windows guarda `sub\b.bin`; en
  Linux eso sería un nombre de archivo con barra invertida, no una subcarpeta. Y la codificación de
  los nombres (UTF-8 o ANSI) no está definida: los nombres no ASCII no son portables.
- **Se pierde:** las carpetas vacías, las fechas de modificación y los permisos o atributos.
  Una carpeta de entrada vacía da "No file name specified".
- **Windows:** sin probar (Wira lo ve como "solo archivos").

Hecho desde entonces: 0.9.9f acepta `\` y `/` en los nombres y rechaza rutas absolutas o con `..`
(`SafeRelativeName`, con prueba en la suite); 0.9.9i marca el `.ytp` de carpeta en la cabecera
(recurso `ytool:folder`), `decode` crea la carpeta de salida, un `.ytp` de un archivo guarda su nombre
(`ytool:name`) para escribirlo dentro de una carpeta existente, y el progreso cuenta el total de la carpeta.

Lo que falta, y como viaja dentro del `.ytp` **hay que hacerlo antes de congelar**:

- nombres en UTF-8 definidos (hoy, lo que dé el sistema; los no ASCII no son portables);
- entradas para carpetas vacías (hecho en 0.9.9k);
- fecha de modificación y atributos básicos.

**Fechas y atributos (Wira, 2026-12-10: va en 2.0.0, no en una 0.9.9x).** Plan acordado:
- Por defecto se guarda la fecha de modificación de cada archivo y carpeta (también las vacías), en UTC
  con 100 ns de precisión, igual entre Linux y Windows. Decode la restaura; la de cada carpeta al
  final, porque escribir sus archivos la cambia. Un `.ytp` de un archivo suelto la guarda en la
  cabecera junto a `ytool:name`.
- **También los atributos** (Wira, 2026-12-10): permisos de Linux (el `+x`, la escritura) y solo
  lectura/oculto de Windows, en el mismo cambio de formato. Entre sistemas se aplica solo lo que
  tiene sentido (solo lectura de Windows = sin permiso de escritura en Linux, y al revés).
- Una opción para no guardar ni fechas ni atributos: `-nometa` (ninguna opción empieza hoy por `-n`).
  Con ella el `.ytp` queda como el de 0.9.9i-l.
- Compatibilidad: los `.ytp` viejos se leen igual. Un 0.9.9x no puede leer una carpeta con fechas:
  el flujo nuevo empieza con un valor que 0.9.9f-l rechazan al primer dato ("damaged?"), nunca
  archivos con bytes equivocados.

**Multi-archivo (pedido de Wira, 2026-11-27):** `precomp` acepta varias entradas, archivos y carpetas
mezclados (`ytool precomp a.bin b.iso carpeta/ salida.ytp`, y comodines `*.pak`), en un solo `.ytp`.
Hoy solo acepta una entrada. Va con el mismo formato de entradas que las carpetas: cada archivo con su
nombre relativo, tamaño, fecha y atributos. Consecuencias:
- `decode` a una carpeta reconstruye todos; hace falta decidir qué nombre relativo lleva cada entrada
  cuando vienen de rutas distintas (la base común, o solo el nombre si están sueltas).
- **Listar y extraer uno solo** (`ytool list salida.ytp`, `ytool decode salida.ytp destino nombre`): con
  varios archivos se vuelve necesario. Extraer uno sin decodificar todo exige saber dónde empieza cada
  uno dentro del flujo; si los datos van comprimidos al final (`-l#`, zpaq-std), puede requerir
  descomprimir desde el principio. Hay que decidir si eso basta o si el formato guarda un índice.
- El deduplicador (`-dd`, OSREP) gana más con varios archivos juntos: los repetidos entre archivos se
  guardan una vez.

### 3. Descomprimir solo con el binario, sin plugins ni bibliotecas (pedido de Wira, 2026-11-27)

Al estilo de zpaq: un solo ejecutable que restaura cualquier `.ytp` sin nada al lado. Hoy no es así:
restaurar un stream es **volver a comprimirlo** con la misma biblioteca que lo produjo, así que
`decode` carga en tiempo de ejecución una biblioteca por codec:

| Codec | Biblioteca que carga hoy (Linux / Windows) |
|---|---|
| zlib | `libz.so.1` **del sistema** / `zlib1.dll` |
| libdeflate, lzip | `libdeflate`, `liblz` / `lzlib.dll` |
| preflate (`-mpreflate`, `-mpng`) | `libpreflate` / `preflate_dll.dll` (C++) |
| lz4, zstd, lzo | `liblz4`, `libzstd`, `liblzo2` (zstd y lz4 van dentro desde 0.9.9g/0.9.9f; LZO es plzo, dentro, desde 0.9.9g) |
| pja, brunsli (JPEG) | `libpja` (dentro desde 0.9.9g; aparte en `-plugins`), `libbrunsli` (C++) |
| FLAC, WavPack | `libFLAC`, `libwavpack` (dentro desde 0.9.9g; aparte en los paquetes `-plugins`) |
| `-l#` (fast-lzma2) | `libfast-lzma2` (dentro desde 0.9.9g) |
| `-ddo`, `-dd1`..`-dd5` | los programas `osrep` / `srep` (o `libsrep`) |

**Por qué importa además de la comodidad.** En Linux, zlib es la del sistema. Una distribución con
otra zlib (zlib-ng en modo compatible, por ejemplo) puede escribir otros bytes y dejar streams sin
restaurar. Compilar las bibliotecas **dentro** del binario fija sus versiones y quita ese riesgo.

**Cómo:**
- Enlazar estáticamente las bibliotecas de C (zlib, libdeflate, lzlib, lz4, zstd, lzo, FLAC, WavPack,
  fast-lzma2) como objetos o `.a`, compiladas desde las mismas fuentes fijadas en
  `contrib/pin-repo.sh`. Ya se hace con partes de lz4, zstd y LZMA.
- Las de C++ (preflate, pja, brunsli) necesitan libstdc++ estática dentro de un programa FPC: viable en
  Linux; en Windows (mingw + FPC: excepciones, TLS) hay que probarlo. Si no resulta, quedan como
  plugin con el resto adentro.
- Revisar que todas las licencias permitan distribuirlas dentro de un mismo binario.
- Los plugins externos siguen sirviendo para codecs nuevos o de terceros.

**Avance en 0.9.9f:** ya van dentro del binario, en las cuatro plataformas, con los mismos bytes que
las bibliotecas que reemplazan: **zlib** 1.4 (deflate e inflate; ytool ya no depende de la libz del
sistema ni de `zlib1.dll`), **lz4** 1.11.1 (con el parche de 32 bits del modo rápido), **libdeflate** 1.27
y **lzlib** 1.16, y **OSREP** 0.0.19 (`-ddo` corre dentro del proceso, con la unidad que publicó su
agente). LZO, FLAC y WavPack van fijados y en el paquete también en Linux (ya no las del sistema).
**LZO no puede ir adentro**: es GPL-2.0 y ytool es MIT, y además van compilados adentro componentes sin
licencia compatible con la GPL. **Wira está haciendo plzo (2026-11-27) para reemplazar a LZO**
(agente `plzo` en aim): si reproduce bit a bit la salida de LZO 2.10 y su licencia es compatible con
MIT, va dentro del binario y LZO sale. Además, `decode` avisa al empezar si falta la biblioteca de un codec que el archivo
nombra, y el error dice cuál. Lecciones para el resto: en Windows, FPC no enlaza bien objetos de mingw
unidos con `ld -r` (van uno por uno), x64 necesita `-mcmodel=small`, y los externos sin tipo necesitan
`cdecl` para el guion bajo de i386-win32.

**Avance en 0.9.9g:** **zstd** 1.6.0 (`-mzstd`) y **fast-lzma2** 1.2.0 (`-l#`) van dentro, con los
mismos bytes que `libzstd`/`libfast-lzma2` de 0.9.9e (también frames de zstd con hilos y `-l` con
`-t4`), en las cuatro plataformas; Windows 10 y 7 verificados. Cada una con sus símbolos renombrados
(`z16_`, `yfl2_`) para no chocar con el zstd 1.5.2 y el xxHash internos. Sus hilos de Windows pasan
por `contrib/WinLibcShim/WinThreadImports.pas` (los `__imp_*` de kernel32 y `_beginthreadex` sobre
`BeginThread` de FPC). Esto destapó un bug de 0.9.9a-f: **sin `libfast-lzma2` al lado, ningún `.ytp`
hecho con `-l` decodificaba** (access violation; casi todos usan `-l`); ahora no hace falta, y la suite
prueba ytool solo en una carpeta vacía. Y un codec cuya biblioteca falta da el error que la nombra en
vez de un access violation (preflate lo daba).

También en 0.9.9g: **FLAC y WavPack** van dentro, con los mismos bytes que las bibliotecas de 0.9.9f
en las cuatro plataformas (Windows 10 y 7 verificados). En Windows eso exigía la misma matemática que
usan sus DLL (exp, log, pow, lround de mingw, que van compilados dentro de la DLL, no importados de
msvcrt): `contrib/mingw-closure.py` toma de las bibliotecas de mingw exactamente los objetos que su
linker habría agregado y genera, para las funciones de msvcrt.dll/kernel32.dll, los punteros `__imp_`
y los thunks que el linker de FPC no arma (`contrib/WinLibcShim/WinCrtImports.pas`). Lecciones: el
`strtod`/`vsnprintf` de mingw (gdtoa) trae secciones `.refptr` que el linker de FPC descarta (internal
error 200603061), así que esos dos van a los de msvcrt; y en i386 el código SSE de FLAC necesita la pila
alineada a 16 y los hilos de FPC no la garantizan: `-mincoming-stack-boundary=2` (no `-mstackrealign`,
que no hizo nada).

**Dos variantes por plataforma** (pedido de Wira, 2026-11-27, como zpaq-std): `ytool-<os>-<arch>` con
todo lo posible dentro, y `ytool-<os>-<arch>-plugins` (`-dYTOOL_PLUGINS`) que carga FLAC y WavPack (y
luego las de C++) de su biblioteca. Los códecs chicos (zlib, lz4, zstd, libdeflate, lzlib, fast-lzma2,
OSREP) van dentro en las dos. Mismos `.ytp`.

**PJA** 0.9.15 también va dentro (0.9.9g): es FreePascal como ytool, así que no se enlaza la librería
sino sus unidades y objetos C, compilados con sus propias opciones (`contrib/build-pja.sh`; en Windows
las unidades las compila `winbuild*.ps1` con su FPC). Mismos bytes que el `libpja` publicado en Linux y
Windows, x64 y x86 (25 de 25 imágenes). Coordinado con el agente `pja`: su 0.9.15 trae
`pas/pjaembed.pas` con esas funciones, hecho para esto, y ytool la usa (mismos bytes que 0.9.14).

**preflate y brunsli** (C++) van también en la variante completa (0.9.9g), pero no enlazadas: su
runtime de C++ (libstdc++, excepciones, constructores globales) no se enlaza bien en un programa de FPC.
Van **dentro del binario como recurso**: la misma biblioteca de los paquetes `-plugins`, comprimida con
zstd (`contrib/build-embedded.sh`), que `common/EmbeddedLib.pas` carga de memoria la primera vez que un
stream la necesita (Linux: memfd, sin archivo; Windows: un temporal que borra al salir). Mismos bytes
que las bibliotecas de 0.9.9f (brunsli 25 de 25, preflate 14 de 14, Linux y Windows x64).

Con eso, la variante completa lleva todo salvo **LZO** (GPL), que espera a plzo.
**zstd y fast-lzma2 usan hilos propios** (zstd con `ZSTD_MULTITHREAD`, necesario para reproducir frames
que el CLI escribe con un worker): en Linux van sobre pthreads sin problema, pero en Windows sus hilos
nacerían fuera de FPC y pedirían memoria al heap de FPC por los shims de malloc; hace falta crear esos
hilos a través de FPC (`BeginThread`) con un `_beginthreadex` propio antes de enlazarlos. zstd se puede
amalgamar sin `dictBuilder` (`build/single_file_libs/combine.sh`): queda un solo objeto que solo pide
libc y pthreads; sus símbolos se renombran con `objcopy --redefine-syms` para no chocar con el 1.5.2.

**Lo que no puede ir adentro:**
- **srep** (`-dd1`..`-dd5`), por su licencia ("All rights reserved"). Un `.ytp` con `-dd1`..`-dd5`
  seguirá necesitando srep al lado. `-dd`, que es interno, no.

**OSREP se integra en ytool para 2.0.0 (decidido por Wira, 2026-11-27).** Hoy `osrep` 0.0.18 viaja en
los paquetes como programa aparte y ytool lo lanza por tuberías para `-ddo`. En 2.0.0 va dentro del
binario (licencia MIT), y `-ddo` deja de necesitar nada al lado. Camino: una biblioteca de omega-srep
con la forma de libsrep (`run(argc, argv, in, out, err)`), enlazada estáticamente; pedida a su agente
por aim el 2026-11-27. El formato de sus datos dentro del `.ytp` no cambia: los `.ytp` con `-ddo` de
0.9.9x siguen decodificando.
- **Oodle** (propietario), y **`-e`** (un programa externo, por definición).

**Toca el formato (antes de congelar):** conviene que el `.ytp` registre la versión de cada biblioteca
usada. Así `decode` puede decir antes de empezar "este archivo necesita srep" o "se hizo con zstd
1.5.2 y aquí hay otra", en vez de fallar a la mitad.

**A decidir:**
- si es el mismo `ytool` el que lleva todo adentro, o además un `ytool-dec` chico solo para
  descomprimir;
- cuánto puede crecer el ejecutable (unos MB más por las bibliotecas).

### 4. Formato nuevo, que sigue leyendo los `.ytp` de 0.9.9x (pedido de Wira, 2026-11-27)

La 2.0.0 escribe un **contenedor nuevo**, el que se congela, y sigue **leyendo y descomprimiendo**
los `.ytp` de ytool 0.9.9a–0.9.9e: XTP1 (0.9.9a) y XTP2 (0.9.9b en adelante). No incluye los `.pmp`
de xtool: sigue decidido no ser compatible con xtool.

**Por qué un formato nuevo y no seguir con XTP2:** los puntos 1, 2, 3, 5 y 7 necesitan campos que XTP2
no tiene. Es mejor reunirlos en un único cambio, revisado una vez, que en varios XTP sucesivos:
- el compresor final zpaq-std (un valor nuevo del byte `Compressed`);
- una carpeta como entrada: marca, nombres UTF-8 con `/`, carpetas vacías, fechas y atributos;
- la versión de cada biblioteca usada;
- si entra, la variante de biblioteca por stream;
- una versión de formato explícita en la cabecera, para que un ytool viejo ante un archivo nuevo
  pueda decir "hace falta ytool 2.x" en vez de "Unrecognized .ytp format".

El diseño se escribe antes de implementarlo, en `Precomp-File-Format` de la wiki. Así se revisa como
especificación y no solo como código.

**Leer los 0.9.9x no es solo leer su contenedor.** Restaurar un stream de 0.9.9x exige **las mismas
versiones de biblioteca** que lo produjeron. Si la 2.0.0 sube una biblioteca (por ejemplo zstd 1.5.2 →
1.5.7, o lz4), los `.ytp` viejos con esos streams dejan de restaurarse. Por eso, o la 2.0.0 conserva
las versiones de 0.9.9x, o lleva las dos (vieja para leer, nueva para escribir), que es exactamente el
punto 7. Esto también decide qué versiones se enlazan dentro del binario (punto 3).

**Cómo se garantiza:**
- **Archivos de referencia** en `tests/golden/`: un `.ytp` por codec y por modo (`-dd`, `-l#`, varios
  bloques), hechos con los binarios **publicados** de 0.9.9a, 0.9.9b, 0.9.9c, 0.9.9d y 0.9.9e (bajados de
  las releases de GitHub, no recompilados), con el original de cada uno. La suite los decodifica en
  cada build, en Linux y en Windows, x64 y x86. srep-builds ya lo hace con sus archivos.
- Lo mismo para el formato 2.0.0 en cuanto exista: desde ahí, cada 2.x tiene que decodificar los
  archivos de la 2.0.0.
- El fuzz del decodificador también para los contenedores viejos.

**Lo que ya no restaura en 0.9.9x tampoco lo hará en 2.0.0:** streams packJPG, packPNG y packMP3 de
pre-releases anteriores a 0.9.9a (sus codecs se quitaron), y lo listado en Known Issues ("0.9.9a library
baseline"). Habrá que dejarlo explícito en las notas de la 2.0.0.

### 5. Mejorar el formato de los plugins (acordado con Wira, 2026-11-27)

Hoy hay cuatro tipos, heredados de xtool y sin especificar:
- **de biblioteca**: una DLL/`.so` con la API binaria de xtool, sin documentar ni versionar;
- **INI** de streams, en dos dialectos parecidos (`Stream1` en `PrecompINI.pas`, `StreamList1` en
  `PrecompINIEx.pas`);
- **EXE**: `Encode=`/`Decode=` con marcadores `<stdin>`/`<stdout>` (`PrecompEXE.pas`);
- bases **`.xtl`** de `generate`.

Problemas:
- el `.ytp` guarda solo el **nombre** del método: si el plugin cambia por debajo, el archivo deja de
  restaurarse sin aviso;
- los INI no tienen versión ni validación (una clave mal escrita se ignora);
- la API de biblioteca no tiene versión;
- no hay forma de comprobar si un plugin es reversible antes de usarlo.

Propuesta:
1. **Lo que toca el formato, obligatorio para 2.0.0:** el `.ytp` registra identidad y versión de cada
   plugin usado, quizá con un hash, y `decode` avisa antes de empezar si falta o no coincide. Es lo
   mismo que las versiones de biblioteca del punto 3.
2. **Un solo manifiesto documentado y versionado** que reemplace los dos dialectos INI y el EXE, con
   errores ante claves desconocidas. Los INI actuales se siguen leyendo.
3. **Una API de biblioteca en C, estable y versionada**, con un plugin de ejemplo mínimo.
4. **Un comando de prueba** (`ytool plugin-test <plugin> <muestra>`) que haga el ida y vuelta y diga
   si el plugin es reversible.

Hecho en 0.9.9t: plugins `.so` en Linux, `ytool plugin-test`, el kit `contrib/plugin-sdk`
(`ytool_plugin.h`, ejemplos de biblioteca, INI y programa) y avisos cuando un plugin no carga,
rechaza su `PrecompInit`, falla en Scan2/Process/Restore o le falta su programa. Quedan el
punto 1, el manifiesto único (2) y versionar la API (3).

El punto 1 entra en 2.0.0. Los puntos 2 a 4 pueden ir en 2.0.0 o en 2.1, pero **antes de los plugins
de juegos** (punto 6), que serían sus primeros usuarios.

### 6. Plugins de formatos de juegos (pospuestos por Wira)

Después de zpaq-std. Desde cero y en abierto (Unity, Unreal `.pak`, BSA/BA2, PSARC, Paradox…), con
especificaciones públicas y caja negra; nunca descompilando los DLL de XTool_2020_Archive. El material de
prueba son los repacks de Wira en `/mnt/OSR_D1`: solo lectura, se copian antes de usarse y no se
comparten. Puede quedar para una 2.1 si 2.0.0 se centra en estabilidad.

**Estado, según los juegos que Wira sube a `corpus/games`** (se actualiza con cada juego):

| Formato | Juegos que lo traen | Estado | Dónde |
|---|---|---|---|
| Zip con deflate (pegado al `.exe` o `.pk3`) | Balatro, Call of Duty (2003) | Hecho: `-mpreflate` ya lo rehace | ytool |
| UnityFS (bloques LZ4/LZ4HC) | TUNIC | Hecho en 0.9.9m: `-munity` (bloques LZMA sin cubrir) | ytool |
| Vorbis (FMOD `.bank`/FSB5, Ogg) | TUNIC (723 MB) | **Pendiente, a futuro.** Proyecto aparte, al estilo de packMP3: leer los símbolos de Vorbis y recomprimirlos. FSB5 quita la cabecera de tablas y hay que recuperarla de una lista conocida. Antes de empezar: medir cuánto gana y ver si se repite en otros juegos | Proyecto aparte |
| Texturas DXT (`.dds`) y TGA | Call of Duty (2003) | Pendiente, baja prioridad (separar bloques DXT: ~6 % sobre xz; TGA con JPEG XL sin pérdida: ~14 %) | Por decidir |
| MP3 | Call of Duty (2003) | Pendiente: el sucesor de packMP3 (punto 8) | Proyecto aparte (PMPA) |

### 7. Selección de variante de biblioteca

`-mzstd=zstd147` al estilo de xtool: varias versiones de lz4/zstd para reproducir streams de distintos
productores (lz4 1.9.4 y 1.10 escriben bytes distintos al mismo nivel). Hoy `-lz4`/`-zstd` repetibles
solo ordenan intentos. Exige un byte de variante por stream: hay que definirlo **antes** de congelar el
formato.

Primer paso en 0.9.9m: lz4 1.11 ya no reproduce el modo rápido de 1.7.5-1.10.0, así que ytool lleva también
el modo rápido de 1.10.0 y el lz4hc de 1.7.5 y los prueba después de 1.11.1; el bit 28 de la opción dice
cuál rehízo el stream (`lz4legacy`, `build_lz4_legacy` en `contrib/pin-repo.sh`).

### 8. Sucesores de packPNG y packMP3

PPA (PNG) y PMPA (MP3/MP2) entran cuando sean estables; sus números de codec están reservados.

### 9. Lo que falta de xtool 0.9.9

- `-cfg<codec>` con el significado de cada clave (hoy implementado lo que se pudo medir).
- El comando `brute` de 0.9.9 (semántica desconocida). Decidir si se investiga o se descarta.

### 10. Detalles pendientes ya identificados

- ~~**`-dd` reserva unos 1,7 GB**~~ Revisado en 0.9.9f: solo en una prueba en seco (sin archivo de salida)
  srep lee de stdin sin tamaño (25 GB supuestos); con salida, srep lee un archivo temporal y conoce su
  tamaño. Lo que ytool produce no tiene tamaño conocido de antemano, así que se deja como está.
- ~~**Wiki:** la sección "Windows x86 cannot decode some 64-bit `.ytp` files (lz4 fast mode)" de Known
  Issues quedó vieja: se arregló en 0.9.9b (commit aa32bd3).~~ Hecho en la wiki con la 0.9.9e.
- **CI:** el de Windows compila sin las DLL de plugins (los codecs pasan por 0 streams). Sumar las DLL
  y un fuzz corto, como en srep-builds.
- ~~**`.ytp` reproducible con varios hilos**~~ Hecho en 0.9.9j: zlib y libdeflate prueban los niveles
  en un orden fijo en los streams de hasta 4 KB (comprimidos o no), y el `.ytp` sale igual con `-t1` y
  `-t32` (core.jar, wonky.zip y texture.pak, 6 corridas cada uno). Antes cada hilo probaba primero el
  último nivel que le había servido, y un stream que varios niveles reconstruyen igual guardaba el
  primero que probó.
- **Rendimiento:** no hay benchmarks publicados (Known Issues). Publicar números de un corpus fijo
  antes de 2.0.0.

### 11. Solucionar los problemas de memoria (pedido de Wira, 2026-12-04)

**Sobre todo en 32 bits** (Wira). Ahí el espacio de direcciones es el límite: en Linux x86, unos 3 GB
con un kernel de 32 bits y casi 4 GB con uno de 64; en Windows x86, 4 GB sobre un Windows de 64 bits
(el exe ya es LARGE_ADDRESS_AWARE, `ytool.dpr`) y 2 GB sobre uno de 32 (winxp). Y no todo es
contiguo: el bloque libre más grande es mucho menor. Lo que se lo come:

- **Los chunks:** `(hilos + 1) × -c` en un solo bloque contiguo, que en 32 bits falla antes por
  fragmentación que por falta de memoria. 0.9.9g pone un presupuesto fijo de 1 GB
  (`X86_CHUNK_BUDGET`) y baja los hilos o da un error: es un parche. Reservar por chunk (bloques
  separados) y calcular el presupuesto con lo que el proceso tiene libre de verdad.
- **Lo que no cuenta ese presupuesto:** la caché de entrada, los buffers de cada códec por hilo
  (preflate, brunsli, PJA, zstd con niveles altos), las librerías embebidas descomprimidas en memoria
  (preflate, brunsli y zpaq-std, decenas de MB), la deduplicación y la etapa final (`-l#` con su
  diccionario, `-zsp#` con sus hilos).
- **`decode`:** tiene que poder restaurar en x86 lo que hizo x64 con un `-c` grande o muchos hilos.
  Medir el peor caso y, si no cabe, que lo diga antes de empezar y no a mitad.
- **Pruebas:** sumar a la suite x86 casos con `-c` grande, muchos hilos, `-l9`/`-zsp5` y `-dd`, en
  Linux x86, Windows 7 x86 sobre 64 bits y winxp (32 bits de verdad).
- ~~**Access violation intermitente en `decode`**~~ **Resuelto en 0.9.9j**: al empezar cada bloque, el
  hilo principal hacía `Perform` sobre tareas que `DecCallThreads` (desde la primera tarea) ya había
  puesto a correr; `Perform` borra el procedimiento y la tarea llamaba a nil. Reproducido 2 en 640 (x86,
  40 `decode` a la vez con carga); con el arreglo, 0 en 3.000. Historia:
- Visto 2026-12-04: `-mzlib -rxor` sobre
  `30_over_chunk_20m.bin` (20 MB, `.ytp` de 35 MB), `decode` sale con `EThreadException: Access
  violation` 2 veces en unas 100 corridas, solo con otros ytool comprimiendo a la vez. El mismo `.ytp`
  decodificado 360 veces (x86 de 0.9.9g, x86 nuevo y x64) nunca falló, así que el archivo está bien
  y es una carrera de `decode` x86 con la máquina cargada. Puede ser de la misma familia que el
  "`-mzlib -dd1` una vez en siete corridas" de Known Issues. Reproducir con
  `taskset`/carga artificial y mirar los hilos de decode.
  **También en x64** (2026-12-04, release 0.9.9h): la suite estricta de `package-release.sh` falló
  una vez con `ytool-plugins` x64 decodificando `tests/golden/0.9.9b/pja_j2k_l3.ytp`. Con 40-60
  `decode` en paralelo de ese archivo: 0.9.9h 2 fallos en 8.000, 0.9.9g 0 en 8.000. La diferencia no
  alcanza para decir que es regresión. No es solo de x86 ni solo de `-rxor`: es una carrera de `decode`
  bajo carga.

Lo general, que también vale para 64 bits; el primer paso es medirlo, porque hoy no hay ninguna medida
publicada:

- **Medir antes de cambiar:** pico de memoria (RSS) de `precomp` y `decode` por opción (`-c`, `-t`,
  `-l`/`-zsp`, `-dd`, `-lm1..3`) en x64 y x86, Linux y Windows, sobre un corpus fijo. Publicarlo junto a
  los benchmarks del punto 10.
- **Todo crece con hilos × `-c`:** cada hilo tiene un chunk, `(hilos + 1) × -c` en un solo bloque, y la
  caché de entrada se suma. Con el `-t` por defecto (50 % de los CPU) una máquina de muchos núcleos pide
  mucha RAM sin avisar. En 64 bits no se compara con la memoria disponible: falla al reservar o manda
  la máquina al swap. Opciones: un tope por defecto según la RAM libre, o reservar por chunk y no todo
  junto.
- **Deduplicación en memoria y `-dm`:** revisar cuánto crece la base con archivos grandes y que `-dm`
  la limite de verdad, en `precomp` y en `decode`.
- **Etapa final (`-l#`, `-zsp#`):** fast-lzma2 y zpaq-std reservan por su cuenta, con sus hilos, encima
  de lo de ytool. Contarlo en el total.
- **Errores de memoria:** los dos intentos de checksum del contenedor fallaron con access violations
  intermitentes (Known Issues). Sumar a la suite una corrida bajo ASan/LSan o valgrind (en Windows,
  Dr. Memory) para encontrar fugas y usos después de liberar.

Criterio: ytool no debe morir por memoria sin un mensaje claro, y lo que diga `-h` sobre memoria tiene
que coincidir con lo medido.

## Fuera de alcance (no entran)

- **Oodle:** propietario. El cargador sigue listo para quien aporte su propia biblioteca.
- **TAK, ogg/vorbis/opus, bink, wwise:** no existe un encoder abierto que reproduzca sus flujos.
- **gdeflate, jojpeg, reflate:** quitados a propósito (ver Known Issues).
- **Compatibilidad con los `.pmp` de xtool:** decidido que no (formato propio desde 0.9.9a).
- **GUI.**
- **Distribuir srep (programa o biblioteca):** "All rights reserved"; sigue aparte en srep-builds.

## Criterios para publicar 2.0.0

- [ ] Lo que Wira elija de "Candidatos" terminado y documentado.
- [ ] Formato nuevo congelado y especificado; archivos de referencia de 0.9.9a–e y de 2.0.0 en
      `tests/golden/`, decodificados en cada build y en las cuatro plataformas.
- [ ] Suite de regresión estricta en Linux x64 y x86, y smoke en Windows 10 y 7, x64 y x86.
- [ ] Fuzz del decodificador (10.000 casos) y del codificador sin hallazgos.
- [ ] Ayuda, README y wiki al día; ningún problema conocido abierto que pierda datos.

## Preguntas para Wira

1. ~~¿2.0.0 es "estable" o "con zpaq-std y plugins"?~~ Respondida: congelamiento del formato.
2. ¿zpaq-std reemplaza a fast-lzma2 como compresor por defecto o queda opcional?
3. ¿La selección de variante de biblioteca entra antes de congelar el formato o se descarta?
4. ¿Hay fecha objetivo?
