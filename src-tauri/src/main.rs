//! Ventana de escritorio de Multicarnes: arranca Rails oculto, lo muestra y lo apaga al cerrar.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::{
    fs,
    io::{Read, Write},
    net::{TcpListener, TcpStream},
    path::{Path, PathBuf},
    process::{Child, Command},
    sync::{
        atomic::{AtomicU32, Ordering},
        Mutex,
    },
    time::{Duration, Instant},
};
use tauri::{
    webview::{DownloadEvent, NewWindowResponse, PageLoadEvent, WebviewWindowBuilder},
    AppHandle, Manager, RunEvent, Url, WebviewUrl, WebviewWindow, WindowEvent,
};

const ARRANQUE_MAX: Duration = Duration::from_secs(120);

struct Servidor(Mutex<Option<Child>>);

struct Rutas {
    ruby: PathBuf,
    app: PathBuf,
    data: PathBuf,
    logs: PathBuf,
    run: PathBuf,
}

impl Rutas {
    fn new(app: &AppHandle) -> Self {
        let recursos = app.path().resource_dir().expect("resource_dir");
        // Los datos van fuera de %LOCALAPPDATA%\Multicarnes, donde se instala el programa,
        // y de la carpeta del identifier, que el desinstalador ofrece borrar.
        let raiz = desarrollo("MULTICARNES_ROOT").unwrap_or_else(|| {
            app.path()
                .local_data_dir()
                .expect("local_data_dir")
                .join("MulticarnesDatos")
        });
        Rutas {
            ruby: desarrollo("MULTICARNES_RUBY")
                .unwrap_or_else(|| sin_prefijo(&recursos.join("ruby/bin/ruby.exe"))),
            app: desarrollo("MULTICARNES_APP")
                .unwrap_or_else(|| sin_prefijo(&recursos.join("app"))),
            data: raiz.join("data"),
            logs: raiz.join("logs"),
            run: raiz.join("run"),
        }
    }

    fn log(&self, mensaje: &str) {
        let archivo = self.logs.join("shell.log");
        if let Ok(mut f) = fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(archivo)
        {
            let _ = writeln!(f, "{mensaje}");
        }
    }

    /// Clave que firma las sesiones. Se crea una sola vez y vive junto a los datos.
    fn clave(&self) -> Result<String, String> {
        let archivo = self.data.join("secret_key_base");
        if let Ok(clave) = fs::read_to_string(&archivo) {
            // Un apagón a mitad de la escritura puede dejar el archivo vacío o cortado.
            if clave.trim().len() == 128 {
                return Ok(clave.trim().into());
            }
        }
        let salida = Command::new(&self.ruby)
            .args(["-rsecurerandom", "-e", "print SecureRandom.hex(64)"])
            .sin_consola()
            .output()
            .map_err(|e| format!("No se pudo ejecutar Ruby: {e}"))?;
        let clave = String::from_utf8_lossy(&salida.stdout).to_string();
        if clave.len() != 128 {
            return Err("Ruby no pudo generar la clave de la instalación.".into());
        }
        fs::write(archivo, &clave).map_err(|e| e.to_string())?;
        Ok(clave)
    }

    fn rails(&self, args: &[&str]) -> Result<Command, String> {
        let salida = fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.logs.join("rails.log"))
            .map_err(|e| e.to_string())?;
        let mut c = Command::new(&self.ruby);
        c.arg(self.app.join("bin").join("rails"))
            .args(args)
            .current_dir(&self.app)
            .env("RAILS_ENV", "production")
            .env("MULTICARNES_DATA_DIR", &self.data)
            .env("SECRET_KEY_BASE", self.clave()?)
            .env("BUNDLE_GEMFILE", self.app.join("Gemfile"))
            .env("PIDFILE", self.run.join("puma.pid"))
            .stdout(salida.try_clone().map_err(|e| e.to_string())?)
            .stderr(salida)
            .sin_consola();
        let wkhtmltopdf = self.app.join("vendor/wkhtmltopdf/bin/wkhtmltopdf.exe");
        if wkhtmltopdf.exists() {
            c.env("WKHTMLTOPDF_PATH", wkhtmltopdf);
        }
        #[cfg(unix)]
        std::os::unix::process::CommandExt::process_group(&mut c, 0);
        Ok(c)
    }
}

/// Permite correr la ventana contra el código del repo. En la versión instalada no existe.
fn desarrollo(variable: &str) -> Option<PathBuf> {
    if cfg!(debug_assertions) {
        std::env::var_os(variable).map(PathBuf::from)
    } else {
        None
    }
}

/// Windows entrega rutas con el prefijo `\\?\`, que Ruby no entiende.
fn sin_prefijo(ruta: &Path) -> PathBuf {
    let texto = ruta.to_string_lossy();
    PathBuf::from(texto.strip_prefix(r"\\?\").unwrap_or(&texto))
}

trait SinConsola {
    fn sin_consola(&mut self) -> &mut Self;
}

impl SinConsola for Command {
    fn sin_consola(&mut self) -> &mut Self {
        #[cfg(windows)]
        {
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            std::os::windows::process::CommandExt::creation_flags(self, CREATE_NO_WINDOW);
        }
        self
    }
}

fn responde(puerto: u16) -> bool {
    let Ok(mut s) = TcpStream::connect(("127.0.0.1", puerto)) else {
        return false;
    };
    let _ = s.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = write!(
        s,
        "GET /up HTTP/1.1\r\nHost: 127.0.0.1:{puerto}\r\nConnection: close\r\n\r\n"
    );
    let mut estado = [0u8; 12];
    s.read_exact(&mut estado).is_ok() && estado.ends_with(b"200")
}

fn arrancar(app: &AppHandle) -> Result<Url, String> {
    let rutas = Rutas::new(app);
    for carpeta in [&rutas.data, &rutas.logs, &rutas.run] {
        fs::create_dir_all(carpeta)
            .map_err(|e| format!("No se pudo crear {}: {e}", carpeta.display()))?;
    }
    let inicio = Instant::now();
    let ver_detalle = format!("El detalle quedó en {}", rutas.logs.display());

    // La app no se abre dos veces, así que un puma.pid acá es de un corte de luz. Si Windows
    // reutilizó ese número, Puma creería que ya está corriendo y no arrancaría.
    let _ = fs::remove_file(rutas.run.join("puma.pid"));

    // El backup va antes de las migraciones. Si falla, no se toca la base.
    let tareas: &[&str] = if rutas.data.join("production.sqlite3").exists() {
        &["db:backup", "db:prepare"]
    } else {
        &["db:prepare"]
    };
    let estado = rutas.rails(tareas)?.status().map_err(|e| e.to_string())?;
    if !estado.success() {
        return Err(format!(
            "Falló el backup o la preparación de la base de datos.\n{ver_detalle}"
        ));
    }
    rutas.log(&format!("base lista en {:.1?}", inicio.elapsed()));

    let puerto = TcpListener::bind("127.0.0.1:0")
        .and_then(|l| l.local_addr())
        .map_err(|e| e.to_string())?
        .port();
    let servidor = rutas
        .rails(&["server", "-b", "127.0.0.1", "-p", &puerto.to_string()])?
        .spawn()
        .map_err(|e| e.to_string())?;
    *app.state::<Servidor>().0.lock().unwrap() = Some(servidor);

    while inicio.elapsed() < ARRANQUE_MAX {
        if responde(puerto) {
            rutas.log(&format!(
                "listo en {:.1?} puerto={puerto}",
                inicio.elapsed()
            ));
            return Ok(format!("http://127.0.0.1:{puerto}/").parse().unwrap());
        }
        if let Some(s) = app.state::<Servidor>().0.lock().unwrap().as_mut() {
            if let Ok(Some(_)) = s.try_wait() {
                return Err(format!("El servidor se cerró al arrancar.\n{ver_detalle}"));
            }
        }
        std::thread::sleep(Duration::from_millis(200));
    }
    Err(format!("El servidor no respondió a tiempo.\n{ver_detalle}"))
}

fn detener(app: &AppHandle) {
    if let Some(mut s) = app.state::<Servidor>().0.lock().unwrap().take() {
        #[cfg(unix)]
        unsafe {
            libc::killpg(s.id() as i32, libc::SIGTERM);
        }
        #[cfg(windows)]
        let _ = s.kill();
        let _ = s.wait();
        Rutas::new(app).log("servidor detenido");
    }
}

/// Los PDF se abren aparte: la ventana principal no tiene botón para volver.
fn abrir_pdf(app: &AppHandle, url: Url) {
    static NUMERO: AtomicU32 = AtomicU32::new(1);
    let app = app.clone();
    // Crear una ventana desde el callback de otra traba WebView2, por eso va en otro hilo.
    std::thread::spawn(move || {
        let etiqueta = format!("pdf-{}", NUMERO.fetch_add(1, Ordering::SeqCst));
        let ventana = WebviewWindowBuilder::new(&app, &etiqueta, WebviewUrl::External(url))
            .title("Multicarnes - PDF")
            .inner_size(900.0, 1000.0)
            .on_page_load(|w, p| anotar_carga(&w, p.event(), p.url()))
            .on_download(|w, evento| {
                anotar_descarga(w.app_handle(), &evento);
                true
            })
            .build();
        if let Err(e) = ventana {
            Rutas::new(&app).log(&format!("no se pudo abrir el PDF: {e}"));
        }
    });
}

fn anotar_carga(ventana: &WebviewWindow, evento: PageLoadEvent, url: &Url) {
    if evento == PageLoadEvent::Finished {
        Rutas::new(ventana.app_handle()).log(&format!("{} {}", ventana.label(), url.path()));
    }
}

fn anotar_descarga(app: &AppHandle, evento: &DownloadEvent) {
    if let DownloadEvent::Requested { url, .. } = evento {
        Rutas::new(app).log(&format!("descarga {}", url.path()));
    }
}

/// Si este proceso muere, incluso por un error, Windows cierra también a Ruby.
#[cfg(windows)]
fn atar_procesos_hijos() {
    let mut limites = win32job::ExtendedLimitInfo::new();
    limites.limit_kill_on_job_close();
    let job = win32job::Job::create_with_limit_info(&limites).expect("job");
    job.assign_current_process().expect("job");
    std::mem::forget(job);
}

fn main() {
    #[cfg(windows)]
    atar_procesos_hijos();

    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
        }))
        .manage(Servidor(Mutex::new(None)))
        .setup(|app| {
            let (navegacion, nueva) = (app.handle().clone(), app.handle().clone());
            let ventana =
                WebviewWindowBuilder::new(app, "main", WebviewUrl::App("index.html".into()))
                    .title("Multicarnes")
                    .inner_size(1280.0, 820.0)
                    .on_navigation(move |url| {
                        let es_pdf = url.path().ends_with(".pdf");
                        if es_pdf {
                            abrir_pdf(&navegacion, url.clone());
                        }
                        !es_pdf
                    })
                    .on_new_window(move |url, _| {
                        abrir_pdf(&nueva, url);
                        NewWindowResponse::Deny
                    })
                    .on_page_load(|w, p| anotar_carga(&w, p.event(), p.url()))
                    .build()?;
            let app = app.handle().clone();
            std::thread::spawn(move || match arrancar(&app) {
                Ok(url) => {
                    let _ = ventana.navigate(url);
                }
                Err(mensaje) => {
                    Rutas::new(&app).log(&mensaje);
                    let _ = ventana.eval(format!("mostrarError({mensaje:?})"));
                }
            });
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("tauri")
        .run(|app, evento| match evento {
            // Cerrar la ventana principal cierra todo, aunque quede un PDF abierto.
            RunEvent::WindowEvent {
                label,
                event: WindowEvent::Destroyed,
                ..
            } if label == "main" => app.exit(0),
            RunEvent::Exit => detener(app),
            _ => {}
        });
}
