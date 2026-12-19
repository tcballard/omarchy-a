# Privacy on Omarchy A

## Try it from a checkout

Run these as the desktop user on a booted tablet or modern Linux guest. No image install, system upgrade or root access is needed to run these checks. The preview uses separate temporary preferences and leaves the running desktop alone.

```sh
git clone --depth 1 --branch privacy/omarchy-a https://github.com/tcballard/omarchy-a.git omarchy-a-privacy
cd omarchy-a-privacy
tools/privacy-smoke
tools/privacy-smoke --preview
tools/privacy-smoke --calculator
```

1. The first command in the checkout prints the CPU architecture, page size and a capability report. It writes a sample policy under a temporary directory and exercises the launcher with an invisible host file and distinct network and mount namespaces. A nonzero exit means the isolation test did not pass. No internet request is involved.
2. Run the preview from a Wayland terminal. It opens the Privacy page alone for up to five minutes, even if isolation is unavailable. Toggle the history switches. Check that they change and that the layout fits both orientations. Only the preview preferences change. Closing it discards them. The preview does not run the clipboard or notification services.
3. The last command opens Omacalc for up to three minutes in a disposable home. Check keyboard, touch and display. If it fails, keep the terminal output. No retry launches a normal calculator.

The two graphical checks need the normal Omarchy A desktop tools. The CLI needs Python 3.10 or later, and the smoke script uses jq. Offline launch needs Bubblewrap with `--disable-userns`, util-linux with `unshare --map-current-user`, and working nested user, mount, IPC, PID, UTS and network namespaces. Check `command -v bwrap unshare` first. AppArmor or local policy may prohibit namespaces. Keep those protections in place. Missing isolation disables new selections and prevents selected apps opening. The doctor tests the namespace setup separately from display and app compatibility.

## Installed desktop

The desktop package ships the page, services and commands together. Open **Settings → Privacy** or run `omarchy-settings privacy`. On an installed build the switches apply to your real account. The first three start off, including on upgrades. Older entries stay available. Clear existing history in the relevant picker or notification centre if needed. This does not promise removal of cached images, backups or app-owned records.

- **Clipboard** controls the two history watchers. Sensitive copies are still skipped when history is enabled. The active clipboard continues to work.
- **Notifications** controls saving new live and dismissed notifications, including quiet delivery. Notifications still appear on screen. A separate Hub or plugin can keep its own records.
- **Recents** hides the recent rows in Home search and skips new recent-file queries while hidden. Other programs can still record activity.
- **Require signed packages** adds an optional preflight to `omarchy-update`. It queries effective package signature and trust settings for every configured pacman repository. If any are optional, trust all keys or cannot be checked, it stops before sudo. Pacman performs signature verification. This neither changes keyrings nor covers AUR builds, repository database signatures, direct pacman commands, rollback protection or the boot chain. Leave the guard disabled while an old installation still needs its keyring migration.

```sh
omarchy-privacy status
omarchy-privacy doctor
omarchy-privacy set notifications off
omarchy-privacy set clipboard off
omarchy-privacy set recents off
omarchy-privacy set signedUpdates on
omarchy-privacy guard-update
omarchy-privacy offline omacalc on
omarchy-privacy launch omacalc -- omacalc
omarchy-privacy offline omacalc off
```

The settings file is `$XDG_CONFIG_HOME/omarchy/privacy.json`, normally `~/.config/omarchy/privacy.json`. Writes are serialised and atomic. A malformed policy blocks managed starts. Inspect the file before repairing it. Moving it aside resets all preferences, including app restrictions. Closing an existing app and opening it again is required for a launch change.

## Where isolation applies

Home, Search and menu desktop entries use `AppLibrary.launch` and `uwsm-app -a ID -- COMMAND`. The policy wraps the command before native and fallback scope handling. Selected apps cannot use the Home menu's alternate desktop actions. Terminal entries and shell-hosted Settings are excluded from selection.

The offline profile starts in a fresh network namespace and maps the system runtime read-only. Home and temporary files disappear when the last process exits. It exposes no ordinary home, session bus, camera, sound server, GPU device or X11 socket. A GUI app gets the current Wayland socket. Compositor permissions still matter for clipboard, screen capture, input and other extensions. Avoid running untrusted programs against a sensitive session. This is launch isolation, not a system-wide restriction on the same executable or user. Direct shortcuts without an ID, shell commands, already open apps and plugins sharing the shell are outside its scope.

For a one-off launch, use `omarchy-privacy run -- COMMAND`. To add one read-only file, run `omarchy-privacy view FILE -- VIEWER`. The selected file appears under /input and its sandbox path is appended to the viewer's arguments. The viewer must work without D-Bus, personal settings or a GPU. Check that you can reopen your original afterwards. Never rely on the temporary home to save work.

## Optional private volume

**Separate hardware trial.** Skip this for the first desktop test. This feature has only had simulated lifecycle tests. It requires a trusted installed copy of the command, sudo, device mapper with dm-crypt, loop devices, ext4, cryptsetup and e2fsprogs. The doctor checks only for cryptsetup and the mapper control node. Back up the tablet and keep a strong passphrase separate from the screen PIN. Losing the passphrase can mean losing the entire volume.

`sudo omarchy-vault create 256` allocates a new 256 MiB file in /var/lib/omarchy-vault, formats that new volume with LUKS2 and ext4, and mounts it at /run/omarchy-private-UID. Use the interactive prompts. It refuses existing files and accepts no device name or custom path. Creating it does not encrypt existing data. To check the volume, write a disposable file, close it, open it and compare the file. Keep real data out until the recovery path has been tested.

```sh
sudo omarchy-vault status
sudo omarchy-vault close
sudo omarchy-vault open
sudo omarchy-vault close
```

Only files placed inside the mounted folder are protected at rest. Close it before leaving the device. Screen lock does not close it. A busy unmount fails, leaving the volume open. Close readers and shells using that directory and check status again. Interrupted creation preserves the image for inspection. There is no automatic delete, migration or reformat. The rest of Linux remains unencrypted. Anyone able to replace the boot environment could capture the passphrase on a later boot.

## Inheriting this in another desktop

Take the shell, English strings, `uwsm-app`, `omarchy-privacy` and updated clipboard capture script together. Include both commands in any staging allowlist and on PATH. Keep the updated launcher even if the native scope helper is absent. Supply the optional isolation tools only where the kernel can use them. A distributable image that promises offline apps needs Bubblewrap in its package recipe. This fork does not change the external Orchard packages repository.

For Hedgerow, exercise the modern ARMv7 guest first. Run the same smoke check and preserve the doctor output. For native workers call `omarchy-privacy launch ID -- COMMAND` at the process boundary. Never delegate an offline request to an unrestricted worker. A QML page sharing Quickshell cannot be isolated separately. The Hub must honour the notification preference when importing records into its own database. The legacy 3.4 guest should show isolation as unavailable. USB recovery, SSH, lock authentication and boot firmware are unchanged.

## Regression checks

Run `python3 -m unittest discover -s tests`. Use `REQUIRE_PRIVACY_SANDBOX=1 python3 -m unittest discover -s tests -p test_privacy.py` on a Linux test host to require the live sandbox check. Before rollout on a mini 4, compare cold launch time, memory and idle CPU with the same settings and programs. Test clipboard text and images, quiet notifications, previous history, recent rows, lock and wake, and USB recovery on an installed test build. Record the board, kernel and channel with any failure.
