#!/bin/bash
# Run over SSH as tablet. Keep the observer small during the actual samples.
set -eu
export OMARCHY_PATH=/usr/share/omarchy XDG_RUNTIME_DIR=/run/user/$UID
check() {
  local answer phase
  answer=$(timeout -k 2 4 omarchy-shell lock status)
  jq -e '.locked == false and .secure == false and .pending == false and .authenticating == false' \
    <<<"$answer" >/dev/null || { echo "Unlock the phone and leave it on Home." >&2; return 1; }
  [[ $(timeout -k 2 4 omarchy-shell shell windowCount) == 0 ]] || {
    echo "Close all app windows first, including minimised windows." >&2
    return 1
  }
  [[ $(timeout -k 2 4 omarchy-shell omarchy.home active) == true ]] || {
    echo "This trial needs the touch Home screen." >&2
    return 1
  }
  phase=$(pgrep -u "$UID" -x labwc | head -1)
  [[ -n $phase && -r /proc/$phase/environ ]]
  printf 'labwc %s\n' "$phase"
  if [[ ${EXPECT_LEAN:-0} == 1 ]]; then
    answer=$(timeout -k 2 4 omarchy-shell omarchy.home memoryProfile)
    jq -e '.lean and .active and .combined and .drawn and .apps == 0' <<<"$answer" >/dev/null || {
      echo "Need lean Home with a still wallpaper and no open apps. $answer" >&2
      exit 1
    }
    printf 'home %s\n' "$(jq -c . <<<"$answer")"
  fi
  tr '\0' '\n' </proc/"$phase"/environ | grep -E '^(OMARCHY_LEAN|WLR_RENDERER|SDL_RENDER_DRIVER|GSK_RENDERER)=' || :
}
check
if [[ ${1:-} == check ]]; then exit; fi
# Let IPC and its client finish. The XPS holds the samples and computes medians.
sleep 12
for ((i=0;i<9;i++)); do
  total= available= swap= free=
  while read -r key val rest; do
    case $key in
      MemTotal:) total=$val ;;
      MemAvailable:) available=$val ;;
      SwapTotal:) swap=$val ;;
      SwapFree:) free=$val ;;
    esac
  done </proc/meminfo
  [[ $total && $available && $swap && $free && $total -ge $available ]] || exit 1
  read -r ticks user nice sys idle wait irq soft steal rest </proc/stat
  printf 'sample %s %s %s %s %s\n' "$total" "$available" "$((swap-free))" \
    "$((user+nice+sys+irq+soft+steal))" "$((user+nice+sys+irq+soft+steal+idle+wait))"
  if ((i<8)); then sleep 2; fi
done
check
# Break down the same boot's kernel and userspace costs. These counters
# overlap the primary metric and should never be added to or subtracted from it.
awk '/^(AnonPages|Shmem|Slab|SReclaimable|SUnreclaim|KernelStack|PageTables|Percpu|CmaTotal|CmaFree|Unevictable|Zswap|Zswapped|SwapCached|Cached):/ {sub(":","",$1); print "detail", $1, $2}' /proc/meminfo
echo "kernel $(uname -r)"
for display in /sys/class/backlight/*; do
  if [[ -r $display/brightness ]]; then echo "brightness $(<"$display/brightness")"; fi
done
# PSS and map scans belong after the sample window. Never collect command lines.
for proc in /proc/[0-9]*; do
  [[ -O $proc && -r $proc/smaps_rollup ]] || continue
  if read -r name <"$proc/comm" 2>/dev/null; then
    pss=$(awk '/^Pss:/{print $2}' "$proc/smaps_rollup" 2>/dev/null) || continue
    [[ $pss =~ ^[0-9]+$ ]] || continue
    llvm=0
    if grep -qi '/libLLVM' "$proc/maps" 2>/dev/null; then llvm=1; fi
    printf 'task %s %s %s\n' "$pss" "$llvm" "${name//[^a-zA-Z0-9._-]/_}"
  fi
done
for block in /sys/block/zram*/mm_stat; do
  if [[ -r $block ]]; then read -r orig comp resident rest < "$block"; echo "zram $orig $comp $resident"; fi
done
for pack in /sys/class/power_supply/*; do
  [[ -r $pack/type && $(<"$pack/type") == Battery ]] || continue
  for field in status capacity voltage_now current_now power_now; do
    if [[ -r $pack/$field ]]; then echo "battery $field $(<"$pack/$field")"; fi
  done
done
