//@ pragma AppId org.omarchy.privacy-preview
import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "settings"
import "services/AppSearch.js" as AppSearch

// Standalone preview with a throwaway XDG_CONFIG_HOME from privacy-smoke.
FloatingWindow {
  id: win

  title: "Privacy preview · Temporary settings"
  visible: true
  implicitWidth: 560
  implicitHeight: 640
  color: Commons.Color.background
  onClosed: Qt.quit()

  readonly property color text: Commons.Color.foreground
  readonly property color dim: Util.alpha(text, 0.75)
  readonly property color faint: Util.alpha(text, 0.6)
  readonly property color fill: Util.alpha(text, 0.05)
  readonly property color line: Util.alpha(text, 0.12)
  readonly property color accent: Commons.Color.accent
  readonly property int rowHeight: Style.space(42)
  readonly property var host: ({shell: {appLibrary: library}})

  QtObject {
    id: library
    function entryName(entry) { return AppSearch.entryName(entry) }
    function sortedEntries(query) { return AppSearch.sortedEntries(DesktopEntries.applications.values, query) }
  }

  Flickable {
    anchors.fill: parent
    anchors.margins: Style.space(14)
    contentHeight: page.height
    clip: true
    PrivacyPage { id: page; width: win.width - 2 * Style.space(14); settings: win }
  }
}
