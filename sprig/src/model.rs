use crate::{atomic, Result};
use serde::{Deserialize, Serialize};
use std::{fs, path::Path};

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Checklist,
    Counter,
    Cards,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Plan {
    pub kind: Kind,
    pub title: String,
    pub items: Vec<String>,
}

impl Plan {
    pub fn checked(self) -> Result<Self> {
        fn label(s: &str, limit: usize) -> bool {
            !s.trim().is_empty() && s.chars().count() <= limit
                && !s.chars().any(|c| c.is_control() || matches!(c, '\u{2028}' | '\u{2029}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}'))
        }
        if !label(&self.title, 42)
            || !(1..=12).contains(&self.items.len())
            || self.items.iter().any(|s| !label(s, 100))
        {
            return Err(
                "Use a name of up to 42 characters and 1–12 items of up to 100 characters each."
                    .into(),
            );
        }
        Ok(self)
    }
    pub fn qml(&self, preview: bool) -> Result<String> {
        // One JSON literal in a fixed component. Never interpret generated code or rich text.
        Ok(include_str!("../ui/Tool.qml")
            .replace("@PREVIEW@", if preview { "true" } else { "false" })
            .replace("@PLAN@", &serde_json::to_string(self)?))
    }
    pub fn install(&self, id: u64, home: &Path) -> Result<()> {
        let dir = home.join(format!(".local/share/sprig/tools/{id}"));
        let menu = home.join(".local/share/applications");
        fs::create_dir_all(&dir)?;
        fs::create_dir_all(&menu)?;
        let file = dir.join("Main.qml");
        let path = file.to_str().ok_or("Unsupported home path")?;
        if path.contains(['%', '"', '\\', '`', '$', '\n', '\r']) {
            return Err("Unsupported launcher path".into());
        }
        let name = self.title.trim().replace('\\', "\\\\");
        atomic(&file, self.qml(false)?.as_bytes())?;
        let entry=format!("[Desktop Entry]\nType=Application\nName={name} · Sprig\nExec=env QT_QUICK_BACKEND=software qml6 \"{path}\"\nIcon=io.github.tcballard.Sprig\nTerminal=false\nCategories=Utility;\n");
        atomic(
            &menu.join(format!("io.github.tcballard.Sprig.tool{id}.desktop")),
            entry.as_bytes(),
        )
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    Queued,
    Running,
    Failed,
    Stopped,
    Review,
    Installed,
    Done,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Job {
    pub id: u64,
    #[serde(default)]
    pub parent: Option<u64>,
    pub phase: Phase,
    pub prompt: String,
    pub make: bool,
    pub reply: String,
    pub plan: Option<Plan>,
}

#[derive(Default, Clone, Serialize, Deserialize)]
pub struct Book {
    pub next: u64,
    pub jobs: Vec<Job>,
}

impl Book {
    pub fn recover(&mut self) {
        for job in &mut self.jobs {
            if matches!(job.phase, Phase::Running | Phase::Queued) {
                job.phase = Phase::Stopped;
                job.reply = "Interrupted. Retry when ready.".into();
            }
        }
    }
    pub fn add(&mut self, prompt: &str, make: bool, plan: Option<Plan>) -> Result<u64> {
        if prompt.trim().is_empty() || prompt.len() > 4096 {
            return Err("Enter a request of 1–4096 bytes.".into());
        }
        if self.jobs.len() >= 64 {
            return Err("History is full. Delete an earlier task first.".into());
        }
        self.next += 1;
        self.jobs.push(Job {
            id: self.next,
            parent: None,
            phase: if plan.is_some() {
                Phase::Review
            } else {
                Phase::Queued
            },
            prompt: prompt.trim().into(),
            make,
            reply: String::new(),
            plan,
        });
        Ok(self.next)
    }
    pub fn get(&mut self, id: u64) -> Result<&mut Job> {
        self.jobs
            .iter_mut()
            .find(|j| j.id == id)
            .ok_or_else(|| "Unknown task".into())
    }
    pub fn save(&self, path: &Path) -> Result<()> {
        atomic(path, &serde_json::to_vec(self)?)
    }
    pub fn prompt(&self, j: &Job) -> String {
        // Follow only the selected conversation. A new task never inherits ambient history.
        let mut context = Vec::new();
        let mut parent = j.parent;
        for _ in 0..3 {
            let Some(p) = self
                .jobs
                .iter()
                .find(|p| Some(p.id) == parent && p.id < j.id)
            else {
                break;
            };
            context.push((
                &p.prompt,
                p.reply.chars().take(1500).collect::<String>(),
                &p.plan,
            ));
            parent = p.parent;
        }
        let system = if j.make {
            "Design a small touch app. Return ONLY JSON with kind (checklist, counter or cards), title (1–42 characters), items (1–12 short single-line labels of at most 100 characters). Cards reveal the text after | on tap. No code."
        } else {
            "Answer the request in plain text. You cannot act on the tablet. Be concise."
        };
        format!("{system} Do not use tools, files or shell commands.\nPrevious chat, newest first: {}\nRequest: {}",serde_json::to_string(&context).unwrap_or_default(),j.prompt)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn interrupted_work_never_replays() {
        let mut b = Book::default();
        b.add("First", false, None).unwrap();
        b.add("Second", true, None).unwrap();
        b.jobs[0].phase = Phase::Running;
        b.recover();
        assert!(b.jobs.iter().all(|j| j.phase == Phase::Stopped));
        assert_eq!(b.add("Third", false, None).unwrap(), 3);
    }
    #[test]
    fn new_chats_and_forks_are_independent() {
        let mut b = Book::default();
        b.add("private", false, None).unwrap();
        b.add("other", false, None).unwrap();
        b.add("new", false, None).unwrap();
        assert!(!b.prompt(&b.jobs[2]).contains("private"));
        b.jobs[2].parent = Some(1);
        let prompt = b.prompt(&b.jobs[2]);
        assert!(prompt.contains("private") && !prompt.contains("other"));
    }
    #[test]
    fn reject_code_and_bad_labels() {
        for s in [
            r#"{"kind":"shell","title":"test","items":["one"]}"#,
            r#"{"kind":"cards","title":"test","items":[]}"#,
            r#"{"kind":"cards","title":"test","items":["one"],"command":"foo"}"#,
            r#"{"kind":"cards","title":"bad\nExec=other","items":["one"]}"#,
        ] {
            assert!(serde_json::from_str::<Plan>(s)
                .ok()
                .and_then(|p| p.checked().ok())
                .is_none());
        }
    }
    #[test]
    fn model_strings_stay_in_json() {
        let p = Plan {
            kind: Kind::Checklist,
            title: "@PREVIEW@".into(),
            items: vec!["\"} ; Qt.quit() //".into()],
        };
        assert!(p
            .qml(false)
            .unwrap()
            .contains(&serde_json::to_string(&p).unwrap()));
    }
}
