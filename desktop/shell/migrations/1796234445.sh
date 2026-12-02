echo "The home screen gathers games into a Games folder"

# home.folders is new: the default shell.json has a Games folder of every app
# in the Game category. A user's own "home" replaces the default one whole,
# so an existing home config gains the folder too, unless it already has
# folders of its own.
config="$HOME/.config/omarchy-ipad/shell.json"
[[ -f $config ]] || exit 0
python3 - "$config" <<'PY'
import json, os, sys
path = sys.argv[1]
with open(path) as f:
    config = json.load(f)
home = config.get("home")
if not isinstance(home, dict) or "folders" in home:
    sys.exit(0)
home["folders"] = [{"name": "Games", "categories": ["Game"]}]
with open(path + ".new", "w") as f:
    json.dump(config, f, indent=2)
    f.write("\n")
os.replace(path + ".new", path)
PY
