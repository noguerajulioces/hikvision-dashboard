# Instala Multicarnes como en la PC del cliente y prueba lo que importa: que abra sin Ruby
# instalado, que se pueda usar, que no quede nada corriendo y que los datos sobrevivan a una
# actualización y a la desinstalación. Corre en GitHub Actions, no en una PC con datos reales.
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw 'Este script desinstala Multicarnes y cambia sus datos. Solo corre en GitHub Actions.' }

$ev = "$PWD\evidencia"; New-Item -ItemType Directory -Force $ev | Out-Null
$datos = "$env:LOCALAPPDATA\MulticarnesDatos"
$log = "$datos\logs\shell.log"
$dir = "$env:LOCALAPPDATA\Multicarnes"
$exe = "$dir\multicarnes.exe"
$node = (Get-Command node).Source
$pathLimpio = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\WindowsPowerShell\v1.0"

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Win -Name Ventana -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string clase, string titulo);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr ventana, uint mensaje, IntPtr w, IntPtr l);
'@

function Foto($nombre) {
  $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $bmp.Save("$ev\$nombre.png"); $bmp
}
function Verificar($condicion, $mensaje) { if (-not $condicion) { throw $mensaje } }
function Esperar($texto, $segundos) {
  for ($i = 0; $i -lt $segundos; $i++) {
    if ((Test-Path $log) -and (Select-String -Path $log -SimpleMatch $texto -Quiet)) { return }
    Start-Sleep 1
  }
  throw "no apareció '$texto' en $segundos s"
}
function Abrir { Remove-Item $log -ErrorAction SilentlyContinue; Start-Process $exe }
function Procesos { @(Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -like "$dir\*" }) }
function SinProcesos($cuando) {
  for ($i = 0; $i -lt 15 -and (Procesos).Count; $i++) { Start-Sleep 1 }
  Verificar (-not (Procesos).Count) "quedaron procesos vivos después de ${cuando}: $((Procesos).Name -join ', ')"
}
function Rails($codigo) {
  $env:RAILS_ENV = 'production'; $env:MULTICARNES_DATA_DIR = "$datos\data"
  $env:SECRET_KEY_BASE = Get-Content "$datos\data\secret_key_base"
  $salida = & "$dir\ruby\bin\ruby.exe" -C "$dir\app" bin/rails runner $codigo
  $estado = $LASTEXITCODE
  'RAILS_ENV', 'MULTICARNES_DATA_DIR', 'SECRET_KEY_BASE' | ForEach-Object { Remove-Item "env:$_" }
  Verificar ($estado -eq 0) "falló Rails: $salida"
  $salida
}
function Instalar {
  $t = Get-Date
  $p = Start-Process "$PWD\MulticarnesSetup.exe" -ArgumentList '/S' -Wait -PassThru
  Verificar ($p.ExitCode -eq 0) "el instalador terminó con código $($p.ExitCode)"
  Write-Host "instalado en $([int]((Get-Date) - $t).TotalSeconds) s"
}

try {
  Write-Host '== 1. Instalar y abrir por primera vez, sin Ruby en el PATH'
  Instalar
  Verificar (Test-Path $exe) "no se instaló $exe"
  $objdump = Get-Item 'C:\msys64\ucrt64\bin\objdump.exe', 'C:\msys64\mingw64\bin\objdump.exe', 'C:\mingw64\bin\objdump.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
  Verificar $objdump 'no se encontró objdump'
  $dlls = & $objdump -p $exe | Select-String 'DLL Name: (.+)$' | ForEach-Object { $_.Matches[0].Groups[1].Value.Trim() }
  Verificar (-not ($dlls -like 'VCRUNTIME*')) 'el programa necesita el redistribuible de Visual C++, que una PC limpia no tiene'
  $env:PATH = $pathLimpio
  Abrir; Esperar 'main /users/sign_in' 180; Get-Content $log

  Write-Host '== 2. Cierre forzado: no queda Ruby corriendo'
  Stop-Process -Name multicarnes -Force; SinProcesos 'el cierre forzado'

  Write-Host '== 3. Usar la app desde la ventana'
  Rails "$PWD\script\desktop\datos_de_prueba.rb"
  $csv = "$env:RUNNER_TEMP\marcaciones.csv"
  @'
sName,sJobNo,sCard,Date,Time,IN/OUT,ReadID,EventMainCode,EventSubCode,AttendanceStatus,WearMask,SerialNo
Ana,'1234567,'0,2026-06-02,07:00:00,IN,1,5,75,,,3
Ana,'1234567,'0,2026-06-02,17:00:00,OUT,1,5,75,,,4
'@ | Set-Content $csv -Encoding ascii
  $copia = "$env:RUNNER_TEMP\Copia de Ñandú"; New-Item -ItemType Directory -Force $copia | Out-Null
  # GitHub corre como administrador, y ahí WebView2 ignora WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS.
  $politica = 'HKLM:\Software\Policies\Microsoft\Edge\WebView2\AdditionalBrowserArguments'
  New-Item $politica -Force | Out-Null
  Set-ItemProperty $politica -Name 'multicarnes.exe' -Value '--remote-debugging-port=9222'
  Abrir
  & $node script\desktop\probar_ventana.mjs 9222 $csv $copia
  Verificar ($LASTEXITCODE -eq 0) 'falló el uso de la ventana'
  Remove-ItemProperty $politica -Name 'multicarnes.exe'
  # El visor puede tardar en una máquina cargada: se espera a que aparezca el texto.
  $t = Get-Date
  do {
    Start-Sleep 2
    $bmp = Foto 'pdf'
    $oscuros = 0
    for ($y = 110; $y -lt 700; $y += 4) { for ($x = 100; $x -lt 880; $x += 2) { if ($bmp.GetPixel($x, $y).GetBrightness() -lt 0.35) { $oscuros++ } } }
    $segundos = [int]((Get-Date) - $t).TotalSeconds
  } while ($oscuros -lt 100 -and $segundos -lt 60)
  Write-Host "texto visible en el PDF: $oscuros puntos a los $segundos s"
  Verificar (-not (Select-String -Path $log -SimpleMatch 'descarga ' -Quiet)) 'el PDF se descargó en vez de mostrarse'
  Verificar ($oscuros -ge 100) 'la ventana del PDF está en blanco'

  Write-Host '== 4. Cerrar la ventana principal con los PDF abiertos'
  $ventana = [Win.Ventana]::FindWindow([NullString]::Value, 'Multicarnes')
  Verificar ($ventana -ne [IntPtr]::Zero) 'no se encontró la ventana principal'
  [void][Win.Ventana]::PostMessage($ventana, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) # WM_CLOSE
  Esperar 'servidor detenido' 20; SinProcesos 'cerrar la ventana'

  Write-Host '== 5. Actualizar con la app abierta'
  $viejo = "$dir\app\config\initializers\version_vieja.rb"; Set-Content $viejo '# archivo que la version nueva ya no trae'
  Abrir; Esperar 'main /' 180; Esperar 'listo' 180
  Verificar (Get-ChildItem $copia -Recurse -Filter *.sqlite3) 'no se hizo la copia externa'
  Instalar
  SinProcesos 'actualizar'
  Verificar (-not (Test-Path $viejo)) 'quedaron archivos de la versión anterior'
  Abrir; Esperar 'main /users/sign_in' 180; Get-Content $log; Start-Sleep 2; [void](Foto 'login')
  Stop-Process -Name multicarnes -Force; SinProcesos 'el cierre forzado'
  $eventos = Rails 'puts Event.count'
  Verificar ("$eventos".Trim() -eq '4') "se esperaban 4 marcaciones después de actualizar y hay $eventos"

  Write-Host '== 6. Desinstalar conserva los datos'
  Start-Process "$dir\uninstall.exe" -ArgumentList '/S' -Wait
  for ($i = 0; $i -lt 30 -and (Test-Path $dir); $i++) { Start-Sleep 1 }
  Verificar (-not (Test-Path $dir)) "la desinstalación dejó archivos: $((Get-ChildItem $dir -Recurse -ErrorAction SilentlyContinue | Select-Object -First 5).FullName -join ', ')"
  Verificar (Test-Path "$datos\data\production.sqlite3") 'la desinstalación borró los datos'

  Write-Host '== 7. Instalador del cliente: carga sus datos en una PC nueva'
  Move-Item "$datos\data\production.sqlite3" "$env:RUNNER_TEMP\cliente.sqlite3"
  Remove-Item $datos -Recurse -Force
  $makensis = "$env:LOCALAPPDATA\tauri\NSIS\makensis.exe"
  & $makensis -V2 -INPUTCHARSET UTF8 "-DSETUP=$PWD\MulticarnesSetup.exe" "-DBASE=$env:RUNNER_TEMP\cliente.sqlite3" "-DSALIDA=$env:RUNNER_TEMP\cliente.exe" script\desktop\instalador_cliente.nsi
  Verificar ($LASTEXITCODE -eq 0) 'no se pudo armar el instalador del cliente'
  Start-Process "$env:RUNNER_TEMP\cliente.exe"   # sin /S, como lo abre el cliente
  Esperar 'main /users/sign_in' 240; Start-Sleep 2; [void](Foto 'cliente')
  Verificar (Test-Path "$([Environment]::GetFolderPath('Desktop'))\Multicarnes.lnk") 'falta el acceso directo en el escritorio'
  Stop-Process -Name multicarnes -Force; SinProcesos 'el cierre forzado'
  $eventos = Rails 'puts Event.count; Event.last.destroy!'
  Verificar ("$eventos".Trim() -eq '4') "se esperaban las 4 marcaciones del cliente y hay $eventos"

  Write-Host '== 8. Abrirlo otra vez no pisa los datos'
  $p = Start-Process "$env:RUNNER_TEMP\cliente.exe" -ArgumentList '/S' -Wait -PassThru
  Verificar ($p.ExitCode -eq 0) "el instalador del cliente terminó con código $($p.ExitCode)"
  $eventos = Rails 'puts Event.count'
  Verificar ("$eventos".Trim() -eq '3') "el instalador pisó los datos: se esperaban 3 marcaciones y hay $eventos"
  Write-Host 'TODO OK'
} catch {
  Write-Host "FALLÓ: $_"
  Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe'" | Where-Object { $_.CommandLine -like '*embedded-browser-webview=*' -and $_.CommandLine -notlike '*--type=*' } | ForEach-Object { Write-Host $_.CommandLine }
  [void](Foto 'falla')
  if (Test-Path $log) { Get-Content $log }
  if (Test-Path "$datos\logs\rails.log") { Get-Content "$datos\logs\rails.log" -Tail 40 }
  throw
} finally {
  Copy-Item "$datos\logs\*" $ev -ErrorAction SilentlyContinue
}
