echo "The bar shows the modem's signal beside Wi-Fi"

# omarchy.cellular shows mobile signal and opens its page; it stays hidden on
# a device without a ModemManager modem, so every bar gets it. An existing
# layout gains it just before omarchy.network, unless it is already there or
# the user took Network out of the bar.
config="$HOME/.config/omarchy-ipad/shell.json"
[[ -f $config ]] || exit 0
python3 - "$config" <<'PY'
import json, os, sys
path = sys.argv[1]
with open(path) as f:
    config = json.load(f)
layout = config.get("bar", {}).get("layout", {})
sections = [s for s in layout.values() if isinstance(s, list)]
ids = [e.get("id") for s in sections for e in s if isinstance(e, dict)]
if "omarchy.cellular" in ids:
    sys.exit(0)
for section in sections:
    for i, entry in enumerate(section):
        if isinstance(entry, dict) and entry.get("id") == "omarchy.network":
            section.insert(i, {"id": "omarchy.cellular"})
            with open(path + ".new", "w") as f:
                json.dump(config, f, indent=2)
                f.write("\n")
            os.replace(path + ".new", path)
            sys.exit(0)
PY
