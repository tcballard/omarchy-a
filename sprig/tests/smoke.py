"""Run a private test session. No credentials, device or model required."""
import http.client
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
BIN = Path(os.environ.get("SPRIG_BIN", ROOT / "target/debug/sprig")).resolve()
prefix = os.environ.get("SPRIG_RUNNER", "").split()
shots = os.environ.get("SPRIG_SHOTS")
require_labwc = os.environ.get("SPRIG_REQUIRE_LABWC") == "1"


def until(check, seconds=10):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if value := check():
            return value
        time.sleep(0.08)
    raise AssertionError(f"Timed out waiting for {check}")


def rpc(op="status", error=False, **kw):
    conn = http.client.HTTPConnection(addr, timeout=4)
    conn.request("POST", "/", json.dumps(dict(op=op, **kw)), {"X-Sprig": secret})
    response = conn.getresponse()
    assert response.status == 200, response.status
    data = json.loads(response.read())
    conn.close()
    assert ("error" in data) == error, data
    return data


def done(phase):
    def check():
        task = rpc()["jobs"][-1]
        return task if task["phase"] == phase else None
    return until(check)


def picture(name, body, delay=650, width=920, height=690):
    # Only the test copy of the actual UI gets a timed interaction driver.
    f = session / "Main.qml"
    qml = f.read_text().rstrip()[:-1]
    target = out / (name + ".png")
    qml += """
    Timer {
        running:true; interval:350
        onTriggered: {root.width=%d;root.height=%d;%s;snap.start()}
    }
    Timer {
        id:snap; interval:%d
        onTriggered:surface.grabToImage(function(result){
            Qt.exit(result.saveToFile(%s) ? 0 : 2)
        })
    }
    }""" % (width, height, body, delay, json.dumps(str(target)))
    driver = session / "Test.qml"
    driver.write_text(qml)
    try:
        run = subprocess.run(["qml6", driver], env=env, timeout=6, capture_output=True, text=True)
    except subprocess.TimeoutExpired as exc:
        print(exc.stderr, flush=True)
        raise
    assert run.returncode == 0 and target.stat().st_size > 3500, run.stderr
    assert not any(x in run.stderr for x in ["TypeError", "ReferenceError", "Cannot assign", "Cannot open", "Unable to assign", "Error decoding"]), run.stderr
    print(name, target.stat().st_size, run.stderr[:240], flush=True)


with tempfile.TemporaryDirectory(prefix="sprig-") as temp:
    base = Path(temp)
    out = Path(shots).resolve() if shots else base
    out.mkdir(exist_ok=True)
    session = base / "sprig/session"
    cfg = base / ".local/state/omarchy/current/theme"
    cfg.mkdir(parents=True)
    (cfg / "colors.toml").write_text('accent = "#9ece6a"\n')
    env = dict(os.environ, HOME=temp, XDG_RUNTIME_DIR=temp, QT_QPA_PLATFORM="offscreen",
               QT_QUICK_BACKEND="software", QML_XHR_ALLOW_FILE_READ="1", QML_DISABLE_DISK_CACHE="1",
               PATH=temp+":"+os.environ["PATH"])
    # Fixtures verify input, completion, cancellation and rejection without using an account.
    fake = base / "codex"
    fake.write_text('''#!/bin/sh
set -eu
text=$(cat)
case " $* " in *" --sandbox read-only "*) ;; *) exit 7;; esac
case "$text" in
 *"Request: wait") sleep 30;;
 *"Request: bad") echo '{"kind":"command"}' > reply;;
 *"Request: count") test -e schema.json; echo '{"title":"Book count","items":["Fiction","Other"],"kind":"counter"}' > reply;;
 *"Request: cards") echo '{"title":"Vocab","items":["Chat|Cat"],"kind":"cards"}' > reply;;
 *"Request: offline") exit 4;;
 *"Request: second") echo "$text" | grep -q "fixture answer"; echo contextual > reply;;
 *) echo "fixture answer" > reply;;
esac
''')
    fake.chmod(0o700)
    assert shutil.which("codex",path=env["PATH"]) == str(fake)
    daemon = subprocess.Popen([*prefix, BIN, "serve"], env=env)
    try:
        until(lambda: (session/"endpoint").exists())
        addr, secret = (session/"endpoint").read_text().split()
        conn = http.client.HTTPConnection(addr, timeout=3)
        conn.request("POST", "/", '{"op":"example"}')
        assert conn.getresponse().status == 403
        conn.close()
        rpc("install", id=1, error=True)
        picture("start", 'if (!dataSet.codex) Qt.exit(3)')
        rpc("example")
        picture("draft", 'select(1);if (!job || job.phase!=="review") Qt.exit(3)', width=375, height=667)
        rpc("preview", id=1)
        def ready():
            w=rpc()["window"]
            return w if w and w["frame"] else None
        win=until(ready, 24)
        print("Backend", "labwc" if win["wayland"] else "Qt offscreen", flush=True)
        assert win["wayland"] or not require_labwc
        frame = session/"screen/frame.png"
        before = frame.read_bytes()
        rpc("tap", id=1, serial=win["serial"], x=0.3, y=0.24, error=True)
        control=rpc("take",id=1,serial=win["serial"])["window"]
        rpc("close",id=1,serial=win["serial"],error=True)
        step=rpc("tap",id=1,serial=control["serial"],x=0.3,y=0.24)["window"]
        until(lambda: frame.stat().st_size > 1024 and frame.read_bytes()!=before)
        picture("preview", 'select(1);if (!screenInfo.control) Qt.exit(3)', width=1024,height=768)
        rpc("return",id=1,serial=step["serial"])
        rpc("install",id=1)
        assert not rpc()["window"]
        assert not (session/"screen").exists()
        rpc("install",id=1,error=True)
        assert (base/".local/share/applications/io.github.tcballard.Sprig.tool1.desktop").exists()
        app=base/".local/share/sprig/tools/1/Main.qml"
        assert app.is_file()
        # Run real generated QML, persist a tap, reload and check the result.
        for code in ["activate(40,125);saved.sync();Qt.exit(counts[0]===1?0:4)", "Qt.exit(counts[0]===1?0:5)"]:
            test=app.with_name("Test.qml")
            test.write_text(app.read_text().rstrip()[:-1]+"Timer {running:true;interval:300;onTriggered:{"+code+"}}}")
            subprocess.run(["qml6",test],env=env,timeout=6,check=True)
        rpc("ask", prompt="hello")
        assert done("done")["reply"].strip()=="fixture answer"
        rpc("ask",prompt="second",id=2)
        assert done("done")["reply"].strip()=="contextual"
        rpc("make",prompt="bad")
        done("failed")
        rpc("ask",prompt="offline")
        done("failed")
        rpc("ask",prompt="wait")
        wait=done("running")["id"]
        rpc("make",prompt="count")
        done("queued")
        rpc("cancel",id=wait)
        assert done("review")["plan"]["kind"]=="counter"
        rpc("make",prompt="cards")
        assert done("review")["plan"]["kind"]=="cards"
        rpc("delete",id=1)
        assert app.exists()
        print("PASS: authentication, UI, preview, handover, install, state, context, failure and queue",flush=True)
    finally:
        daemon.send_signal(signal.SIGTERM)
        daemon.wait(timeout=5)
