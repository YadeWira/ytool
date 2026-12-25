# Compila ytool-gui en Windows: ytool-gui.exe (x64) y ytool-gui-x86.exe (x86),
# con la LCL de Lazarus (C:\lazarus). Correr desde la raiz del repo:
#   pwsh -NoProfile -File contrib\winbuild-gui.ps1
# x86 usa el FPC i386 aparte (C:\fpc-win32, como winbuild-x86.ps1) con las
# unidades i386-win32 de la LCL que trae Lazarus.
$ErrorActionPreference = "Stop"
$L = "C:\lazarus"
$builds = @(
  @{ fpc = "$L\fpc\3.2.2\bin\x86_64-win64\fpc.exe"; t = "x86_64-win64"; out = "ytool-gui.exe" },
  @{ fpc = "C:\fpc-win32\bin\i386-win32\fpc.exe"; t = "i386-win32"; out = "ytool-gui-x86.exe" }
)
foreach ($b in $builds) {
  $fu = ".fpcout-gui-$($b.t)"
  New-Item -ItemType Directory -Force $fu | Out-Null
  $base = [IO.Path]::GetFileNameWithoutExtension($b.out)
  Remove-Item ".\$($b.out)", ".\$base" -ErrorAction SilentlyContinue
  & $b.fpc -Mobjfpc -Sh -O2 -WG "-Fu$L\lcl\units\$($b.t)" "-Fu$L\lcl\units\$($b.t)\win32" `
    "-Fu$L\components\lazutils\lib\$($b.t)" "-Fu$L\packager\units\$($b.t)" -dLCL -dLCLwin32 `
    -Fucompat "-FU$fu" "-o$((Get-Location).Path)\$($b.out)" gui\ytoolgui.lpr
  if ($LASTEXITCODE -ne 0) { Write-Error "fpc fallo ($($b.t))"; exit 1 }
  # -o absoluto: FPC toma uno relativo desde la carpeta del fuente (gui\).
  # FPC a veces deja el binario sin .exe
  if ((Test-Path ".\$base") -and -not (Test-Path ".\$($b.out)")) { Rename-Item ".\$base" $b.out }
  if (-not (Test-Path ".\$($b.out)")) { Write-Error "no se produjo $($b.out)"; exit 1 }
  "OK: $($b.out)"
}
