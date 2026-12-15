import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore

ApplicationWindow {
    id: root
    width: 920; height: 690
    visible: true
    title: "Sprig · Agent Edition"
    color: bg
    font.family: mono
    readonly property string mono: "JetBrainsMono Nerd Font"
    property color bg: "#181923"
    property color fg: "#c0caf5"
    property color accent: "#9ece6a"
    readonly property color panel: Qt.tint(bg,Qt.rgba(fg.r,fg.g,fg.b,0.065))
    readonly property color line: Qt.tint(bg,Qt.rgba(fg.r,fg.g,fg.b,0.20))
    readonly property color muted: Qt.tint(bg,Qt.rgba(fg.r,fg.g,fg.b,0.73))
    readonly property bool wide: width>=740
    property bool history: false
    property bool make: false
    property bool busy: false
    property int raises: 0
    property int selected: 0
    property string problem: ""
    property var dataSet: ({jobs:[], codex:false, labwc:false})
    readonly property var job: dataSet.jobs.find(j=>j.id===selected) || null
    readonly property var screenInfo: dataSet.window && dataSet.window.id===selected ? dataSet.window : null
    readonly property bool running: job && (job.phase==="running" || job.phase==="queued") ? true:false

    function theme() {
        let r=new XMLHttpRequest()
        r.onreadystatechange=function(){
            if (r.readyState!==XMLHttpRequest.DONE || !r.responseText) return
            for(let l of r.responseText.split("\n")){
                let t=l.match(/^\s*(accent|background|foreground)\s*=\s*"(#[0-9a-fA-F]{6})"/)
                if(t){if(t[1]==="accent") accent=t[2]; else if(t[1]==="background") bg=t[2]; else fg=t[2]}
            }
        }
        r.open("GET",StandardPaths.writableLocation(StandardPaths.HomeLocation)+"/.local/state/omarchy/current/theme/colors.toml")
        r.send()
    }
    function rpc(op,extra) {
        if(busy) {if(op!=="status") retryLater.enqueue(op,extra); return}
        if(op!=="status") problem=""
        busy=true
        let r=new XMLHttpRequest()
        r.onreadystatechange=function(){
            if(r.readyState!==XMLHttpRequest.DONE) return
            busy=false
            if(r.status!==200){problem="Connection lost. Reopen Sprig.";return}
            let reply=JSON.parse(r.responseText)
            if(reply.error){problem=reply.error;return}
            if(reply.raise!==raises){raises=reply.raise;root.raise();root.requestActivate()}
            if(reply.selected!==undefined){selected=reply.selected;history=false}
            if(op==="ask" || op==="make"){ composer.text="";Qt.inputMethod.hide() }
            if(JSON.stringify(reply)!==JSON.stringify(dataSet)) dataSet=reply
        }
        r.open("POST","http://@ADDR@/")
        r.setRequestHeader("X-Sprig","@TOKEN@")
        r.setRequestHeader("Content-Type","application/json")
        r.send(JSON.stringify(Object.assign({op:op,id:(op==="ask"||op==="make") && job && !["done","review","installed"].includes(job.phase) ? 0 : selected,serial:screenInfo?screenInfo.serial:0},extra||{})))
    }
    function submit() {
        if(composer.text.trim() && !busy)rpc(make?"make":"ask",{prompt:composer.text})
    }
    function select(id){selected=id;history=false;problem="";view.contentY=0;Qt.inputMethod.hide()}
    Timer {
        id: retryLater
        property var next: null
        function enqueue(op,args){if(!next){next=[op,args,selected];start()}}
        interval: 55
        onTriggered:{let n=next;next=null;if(n[2]===selected)rpc(n[0],n[1])}
    }
    Timer {running:root.visible;repeat:true;interval:screenInfo?500:runningJobs()?900:3000
        function runningJobs(){return dataSet.jobs.some(j=>["queued","running"].includes(j.phase))}
        onTriggered:rpc("status")
    }
    Component.onCompleted:{theme();rpc("status")}
    onActiveChanged:if(active)theme()
    onSelectedChanged:view.contentY=0
    Shortcut { sequence:"Ctrl+N"; onActivated:{select(0);composer.forceActiveFocus()} }
    Shortcut { sequence:"Ctrl+Return"; onActivated:submit() }
    Shortcut { sequence:"Escape"; onActivated:if(history)history=false;else if(screenInfo)rpc("close");else select(0) }

    component LabelText: Text {
        color: root.fg
        font.family: root.mono; font.pixelSize:15
        textFormat:Text.PlainText
        wrapMode:Text.Wrap
    }
    component Action: Button {
        id:b
        property bool primary:false
        implicitHeight:46
        implicitWidth:Math.max(46,txt.implicitWidth+26)
        opacity:enabled?1:0.55
        contentItem:LabelText {
            id:txt
            text:b.text; font.pixelSize:14; font.bold:b.primary
            verticalAlignment:Text.AlignVCenter; horizontalAlignment:Text.AlignHCenter
            wrapMode:Text.NoWrap
            color:b.primary?root.bg:root.fg
        }
        background:Rectangle {
            color:b.primary?root.accent:b.down?root.line:root.panel
            border.color:b.visualFocus?root.fg:b.primary?root.accent:root.line
            border.width:b.visualFocus?2:1
        }
    }
    Rectangle {
        id: surface
        color: root.bg
        anchors.fill: parent
    ColumnLayout {
        anchors.fill:parent; spacing:0
        RowLayout {
            Layout.fillWidth:true; Layout.margins:12; spacing:12
            Canvas {
                id:mark; implicitWidth:36; implicitHeight:36
                onPaint:{
                    let c=getContext("2d")
                    c.fillStyle=root.accent
                    for(let r of [[4,3,10,5],[8,8,10,5],[21,8,11,5],[17,13,11,5],[15,18,5,14],[6,19,9,5]]) c.fillRect(...r)
                }
                Connections{target:root;function onAccentChanged(){mark.requestPaint()}}
            }
            LabelText { text:"Sprig";font.pixelSize:23;font.bold:true }
            LabelText { visible:root.width>530;text:"AGENT EDITION";color:muted;font.pixelSize:12;font.letterSpacing:1.5 }
            Item { Layout.fillWidth:true }
            LabelText { visible:wide; text:dataSet.codex?"Codex CLI detected":"Local examples"; color:muted; font.pixelSize:13 }
            Action { visible:!wide;text:history?"Back":"History";onClicked:history=!history }
            Action { text:"+ New";onClicked:select(0) }
        }
        Rectangle { Layout.fillWidth:true;height:1;color:line }
        RowLayout {
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:0
            ColumnLayout {
                visible:wide||history
                Layout.preferredWidth:wide?235:root.width
                Layout.maximumWidth:wide?235:root.width
                Layout.fillHeight:true;spacing:0
                LabelText {Layout.margins:18;text:"TASKS   /   "+dataSet.jobs.length;color:muted;font.pixelSize:12;font.letterSpacing:1}
                LabelText {visible:dataSet.jobs.length===0;Layout.leftMargin:18;text:"No tasks yet";color:muted;font.pixelSize:14}
                ListView {
                    Layout.fillWidth:true;Layout.fillHeight:true
                    clip:true;model:dataSet.jobs.slice().reverse()
                    delegate:Rectangle {
                        required property var modelData
                        width:ListView.view.width;height:80
                        color:selected===modelData.id?panel:bg
                        Rectangle { width:3;height:parent.height;visible:selected===modelData.id;color:accent }
                        Column {
                            x:18;y:13;width:parent.width-32;spacing:6
                            LabelText {width:parent.width;text:modelData.plan?modelData.plan.title:modelData.prompt;elide:Text.ElideRight;maximumLineCount:1;font.pixelSize:14}
                            LabelText {text:(modelData.make?"APP":"CHAT")+"   /   "+modelData.phase.toUpperCase();color:selected===modelData.id?accent:muted;font.pixelSize:12}
                        }
                        MouseArea {anchors.fill:parent;onClicked:select(modelData.id)}
                    }
                }
                LabelText { Layout.margins:18;text:"tcballard  /  v0.1.0";font.pixelSize:12;color:muted }
            }
            Rectangle { visible:wide;Layout.fillHeight:true;width:1;color:line }
            ColumnLayout {
                Layout.fillWidth:true;Layout.fillHeight:true; Layout.margins:wide?24:14
                visible:wide||!history;spacing:12
                LabelText {
                    Layout.fillWidth:true;visible:text.length>0
                    text:problem||dataSet.notice||""; color:"#f7a87b";font.pixelSize:14
                }
                Flickable {
                    id:view
                    Layout.fillWidth:true;Layout.fillHeight:true
                    clip:true;contentWidth:width;contentHeight:page.height
                    boundsBehavior:Flickable.StopAtBounds
                    ScrollBar.vertical:ScrollBar {}
                    Column {
                        id:page
                        width:view.width-6;spacing:14
                        LabelText { text:!job?"WORKSPACE":("TASK "+job.id+"   /   "+job.phase.toUpperCase());color:accent;font.pixelSize:13;font.letterSpacing:1.4 }
                        LabelText { width:parent.width;text:job?(job.plan?job.plan.title:job.prompt):"What would you like to make?";font.pixelSize:job&&!job.plan?20:wide?29:23;font.bold:true }
                        LabelText { visible:!job;width:parent.width;text:"Ask Codex a question or build a small app. Try the offline example to see how a preview works.";color:muted }
                        Rectangle {
                            visible:!job;width:parent.width;height:example.height+36
                            color:panel;border.color:line
                            Column {
                                id:example;x:18;y:18;spacing:12;width:parent.width-36
                                LabelText {text:"OFFLINE EXAMPLE";color:accent;font.pixelSize:12;font.letterSpacing:1}
                                LabelText {text:"Train bag";font.pixelSize:21;font.bold:true}
                                LabelText {width:parent.width;text:"A packing checklist for the morning commute.";color:muted}
                                Action {text:"Create checklist";primary:true;onClicked:rpc("example")}
                            }
                        }
                        LabelText {
                            width:parent.width;visible:!!job&&!!job.plan
                            text:visible?job.plan.kind.toUpperCase()+"   /   "+job.plan.items.length+" items":""
                            color:muted;font.pixelSize:13
                        }
                        LabelText { width:parent.width;visible:!!job&&!!job.reply;text:job?job.reply:"";lineHeight:1.25 }
                        LabelText { width:parent.width;visible:root.running;text:job&&job.phase==="queued"?"Waiting for the previous task…":"Waiting for Codex…";color:muted }
                        Flow {
                            width:parent.width; spacing:8
                            Action {visible:root.running;text:"Cancel";onClicked:rpc("cancel")}
                            Action {visible:!!job&&["stopped","failed"].includes(job.phase);text:"Retry";onClicked:rpc("retry")}
                            Action {visible:!!job&&!!job.plan&&!screenInfo;text:"Preview";onClicked:rpc("preview")}
                            Action {visible:!!screenInfo&&!!screenInfo.frame;text:screenInfo&&screenInfo.control?"Return control":"Take over";onClicked:rpc(screenInfo.control?"return":"take")}
                            Action {visible:!!screenInfo;text:"Close preview";onClicked:rpc("close")}
                            Action {visible:!!job&&job.phase==="review";text:"Install…";primary:true;onClicked:{approval.task=job.id;approval.open()}}
                            Action {visible:!!job&&job.phase==="installed";text:"Open app";primary:true;onClicked:rpc("open")}
                            Action {visible:!!job&&!root.running&&!screenInfo;text:"Delete…";onClicked:{removal.task=job.id;removal.open()}}
                        }
                        LabelText { visible:!!screenInfo;width:parent.width;text:!screenInfo||!screenInfo.frame?"Starting background display…":screenInfo.control?"Tap the preview to interact. Changes here are temporary.":(screenInfo.wayland?"Live labwc":"Qt offscreen")+" preview. Take over to try the app.";color:muted;font.pixelSize:14 }
                        Image {
                            id:mirror
                            visible:!!screenInfo&&!!screenInfo.frame
                            source:visible?Qt.resolvedUrl("screen/frame.png")+"?t="+screenInfo.frame:""
                            width:Math.min(parent.width,420);height:visible?width*600/420:0
                            cache:false;fillMode:Image.Stretch
                            MouseArea {anchors.fill:parent;enabled:!!screenInfo&&!!screenInfo.control;onClicked:mouse=>rpc("tap",{x:mouse.x/width,y:mouse.y/height})}
                        }
                        Repeater {
                            model:job&&job.plan&&!screenInfo?job.plan.items:[]
                            LabelText {required property string modelData; width:page.width;text:"·  "+modelData }
                        }
                    }
                }
                ColumnLayout {
                    visible:!screenInfo
                    Layout.fillWidth:true;spacing:8
                    RowLayout {
                        Action {text:"Ask";primary:!make;onClicked:make=false}
                        Action {text:"Make app";primary:make;onClicked:make=true}
                        Item{Layout.fillWidth:true}
                        Action {text:"Send ↑";primary:true;enabled:composer.text.trim().length>0&&!!dataSet.codex;onClicked:submit()}
                    }
                    ScrollView {
                        Layout.fillWidth:true;Layout.preferredHeight:Math.min(96,Math.max(62,composer.contentHeight+28))
                        TextArea {
                            id:composer
                            textFormat:TextEdit.PlainText;wrapMode:Text.Wrap
                            color:fg;placeholderTextColor:muted;padding:12
                            font.family:mono;font.pixelSize:15
                            placeholderText:make?"Describe a checklist, counter or flashcards…":"Ask a question…"
                            background:Rectangle {color:panel;border.color:composer.activeFocus?accent:line}
                        }
                    }
                    LabelText {
                        Layout.fillWidth:true;color:muted;font.pixelSize:12
                        text:dataSet.codex?(job&&["review","done","installed"].includes(job.phase)?"Codex receives this prompt and up to three linked turns.":"Only your new prompt is sent to Codex."):"Install and sign in to the Codex CLI for live requests."
                    }
                }
            }
        }
    }
    }
    component Confirm: Popup {
        id:modal
        property int task
        property string message
        property string action
        signal accept()
        anchors.centerIn:parent;modal:true;focus:true
        width:Math.min(root.width-24,420);padding:20
        background:Rectangle {color:root.bg;border.color:root.accent}
        contentItem:ColumnLayout {
            spacing:20
            LabelText {Layout.fillWidth:true;text:modal.message}
            RowLayout {
                Action {text:"Cancel";onClicked:modal.close()}
                Item {Layout.fillWidth:true}
                Action {text:modal.action;primary:true;onClicked:{modal.close();modal.accept()}}
            }
        }
    }
    Confirm {
        id:approval
        message:"Install "+(job&&job.plan?job.plan.title:"")+" for this user? Sprig will add a local QML app and a launcher. Preview data is discarded."
        action:"Install";onAccept:if(task===selected)rpc("install",{id:task})
    }
    Confirm {
        id:removal;message:"Delete this task and its local conversation entry? Any installed app will remain.";action:"Delete"
        onAccept:if(task===selected)rpc("delete",{id:task})
    }
}
