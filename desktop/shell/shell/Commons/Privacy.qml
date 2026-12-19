pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Only retention preferences and desktop IDs live here. Launch enforcement
// always reads the saved policy again, including on the native scope path.
Singleton {
  id: root

  readonly property string directory: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/omarchy"
  readonly property var policy: {
    try { return JSON.parse(file.text || "{}") || ({}) }
    catch (_) { return ({}) }
  }
  readonly property bool clipboard: policy.clipboard === true
  readonly property bool notifications: policy.notifications === true
  readonly property bool recents: policy.recents === true
  readonly property bool signedUpdates: policy.signedUpdates === true
  readonly property bool saving: writer.running
  property bool failed: false

  function offline(id) {
    return Array.isArray(policy.offline) && policy.offline.indexOf(String(id).replace(/\.desktop$/, "")) >= 0
  }

  function save(args) {
    if (writer.running) return
    failed = false
    writer.command = ["omarchy-privacy"].concat(args)
    writer.running = true
  }

  WatchedFile { id: file; path: root.directory + "/privacy.json" }
  // Also follow first creation, before a file watch can be installed.
  FileView {
    path: root.directory
    printErrors: false
    watchChanges: true
    onFileChanged: { reload(); file.reread() }
  }
  Process {
    id: writer
    onExited: function(code) {
      root.failed = code !== 0
      file.reread()
    }
  }
}
