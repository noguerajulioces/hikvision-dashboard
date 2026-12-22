# PROTOTIPO: copia junto a cada extension nativa (y a ruby\bin) las DLL de MSYS2 que
# necesita. Sin esto psych.so no encuentra libyaml y Rails no arranca en una PC limpia.
$ErrorActionPreference = 'Stop'
$prefix = (& ruby -e "print RbConfig::CONFIG['prefix']").Replace('/', '\')
$ucrt = @("$prefix\msys64\ucrt64\bin", 'C:\msys64\ucrt64\bin') | Where-Object { Test-Path "$_\objdump.exe" } | Select-Object -First 1
if (-not $ucrt) { throw 'no se encontro msys64\ucrt64\bin\objdump.exe' }
function Dlls($f) { & "$ucrt\objdump.exe" -p $f | Select-String 'DLL Name: (.+)$' | ForEach-Object { $_.Matches[0].Groups[1].Value.Trim() } }
$copiadas = @{}
Get-ChildItem build\app\vendor\bundle -Recurse -Filter *.so | ForEach-Object {
  $so = $_; $cola = [System.Collections.Queue]::new(); $vistas = @{}
  $cola.Enqueue($so.FullName)
  while ($cola.Count) {
    foreach ($d in (Dlls $cola.Dequeue())) {
      if ($vistas[$d] -or $d -like '*-ruby*.dll' -or -not (Test-Path "$ucrt\$d")) { continue }
      $vistas[$d] = $true
      Copy-Item "$ucrt\$d" $so.DirectoryName -Force
      Copy-Item "$ucrt\$d" build\ruby\bin -Force
      $copiadas[$d] = $true; $cola.Enqueue("$ucrt\$d")
    }
  }
}
Write-Host "DLL copiadas: $($copiadas.Keys -join ', ')"
if (-not $copiadas['libyaml-0-2.dll']) { throw 'no se copio libyaml-0-2.dll' }

# Arranque real de Rails con un PATH de PC limpia (sin MSYS2 ni Ruby instalados).
$datos = Join-Path $env:RUNNER_TEMP 'arranque'; New-Item -ItemType Directory -Force $datos | Out-Null
$path = $env:PATH
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
$env:RAILS_ENV = 'production'; $env:MULTICARNES_DATA_DIR = $datos; $env:SECRET_KEY_BASE = 'solo-ci'; $env:BUNDLE_GEMFILE = "$PWD\build\app\Gemfile"
& "$PWD\build\ruby\bin\ruby.exe" -C build\app bin/rails db:prepare
$db = $LASTEXITCODE
& "$PWD\build\ruby\bin\ruby.exe" -C build\app bin/rails runner "Rails.application.eager_load!; puts %(arranque limpio OK usuarios=#{User.count})"
$run = $LASTEXITCODE
$env:PATH = $path
if ($db -or $run) { throw "Rails no arranca con el Ruby empaquetado (db=$db runner=$run)" }
Remove-Item build\app\tmp, build\app\log -Recurse -Force -ErrorAction SilentlyContinue
