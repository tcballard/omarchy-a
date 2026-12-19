import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons

Column {
  id: page

  property var settings: null
  readonly property var library: settings && settings.host.shell ? settings.host.shell.appLibrary : null
  readonly property var apps: {
    if (!library || !checks) return []
    return library.sortedEntries("").map(function(row) { return row.entry }).filter(function(e) {
      // Keep the control surface reachable. Settings is IPC to this shell.
      return String(e.id).replace(/\.desktop$/, "") !== "org.omarchy.settings"
        && !e.runInTerminal && e.command && e.command.length > 0
        && /^[a-zA-Z0-9_][a-zA-Z0-9._+-]{0,254}$/.test(String(e.id))
    })
  }
  property var checks: null
  readonly property string signatures: {
    if (!checks) return "checking"
    var repos = checks.repositories || {}
    var names = Object.keys(repos)
    if (!names.length) return "unknown"
    return names.every(function(name) { return repos[name] === true }) ? "required" : "review"
  }

  spacing: Style.space(14)
  width: parent ? parent.width : 0

  function t(name) { return Commons.I18n.t("privacy." + name) }

  Process {
    id: doctor
    command: ["omarchy-privacy", "doctor"]
    running: true
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try { page.checks = JSON.parse(text) || ({}) }
        catch (_) { page.checks = ({}) }
      }
    }
    onExited: function(code) { if (code !== 0) page.checks = ({}) }
  }

  component Note: Text {
    width: page.width
    color: page.settings ? page.settings.dim : "gray"
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
    textFormat: Text.PlainText
  }

  Note {
    visible: Privacy.failed
    text: page.t("writeError")
  }

  SettingsBox {
    settings: page.settings
    width: parent.width
    title: page.t("history")
    Repeater {
      model: ["clipboard", "notifications", "recents"]
      SettingsItem {
        required property string modelData
        required property int index
        settings: page.settings
        first: index === 0
        label: page.t(modelData)
        isSwitch: true
        switchOn: Privacy[modelData]
        usable: !Privacy.saving
        onActivated: Privacy.save(["set", modelData, switchOn ? "off" : "on"])
      }
    }
  }
  Note { text: page.t("retention") }

  SettingsBox {
    settings: page.settings
    width: parent.width
    title: page.t("updates")
    SettingsItem {
      settings: page.settings
      first: true
      label: page.t("signatures")
      value: page.t(page.signatures)
      usable: false
    }
    SettingsItem {
      settings: page.settings
      label: page.t("guard")
      isSwitch: true
      switchOn: Privacy.signedUpdates
      usable: !Privacy.saving
      onActivated: Privacy.save(["set", "signedUpdates", switchOn ? "off" : "on"])
    }
  }
  Note { text: page.t("scope") }

  SettingsBox {
    settings: page.settings
    width: parent.width
    title: page.t("offline")
    SettingsItem {
      settings: page.settings
      first: true
      label: page.t("sandbox")
      value: page.t(!page.checks ? "checking" : page.checks.sandbox ? "ready" : "unavailable")
      usable: false
    }
  }
  Note { text: page.t(page.checks && !page.checks.sandbox ? "unsupported" : "limits") }

  SettingsBox {
    settings: page.settings
    width: parent.width
    Repeater {
      model: page.apps
      SettingsItem {
        required property var modelData
        required property int index
        settings: page.settings
        first: index === 0
        label: page.library.entryName(modelData)
        detail: String(modelData.id)
        isSwitch: true
        switchOn: Privacy.offline(modelData.id)
        usable: !Privacy.saving && (switchOn || !!(page.checks && page.checks.sandbox))
        visible: switchOn || !!(page.checks && page.checks.sandbox)
        onActivated: Privacy.save(["offline", String(modelData.id), switchOn ? "off" : "on"])
      }
    }
  }
}
