# PROTOTIPO: instala en silencio y prueba arranque, PDF, cierre normal y cierre forzado.
$ErrorActionPreference = 'Stop'
$ev = "$PWD\evidencia"; New-Item -ItemType Directory -Force $ev | Out-Null
$datos = "$env:LOCALAPPDATA\MulticarnesDatos"; $log = "$datos\logs\shell.log"
function Fallar($m) { Copy-Item "$datos\logs\*" $ev -ErrorAction SilentlyContinue; throw $m }
function Esperar($texto, $seg) {
  for ($i = 0; $i -lt $seg; $i++) { if ((Test-Path $log) -and (Select-String -Path $log -SimpleMatch $texto -Quiet)) { return }; Start-Sleep 1 }
  if (Test-Path $log) { Get-Content $log | Write-Host }; Fallar "no aparecio '$texto' en $seg s"
}
function Rubies { @(Get-CimInstance Win32_Process -Filter "Name='ruby.exe' OR Name='wkhtmltopdf.exe'" | Where-Object { $_.ExecutablePath -like "$dir*" }) }

$setup = (Get-ChildItem src-tauri\target\release\bundle\nsis\*.exe | Select-Object -First 1).FullName
$t = Get-Date; Start-Process $setup -ArgumentList '/S' -Wait
$exe = (Get-ChildItem $env:LOCALAPPDATA -Recurse -Depth 3 -Filter multicarnes.exe -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
if (-not $exe) { Fallar 'no se instalo multicarnes.exe' }
$dir = Split-Path $exe
Write-Host "instalado en $dir ($([int]((Get-Date)-$t).TotalSeconds) s)"

# Como en la PC del cliente: sin Ruby ni MSYS2 en el PATH.
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
Write-Host '== 1. primer arranque, base nueva'
Start-Process $exe; Esperar 'listo' 180; Get-Content $log | Write-Host
Write-Host '== 2. cierre forzado: Windows debe matar a Ruby'
Stop-Process -Name multicarnes -Force; Start-Sleep 3
if ((Rubies).Count) { Fallar 'quedo Ruby vivo tras el cierre forzado' }

Write-Host '== 3. datos ficticios'
$env:PROTO_PW = [guid]::NewGuid().ToString()
$env:RAILS_ENV = 'production'; $env:MULTICARNES_DATA_DIR = "$datos\data"; $env:SECRET_KEY_BASE = Get-Content "$datos\data\secret_key_base"
& "$dir\ruby\bin\ruby.exe" -C "$dir\app" bin/rails runner "$PWD\script\proto_demo.rb"
if ($LASTEXITCODE) { Fallar 'fallo la nomina de prueba' }
'RAILS_ENV', 'MULTICARNES_DATA_DIR', 'SECRET_KEY_BASE' | ForEach-Object { Remove-Item "env:$_" }

Write-Host '== 4. login, los dos PDF y cierre normal'
Remove-Item $log
$env:PROTO_JS = (Get-Content -Raw script\proto_drive.js).Replace('__PW__', $env:PROTO_PW)
$env:PROTO_CLOSE = '75'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Foto($nombre) {
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $bmp.Save("$ev\$nombre.png"); $bmp
}
Start-Process $exe
for ($i = 1; $i -le 60; $i++) {
  Start-Sleep 1; [void](Foto "cuadro-$($i.ToString('00'))")
  if ((Test-Path $log) -and (Select-String -Path $log -SimpleMatch 'pdf pdf-2' -Quiet)) { break }
}
Esperar 'pdf pdf-2' 5; Start-Sleep 10
$bmp = Foto 'pantalla'
if (Select-String -Path $log -SimpleMatch 'descarga desde ventana pdf' -Quiet) { Fallar 'el PDF se descargo en vez de mostrarse' }
# Texto oscuro dentro de la ventana del PDF, debajo de la barra del visor.
$oscuros = 0
for ($y = 110; $y -lt 700; $y += 2) { for ($x = 100; $x -lt 880; $x += 2) { if ($bmp.GetPixel($x, $y).GetBrightness() -lt 0.35) { $oscuros++ } } }
Write-Host "pixeles oscuros en el PDF: $oscuros"
if ($oscuros -lt 200) { Fallar 'la ventana del PDF esta en blanco' }
Esperar 'servidor detenido' 60; Start-Sleep 2
if (Get-Process multicarnes -ErrorAction SilentlyContinue) { Fallar 'la app sigue abierta' }
if ((Rubies).Count) { Fallar 'quedo Ruby vivo tras el cierre normal' }

Write-Host '== 5. desinstalar conserva los datos'
$un = Get-ChildItem $dir -Filter uninstall.exe | Select-Object -First 1
Start-Process $un.FullName -ArgumentList '/S' -Wait; Start-Sleep 8
if (-not (Test-Path "$datos\data\production.sqlite3")) { Fallar 'la desinstalacion borro los datos' }
Copy-Item "$datos\logs\*" $ev; Get-Content $log | Write-Host; Write-Host 'TODO OK'
