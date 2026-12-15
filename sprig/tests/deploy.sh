#!/usr/bin/env bash
# Exercise the host transfer and the per-user install against a disposable
# directory using a host binary. No SSH, root access or tablet.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME=$tmp/home XDG_RUNTIME_DIR=$tmp/run PATH=$tmp:$PATH
mkdir -m700 "$HOME" "$XDG_RUNTIME_DIR"
cat > "$tmp/orchard" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  exec) shift 2
    if [[ $1 == sh && $3 == *'uname -m'* ]]; then
      mktemp -d /tmp/sprig.XXXXXXXXXX
    else
      "$@"
    fi ;;
  push) cp "$2" "$3" ;;
  *) exit 4 ;;
esac
MOCK
chmod +x "$tmp/orchard"
kit="$tmp/Sprig"
mkdir -p "$kit/ui"
cp target/debug/sprig install uninstall deploy "$kit/"
cp ui/sprig.svg "$kit/ui/"
(cd "$kit" && sha256sum sprig install uninstall deploy ui/sprig.svg > SHA256SUMS)
"$kit/deploy"
dest=$HOME/.local/share/sprig
entry=$HOME/.local/share/applications/io.github.tcballard.Sprig.desktop
grep -Fx "Exec=$dest/sprig" "$entry"
test -x "$dest/sprig"
"$kit/deploy"
touch "$HOME/.local/state/sprig/tasks.json"
"$dest/uninstall"
test ! -e "$entry" && test ! -e "$dest/sprig"
test -f "$HOME/.local/state/sprig/tasks.json"
"$kit/deploy"
"$dest/uninstall" --purge
test ! -e "$HOME/.local/state/sprig/tasks.json"
echo "PASS: host transfer fixture, reinstall, remove, purge"
