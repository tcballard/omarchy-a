# Sprig 0.1 · Agent Edition

A user-level preview by Tom Ballard in [tcballard’s independent fork](https://github.com/tcballard/omarchy-a/tree/agent-edition).
Based on Omarchy A. No endorsement by Orchard Linux. No Taku or Android code.

## Try it on an iPad mini 4

Start the installed Omarchy A desktop, sign in and connect it to a Linux computer
that already has access via the Orchard CLI. Connect one device. Download the
ARM64 field kit and run these commands on that computer.

```sh
tar -xzf Sprig-aarch64.tar.gz
bash Sprig/deploy
```

Alternatively, extract the archive on the tablet and run `bash Sprig/install`
in its terminal. Use your normal account. No sudo, flashing, system package
replacement, update channel change or compiler on the tablet. The installer
requires Bash, coreutils, flock, qml6 and the Qt Quick modules on Omarchy A.
The optional Labwc preview also uses Qt Wayland. The application appears as
**Sprig** in the launcher. A shell built from this fork also adds a shortcut
to the Agents panel once installed. The kit leaves an existing system shell
alone.

1. Choose **Create checklist**. The Train bag draft uses no network or provider.
2. Choose **Preview**. Look for “Live labwc” or “Qt offscreen”. Both show
   a real QML app. The latter is the fallback when a second compositor cannot
   start. Only the labwc path exercises a separate Wayland display.
3. Choose **Take over**, tap Laptop, then **Return control**. Check that taps
   stop changing the preview. It has temporary data and closes after five minutes.
4. **Install…** and confirm. Open Train bag, tick something and reopen it.
   The installed version starts clean and remembers its own changes.
5. Rotate the device, check the keyboard and try a second task while one runs.
   Ctrl+N starts fresh, Ctrl+Enter sends, Escape exits a preview or goes back.
6. With a recent, signed-in Codex CLI on PATH, try **Make app** with
   “A counter for tea, coffee and water”. Follow up with “Add decaf”.
   Each revision is a separate draft. **Ask** returns a plain-text answer.

Use `~/.local/share/sprig/sprig doctor` for basic checks. If necessary, start with
`SPRIG_OFFSCREEN=1 ~/.local/share/sprig/sprig` after closing Sprig. Check
`codex login status` if a live request fails. Detection checks CLI presence only.
On hardware, compare `free -m` and `ps -C sprig,qml6,labwc,codex -o comm,rss`
before starting, during preview, and after closing it. Check that the original
desktop stays responsive and that only the extra preview processes exit.

## Control and privacy

* A Rust broker serialises work. One Codex process and one private preview
  at most. Closing the UI lets active requests finish. A new launch recovers
  interrupted tasks as stopped and requires an explicit retry. History holds up
  to 64 tasks. Delete old tasks to free slots.
* Only Send or Retry invokes Codex. The current request and up to three linked
  turns go to the signed-in CLI. New starts with no previous chat. Sprig requests
  ephemeral, read-only execution with shell tools disabled and user configuration
  ignored. Treat the CLI itself as trusted local software. A preview isolates
  display and input only. It is not an OS security boundary.
* App requests return **data**. The renderer accepts a checklist, counters or
  flashcards with 1–12 items. A fixed Qt template renders plain text. There is
  no executable model output, arbitrary desktop control or unattended install.
  Takeover sends taps only to that preview. Returning control makes it read-only.
* The native QML window talks to Rust over a random IPv4 loopback port with a
  fresh private session token. Scratch files live under `$XDG_RUNTIME_DIR/sprig`.
  History is plain text under `~/.local/state/sprig`. Installed apps and saved
  values live under `~/.local/share/sprig/tools`. Deleting a task keeps its app.
  Keep secrets out of prompts. The underlying tablet storage may be unencrypted.

## Remove

Close the app and let running tasks finish. Run on the tablet, or prefix with
`orchard exec -- sh -c` and quote the command on the host.

```sh
~/.local/share/sprig/uninstall
```

To delete Sprig's generated apps, saved app data and task history as well,
use `~/.local/share/sprig/uninstall --purge` instead. After a normal uninstall,
reinstall first to use the purge option.

## Develop the independent app

Use Rust 1.90 and Python 3.11+ in the sprig directory. Host tests need qml6,
Qt Quick Controls, Layouts, Templates, QtCore and QtQml WorkerScript. The
test provider is a fixture and does not use your credentials.

```sh
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
cargo build --locked
bash tests/deploy.sh
python3 tests/smoke.py
SPRIG_REQUIRE_LABWC=1 python3 tests/smoke.py
rustup target add aarch64-unknown-linux-musl
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER=rust-lld
cargo build --release --locked --target aarch64-unknown-linux-musl
SPRIG_RUNNER=qemu-aarch64 SPRIG_BIN=target/aarch64-unknown-linux-musl/release/sprig SPRIG_OFFSCREEN=1 python3 tests/smoke.py
./bundle
```

The bundle is a desktop application. Full operating system builds continue
to use `orchard build`. The project licence is GPL-2.0-or-later. Cargo dependencies
retain their respective licences.
