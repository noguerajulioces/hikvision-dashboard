# Multicarnes en la PC (Windows)

La app Rails se instala en una PC con Windows y funciona sin servidor ni internet. Una
ventana de [Tauri](https://v2.tauri.app/) arranca Rails oculto, lo muestra y lo apaga al
cerrar. Los datos quedan en una base SQLite en esa misma PC.

**Usala en una sola PC.** Cada instalación tiene su propia base y no se sincronizan.

| Qué | Dónde |
|---|---|
| Programa | `%LOCALAPPDATA%\Multicarnes` |
| Datos | `%LOCALAPPDATA%\MulticarnesDatos\data\production.sqlite3` |
| Backups | `%LOCALAPPDATA%\MulticarnesDatos\data\backups` |
| Logs | `%LOCALAPPDATA%\MulticarnesDatos\logs` |

Actualizar o desinstalar borra el programa, nunca los datos.

## Generar el instalador

En GitHub, **Actions → Build Windows Desktop Installer → Run workflow**. También corre al
subir un tag `v1.2.3`, y en ese caso publica el instalador en Releases.

El workflow arma el instalador, lo instala en una Windows de GitHub y prueba la app
instalada (`script/desktop/probar_instalador.ps1`). Si algo falla, no lo publica. Queda en
los artefactos como `MulticarnesSetup-<versión>`.

El repo es público. **No subas la base del cliente en un commit ni en los artefactos.**

## Instalar

1. Ejecutá `MulticarnesSetup.exe`. No pide permisos de administrador.
2. El instalador no está firmado, así que Windows muestra un aviso. Elegí
   **Más información → Ejecutar de todas formas**.
3. Si la PC no tiene WebView2, el instalador lo descarga y necesita internet esa única vez.
   Windows 11 ya lo trae.

## Pasar los datos del servidor

Se hace una sola vez, desde una computadora con este repo, `bundle install` hecho y acceso
SSH al servidor:

```bash
script/migrate_from_ec2.sh usuario@ip-del-servidor llave.pem
```

El script guarda un respaldo completo de Postgres y genera
`tmp_migrate/data/production.sqlite3`. Verifica las cantidades por tabla y las claves
foráneas. Si algo no coincide, falla.

### Un solo instalador con los datos adentro

Es la opción para que el cliente lo instale solo. Con la base ya descargada:

```bash
script/desktop/armar_instalador_cliente.sh 1.0.2
```

Sube la base a un release en **borrador** y corre el workflow, que deja ahí
`MulticarnesSetup-cliente.exe` y borra la base suelta. El cliente lo abre, espera y la app
queda abierta con sus datos. Si la PC ya tenía datos de Multicarnes, los conserva.

- El borrador solo lo ve quien puede escribir en el repo. Para entregarlo, descargá el `.exe`
  y mandalo por un medio privado. Si publicás el release con el repo público, cualquiera
  puede bajarlo, y pasarlo después a privado no recupera las copias.
- Los datos son los del día en que se descargó la base. Desde ese momento el cliente no
  tiene que cargar nada más en el servidor.
- Para una actualización posterior alcanza con `MulticarnesSetup.exe`, sin datos.

### A mano

En la PC del cliente:

1. Instalá Multicarnes y **no la abras**. Si ya la abriste, cerrala y borrá los archivos
   `production.sqlite3*` de la carpeta de datos.
2. Copiá `production.sqlite3` a `%LOCALAPPDATA%\MulticarnesDatos\data`. Creá la carpeta si
   no existe.
3. Abrí la app y entrá con un usuario del servidor.
4. Compará una nómina ya cerrada con la del servidor antes de usarla.

Guardá el respaldo `.sql` antes de apagar el servidor.

## Backups

La app hace un backup cada vez que se abre. Ese backup está en el mismo disco, así que no
alcanza si la PC se rompe. En **Configuración → Carpeta de copia externa** elegí un USB o una
carpeta de Google Drive u OneDrive. Ahí mismo se ve si la última copia funcionó.

Para restaurar, cerrá la app, borrá `production.sqlite3-wal` y `production.sqlite3-shm` si
existen, y reemplazá `production.sqlite3` por el backup con ese nombre.

## Actualizar

Ejecutá el instalador nuevo encima. Cierra la app si está abierta, reemplaza el programa y
conserva los datos. Al abrir, hace un backup y después aplica las migraciones.

## Si no abre

La ventana muestra el error y la carpeta de los logs. `shell.log` es de la ventana,
`rails.log` del arranque y `production.log` de la app.

## Desarrollar la ventana

El código está en `src-tauri/`. En modo debug usa el Ruby y la app que le indiques:

```bash
MULTICARNES_ROOT=/tmp/multicarnes MULTICARNES_APP="$PWD" MULTICARNES_RUBY="$(which ruby)" \
  cargo run --manifest-path src-tauri/Cargo.toml
```

El ícono sale de `src-tauri/icons/icon.png`. Para cambiarlo, reemplazá ese archivo y corré
`npx @tauri-apps/cli icon src-tauri/icons/icon.png`. El favicon es `public/icon.png` y la
pantalla de carga usa `src-tauri/ui/logo.png`.
