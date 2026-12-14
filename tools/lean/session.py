"""Volatile systemd override. Run on the installed device as root over SSH."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import sys

STAGE = Path('/run/omarchy-lean-test')
DROP = Path('/run/systemd/system/greetd.service.d/80-omarchy-lean-test.conf')
TIMER = 'omarchy-lean-restore'
FILES = (
    '/usr/libexec/arch-ipad-login-session',
    '/usr/share/omarchy/shell/Commons/Wallpaper.qml',
    '/usr/share/omarchy/shell/plugins/background/Background.qml',
    '/usr/share/omarchy/shell/plugins/home/Home.qml',
)


def run(*cmd, check=True):
    return subprocess.run(cmd, check=check, timeout=35)


def overlay(base, changes):
    """Apply only unique exact contexts. Never use line numbers or fuzzy matching."""
    for old, new in changes:
        if not old or base.count(old) != 1:
            raise ValueError("Source context changed, refusing an incompatible test")
        base = base.replace(old, new, 1)
    return base


def prepare():
    config = Path('/etc/greetd/config.toml').read_text()
    if ('command = "/usr/libexec/arch-ipad-login-session"' not in config or
            'user = "tablet"' not in config or 'runfile =' in config):
        raise ValueError('This trial needs the standard Omarchy A login')
    if STAGE.exists() or DROP.exists() or Path('/run/omarchy-a-profile').exists():
        raise ValueError('Profile override already present. Restore first.')
    if Path('/var/lib/pacman/db.lck').exists():
        raise ValueError('A package transaction is in progress')
    patches = json.loads(Path(__file__).with_name('changes.json').read_text())
    if len(patches) != len(FILES):
        raise ValueError('Incomplete trial')
    result = []
    for name, changes in zip(FILES, patches):
        path = Path(name)
        if path.resolve() != path or path.stat().st_uid != 0:
            raise ValueError('Unexpected system path ' + name)
        try:
            result.append(overlay(path.read_text(), changes))
        except ValueError as e:
            raise ValueError(f'{name} differs from this build. Nothing changed.') from e
    if 'OMARCHY_LEAN=0\nif [[ $mem_kib' not in result[0] or 'export OMARCHY_START_LOCKED=1' not in result[0]:
        raise ValueError('Missing startup lock')
    return result


def restart():
    # greetd runs its initial (PIN-protected) session only on first startup.
    run('systemctl', 'stop', 'greetd.service')
    Path('/run/greetd.run').unlink(missing_ok=True)
    run('systemctl', 'start', 'greetd.service')


def restore():
    if not STAGE.is_dir():
        if DROP.exists():
            raise RuntimeError('Staging area gone. Reboot for a clean session.')
        return
    DROP.unlink(missing_ok=True)
    run('systemctl', 'daemon-reload')
    restart()
    run('systemctl', 'stop', TIMER + '.timer', check=False)
    shutil.rmtree(STAGE)
    print('Original desktop started. Unlock as usual.')


def apply(files):
    os.umask(0o022)
    STAGE.mkdir(mode=0o755)
    try:
        # Copy this script, not a user-writable path, into the root-owned timer.
        shutil.copyfile(__file__, STAGE / 'restore.py')
        lines = ['[Service]']
        for i, (dst, body) in enumerate(zip(FILES, files)):
            src = STAGE / str(i)
            src.write_text(body)
            src.chmod(0o755 if i == 0 else 0o644)
            lines.append(f'BindReadOnlyPaths={src}:{dst}')
        # /run can be noexec. Have the normal initial session read the script
        # through bash in that case, leaving the PAM and PIN setup unchanged.
        cfg = Path('/etc/greetd/config.toml').read_text().replace(
            'command = "/usr/libexec/arch-ipad-login-session"',
            'command = "/bin/bash /usr/libexec/arch-ipad-login-session"')
        (STAGE / 'config.toml').write_text(cfg)
        lines.append(f'BindReadOnlyPaths={STAGE}/config.toml:/etc/greetd/config.toml')
        # Same selection as /run/omarchy-a-profile=lean, private to this
        # session only. A mount target in /run would leave an empty file.
        login = STAGE / '0'
        login.write_text(login.read_text().replace('OMARCHY_LEAN=0\nif [[ $mem_kib', 'OMARCHY_LEAN=1\nif [[ $mem_kib', 1))
        run('bash', '-n', str(STAGE / '0'))
        DROP.parent.mkdir(exist_ok=True, parents=True)
        run('systemd-run', '--collect', '--unit=' + TIMER, '--on-active=15min',
            '--timer-property=AccuracySec=1s', '/usr/bin/python3', '-I', str(STAGE / 'restore.py'), 'restore')
    except BaseException:
        shutil.rmtree(STAGE)
        raise
    try:
        with DROP.open('x') as fp:
            fp.write('\n'.join(lines) + '\n')
        run('systemctl', 'daemon-reload')
        restart()
    except BaseException:
        restore()
        raise
    print('Lean session started. Automatic restore in 15 minutes will close desktop apps.')


if __name__ == '__main__':
    if sys.argv[1:] == ['check']:
        prepare()
        print('Compatible session files.')
    elif os.geteuid() != 0:
        sys.exit('Needs sudo for a temporary greetd override.')
    elif sys.argv[1:] == ['start']:
        apply(prepare())
    elif sys.argv[1:] == ['restore']:
        restore()
    else:
        sys.exit('Expected check, start or restore.')
