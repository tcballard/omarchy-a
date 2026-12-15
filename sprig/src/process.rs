use crate::{atomic, model::*, Result};
use std::{
    fs,
    os::unix::process::CommandExt,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    time::{Duration, Instant},
};

pub struct Run {
    pub id: u64,
    child: Child,
    start: Instant,
    pub dir: PathBuf,
}
impl Drop for Run {
    fn drop(&mut self) {
        // Every child has a private process group, including the provider's helpers.
        let pid = self.child.id() as i32;
        if pid > 1 {
            // SAFETY: only a process group created by spawn() is addressed here.
            unsafe {
                libc::kill(-pid, libc::SIGKILL);
            }
        }
        let _ = self.child.wait();
        let _ = fs::remove_dir_all(&self.dir);
    }
}
impl Run {
    fn spawn(id: u64, dir: PathBuf, cmd: &mut Command, stdin: Option<String>) -> Result<Self> {
        let input = if let Some(text) = stdin {
            let path = dir.join("prompt");
            fs::write(&path, text)?;
            let file = fs::File::open(&path)?;
            fs::remove_file(path)?;
            Stdio::from(file)
        } else {
            Stdio::null()
        };
        let child = cmd
            .current_dir(&dir)
            .process_group(0)
            .stdin(input)
            .stdout(Stdio::null())
            .stderr(Stdio::from(fs::File::create(dir.join("log"))?))
            .spawn()?;
        Ok(Self {
            id,
            child,
            start: Instant::now(),
            dir,
        })
    }
    pub fn provider(runtime: &Path, job: &Job, prompt: String) -> Result<Self> {
        let dir = runtime.join("request");
        fs::create_dir(&dir)?;
        let mut cmd = Command::new("codex");
        cmd.args([
            "exec",
            "--ignore-user-config",
            "--ephemeral",
            "--skip-git-repo-check",
            "--sandbox",
            "read-only",
            "-c",
            "features.shell_tool=false",
            "--color",
            "never",
            "--output-last-message",
            "reply",
        ]);
        if job.make {
            atomic(&dir.join("schema.json"),br#"{"type":"object","additionalProperties":false,"properties":{"title":{"type":"string"},"kind":{"type":"string","enum":["checklist","counter","cards"]},"items":{"type":"array","items":{"type":"string"}}},"required":["title","kind","items"]}"#)?;
            cmd.args(["--output-schema", "schema.json"]);
        }
        cmd.arg("-");
        Self::spawn(job.id, dir, &mut cmd, Some(prompt))
    }
    pub fn preview(runtime: &Path, job: &Job, wayland: bool) -> Result<Self> {
        let dir = runtime.join("screen");
        fs::create_dir(&dir)?;
        for file in ["autostart", "environment", "shutdown"] {
            atomic(&dir.join(file), b"")?
        }
        atomic(&dir.join("rc.xml"),b"<labwc_config><core><xwaylandPersistence>no</xwaylandPersistence></core></labwc_config>")?;
        atomic(&dir.join("input.json"), b"[]")?;
        atomic(
            &dir.join("Preview.qml"),
            job.plan.as_ref().ok_or("No app")?.qml(true)?.as_bytes(),
        )?;
        let mut cmd = if wayland {
            Command::new("labwc")
        } else {
            Command::new("qml6")
        };
        if wayland {
            cmd.args(["-C", ".", "-S", "qml6 Preview.qml"]);
        } else {
            cmd.arg("Preview.qml");
        }
        cmd.env_remove("DISPLAY")
            .env_remove("WAYLAND_DISPLAY")
            .env_remove("WAYLAND_SOCKET")
            .env_remove("DBUS_SESSION_BUS_ADDRESS")
            .env("XDG_RUNTIME_DIR", &dir)
            .env("XDG_CONFIG_HOME", &dir)
            .env("XDG_CONFIG_DIRS", &dir)
            .env("WLR_BACKENDS", "headless")
            .env("WLR_HEADLESS_OUTPUTS", "1")
            .env("WLR_RENDERER", "pixman")
            .env(
                "QT_QPA_PLATFORM",
                if wayland { "wayland" } else { "offscreen" },
            )
            .env("QT_QUICK_BACKEND", "software")
            .env("QML_XHR_ALLOW_FILE_READ", "1")
            .env("QML_DISABLE_DISK_CACHE", "1");
        Self::spawn(job.id, dir, &mut cmd, None)
    }
    pub fn elapsed(&self) -> Duration {
        self.start.elapsed()
    }
    pub fn ended(&mut self) -> Result<bool> {
        Ok(self.child.try_wait()?.is_some())
    }
    pub fn poll(&mut self, make: bool) -> Result<Option<(String, Option<Plan>)>> {
        if self.elapsed() > Duration::from_secs(180) {
            return Err("Codex timed out after three minutes.".into());
        }
        let Some(status) = self.child.try_wait()? else {
            return Ok(None);
        };
        if !status.success() {
            return Err(
                "Codex failed. Check codex login status, connectivity and CLI version.".into(),
            );
        }
        let path = self.dir.join("reply");
        if fs::metadata(&path)?.len() > 32768 {
            return Err("Response exceeds 32 KiB.".into());
        }
        let s = fs::read_to_string(path)?;
        if s.trim().is_empty() {
            return Err("Codex returned an empty reply.".into());
        }
        if make {
            Ok(Some((
                String::new(),
                Some(serde_json::from_str::<Plan>(&s)?.checked()?),
            )))
        } else {
            Ok(Some((s, None)))
        }
    }
}
