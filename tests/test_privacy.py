"""Exercise the real launcher and isolation when the host permits namespaces."""
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SHELL = ROOT / "desktop/shell"
CLI = SHELL / "bin/omarchy-privacy"
LAUNCH = SHELL / "bin/uwsm-app"
CAPTURE = SHELL / "shell/plugins/clipboard/capture.sh"


class PolicyTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.config = self.root / "config"
        self.policy = self.config / "omarchy/privacy.json"
        self.env = dict(os.environ, HOME=str(self.root), XDG_CONFIG_HOME=str(self.config),
                        XDG_RUNTIME_DIR="", XDG_STATE_HOME=str(self.root / "state"),
                        WAYLAND_DISPLAY="", OMARCHY_UWSM_FAST="0", PRIVATE_TOKEN="not-for-apps")

    def invoke(self, *args, check=True, cmd=CLI, data=None, **env):
        prefix = [sys.executable, "-I", CLI] if cmd == CLI else ["bash", cmd]
        return subprocess.run([*prefix, *args], capture_output=True, text=True, check=check,
                              timeout=12, input=data, env={**self.env, **env})

    def test_default_no_history_and_atomic_changes(self):
        defaults = json.loads(self.invoke("status").stdout)
        self.assertEqual(defaults, dict(clipboard=False, notifications=False, recents=False,
                                        signedUpdates=False, offline=[]))
        self.assertFalse(self.policy.exists())
        self.invoke("set", "clipboard", "on")
        self.invoke("offline", "org.example.notes.desktop", "on")
        self.invoke("offline", "org.example.notes", "on")
        self.assertEqual(json.loads(self.policy.read_text()), defaults | {
            "clipboard": True, "offline": ["org.example.notes"]})
        self.assertEqual(self.policy.stat().st_mode & 0o777, 0o600)
        self.invoke("offline", "org.example.notes", "off")
        self.assertEqual(json.loads(self.invoke("status").stdout)["offline"], [])

    def test_bad_inputs_and_corruption_are_never_treated_as_permission(self):
        for name in ["../escape", "", "-v", "x;touch z", "a\nb"]:
            self.assertNotEqual(self.invoke("offline", name, "on", check=False).returncode, 0)
        self.invoke("set", "notifications", "on")
        for invalid in ("{", "{}", '{"offline":true}', '["id"]'):
            self.policy.write_text(invalid)
            self.assertNotEqual(self.invoke("set", "clipboard", "off", check=False).returncode, 0)
            self.assertEqual(self.policy.read_text(), invalid)
            result = self.invoke("launch", "id", "--", "echo", "unsafe", check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("unsafe", result.stdout)

    @unittest.skipUnless(shutil.which("jq") and sys.platform == "linux", "jq launcher path")
    def test_only_a_confirmed_unrestricted_launch_can_skip_the_helper(self):
        self.invoke("offline", "selected", "on")
        launcher = self.root / "uwsm-app"
        shutil.copy(LAUNCH, launcher)  # Missing helper makes an attempted fallback visible.
        result = self.invoke("-a", "other", "--", "echo", "ordinary", cmd=launcher)
        self.assertEqual(result.stdout, "ordinary\n")
        self.assertNotEqual(self.invoke("-a", "selected.desktop", "--", "true", cmd=launcher, check=False).returncode, 0)
        for invalid in ["{}", '{"offline":[]}', "null", "{", self.policy.read_text() * 2]:
            self.policy.write_text(invalid)
            self.assertNotEqual(self.invoke("-a", "other", "--", "true", cmd=launcher, check=False).returncode, 0)

    def test_ordinary_launch_keeps_argument_boundaries(self):
        self.invoke("offline", "example", "on")
        line = 'two words $USER ; echo wrong'
        self.assertEqual(self.invoke("launch", "other", "--", "printf", "%s", line).stdout, line)

    @unittest.skipUnless(shutil.which("jq") and shutil.which("perl"), "capture tools required")
    def test_capture_checks_policy_before_creating_any_file(self):
        for kind in ("text", "image/png"):
            self.assertEqual(self.invoke(kind, cmd=CAPTURE, data="private").stdout, "")
        self.assertFalse((self.root / "state").exists())
        self.invoke("set", "clipboard", "on")
        tool = self.root / "wl-paste"
        tool.write_text("#!/bin/sh\necho text/plain\n")
        tool.chmod(0o755)
        path = f"{self.root}:{os.environ['PATH']}"
        result = self.invoke("text", cmd=CAPTURE, data="hello", PATH=path)
        self.assertEqual(json.loads(result.stdout)["text"], "hello")
        self.assertFalse(self.invoke("text", cmd=CAPTURE, data="secret", CLIPBOARD_STATE="sensitive", PATH=path).stdout)

    def test_update_guard_refuses_unknown_and_mixed_repositories(self):
        main = runpy.run_path(str(CLI))["main"]
        for repos, allowed in [({}, False), ({"core": True, "edge": False}, False), ({"core": True}, True)]:
            with mock.patch.dict(main.__globals__, read=lambda: {"signedUpdates": True},
                                 repositories=lambda: repos):
                if allowed:
                    main(["guard-update"])
                else:
                    with self.assertRaises(ValueError):
                        main(["guard-update"])

    def test_effective_signature_policy(self):
        required = runpy.run_path(str(CLI))["packages_required"]
        self.assertTrue(required("PackageRequired\nPackageTrustedOnly\nDatabaseOptional\nDatabaseTrustAll"))
        self.assertTrue(required("Required TrustedOnly DatabaseOptional"))
        for level in ("", "PackageRequired", "Optional TrustedOnly", "Required TrustAll",
                      "Required TrustedOnly PackageNever", "Required TrustedOnly Unknown"):
            self.assertFalse(required(level), level)

    @unittest.skipUnless(sys.platform == "linux" and Path("/usr/bin/python3").exists(), "Linux launcher")
    def test_scope_failure_does_not_drop_policy(self):
        self.invoke("offline", "example", "on")
        runner = self.root / "systemd-run"
        runner.write_text("#!/bin/sh\nexit 1\n")
        runner.chmod(0o755)
        # The invalid socket name must block even before namespace creation.
        result = self.invoke("-a", "example.desktop", "--", "echo", "unsafe", cmd=LAUNCH,
                             PATH=f"{self.root}:{os.environ['PATH']}", XDG_RUNTIME_DIR=str(self.root),
                             WAYLAND_DISPLAY="../bad", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Wayland", result.stderr)
        self.assertNotIn("unsafe", result.stdout)

    @unittest.skipUnless(sys.platform == "linux", "Linux namespaces")
    def test_real_offline_launch_and_single_file_view(self):
        if not json.loads(self.invoke("doctor").stdout)["sandbox"]:
            if os.getenv("REQUIRE_PRIVACY_SANDBOX"):
                self.fail("offline sandbox unavailable")
            self.skipTest("offline sandbox unavailable")
        secret = self.root / "private"
        secret.write_text("private data")
        self.invoke("offline", "example", "on")
        script = """set -eu
test "$HOME" = /home/app
test -z "\x24{PRIVATE_TOKEN-}"
test ! -e "$1" && test ! -e /dev/video0 && test ! -e /dev/snd || exit 7
test ! -e /run/dbus && test ! -e /run/app/bus || exit 8
test "$(readlink /proc/self/ns/net)" != "$2"
test "$(readlink /proc/self/ns/pid)" != "$3"
test "$(readlink /proc/self/ns/mnt)" != "$4"
touch ephemeral
echo isolated
"""
        result = self.invoke("-a", "example", "--", "/bin/sh", "-c", script, "probe", secret,
                             *(os.readlink("/proc/self/ns/" + n) for n in ("net", "pid", "mnt")), cmd=LAUNCH)
        self.assertEqual(result.stdout.strip(), "isolated")
        self.assertFalse(self.invoke("run", "--", "/bin/sh", "-c", "test ! -e ephemeral").stdout)
        doc = self.root / "hello world"
        doc.write_text("selected")
        result = self.invoke("view", doc, "--", "/bin/sh", "-c",
                             'cat "$1"; ! (echo overwrite > "$1")', "viewer")
        self.assertEqual(result.stdout, "selected")
        self.assertEqual(doc.read_text(), "selected")
        self.assertNotEqual(self.invoke("view", self.root, "--", "true", check=False).returncode, 0)


class VaultTests(unittest.TestCase):
    # Pure lifecycle tests. No sudo, device, loop mapping or real passphrase.
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.operate = runpy.run_path(str(SHELL / "bin/omarchy-vault"))["operate"]
        self.calls = []
        self.operate.__globals__.update(BASE=self.root, RUNTIME=self.root, MAPPER=self.root / "mapper",
                                       run=lambda *argv: self.calls.append(argv), secure=lambda *a, **kw: None)
        self.image = self.root / "1000.luks"

    def test_only_fresh_files_can_reach_format(self):
        self.image.write_bytes(b"existing")
        with mock.patch("shutil.disk_usage", return_value=mock.Mock(free=2**32)):
            with self.assertRaises(FileExistsError):
                self.operate("create", 1000, 256)
        self.assertEqual(self.image.read_bytes(), b"existing")
        self.assertEqual(self.calls, [])
        self.operate("open", 1000)
        self.assertEqual([c[0] for c in self.calls], ["cryptsetup", "mount"])
        self.assertIn("nodev,nosuid,noexec", self.calls[-1])

    def test_create_failure_closes_mapping_without_reformatting(self):
        def run(*args):
            self.calls.append(args)
            if args[0] == "mkfs.ext4":
                raise OSError("mock format failure")
        self.operate.__globals__["run"] = run
        with mock.patch("os.posix_fallocate", create=True), mock.patch("shutil.disk_usage", return_value=mock.Mock(free=2**32)):
            with self.assertRaises(OSError):
                self.operate("create", 1000, 128)
        self.assertEqual([c[:2] for c in self.calls], [("cryptsetup", "luksFormat"),
                         ("cryptsetup", "open"), ("mkfs.ext4", "-q"), ("cryptsetup", "close")])
        self.assertTrue(self.image.exists())

    def test_busy_unmount_never_forces_close(self):
        run = mock.Mock(side_effect=OSError("busy"))
        self.operate.__globals__["run"] = run
        with mock.patch("os.path.ismount", return_value=True), self.assertRaises(OSError):
            self.operate("close", 1000)
        run.assert_called_once_with("umount", self.root / "omarchy-private-1000")
