# Junta MulticarnesSetup.exe y una base en un solo instalador. Usa el NSIS que ya bajó Tauri.
param([Parameter(Mandatory)] $Base, [Parameter(Mandatory)] $Salida)
$ErrorActionPreference = 'Stop'
$makensis = Get-Item "$env:LOCALAPPDATA\tauri\NSIS*\makensis.exe" | Select-Object -First 1
if (-not $makensis) { throw "no se encontró makensis en $env:LOCALAPPDATA\tauri" }
$raiz = Resolve-Path "$PSScriptRoot\..\.."
& $makensis -V2 -INPUTCHARSET UTF8 "-DSETUP=$raiz\MulticarnesSetup.exe" "-DBASE=$Base" "-DSALIDA=$Salida" "$PSScriptRoot\instalador_cliente.nsi"
if ($LASTEXITCODE -ne 0) { throw "makensis falló ($LASTEXITCODE)" }
