# Omarchy A · Lean desktop trial

Start here if the iPhone 6 already runs Omarchy A. This comparison needs a recent installation with the touch Home screen, SSH over USB, Python 3, sudo access, jq and systemd. The XPS needs Python 3.10+ and OpenSSH. Use a fresh boot for the fairest comparison. Leave the cable connected and use a still wallpaper. Avoid changing brightness or opening apps during the readings.

## Run from the XPS

Unpack the ZIP, open a terminal in this directory and run

```sh
python3 try-lean.py
```

The default connection is `tablet@172.16.42.1`. Supply `--host tablet@address` if needed. Verify the normal SSH host key. Use the tablet account password in the terminal if prompted and the PIN on the device. No passwords go in the report.

1. Save work. Close every app, even minimised windows, and unlock the phone. Stay on Home.
2. The program checks the installed files before changing anything in the session. Type `TEST` when ready. It records a baseline, then **restarts the graphical session**. This closes desktop apps.
3. Wait for the PIN screen and unlock. Stay on Home. Press Enter on the XPS and leave the phone alone for about 30 seconds. The screen must stay awake. The script checks that the new Home actually drew the wallpaper.
4. Read the before/after result. The private `lean-*.json` report is in the XPS working directory. No upload is made.
5. Try swiping the app pages, opening Today, launching Foot and typing with the touch keyboard. Check rotation and lock/unlock. Finish and close apps before pressing Enter to restore. **After 15 minutes from activation a local timer restarts the original desktop even if SSH disconnects.** Do not leave unsaved work open.

Run `python3 try-lean.py check` for a compatibility check only. If your installed sources differ, the tool refuses the trial. It never updates your packages. Keep the output if a check fails. If the device already has the lean build, use `python3 try-lean.py measure` on the unlocked Home screen instead.

## Restore

```sh
python3 try-lean.py restore
```

If the UI has trouble, leave USB connected and run this from the XPS. The original session will start behind the PIN. The trial uses a transient systemd timer and a greetd override under `/run`. A reboot also clears the overlay. An Orchard device may require its normal tethered launch after reboot.

The session reads four temporary file versions via read-only bind mounts, plus a temporary greetd configuration that invokes the same session with Bash. The original login configuration, desktop files, kernel and partitions stay in place. Normal desktop actions can still write caches and preferences. Do not install updates during a trial.

## What counts

Each run waits 12 seconds, then samples nine times at two-second intervals. Used memory is Linux MemTotal minus MemAvailable. The report gives the median and highest reading in MiB, plus whether all nine were strictly below 100 MiB. This includes the live USB session and normal system services. RAM reserved before Linux reports MemTotal is outside this metric. Total PSS is a different measurement. The report lists the largest readable per-process shares and identifies LLVM mappings. Memory details overlap. Do not sum them.

The cache of live Today cards starts on first visit and stays loaded so unsaved fields survive. The first swipe may cost more. Run `python3 try-lean.py measure` from a second XPS terminal during the trial after visiting Today and closing apps to check the warm footprint. Battery readings over a USB connection are diagnostic only. They cannot prove a battery life improvement. For a repeatable result, compare three fresh boots.

## Provenance

- [Desktop source at 9d43f8d](https://github.com/tcballard/omarchy-a/commit/9d43f8de1e67bb9c76c4c185cbca7111a49dd024)
- [ARM64 build and tests](https://github.com/tcballard/omarchy-a/actions/runs/49237998116)
- Base [OrchardLinux/omarchy-a 6ed9977](https://github.com/OrchardLinux/omarchy-a/commit/6ed997775565265835e044738df3411928da7b5d)

The trial applies exact source contexts from that base and forces the lean setting for the session. The image automatically selects it below 1.5 GiB of Linux-visible RAM. On a 2 GiB mini 4, the temporary trial deliberately forces lean so the same experiment can run. No model-specific kernel or firmware changes are needed. The image can follow the regular edge channel after installation, so check the active profile before interpreting results.

To test the host scripts without hardware run `python3 test_trial.py` on Linux. The simulated rollback test makes no system changes. See `session.py` for the privileged operations and `measure.sh` for all data collected.
