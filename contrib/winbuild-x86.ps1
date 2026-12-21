# Compila ytool en Windows para i386-win32 (32-bit, Win7 SP1 x86 target).
# Correr desde la raiz del repo via PowerShell 7:
#   pwsh -NoProfile -File contrib\winbuild-x86.ps1
#
# Requiere un FPC 3.2.2 nativo i386-win32 aparte del win64 de Lazarus (no
# existe un paquete "cross" oficial en la direccion win64->win32 para esta
# version): instalar el standalone fpc-3.2.2.i386-win32.exe de sourceforge
# en una ruta separada (ej. C:\fpc-win32), independiente de C:\lazarus\fpc.
# Ajustar $fpc si quedo en otro lado.
#
# -dABSOLUTEPASCAL: evita que contrib/mORMot/SynCrypto.pas intente linkear
# static\i386-win32\sha512-x86.o (el unico .obj disponible es un objeto
# Delphi/OMF legado, incompatible con el linker de FPC -- "Illegal COFF
# Magic"); con este define, SynCrypto usa su fallback SHA512 puro Pascal.
#
# contrib\WinLibcShim provee memset/memcpy/malloc/etc y los helpers de
# aritmetica de 64-bit (__udivdi3 etc) que el RTL de FPC no trae en i386 pero
# que los objetos C de zstd/xxhash/lz4 llaman internamente -- ver los
# comentarios de ese unit y de build-native-windows-x86.sh para el detalle.
#
# Sale con codigo != 0 si la compilacion falla o si no produjo un binario
# nuevo -- ver winbuild.ps1 para por que eso importa (un binario rancio de
# este mismo mecanismo llego a un release publicado).
# -Plugins: la variante con plugins (-dYTOOL_PLUGINS, paquetes *-plugins):
# FLAC y WavPack (y luego las de C++) se cargan como DLL al lado en vez de ir
# dentro. Unidades en otra carpeta: FPC no recompila una unidad porque cambie
# un define, y las dos variantes se mezclarian.
param([switch]$Plugins)
$ErrorActionPreference = "Stop"
$variant = @()
$fu = "-FU.fpcout"
if ($Plugins) { $variant = @("-dYTOOL_PLUGINS"); $fu = "-FU.fpcout-plugins" }
# FPC no crea la carpeta de unidades
New-Item -ItemType Directory -Force $fu.Substring(3) | Out-Null
$fpc = "C:\fpc-win32\bin\i386-win32\fpc.exe"

if (-not (Test-Path $fpc)) { Write-Error "no existe el compilador: $fpc"; exit 1 }
if (-not (Test-Path .\ytool.dpr)) { Write-Error "correr desde la raiz del repo (no se ve ytool.dpr)"; exit 1 }

# PJA dentro (0.9.9g, salvo -Plugins): sus unidades con sus propias opciones
# (-O3 -dPJA_FAST), con el FPC de aca (un .ppu va atado a su RTL). Sus
# objetos C y sus fuentes los deja contrib/build-pja.sh win32.x86 c (desde Linux,
# con mingw); ver ese script.
if (-not $Plugins) {
  $pjaSrc = "contrib\.csrc\pja-src\pas"
  $pjaOut = "contrib\pja\out\i386-win32"
  if (-not (Test-Path "$pjaOut\c\pjav7c.o") -or -not (Test-Path "$pjaSrc\pjapack.pas")) {
    Write-Error "faltan PJA (fuentes u objetos C): contrib/build-pja.sh win32.x86 c en Linux"; exit 1
  }
  # the C objects must be of the PJA whose units are compiled here
  $pjaRef = [regex]::Match((Get-Content -Raw contrib\build-pja.sh), 'PJA_REF="([0-9a-f]{40})"').Groups[1].Value
  $objRef = if (Test-Path "$pjaOut\c.ref") { (Get-Content -Raw "$pjaOut\c.ref").Trim() } else { "" }
  if (-not $pjaRef -or $objRef -ne $pjaRef) {
    Write-Error "los objetos C de PJA son de otra version ('$objRef', no '$pjaRef'): contrib/build-pja.sh win32.x86 c en Linux"; exit 1
  }
  New-Item -ItemType Directory -Force "$pjaOut\u" | Out-Null
  & $fpc -O3 -dPJA_FAST "-Fu$pjaSrc" "-Fi$pjaSrc" "-Fo$pjaOut\c" "-FU$pjaOut\u" contrib\pja\PjaBuiltin.pas *> "$pjaOut\fpc.log"
  if ($LASTEXITCODE -ne 0) { Get-Content "$pjaOut\fpc.log" | Select-String "Error|Fatal"; Write-Error "PJA no compilo"; exit 1 }
}

Remove-Item .\ytool-x86, .\ytool-x86.exe -ErrorAction SilentlyContinue

& $fpc -Mdelphi -Sg -O2 -dABSOLUTEPASCAL $fu @variant -Fucompat -Fucommon -Fuprecompressor -Fuio `
  -Fuimports -Fusources -Fucontrib\mORMot -Fucontrib\LZ4Delphi -Fucontrib\ZSTD4Delphi `
  -Fucontrib\XXHASH4Delphi -Fucontrib\ParseExpression -Fucontrib\LZMADelphi -Fucontrib\StaticLibs -Fucontrib\osrep -Fucontrib\plzo -Fucontrib\WinLibcShim `
  '-Fucontrib\pja\out\$FPCTARGET\u' '-Focontrib\pja\out\$FPCTARGET\c' `
  -oytool-x86.exe ytool.dpr
if ($LASTEXITCODE -ne 0) { Write-Error "fpc fallo con codigo $LASTEXITCODE"; exit $LASTEXITCODE }

# FPC en Windows a veces ignora la extension del -o y deja el binario sin ella.
if ((Test-Path .\ytool-x86) -and (-not (Test-Path .\ytool-x86.exe))) {
  Rename-Item .\ytool-x86 .\ytool-x86.exe
}

if (-not (Test-Path .\ytool-x86.exe)) { Write-Error "la compilacion no produjo ytool-x86.exe"; exit 1 }

$exe = Get-Item .\ytool-x86.exe
$src = Get-Item .\ytool.dpr
if ($exe.LastWriteTime -lt $src.LastWriteTime) {
  Write-Error "ytool-x86.exe ($($exe.LastWriteTime)) es mas viejo que ytool.dpr ($($src.LastWriteTime)) -- binario rancio"
  exit 1
}

Write-Output "OK -> ytool-x86.exe  $($exe.Length) bytes  $($exe.LastWriteTime)"
