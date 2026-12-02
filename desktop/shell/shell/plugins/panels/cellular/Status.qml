import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// Cellular: the modem's state as ModemManager has it, for the bar's status
// cluster, the control center's tile and the page, which all show the same.
// Nothing here is keyed on a board: a device without ModemManager or without
// a modem simply has `present` false and shows nothing.
//
// Not polled. `gdbus monitor` follows ModemManager on the system bus and
// prints a line for each signal (state, signal quality, registration); a
// burst of them is read once, a moment later, with mmcli. The mobile data
// switch is NetworkManager's WWAN radio (`nmcli radio wwan`), which disables
// the modem through ModemManager, so that change arrives the same way.
Item {
  id: root
  visible: false

  // ModemManager answered (mmcli ran and listed modems, even none).
  property bool available: false
  property string modemPath: ""
  property var modem: null
  // NetworkManager's WWAN radio: on unless switched off.
  property bool dataEnabled: true
  property bool busy: false

  readonly property bool present: available && modemPath !== "" && modem !== null
  readonly property bool simMissing: Model.simMissing(modem)
  readonly property bool registered: Model.registered(modem)
  readonly property bool connected: Model.connected(modem)
  readonly property int signal: modem ? modem.signal : 0
  readonly property string technology: Model.technology(modem)
  readonly property string operatorName: modem ? modem.operatorName : ""
  readonly property string icon: present ? Model.icon(modem, dataEnabled) : ""
  readonly property string subtitleKey: Model.subtitleKey(present ? modem : null, dataEnabled)

  function refresh() {
    if (!listProc.running) listProc.running = true
    if (!radioProc.running) radioProc.running = true
  }

  // Mobile data on or off: the WWAN radio. NetworkManager's polkit rule for
  // the local active session allows it, as it does Wi-Fi.
  function setDataEnabled(on) {
    root.busy = true
    root.dataEnabled = on
    switchProc.command = ["nmcli", "radio", "wwan", on ? "on" : "off"]
    switchProc.running = true
  }

  Component.onCompleted: refresh()

  Process {
    id: listProc
    command: ["mmcli", "-L", "-J"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.available = text.trim() !== ""
        var path = Model.firstModem(text)
        root.modemPath = path
        if (path === "") root.modem = null
        else if (!modemProc.running) {
          modemProc.command = ["mmcli", "-m", path, "-J"]
          modemProc.running = true
        }
      }
    }
    // No mmcli, or ModemManager is not running: nothing to show.
    onExited: function(code) { if (code !== 0) { root.available = false; root.modemPath = ""; root.modem = null } }
  }

  Process {
    id: modemProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.modem = Model.parseModem(text)
    }
  }

  Process {
    id: radioProc
    command: ["nmcli", "-t", "-f", "WWAN", "radio"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var s = text.trim()
        if (s !== "") root.dataEnabled = s === "enabled"
      }
    }
  }

  Process {
    id: switchProc
    onExited: { root.busy = false; settle.restart() }
  }

  // A burst of ModemManager signals is read once.
  Timer {
    id: settle
    interval: 400
    onTriggered: root.refresh()
  }

  Process {
    id: monitor
    // gdbus only writes when ModemManager signals, so after the shell exits
    // it would never hit the closed pipe and would linger: the kernel ends
    // it with the shell instead.
    command: ["setpriv", "--pdeathsig", "TERM", "--", "gdbus", "monitor", "--system", "--dest", "org.freedesktop.ModemManager1"]
    running: true
    stdout: SplitParser {
      onRead: settle.restart()
    }
    // ModemManager restarted, or gdbus is missing: try again a little later,
    // and read the state then, since signals were missed meanwhile.
    onExited: rewatch.restart()
  }

  Timer {
    id: rewatch
    interval: 30000
    onTriggered: {
      root.refresh()
      monitor.running = true
    }
  }
}
