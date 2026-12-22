// PROTOTIPO: ventana Tauri que arranca Rails, lo muestra y lo apaga al cerrar.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::{
    fs,
    io::{Read, Write},
    net::{TcpListener, TcpStream},
    path::PathBuf,
    process::{Child, Command},
    sync::{atomic::{AtomicU32, Ordering}, Mutex},
    time::{Duration, Instant},
};
use tauri::{
    webview::{DownloadEvent, NewWindowResponse, WebviewWindowBuilder},
    AppHandle, Manager, RunEvent, Url, WebviewUrl,
};

struct Server(Mutex<Option<Child>>);
static PDF: AtomicU32 = AtomicU32::new(1);

struct Paths { ruby: PathBuf, app: PathBuf, data: PathBuf, logs: PathBuf, run: PathBuf }

fn paths(app: &AppHandle) -> Paths {
    let env = |k: &str| std::env::var_os(k).map(PathBuf::from);
    let res = app.path().resource_dir().expect("resource_dir");
    let root = env("MULTICARNES_ROOT").unwrap_or_else(|| {
        // Fuera de %LOCALAPPDATA%\Multicarnes (ahí instala Tauri) y de la carpeta del
        // identifier (el desinstalador ofrece borrarla): los datos no se tocan nunca.
        app.path().local_data_dir().expect("local_data_dir").join("MulticarnesDatos")
    });
    let exe = if cfg!(windows) { "ruby.exe" } else { "ruby" };
    let p = Paths {
        ruby: env("MULTICARNES_RUBY").unwrap_or_else(|| res.join("ruby").join("bin").join(exe)),
        app: env("MULTICARNES_APP").unwrap_or_else(|| res.join("app")),
        data: root.join("data"), logs: root.join("logs"), run: root.join("run"),
    };
    for d in [&p.data, &p.logs, &p.run] { let _ = fs::create_dir_all(d); }
    p
}

// Windows entrega rutas "\\?\C:\..." que Ruby no entiende.
fn plain(p: &PathBuf) -> String {
    let s = p.to_string_lossy().to_string();
    s.strip_prefix(r"\\?\").map(str::to_owned).unwrap_or(s)
}

fn log(p: &Paths, msg: &str) {
    eprintln!("[shell] {msg}");
    if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(p.logs.join("shell.log")) {
        let _ = writeln!(f, "{msg}");
    }
}

fn secret(p: &Paths) -> std::io::Result<String> {
    let f = p.data.join("secret_key_base");
    if let Ok(s) = fs::read_to_string(&f) { return Ok(s.trim().into()); }
    let out = Command::new(plain(&p.ruby)).args(["-rsecurerandom", "-e", "print SecureRandom.hex(64)"]).output()?;
    let s = String::from_utf8_lossy(&out.stdout).to_string();
    fs::write(f, &s)?;
    Ok(s)
}

fn rails(p: &Paths, args: &[&str]) -> std::io::Result<Command> {
    let out = fs::OpenOptions::new().create(true).append(true).open(p.logs.join("rails.log"))?;
    let app = plain(&p.app);
    let mut c = Command::new(plain(&p.ruby));
    c.arg(PathBuf::from(&app).join("bin").join("rails")).args(args).current_dir(&app)
        .env("RAILS_ENV", "production")
        .env("MULTICARNES_DATA_DIR", plain(&p.data))
        .env("SECRET_KEY_BASE", secret(p)?)
        .env("RAILS_SERVE_STATIC_FILES", "1")
        .env("BUNDLE_GEMFILE", PathBuf::from(&app).join("Gemfile"))
        .env("PIDFILE", plain(&p.run.join("puma.pid")))
        .stdout(out.try_clone()?).stderr(out);
    if std::env::var_os("WKHTMLTOPDF_PATH").is_none() {
        c.env("WKHTMLTOPDF_PATH", PathBuf::from(&app).join("vendor/wkhtmltopdf/bin/wkhtmltopdf.exe"));
    }
    #[cfg(windows)] { use std::os::windows::process::CommandExt; c.creation_flags(0x0800_0000); } // sin consola
    #[cfg(unix)] { use std::os::unix::process::CommandExt; c.process_group(0); }
    Ok(c)
}

fn up(port: u16) -> bool {
    let Ok(mut s) = TcpStream::connect(("127.0.0.1", port)) else { return false };
    let _ = s.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = write!(s, "GET /up HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n");
    let mut b = [0u8; 12];
    s.read_exact(&mut b).is_ok() && b.ends_with(b"200")
}

fn boot(app: &AppHandle) -> Result<u16, String> {
    let p = paths(app);
    let t = Instant::now();
    let e = |x: std::io::Error| x.to_string();
    // single-instance garantiza que no hay otro servidor nuestro: el pid es basura de un apagón.
    let _ = fs::remove_file(p.run.join("puma.pid"));
    if p.data.join("production.sqlite3").exists() {
        let ok = rails(&p, &["db:backup"]).map_err(e)?.status().map_err(e)?.success();
        log(&p, &format!("backup ok={ok} {:?}", t.elapsed()));
    }
    if !rails(&p, &["db:prepare"]).map_err(e)?.status().map_err(e)?.success() {
        return Err(format!("Falló la preparación de la base. Detalle en {}", p.logs.display()));
    }
    log(&p, &format!("db:prepare {:?}", t.elapsed()));
    let port = TcpListener::bind("127.0.0.1:0").and_then(|l| l.local_addr()).map_err(e)?.port();
    let ps = port.to_string();
    let child = rails(&p, &["server", "-b", "127.0.0.1", "-p", &ps]).map_err(e)?.spawn().map_err(e)?;
    log(&p, &format!("puma pid={} port={port}", child.id()));
    *app.state::<Server>().0.lock().unwrap() = Some(child);
    while t.elapsed() < Duration::from_secs(120) {
        if up(port) { log(&p, &format!("listo {:?}", t.elapsed())); return Ok(port); }
        if let Some(c) = app.state::<Server>().0.lock().unwrap().as_mut() {
            if let Ok(Some(st)) = c.try_wait() { return Err(format!("El servidor se cerró ({st}). Detalle en {}", p.logs.display())); }
        }
        std::thread::sleep(Duration::from_millis(200));
    }
    Err("El servidor no respondió a tiempo.".into())
}

fn stop(app: &AppHandle) {
    if let Some(mut c) = app.state::<Server>().0.lock().unwrap().take() {
        #[cfg(unix)] unsafe { libc::killpg(c.id() as i32, libc::SIGTERM); }
        #[cfg(windows)] let _ = c.kill();
        let _ = c.wait();
        log(&paths(app), "servidor detenido");
    }
}

fn is_pdf(u: &Url) -> bool { u.path().ends_with(".pdf") }

// Los PDF se abren aparte: en la ventana principal no habría botón para volver.
fn open_pdf(app: &AppHandle, url: Url) {
    let app = app.clone();
    std::thread::spawn(move || {
        let label = format!("pdf-{}", PDF.fetch_add(1, Ordering::SeqCst));
        log(&paths(&app), &format!("pdf {label} {url}"));
        let (h, g) = (app.clone(), app.clone());
        let r = WebviewWindowBuilder::new(&app, &label, WebviewUrl::External(url))
            .title("Multicarnes - PDF").inner_size(900.0, 1000.0)
            // Un PDF que llega aca se bajo en vez de mostrarse: deja la ventana en blanco.
            .on_download(move |_, ev| {
                if let DownloadEvent::Requested { url, .. } = &ev { log(&paths(&g), &format!("descarga desde ventana pdf {url}")); }
                true
            })
            .on_page_load(move |w, p| log(&paths(&h), &format!("carga {} {:?} {}", w.label(), p.event(), p.url())))
            .build();
        if let Err(e) = r { log(&paths(&app), &format!("pdf error {e}")); }
    });
}

fn main() {
    // Si este proceso muere (incluso por un crash), Windows mata también a Ruby.
    #[cfg(windows)] {
        let mut i = win32job::ExtendedLimitInfo::new();
        i.limit_kill_on_job_close();
        let j = win32job::Job::create_with_limit_info(&mut i).expect("job");
        j.assign_current_process().expect("job assign");
        std::mem::forget(j);
    }
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Some(w) = app.get_webview_window("main") { let _ = w.unminimize(); let _ = w.set_focus(); }
        }))
        .manage(Server(Mutex::new(None)))
        .setup(|app| {
            let (a, b, c, d) = (app.handle().clone(), app.handle().clone(), app.handle().clone(), app.handle().clone());
            let win = WebviewWindowBuilder::new(app, "main", WebviewUrl::App("index.html".into()))
                .title("Multicarnes").inner_size(1280.0, 820.0)
                .on_navigation(move |u| { if is_pdf(u) { open_pdf(&a, u.clone()); false } else { true } })
                .on_new_window(move |u, _| { open_pdf(&b, u); NewWindowResponse::Deny })
                .on_download(move |_, ev| {
                    if let DownloadEvent::Requested { url, destination } = &ev { log(&paths(&c), &format!("descarga {url} -> {}", destination.display())); }
                    true
                })
                .on_page_load(move |w, p| {
                    log(&paths(&d), &format!("carga {} {:?} {}", w.label(), p.event(), p.url()));
                    // Solo para probar el prototipo: ejecuta JS en cada página cargada.
                    if let (tauri::webview::PageLoadEvent::Finished, Ok(js)) = (p.event(), std::env::var("PROTO_JS")) { let _ = w.eval(js); }
                })
                .build()?;
            // Solo para probar el prototipo: cierra la ventana principal a los N segundos.
            if let Some(n) = std::env::var("PROTO_CLOSE").ok().and_then(|v| v.parse().ok()) {
                let w = win.clone();
                std::thread::spawn(move || { std::thread::sleep(Duration::from_secs(n)); let _ = w.close(); });
            }
            let app = app.handle().clone();
            std::thread::spawn(move || match boot(&app) {
                Ok(port) => { let _ = win.navigate(format!("http://127.0.0.1:{port}/").parse().unwrap()); }
                Err(m) => { log(&paths(&app), &m); let _ = win.eval(format!("fallo({m:?})")); }
            });
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("tauri")
        .run(|app, ev| match ev {
            // Cerrar la ventana principal cierra todo, aunque quede un PDF abierto.
            RunEvent::WindowEvent { label, event: tauri::WindowEvent::Destroyed, .. } if label == "main" => app.exit(0),
            RunEvent::Exit => stop(app),
            _ => {}
        });
}
