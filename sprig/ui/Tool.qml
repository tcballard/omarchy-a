import QtQuick
import QtQuick.Controls
import QtCore

ApplicationWindow {
    id: tool
    property var plan: (@PLAN@)
    property bool preview: @PREVIEW@
    property var counts: plan.items.map(() => 0)
    property int serial: 0
    property int page: 0
    property int perPage: Math.max(1, Math.floor((height - 174) / 76))
    property string mono: "JetBrainsMono Nerd Font"
    visible: true
    width: 420
    height: 600
    title: plan.title
    color: "#171922"
    font.family: mono

    Settings {
        id: saved
        location: Qt.resolvedUrl(preview ? "session.ini" : "values.ini")
        property string values: ""
    }
    Component.onCompleted: {
        if (!preview && saved.values) {
            try {
                let data = JSON.parse(saved.values)
                if (data.length === plan.items.length) counts = data
            } catch (_) {}
        }
        if (preview) capture.restart()
    }
    function hit(index, plus) {
        let copy = counts.slice()
        copy[index] = plan.kind === "counter" ? Math.max(0,copy[index] + (plus ? 1 : -1)) : 1 - copy[index]
        counts = copy
        if (!preview) saved.values = JSON.stringify(counts)
    }
    function activate(x,y) {
        if (y >= height-70 && plan.items.length > perPage) {
            page = Math.max(0,Math.min(Math.ceil(plan.items.length/perPage)-1,page+(x>width/2 ? 1:-1)))
        } else if (y >= 104) {
            let i = Math.floor((y-104)/76)
            if (i<perPage && i+page*perPage<plan.items.length) hit(i+page*perPage,x>=width-70)
        }
        if (preview) capture.restart()
    }
    onPerPageChanged: page = 0
    Timer {
        id: capture
        interval: 180
        onTriggered: panel.grabToImage(function(shot) { shot.saveToFile("frame.png") })
    }
    Timer {
        interval: 240
        running: preview
        repeat: true
        onTriggered: {
            let r = new XMLHttpRequest()
            r.onreadystatechange = function() {
                if (r.readyState !== XMLHttpRequest.DONE || !r.responseText) return
                for (let cmd of JSON.parse(r.responseText)) if (cmd.seq > serial) {
                    serial=cmd.seq
                    activate(cmd.x*width,cmd.y*height)
                }
            }
            r.open("GET",Qt.resolvedUrl("input.json"))
            r.send()
        }
    }
    Item {
        id: panel
        anchors.fill: parent
        Rectangle { anchors.fill: parent; color: tool.color }
        component Ink: Text {
            font.family: tool.mono
            font.pixelSize: 16
            color: "#c0caf5"
            textFormat: Text.PlainText
            elide: Text.ElideRight
        }
        Ink { x:20; y:17; color:"#9ece6a"; font.pixelSize:13; text:"SPRIG   /   "+plan.kind.toUpperCase() }
        Ink { x:20; y:44; width: parent.width-40; font.pixelSize:24; font.bold:true; text:plan.title }
        Repeater {
            model: Math.min(perPage, plan.items.length - page*perPage)
            Rectangle {
                required property int index
                property int row: index + page*perPage
                property int n: counts[row] || 0
                property string label: plan.items[row] || ""
                x:16; y:104+index*76; height:68; width:parent.width-32
                color: n ? "#23332f" : "#24283b"
                Ink {
                    x:14; anchors.verticalCenter:parent.verticalCenter
                    width: parent.width-(plan.kind==="counter"?150:56)
                    wrapMode: Text.Wrap; maximumLineCount: 3
                    font.pixelSize: 14
                    text: plan.kind==="cards" ? parent.label.split("|")[parent.n] || parent.label : parent.label
                    font.strikeout: plan.kind==="checklist" && parent.n>0
                }
                Ink {
                    anchors.right:parent.right; anchors.rightMargin:18
                    anchors.verticalCenter:parent.verticalCenter
                    color: parent.n?"#9ece6a":"#7aa2f7"
                    font.pixelSize:20
                    text: plan.kind==="counter" ? "−   "+parent.n+"   +" : plan.kind==="cards" ? "↻" : parent.n?"✓":"□"
                }
            }
        }
        Ink { x:20; y:parent.height-48; color:"#9aa5ce"; text: plan.items.length>perPage?"‹   "+(page+1)+" / "+Math.ceil(plan.items.length/perPage)+"   ›":plan.kind==="counter"?"Tap + to add, row to subtract":plan.kind==="cards"?"Tap a card to flip":"Tap a row to mark it done" }
        MouseArea { anchors.fill:parent; onClicked: mouse => tool.activate(mouse.x,mouse.y) }
    }
}
