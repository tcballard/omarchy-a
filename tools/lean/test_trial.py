"""Host-only. No root, mounts or device required."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import session

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("trial", HERE / "try-lean.py")
trial = importlib.util.module_from_spec(spec)
spec.loader.exec_module(trial)


class Trial(unittest.TestCase):
    def test_only_one_exact_match(self):
        self.assertEqual(session.overlay("abc", [["b","X"]]), "aXc")
        for s in ("ac","abbc"):
            with self.assertRaises(ValueError):
                session.overlay(s, [["b","X"]])

    def test_readings(self):
        status = 'labwc 123\nOMARCHY_LEAN=1\nhome {"combined":true,"drawn":true,"apps":0}\n'
        raw = status + ''.join(f'sample 900000 {900000-i*1024} 1024 {i} {i*10}\n'
                               for i in range(95,104)) + status + 'task 1200 1 foo\n'
        r = trial.analyse(raw, True)
        self.assertEqual((r['median_mib'],r['peak_mib'],r['busy_pct'],r['llvm_mapped']), (99,103,10,['foo']))
        for broken in (raw.replace('123','124',1),raw.replace('true','false',1),
                       raw.replace('sample','lost',1),raw.replace('LEAN=1','LEAN=0',1)):
            with self.assertRaises(ValueError):
                trial.analyse(broken,True)

    def test_observer(self):
        # Real procfs readings. Stub the IPC, PID lookup and long idle delays.
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            for name, content in {
                'omarchy-shell': """if test "$2" = windowCount; then echo 0
elif test "$2" = active; then echo true
elif test "$1" = lock; then echo '{"secure":false,"locked":false,"pending":false,"authenticating":false}'
else echo '{"lean":true,"active":true,"combined":true,"drawn":true,"apps":0}'; fi""",
                'pgrep': 'echo "$LABPID"',
                'sleep': '/bin/sleep 0.04',
            }.items():
                tool = root/name
                tool.write_text('#!/bin/bash\n'+content+'\n')
                tool.chmod(0o755)
            env = dict(os.environ, OMARCHY_LEAN='1', EXPECT_LEAN='1', PATH=d+':'+os.environ['PATH'])
            raw = subprocess.check_output(['bash','-c','export LABPID=$$; exec bash "$1"','test',str(HERE/'measure.sh')],
                                          text=True, env=env, timeout=12)
            self.assertEqual(len(trial.analyse(raw,True)['samples_kib']),9)

    def test_rollback_armed_first_and_failure_unwinds(self):
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d)
            cfg = folder/'config'
            cfg.write_text('command = "/usr/libexec/arch-ipad-login-session"\n')
            stage, drop = folder/'stage',folder/'drop.conf'
            events = []
            def issue(*args, **kwargs):
                events.append(args[0])
                if args[0]=='systemd-run':
                    self.assertFalse(drop.exists())
                    self.assertTrue((stage/'restore.py').is_file())
            def restart():
                events.append('restart')
                if drop.exists():
                    self.assertEqual(drop.read_text().count('BindReadOnlyPaths='),5)
                    raise RuntimeError('simulated startup failure')
            original = session.Path
            def path(name):
                return cfg if name=='/etc/greetd/config.toml' else original(name)
            mask = os.umask(0o022)
            try:
                with patch.multiple(session, STAGE=stage, DROP=drop, run=issue, restart=restart, Path=path):
                    with self.assertRaisesRegex(RuntimeError,'simulated'):
                        session.apply(['test']*4)
                self.assertLess(events.index('systemd-run'), events.index('restart'))
                self.assertEqual(events.count('restart'),2)
                self.assertFalse(drop.exists())
                self.assertFalse(stage.exists())
            finally:
                os.umask(mask)


if __name__ == '__main__':
    unittest.main()
