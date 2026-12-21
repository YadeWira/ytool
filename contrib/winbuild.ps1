# Compila ytool en Windows (FPC/Lazarus win64). Correr desde la raiz del repo
# (fuente ya presente en C:\...\ytool) via PowerShell 7:
#   pwsh -NoProfile -File contrib\winbuild.ps1
# Ajustar $fpc si la instalacion de Lazarus/FPC esta en otra ruta.
#
# Sale con codigo != 0 si la compilacion falla o si no produjo un binario
# nuevo. Esto no es ceremonia: una version anterior de este script imprimia
# "EXIT=$LASTEXITCODE" como expresion suelta y salia 0 pase lo que pase, sin
# borrar el binario previo -- asi que una compilacion fallida dejaba el .exe
# de la semana pasada en su lugar y el script informaba exito. Ese binario
# viejo llego a un release publicado.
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
$fpc = "C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe"

if (-not (Test-Path $fpc)) { Write-Error "no existe el compilador: $fpc"; exit 1 }
if (-not (Test-Path .\ytool.dpr)) { Write-Error "correr desde la raiz del repo (no se ve ytool.dpr)"; exit 1 }

# Borrar AMBAS salidas primero. Sin esto no hay forma de distinguir "compilo"
# de "quedo lo de antes", y ademas evita que el rename de mas abajo tenga que
# elegir entre dos archivos.
# PJA dentro (0.9.9g, salvo -Plugins): sus unidades con sus propias opciones
# (-O3 -dPJA_FAST), con el FPC de aca (un .ppu va atado a su RTL). Sus
# objetos C y sus fuentes los deja contrib/build-pja.sh win64.x64 c (desde Linux,
# con mingw); ver ese script.
if (-not $Plugins) {
  $pjaSrc = "contrib\.csrc\pja-src\pas"
  $pjaOut = "contrib\pja\out\x86_64-win64"
  if (-not (Test-Path "$pjaOut\c\pjav7c.o") -or -not (Test-Path "$pjaSrc\pjapack.pas")) {
    Write-Error "faltan PJA (fuentes u objetos C): contrib/build-pja.sh win64.x64 c en Linux"; exit 1
  }
  # the C objects must be of the PJA whose units are compiled here
  $pjaRef = [regex]::Match((Get-Content -Raw contrib\build-pja.sh), 'PJA_REF="([0-9a-f]{40})"').Groups[1].Value
  $objRef = if (Test-Path "$pjaOut\c.ref") { (Get-Content -Raw "$pjaOut\c.ref").Trim() } else { "" }
  if (-not $pjaRef -or $objRef -ne $pjaRef) {
    Write-Error "los objetos C de PJA son de otra version ('$objRef', no '$pjaRef'): contrib/build-pja.sh win64.x64 c en Linux"; exit 1
  }
  New-Item -ItemType Directory -Force "$pjaOut\u" | Out-Null
  & $fpc -O3 -dPJA_FAST "-Fu$pjaSrc" "-Fi$pjaSrc" "-Fo$pjaOut\c" "-FU$pjaOut\u" contrib\pja\PjaBuiltin.pas *> "$pjaOut\fpc.log"
  if ($LASTEXITCODE -ne 0) { Get-Content "$pjaOut\fpc.log" | Select-String "Error|Fatal"; Write-Error "PJA no compilo"; exit 1 }
}

Remove-Item .\ytool, .\ytool.exe -ErrorAction SilentlyContinue

& $fpc -Mdelphi -Sg -O2 $fu @variant -Fucompat -Fucommon -Fuprecompressor -Fuio `
  -Fuimports -Fusources -Fucontrib\mORMot -Fucontrib\LZ4Delphi -Fucontrib\ZSTD4Delphi `
  -Fucontrib\XXHASH4Delphi -Fucontrib\ParseExpression -Fucontrib\LZMADelphi -Fucontrib\StaticLibs -Fucontrib\osrep -Fucontrib\plzo -Fucontrib\WinLibcShim `
  '-Fucontrib\pja\out\$FPCTARGET\u' '-Focontrib\pja\out\$FPCTARGET\c' `
  -oytool.exe ytool.dpr
if ($LASTEXITCODE -ne 0) { Write-Error "fpc fallo con codigo $LASTEXITCODE"; exit $LASTEXITCODE }

# FPC en Windows a veces ignora la extension del -o y deja el binario sin ella.
# El rename va condicionado a que ytool.exe NO exista: sin esa guarda, un
# archivo llamado "ytool" que no sea nuestra salida (por ejemplo el binario
# ELF de Linux, que se llama igual y viaja si el arbol se copia por scp)
# pisaria el .exe recien compilado.
if ((Test-Path .\ytool) -and (-not (Test-Path .\ytool.exe))) {
  Rename-Item .\ytool .\ytool.exe
}

if (-not (Test-Path .\ytool.exe)) { Write-Error "la compilacion no produjo ytool.exe"; exit 1 }

# El binario tiene que ser mas nuevo que la fuente. Atrapa el caso exacto que
# se nos escapo: compilador que "termina bien" pero deja el .exe de antes.
$exe = Get-Item .\ytool.exe
$src = Get-Item .\ytool.dpr
if ($exe.LastWriteTime -lt $src.LastWriteTime) {
  Write-Error "ytool.exe ($($exe.LastWriteTime)) es mas viejo que ytool.dpr ($($src.LastWriteTime)) -- binario rancio"
  exit 1
}

Write-Output "OK -> ytool.exe  $($exe.Length) bytes  $($exe.LastWriteTime)"
