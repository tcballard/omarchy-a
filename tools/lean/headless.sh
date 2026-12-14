#!/bin/bash
# Only on an ephemeral GitHub ARM64 runner in a private mount namespace.
set -euo pipefail
[[ $(uname -m) == aarch64 && -f test.ext4 && -d guest && ! -e guest/usr ]]
mount -o loop,nosuid,nodev test.ext4 guest
mount -t proc proc guest/proc
mount -t tmpfs tmpfs guest/dev
for node in zero null full urandom random; do
  touch "guest/dev/$node"
  mount --bind "/dev/$node" "guest/dev/$node"
done
# Bash's process substitutions open /dev/fd/N to scan plugin manifests.
ln -s /proc/self/fd guest/dev/fd
ln -s /proc/self/fd/0 guest/dev/stdin
ln -s /proc/self/fd/1 guest/dev/stdout
ln -s /proc/self/fd/2 guest/dev/stderr
mkdir -p guest/dev/shm
chmod 1777 guest/dev/shm
install -d -m 700 -o 1000 -g 1000 guest/run/user/1000
# Use the final checkout of the four modified files with the already-audited
# root from the preceding test, before the second build completes.
for rel in Commons/Wallpaper.qml plugins/background/Background.qml plugins/home/Home.qml; do
  install -m644 "desktop/shell/shell/$rel" "guest/usr/share/omarchy/shell/$rel"
done
install -m755 desktop/configuration/login-session guest/usr/libexec/arch-ipad-login-session
chroot guest /usr/bin/dbus-uuidgen > guest/etc/machine-id
# Launch only the real compositor and shell, without device daemons.
cat > guest/tmp/check-home <<'CHECK'
#!/bin/bash
set -euxo pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8
export XDG_RUNTIME_DIR=/run/user/1000 HOME=/home/tablet USER=tablet LOGNAME=tablet
export XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=labwc QT_QPA_PLATFORM=wayland
export OMARCHY_PATH=/usr/share/omarchy OMARCHY_TOUCH_MODE=1 OMARCHY_START_LOCKED=1
export WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
export LABWC_UPDATE_ACTIVATION_ENV=0 QT_QUICK_BACKEND=software LIBGL_ALWAYS_SOFTWARE=1
export MALLOC_ARENA_MAX=2 MALLOC_TRIM_THRESHOLD_=65536
cd "$HOME"
mkdir -p .config/labwc
printf '#!/bin/sh\nexit 0\n' > .config/labwc/autostart
chmod +x .config/labwc/autostart
timeout -k 3 45 /usr/libexec/arch-ipad-first-theme
labwc > /tmp/compositor.log 2>&1 &
lab=$!
trap 'kill "$lab" 2>/dev/null || :' EXIT
export WAYLAND_DISPLAY=wayland-0
for i in {1..60}; do [[ ! -S $XDG_RUNTIME_DIR/wayland-0 ]] || break; sleep 0.2; done
wlr-randr
output=$(wlr-randr | awk 'NR==1 {print $1}')
wlr-randr --output "$output" --custom-mode 750x1334@60 --scale 2 || wlr-randr --output "$output" --scale 2
wlr-randr
export OMARCHY_STARTUP_BACKGROUND=$(readlink -f "$HOME/.local/state/omarchy/current/background")
export QS_NO_RELOAD_POPUP=1 QS_ICON_THEME=Adwaita
export MALLOC_CONF=narenas:1,tcache:false,dirty_decay_ms:0,muzzy_decay_ms:0
for mode in 1 0; do
  export OMARCHY_LEAN=$mode
  if [[ $mode == 1 ]]; then export GSK_RENDERER=cairo SDL_RENDER_DRIVER=software; fi
  quickshell -n --no-detailed-logs -p "$OMARCHY_PATH/shell" >"/tmp/shell-$mode.log" 2>&1 &
  qs=$!
  for i in {1..60}; do
    kill -0 "$qs" || exit 1
    if timeout 2 omarchy-shell shell ping >/dev/null 2>&1; then break; fi
    sleep 0.3
  done
  sleep 8
  timeout 5 omarchy-shell shell listPlugins | head -c 390 || :
  timeout 5 omarchy-shell lock status
  timeout 5 omarchy-shell omarchy.home memoryProfile | tee "/tmp/home-$mode.json"
  jq -e --argjson m "$mode" '.active and (.lean == ($m == 1)) and (if $m==1 then .combined and .drawn else true end)' "/tmp/home-$mode.json"
  if command -v grim; then timeout 6 grim "/tmp/home-$mode.png" || true; fi
  for i in {1..5}; do
    awk -v m="$mode" '/^Pss:/{print "mode",m,"shell PSS KiB",$2}' "/proc/$qs/smaps_rollup"
    sleep 1
  done
  awk '/^(Pss_Anon|Pss_Shmem|Pss_File|Pss|Rss):/ {print FILENAME, $0}' "/proc/$qs/smaps_rollup" "/proc/$lab/smaps_rollup"
  awk '/^[a-f0-9]+-[a-f0-9]+ / {name=$6; if (name=="") name="anonymous"} /^Pss:/ {kb[name]+=$2} END {for (n in kb) print kb[n],n}' "/proc/$qs/smaps" | sort -rn | sed -n '1,16p'
  timeout 5 omarchy-shell omarchy.home toggleSearch
  sleep 2
  if command -v grim; then timeout 6 grim "/tmp/search-$mode.png" || true; fi
  timeout 5 omarchy-shell omarchy.home closeSearch
  sleep 2
  timeout 5 omarchy-shell shell ping
  kill "$qs"
  wait "$qs" || :
  sleep 1
done
CHECK
trap 'for f in guest/tmp/{compositor.log,shell-*.log,home-*.json,home-*.png,search-*.png}; do if [[ -f "$f" ]]; then cp "$f" evidence/; fi; done; for f in evidence/*.log; do tail -35 "$f" || :; done' EXIT
timeout -k 5 230 chroot guest /usr/bin/setpriv --reuid=1000 --regid=1000 --clear-groups \
  /usr/bin/env -i PATH=/usr/bin HOME=/home/tablet USER=tablet XDG_RUNTIME_DIR=/run/user/1000 \
  /usr/bin/dbus-run-session /bin/bash /tmp/check-home
