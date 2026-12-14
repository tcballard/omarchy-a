#!/usr/bin/env python3
"""Run from the XPS with an unlocked, installed Omarchy A phone attached."""
import argparse
import json
import os
from pathlib import Path
import re
import shlex
import statistics
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
BUILD = '9d43f8de1e67bb9c76c4c185cbca7111a49dd024'
DEFAULT = 'tablet@172.16.42.1'


def analyse(raw, lean):
    rows, pids, tasks, profiles, modes, env, gauges = [], [], [], [], [], {}, {}
    for line in raw.splitlines():
        key, _, value = line.partition(' ')
        if key == 'sample':
            rows.append(list(map(int, value.split())))
        elif key == 'labwc':
            pids.append(int(value))
        elif key == 'task':
            pss, llvm, name = value.split()
            tasks.append(dict(name=name, pss_kib=int(pss), llvm=bool(int(llvm))))
        elif key == 'home':
            profiles.append(json.loads(value))
        elif key == 'zram':
            gauges['zram_bytes'] = list(map(int, value.split()))
        elif key == 'detail':
            field, _, reading = value.partition(' ')
            gauges.setdefault('memory_kib', {})[field] = int(reading)
        elif key in ('kernel', 'brightness'):
            gauges[key] = value
        elif key == 'battery':
            field, _, reading = value.partition(' ')
            gauges[field] = reading
        elif '=' in line:
            field, _, reading = line.partition('=')
            if field == 'OMARCHY_LEAN':
                modes.append(reading)
            if field in ('OMARCHY_LEAN', 'WLR_RENDERER', 'SDL_RENDER_DRIVER', 'GSK_RENDERER'):
                env[field] = reading
    if len(pids) != 2 or pids[0] != pids[1] or len(rows) != 9 or len({r[0] for r in rows}) != 1:
        raise ValueError('Incomplete or restarted session. Discarding this measurement.')
    if lean and (modes != ['1','1'] or len(profiles) != 2 or
                 not all(p['combined'] and p['drawn'] and p['apps'] == 0 for p in profiles)):
        raise ValueError('Cannot verify a lean Home session.')
    if not lean and '1' in modes:
        raise ValueError('Already running lean. Restore the regular session first.')
    used = [r[0] - r[1] for r in rows]
    if min(used) < 0 or rows[-1][4] <= rows[0][4]:
        raise ValueError('Invalid guest counters')
    busy = 100 * (rows[-1][3]-rows[0][3]) / (rows[-1][4]-rows[0][4])
    tasks.sort(key=lambda t: -t['pss_kib'])
    return dict(total_kib=rows[0][0], median_mib=statistics.median(used)/1024,
                peak_mib=max(used)/1024, swap_mib=rows[-1][2]/1024, busy_pct=round(busy,2),
                samples_kib=used, labwc_pid=pids[0], profile=profiles, render=env, gauges=gauges,
                top_pss=tasks[:12], llvm_mapped=[t['name'] for t in tasks if t['llvm']])


def test(host, action, control):
    ssh = ['ssh', '-S', str(control), '-oControlMaster=auto', '-oControlPersist=120',
           '-oConnectTimeout=8', '-oServerAliveInterval=5', '-oServerAliveCountMax=3']
    def remote(cmd, data=None, interactive=False, limit=65):
        return subprocess.run([*ssh, '-tt' if interactive else '-T', host, cmd],
                              input=data, text=True, stdout=None if interactive else subprocess.PIPE,
                              check=True, timeout=limit).stdout

    def measure(lean):
        print('Leave Home unlocked, screen lit and untouched for 30 seconds.', flush=True)
        raw = remote('EXPECT_LEAN=' + str(int(lean)) + ' timeout -k 3 55 bash -s',
                     (HERE/'measure.sh').read_text())
        out = analyse(raw, lean)
        print(f"Median {out['median_mib']:.1f} MiB used, peak {out['peak_mib']:.1f} MiB, "
              f"swap {out['swap_mib']:.1f} MiB, CPU busy {out['busy_pct']:.1f}%")
        return out

    def restore():
        remote('if test -f /run/omarchy-lean-test/restore.py; then '
               'sudo timeout -k 5 145 python3 -I /run/omarchy-lean-test/restore.py restore; '
               'else echo "No active trial."; fi', interactive=True, limit=185)

    if action == 'restore':
        restore()
        return
    model = remote("test $(id -un) = tablet && test -r /proc/device-tree/model && tr -d '\\000' </proc/device-tree/model").strip()
    print('Connected to', model)
    if action == 'measure':
        print(json.dumps(measure(True), indent=2))
        return
    scratch = remote('umask 077; mktemp -d /tmp/lean-test.XXXXXXXX').strip()
    if not re.fullmatch('/tmp/lean-test\\.[A-Za-z0-9]{8}', scratch):
        raise ValueError('Unexpected SSH response')
    try:
        for name in ('changes.json', 'session.py'):
            remote(f'umask 077; cat > {scratch}/{name}', (HERE/name).read_text())
        check = f'python3 -I {scratch}/session.py check'
        print(remote(f'command -v sudo systemd-run jq omarchy-shell >/dev/null && {check}').strip())
        if action == 'check':
            return
        print('Save work and close every app. Set a still wallpaper. Unlock and leave the phone on Home.')
        print('The desktop restarts twice and asks for your PIN. A 15-minute timer restores normal login even if SSH drops.')
        if input('Type TEST to run the comparison > ').strip() != 'TEST':
            return
        report = dict(build=BUILD, model=model, metric='MemTotal - MemAvailable', started=int(time.time()))
        report['stock'] = measure(False)
        filename = Path(time.strftime('lean-%Y%m%d-%H%M%S.json'))
        filename.write_text(json.dumps(report, indent=2)+'\n')
        print('Starting temporary desktop. Use your tablet account password if sudo asks.')
        active = False
        try:
            remote(f'sudo timeout -k 5 175 python3 -I {scratch}/session.py start', interactive=True, limit=215)
            active = True
            input('Wait for the PIN screen, unlock, then press Enter at Home without opening apps. ')
            report['lean'] = measure(True)
            a, b = report['stock'], report['lean']
            if a['total_kib'] != b['total_kib'] or a['labwc_pid'] == b['labwc_pid']:
                raise ValueError('Expected a fresh desktop on the same running kernel.')
            saved = a['median_mib'] - b['median_mib']
            if a['gauges'].get('brightness') != b['gauges'].get('brightness'):
                print('Brightness changed. Avoid power comparisons across these readings.')
            report.update(saved_mib=saved, median_under_100=b['median_mib'] < 100,
                          all_under_100=b['peak_mib'] < 100)
            filename.write_text(json.dumps(report, indent=2)+'\n')
            print(f"Stock {a['median_mib']:.1f} → lean {b['median_mib']:.1f} MiB. Savings {saved:+.1f} MiB.")
            print(f"All nine below 100 MiB? {report['all_under_100']}. Report saved to {filename}.")
            print('Largest readable memory users after the test (proportional share)')
            for task in b['top_pss'][:5]:
                print(f"  {task['name']:18} {task['pss_kib']/1024:6.1f} MiB")
            print('Try the app grid, Today, rotation, keyboard and lock. Close apps before restore.')
            input('Press Enter to restore now. Automatic restore is 15 minutes from activation. ')
        finally:
            if active:
                restore()
    finally:
        remote(f'rm -f {scratch}/session.py {scratch}/changes.json && rmdir {scratch}', limit=16)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', nargs='?', choices=['check','test','restore','measure'], default='test')
    parser.add_argument('--host', default=DEFAULT)
    args = parser.parse_args()
    if not re.fullmatch(r'tablet@[a-zA-Z0-9_.:-]+', args.host):
        parser.error('Use tablet@address')
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='lean-') as tmp:
        control = Path(tmp)/'ssh'
        try:
            test(args.host, args.action, control)
        finally:
            if control.exists():
                subprocess.run(['ssh','-S',str(control),'-O','exit',args.host], timeout=8, check=False)


if __name__ == '__main__':
    try:
        main()
    except (KeyboardInterrupt, EOFError, ValueError, OSError, subprocess.SubprocessError) as exc:
        sys.exit(f'Trial stopped. {exc}\nIf the session changed, use python3 try-lean.py restore or wait for automatic restore.')
