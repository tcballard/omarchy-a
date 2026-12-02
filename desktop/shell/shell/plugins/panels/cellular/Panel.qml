import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Cellular: mobile data on or off, and what the modem reports. A page of the
// control center (its "Mobile data" tile), and a bar widget for a layout that
// wants one; the status cluster shows the signal on its own.
Panel {
  id: root
  moduleName: "omarchy.cellular"
  ipcTarget: "omarchy.cellular"

  Status { id: status }
  // The page content reads the modem through this: it is built where its
  // host is, and there the bare id does not resolve (as the other panels'
  // contents read root's properties).
  readonly property alias cellular: status

  readonly property string statusText: {
    var key = status.subtitleKey
    if (key.charAt(0) === "=") return key.substring(1)
    return Commons.I18n.t(key)
  }

  function toggleData() {
    if (!status.present || status.busy) return
    status.setDataEnabled(!status.dataEnabled)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight
  visible: status.present || root.hosted

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: status.icon
    tooltipText: Commons.I18n.t("cellular.title") + " · " + root.statusText
    onPressed: function(b) { if (status.present) root.toggle() }
  }

  // The content, for a host that shows it as a page (the control center).
  readonly property Component pageContent: panel.content

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.popupOpen && root.cellular.present
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      onActivateRequested: root.toggleData()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(14)

        // ---------- Hero: back (or signal) · title/status · switch ----------
        Item {
          width: parent.width
          implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight, dataSwitch.implicitHeight)

          Text {
            id: heroIcon
            textFormat: Text.PlainText
            // Orchard: as a control center page, the way back.
            text: root.hosted ? "󰁍" : root.cellular.icon
            color: root.bar.foreground
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.display
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            scale: backPress.pressed ? 0.85 : 1
            Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
            MouseArea {
              id: backPress
              anchors.fill: parent
              anchors.margins: -Style.space(10)
              enabled: root.hosted
              onClicked: root.close()
            }
          }

          ToggleSwitch {
            id: dataSwitch
            visible: root.cellular.present && !root.cellular.simMissing
            checked: root.cellular.dataEnabled
            busy: root.cellular.busy
            foreground: root.bar.foreground
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            onToggled: root.toggleData()
          }

          Column {
            id: heroLabels
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.space(14)
            anchors.right: parent.right
            anchors.rightMargin: dataSwitch.visible ? dataSwitch.width + Style.space(12) : 0
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              text: Commons.I18n.t("cellular.title")
              textFormat: Text.PlainText
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }
            Text {
              textFormat: Text.PlainText
              text: root.statusText.toUpperCase()
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.2
              elide: Text.ElideRight
              width: parent.width
            }
          }
        }

        PanelSeparator { width: parent.width }

        // What to do about a missing SIM, in place of details that would all
        // be empty.
        Text {
          visible: root.cellular.present && root.cellular.simMissing
          width: parent.width
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
          text: Commons.I18n.t("cellular.noSimHint")
          color: root.bar.foreground
          opacity: 0.7
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Column {
          width: parent.width
          spacing: Style.space(8)
          visible: root.cellular.present

          InfoPair {
            visible: !root.cellular.simMissing
            label: Commons.I18n.t("cellular.network")
            value: root.cellular.operatorName !== "" ? root.cellular.operatorName : "—"
          }
          InfoPair {
            visible: !root.cellular.simMissing
            label: Commons.I18n.t("cellular.signal")
            value: root.cellular.registered ? Commons.I18n.formatNumber(root.cellular.signal) + "%" : "—"
          }
          InfoPair {
            visible: !root.cellular.simMissing && root.cellular.technology !== ""
            label: Commons.I18n.t("cellular.technology")
            value: root.cellular.technology
          }
          InfoPair {
            visible: !root.cellular.simMissing && !!root.cellular.modem && root.cellular.modem.ownNumbers.length > 0
            label: Commons.I18n.t("cellular.number")
            value: root.cellular.modem ? root.cellular.modem.ownNumbers.join(", ") : ""
          }
          InfoPair {
            label: Commons.I18n.t("cellular.modem")
            value: root.cellular.modem ? [root.cellular.modem.manufacturer, root.cellular.modem.model].filter(function(s) { return s !== "" }).join(" ") || "—" : "—"
          }
        }
      }
    }
  }

  component InfoPair: Row {
    property string label: ""
    property string value: ""

    width: parent.width
    spacing: Style.space(8)

    InfoLabel { text: label }
    Item { width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth - parent.spacing * 2); height: 1 }
    InfoValue { text: value }
  }

  component InfoLabel: Text {
    textFormat: Text.PlainText
    color: root.bar.foreground
    opacity: 0.6
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  component InfoValue: Text {
    textFormat: Text.PlainText
    color: root.bar.foreground
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.bodySmall
    elide: Text.ElideLeft
  }
}
