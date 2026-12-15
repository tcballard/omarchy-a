mod model;
mod process;
use model::*;
use process::Run;
use serde_json::{json, Value};
use std::{
    env, fs,
    io::{Read, Write},
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
    process::{Child, Command},
    time::{Duration, Instant},
};
use tiny_http::{Method, Response, Server};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

fn atomic(path: &Path, bytes: &[u8]) -> Result<()> {
    let temp = path.with_extension("pending");
    let mut out = fs::File::create(&temp)?;
    out.write_all(bytes)?;
    out.sync_all()?;
    fs::rename(temp, path)?;
    Ok(())
}
fn private(path: &Path) -> Result<()> {
    fs::create_dir_all(path)?;
    fs::set_permissions(path, fs::Permissions::from_mode(0o700))?;
    Ok(())
}
fn available(name: &str) -> bool {
    env::split_paths(&env::var_os("PATH").unwrap_or_default()).any(|p| p.join(name).is_file())
}

struct Desk {
    home: PathBuf,
    runtime: PathBuf,
    state: PathBuf,
    book: Book,
    worker: Option<Run>,
    screen: Option<Run>,
    control: bool,
    wayland: bool,
    seq: u64,
    message: String,
}

impl Desk {
    fn work(&mut self) -> Result<()> {
        if let Some(run) = self.worker.as_mut() {
            let j = self.book.get(run.id)?;
            match run.poll(j.make) {
                Ok(None) => return Ok(()),
                Ok(Some((s, p))) => {
                    j.phase = if p.is_some() {
                        Phase::Review
                    } else {
                        Phase::Done
                    };
                    j.reply = s;
                    j.plan = p;
                }
                Err(e) => {
                    j.reply = e.to_string();
                    j.phase = Phase::Failed;
                }
            }
            self.worker = None;
            self.book.save(&self.state)?;
        }
        if let Some(j) = self.book.jobs.iter().find(|j| j.phase == Phase::Queued) {
            let prompt = self.book.prompt(j);
            let j = self.book.get(j.id)?;
            match Run::provider(&self.runtime, j, prompt) {
                Ok(run) => {
                    self.worker = Some(run);
                    j.phase = Phase::Running
                }
                Err(e) => {
                    j.phase = Phase::Failed;
                    j.reply = format!("Could not start Codex: {e}");
                    let _ = fs::remove_dir_all(self.runtime.join("request"));
                }
            }
            self.book.save(&self.state)?;
        }
        Ok(())
    }
    fn monitor(&mut self) -> Result<()> {
        if let Some(run) = self.screen.as_mut() {
            let ready = run.dir.join("frame.png").exists();
            if run.ended()? || (!ready && run.elapsed() > Duration::from_secs(18)) {
                let id = run.id;
                self.screen = None;
                if self.wayland {
                    self.wayland = false;
                    self.seq += 1;
                    self.control = false;
                    self.screen = Some(Run::preview(&self.runtime, self.book.get(id)?, false)?);
                } else {
                    self.message = "Preview failed. Check qml6 and Qt Quick Controls.".into();
                }
            } else if run.elapsed() > Duration::from_secs(300) {
                self.message = "Preview closed after five minutes to release memory.".into();
                self.screen = None;
            }
        }
        Ok(())
    }
    fn status(&self) -> Value {
        let window = self.screen.as_ref().map(|s| {
            let rev = fs::metadata(s.dir.join("frame.png"))
                .and_then(|m| m.modified())
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|t| t.as_millis() as u64);
            json!({"id":s.id,"wayland":self.wayland,"control":self.control,"frame":rev,"serial":self.seq})
        });
        json!({"jobs":self.book.jobs,"window":window,"notice":self.message,
            "codex":available("codex"),"labwc":available("labwc")})
    }
    fn act(&mut self, v: &Value) -> Result<Value> {
        let op = v["op"].as_str().ok_or("Missing operation")?;
        let id = v["id"].as_u64().unwrap_or(0);
        let mut selected = id;
        match op {
            "status" => return Ok(self.status()),
            "ask" | "make" => {
                if !available("codex") {
                    return Err("Install Codex and sign in, or use the offline example.".into());
                }
                if id != 0
                    && !matches!(
                        self.book.get(id)?.phase,
                        Phase::Review | Phase::Installed | Phase::Done
                    )
                {
                    return Err("Start a new chat or select a completed task.".into());
                }
                selected =
                    self.book
                        .add(v["prompt"].as_str().unwrap_or_default(), op == "make", None)?;
                self.book.get(selected)?.parent = (id != 0).then_some(id);
            }
            "example" => {
                let plan = Plan {
                    title: "Train bag".into(),
                    kind: Kind::Checklist,
                    items: ["Laptop", "USB-C charger", "Headphones", "Railcard"]
                        .map(String::from)
                        .to_vec(),
                };
                selected = self.book.add(
                    "Make a packing list for the commute",
                    true,
                    Some(plan.checked()?),
                )?;
            }
            "cancel" => {
                let j = self.book.get(id)?;
                if !matches!(j.phase, Phase::Running | Phase::Queued) {
                    return Err("Task already ended".into());
                }
                if self.worker.as_ref().is_some_and(|w| w.id == id) {
                    self.worker = None;
                }
                j.phase = Phase::Stopped;
                j.reply = "Cancelled.".into();
            }
            "retry" => {
                let j = self.book.get(id)?;
                if !matches!(j.phase, Phase::Failed | Phase::Stopped) {
                    return Err("Only interrupted tasks can be retried".into());
                }
                j.phase = Phase::Queued;
                j.reply.clear();
            }
            "delete" => {
                let j = self.book.get(id)?;
                if matches!(j.phase, Phase::Running | Phase::Queued) {
                    return Err("Cancel first".into());
                }
                if self.screen.as_ref().is_some_and(|s| s.id == id) {
                    self.screen = None
                }
                self.book.jobs.retain(|j| j.id != id);
                selected = 0;
            }
            "install" => {
                let j = self.book.get(id)?;
                if j.phase != Phase::Review {
                    return Err("Review a draft first".into());
                }
                j.plan
                    .as_ref()
                    .ok_or("Missing plan")?
                    .install(id, &self.home)?;
                j.phase = Phase::Installed;
                if self.screen.as_ref().is_some_and(|s| s.id == id) {
                    self.screen = None
                }
            }
            "open" => {
                if self.book.get(id)?.phase != Phase::Installed {
                    return Err("Install the app first".into());
                }
                Command::new("qml6")
                    .arg(
                        self.home
                            .join(format!(".local/share/sprig/tools/{id}/Main.qml")),
                    )
                    .env("QT_QUICK_BACKEND", "software")
                    .spawn()
                    .map(|mut child| std::thread::spawn(move || child.wait()))?;
            }
            "preview" => {
                let j = self.book.get(id)?;
                if j.plan.is_none() {
                    return Err("No draft".into());
                }
                self.screen = None;
                self.control = false;
                self.seq += 1;
                self.message.clear();
                let _ = fs::remove_dir_all(self.runtime.join("screen"));
                self.wayland = available("labwc") && env::var_os("SPRIG_OFFSCREEN").is_none();
                self.screen = Some(Run::preview(&self.runtime, j, self.wayland)?);
            }
            "take" | "return" | "close" | "tap" => {
                let s = self.screen.as_ref().ok_or("No active workspace")?;
                if id != s.id || v["serial"].as_u64() != Some(self.seq) {
                    return Err("Workspace changed. Try again.".into());
                }
                if op == "close" {
                    self.screen = None
                } else if op == "tap" {
                    if !self.control {
                        return Err("Take control before sending input.".into());
                    }
                    let x = v["x"].as_f64().ok_or("Missing x")?;
                    let y = v["y"].as_f64().ok_or("Missing y")?;
                    if !(0.0..=1.0).contains(&x) || !(0.0..=1.0).contains(&y) {
                        return Err("Outside preview".into());
                    }
                    let file = s.dir.join("input.json");
                    let mut commands: Vec<Value> = serde_json::from_slice(&fs::read(&file)?)?;
                    if commands.len() >= 24 {
                        commands.remove(0);
                    }
                    commands.push(json!({"seq":self.seq+1,"x":x,"y":y}));
                    atomic(&file, &serde_json::to_vec(&commands)?)?;
                } else {
                    self.control = op == "take";
                }
                self.seq += 1;
            }
            _ => return Err("Unknown operation".into()),
        }
        if !matches!(op, "open" | "tap" | "take" | "return" | "preview" | "close") {
            self.book.save(&self.state)?;
        }
        let mut result = self.status();
        result["selected"] = json!(selected);
        Ok(result)
    }
}
fn launch(dir: &Path) -> Result<Child> {
    Ok(Command::new("qml6")
        .arg(dir.join("Main.qml"))
        .env("QML_XHR_ALLOW_FILE_READ", "1")
        .env("QT_QUICK_BACKEND", "software")
        .env("QML_DISABLE_DISK_CACHE", "1")
        .spawn()?)
}
fn main() -> Result<()> {
    // SAFETY: before spawning threads, restrict all new state and session files to this user.
    unsafe {
        libc::umask(0o077);
    }
    let home = PathBuf::from(env::var_os("HOME").ok_or("Missing HOME")?);
    let dir = home.join(".local/state/sprig");
    private(&dir)?;
    let runtime = PathBuf::from(
        env::var_os("XDG_RUNTIME_DIR")
            .ok_or("Start from a desktop session with XDG_RUNTIME_DIR")?,
    )
    .join("sprig");
    private(&runtime)?;
    let state = dir.join("tasks.json");
    let mode = env::args().nth(1).unwrap_or_default();
    if mode == "doctor" {
        println!(
            "Sprig {} / {} / qml6={} labwc={} codex={}",
            env!("CARGO_PKG_VERSION"),
            env::consts::ARCH,
            available("qml6"),
            available("labwc"),
            available("codex")
        );
        return Ok(());
    }
    if !matches!(mode.as_str(), "" | "serve") {
        return Err("Usage: sprig [doctor|serve]".into());
    }
    let lock = fs::File::create(dir.join("lock"))?;
    match lock.try_lock() {
        Ok(()) => {}
        Err(fs::TryLockError::WouldBlock) => {
            fs::write(runtime.join("raise"), "")?;
            return Ok(());
        }
        Err(e) => return Err(e.into()),
    }
    let mut book: Book = if state.try_exists()? {
        serde_json::from_slice(&fs::read(&state)?)?
    } else {
        Book::default()
    };
    book.recover();
    book.save(&state)?;
    let session = runtime.join("session");
    if session.exists() {
        fs::remove_dir_all(&session)?
    }
    private(&session)?;
    let mut desk = Desk {
        state,
        book,
        home,
        runtime: session.clone(),
        worker: None,
        screen: None,
        control: false,
        wayland: false,
        seq: 0,
        message: String::new(),
    };
    let server = Server::http("127.0.0.1:0")?;
    let addr = server
        .server_addr()
        .to_ip()
        .ok_or("No address")?
        .to_string();
    let mut random = [0u8; 32];
    fs::File::open("/dev/urandom")?.read_exact(&mut random)?;
    let token: String = random.iter().map(|x| format!("{x:02x}")).collect();
    let qml = include_str!("../ui/Main.qml")
        .replace("@ADDR@", &addr)
        .replace("@TOKEN@", &token);
    atomic(&session.join("Main.qml"), qml.as_bytes())?;
    if mode == "serve" {
        atomic(
            &session.join("endpoint"),
            format!("{addr} {token}").as_bytes(),
        )?
    }
    let mut ui = if mode == "serve" {
        None
    } else {
        Some(launch(&session)?)
    };
    let mut last = Instant::now();
    let mut raise = 0;
    loop {
        if let Some(child) = ui.as_mut() {
            if let Some(status) = child.try_wait()? {
                ui = None;
                desk.screen = None;
                if !status.success() {
                    eprintln!("Sprig interface exited with {status}");
                }
            }
        }
        if runtime.join("raise").exists() {
            fs::remove_file(runtime.join("raise"))?;
            raise += 1;
            if ui.is_none() {
                ui = Some(launch(&session)?)
            }
        }
        desk.work()?;
        desk.monitor()?;
        if ui.is_none()
            && desk.worker.is_none()
            && (mode != "serve" || last.elapsed() > Duration::from_secs(180))
        {
            break;
        }
        let Some(mut req) =
            server.recv_timeout(Duration::from_millis(if desk.worker.is_some() {
                120
            } else {
                400
            }))?
        else {
            continue;
        };
        let authorized = |key: &str, value: &str| {
            req.headers().iter().any(|h| {
                h.field.as_str().as_str().eq_ignore_ascii_case(key) && h.value.as_str() == value
            })
        };
        if req.method() != &Method::Post
            || req.url() != "/"
            || !authorized("Host", &addr)
            || !authorized("X-Sprig", &token)
            || req.body_length().is_none_or(|n| n > 32768)
        {
            let _ = req.respond(Response::empty(403));
            continue;
        }
        last = Instant::now();
        let mut result = serde_json::from_reader(req.as_reader())
            .map_err(Into::into)
            .and_then(|v| desk.act(&v))
            .unwrap_or_else(|e| json!({"error":e.to_string()}));
        result["raise"] = json!(raise);
        let _ = req.respond(Response::from_string(result.to_string()));
    }
    drop(desk);
    fs::remove_dir_all(session)?;
    Ok(())
}
