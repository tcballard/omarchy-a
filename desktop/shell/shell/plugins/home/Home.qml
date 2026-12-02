import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "HomeModel.js" as HomeModel

// A phone's home screen: the page behind the apps where they are found and
// started. The home page is the wallpaper with a dock of a few apps; swiping
// left reaches pages of app icons, swiping right reaches Today. The dock
// stays put across pages and dots above it show the page. Drawn on the
// Bottom layer just above the wallpaper, so app windows cover it.
//
// It shows only on a touch screen of a phone's size (HomeModel.shownOn, where
// the reason is written); elsewhere this service draws nothing.
//
// One full-screen surface, so a swipe can start anywhere and pages follow the
// finger. It costs ~20-40 MB on a 1 GB phone; creating it on demand instead
// would take ~0.7 s per swipe there.
//
// The `home:` subtree of shell.json (optional):
//   "home": { "dock": ["firefox", "folder:Games", "folder:AI", "org.omarchy.settings"],
//             "pages": [["omacalc", "omactivity"], [...]],
//             "folders": [{ "name": "Games", "categories": ["Game"] }] }
// Without "pages", every app the launcher shows and the dock does not is laid
// out by name across as many pages as it takes. A folder gathers the apps it
// names ("apps": desktop ids) and those in its categories into one tile, where
// its name sorts; "folder:Games" in "pages" or "dock" places it there instead. A tap on
// the tile opens it over the home screen.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property bool touchMode: Quickshell.env("OMARCHY_TOUCH_MODE") === "1"
  readonly property var screens: {
    var out = []
    var all = Quickshell.screens
    for (var i = 0; i < all.length; i++)
      if (HomeModel.shownOn(root.touchMode, all[i].width, all[i].height)) out.push(all[i])
    return out
  }
  // Whether a home screen shows anywhere: the Home button goes home only then.
  readonly property bool active: root.screens.length > 0

  readonly property var appLibrary: shell ? shell.appLibrary : null
  readonly property var config: HomeModel.homeConfig(shell ? shell.shellConfig : null, shell ? shell.defaultsConfig : null)

  readonly property int columns: 4
  readonly property int iconSize: 56
  readonly property int cellHeight: iconSize + 34
  readonly property int rowSpacing: 18
  readonly property int pageTopMargin: 20

  // The dock: apps, and folders named "folder:NAME" as in home.pages.
  readonly property var dockIds: HomeModel.dockIds(root.config, root.columns)
  readonly property var dockAppEntries: entriesFor(root.dockIds.filter(function(id) { return !HomeModel.folderToken(id) }))
  readonly property var dockFolders: root.dockIds.map(HomeModel.folderToken).filter(function(name) { return name })
    .map(function(name) { return name.toLowerCase() })
  readonly property var pageIds: HomeModel.pageIds(root.config)

  // Today's cards: Agents, Weather and the calendar unless home.today says
  // otherwise, each while its plugin is on (not in disabledPlugins).
  readonly property var todayIds: {
    var registry = root.shell ? root.shell.pluginRegistry : null
    if (!registry) return []
    return HomeModel.todayIds(root.config).filter(function(id) { return registry.isEnabled(id) })
  }
  readonly property bool hasToday: todayIds.length > 0
  readonly property int homeIndex: HomeModel.homeIndex(root.hasToday)

  function entriesFor(ids) {
    var revision = DesktopEntries.applications.values.length
    var out = []
    for (var i = 0; i < ids.length; i++) {
      var entry = DesktopEntries.byId(ids[i])
      if (entry) out.push(entry)
    }
    return out
  }

  readonly property var folderList: HomeModel.folders(root.config)
  // The folder open over the home screen ({folder, entries}), or null.
  property var openFolder: null

  // Every app the launcher would show, by name, without the dock's.
  readonly property var looseEntries: {
    var revision = DesktopEntries.applications.values.length
    if (!root.appLibrary) return []
    var inDock = ({})
    for (var d = 0; d < root.dockAppEntries.length; d++) inDock[root.dockAppEntries[d].id] = true
    var rows = root.appLibrary.sortedEntries("")
    var out = []
    for (var i = 0; i < rows.length; i++)
      if (!inDock[rows[i].entry.id]) out.push(rows[i].entry)
    return out
  }

  function plain(entries) {
    return entries.map(function(e) {
      return { id: HomeModel.normalizeId(e.id), name: String(e.name || ""), categories: e.categories || [] }
    })
  }

  // The loose apps as tiles: {entry} for an app, {folder, entries} for a
  // folder that holds any and is not in the dock.
  readonly property var looseItems: {
    var entries = root.looseEntries
    var grouped = HomeModel.group(root.plain(entries), root.folderList).filter(function(item) {
      return item.folder === undefined || root.dockFolders.indexOf(item.folder.toLowerCase()) === -1
    })
    return grouped.map(function(item) {
      if (item.folder === undefined) return { entry: entries[item.app] }
      return { folder: item.folder, entries: item.apps.map(function(i) { return entries[i] }) }
    })
  }

  // A folder's tile for a "folder:NAME" in home.pages, or null when it
  // holds nothing.
  function folderItem(name) {
    var entries = root.looseEntries
    var grouped = HomeModel.group(root.plain(entries), root.folderList)
    for (var i = 0; i < grouped.length; i++)
      if (grouped[i].folder !== undefined && grouped[i].folder.toLowerCase() === name.toLowerCase())
        return { folder: grouped[i].folder, entries: grouped[i].apps.map(function(k) { return entries[k] }) }
    return null
  }

  // home.pages' ids as tiles.
  function itemsFor(ids) {
    var out = []
    for (var i = 0; i < ids.length; i++) {
      var name = HomeModel.folderToken(ids[i])
      if (name) {
        var folder = root.folderItem(name)
        if (folder) out.push(folder)
        continue
      }
      var entry = DesktopEntries.byId(ids[i])
      if (entry) out.push({ entry: entry })
    }
    return out
  }

  readonly property var dockItems: root.itemsFor(root.dockIds)

  // ---------------------------------------------------------------- Today
  // The page left of the home page, as a phone's Today view: built-in panels
  // (Agents, Weather, the calendar), live. Each is hosted the way the control
  // center hosts its modules' pages: an instance of the panel's Panel.qml
  // whose bar is this stand-in, its popup never shown, its pageContent (the
  // popup's content, or a card the panel draws for a narrow page) shown on
  // the page as a card. Nothing is copied, so each follows the panel's own
  // changes.
  // Shown (timers running, data fresh) only while Today is on screen.
  property bool todayShown: false
  onTodayShownChanged: {
    if (todayShown) loadToday()
    else unloadToday.restart()
  }
  // Loaded when Today first shows, and let go a little after leaving it (a
  // quick look back does not reload it): on a phone memory is short. Nothing
  // of the panels is compiled on a screen that never shows Today.
  property bool todayLoaded: false
  function loadToday() {
    unloadToday.stop()
    if (root.hasToday) root.todayLoaded = true
  }
  onHasTodayChanged: if (!hasToday) todayLoaded = false
  Timer {
    id: unloadToday
    interval: 15000
    onTriggered: root.todayLoaded = false
  }

  // The panel beside the plugin's manifest, as the bar's widget loads it.
  function todayPanelUrl(id) {
    var registry = root.shell ? root.shell.pluginRegistry : null
    var manifest = registry && registry.installedPlugins ? registry.installedPlugins[id] : null
    var url = manifest ? String(registry.entryPointUrl(manifest, "barWidget") || "") : ""
    return url ? url.replace(/[^/]*$/, "Panel.qml") : ""
  }

  // Each loaded panel's content, by plugin id.
  property var todayContents: ({})
  function setTodayContent(id, content) {
    var next = ({})
    for (var key in root.todayContents) if (key !== id) next[key] = root.todayContents[key]
    if (content) next[id] = content
    root.todayContents = next
  }

  // What a hosted panel asks of a bar, as the control center's page host
  // has it: colours and font, and inert stand-ins for its bar button and popup.
  QtObject {
    id: todayHost
    readonly property color foreground: Commons.Color.foreground
    readonly property color barForeground: Commons.Color.foreground
    readonly property color urgent: Commons.Color.urgent
    readonly property string fontFamily: Style.font.family
    readonly property var shell: root.shell
    readonly property string position: "top"
    readonly property bool vertical: false
    readonly property int barSize: Style.bar.sizeHorizontal
    readonly property var activePopout: null
    readonly property bool foregroundAnimationEnabled: false
    readonly property int sizeHorizontal: Style.bar.sizeHorizontal
    readonly property int iconFont: Style.font.icon
    readonly property int iconSize: Style.font.icon
    readonly property int iconSlot: Style.space(28)
    readonly property bool iconCanvas: false
    readonly property var clickTargets: []
    function barSizeFor() { return Style.bar.sizeHorizontal }
    function showTooltip() {}
    function hideTooltip() {}
    function requestPopout() { return false }
    function releasePopout() {}
    function notePopoutCard() {}
    function popoutCardFor() { return null }
    function targetBelongsToWindow() { return false }
    function run(command) { Quickshell.execDetached(["sh", "-c", command]) }
    function switchPanelFrom(panel, direction) { return false }
    // The page is the panel's place: opening or closing it keeps it there.
    function showPage(panel) {}
    function leavePage(panel) {}
    readonly property real pageRoom: 560
  }

  Item {
    visible: false
    Repeater {
      model: root.todayLoaded ? root.todayIds : []
      delegate: Loader {
        id: todayPanel
        required property string modelData
        Component.onCompleted: {
          var url = root.todayPanelUrl(modelData)
          if (url) setSource(url, { host: todayHost, bar: todayHost, moduleName: modelData })
        }
        onLoaded: {
          item.hostShown = Qt.binding(function() { return root.todayShown })
          root.setTodayContent(modelData, item.pageContent || null)
        }
        onStatusChanged: if (status === Loader.Error) console.warn("home: the " + modelData + " panel did not load")
        Component.onDestruction: root.setTodayContent(modelData, null)
      }
    }
  }

  // ------------------------------------------------------------- actions

  // Search: the launcher, opened into its search with the keyboard up. A
  // pull down on a page or the Search pill above the dock opens it.
  function openSearch() {
    root.openFolder = null
    var launcher = root.shell ? root.shell.launcher : null
    if (launcher && typeof launcher.openSearch === "function") launcher.openSearch()
  }

  function openWallpapers() {
    var background = root.shell ? root.shell.firstPartyServiceFor("omarchy.background") : null
    if (background && typeof background.openSelector === "function") background.openSelector()
  }

  // Home, as on a phone: whatever is over the home screen goes away. The
  // launcher, settings, the centers, a bar popup and summoned overlays close,
  // and every app window is minimised: the apps keep running, and their icon
  // (or the overview) brings them back. Each home screen returns to its home
  // page. "inactive" where no home screen shows, and nothing is touched.
  signal homeRequested()
  function goHome() {
    if (!root.active) return "inactive"
    var s = root.shell
    if (s) {
      if (s.launcher && s.launcher.opened) s.launcher.close()
      if (s.settings && typeof s.settings.close === "function") s.settings.close()
      if (s.controlCenter && s.controlCenter.opened) s.controlCenter.close()
      if (s.notificationCenter && s.notificationCenter.opened) s.notificationCenter.close()
      var bar = s.bar
      if (bar && bar.activePopout && typeof bar.activePopout.close === "function") bar.activePopout.close()
      var open = Object.keys(s.openPanelIds || {})
      for (var p = 0; p < open.length; p++) s.hide(open[p])
    }
    var windows = ToplevelManager.toplevels.values
    for (var i = 0; i < windows.length; i++) windows[i].minimized = true
    root.openFolder = null
    root.homeRequested()
    return "ok"
  }

  ShellIpc {
    target: "omarchy.home"
    function goHome(): string { return root.goHome() }
    function active(): string { return root.active ? "true" : "false" }
  }

  // An app that already has a window is brought back to it, not started
  // again: the window whose app id is the entry's id or its StartupWMClass.
  function windowFor(entry) {
    var ids = [HomeModel.normalizeId(entry.id), String(entry.startupClass || "")]
      .filter(function(id) { return id }).map(function(id) { return id.toLowerCase() })
    var windows = ToplevelManager.toplevels.values
    for (var i = windows.length - 1; i >= 0; i--)
      if (ids.indexOf(String(windows[i].appId || "").toLowerCase()) >= 0) return windows[i]
    return null
  }

  function launch(entry) {
    if (!entry) return
    root.openFolder = null
    var open = root.windowFor(entry)
    if (open) {
      // labwc's activate alone leaves a minimised window minimised.
      open.minimized = false
      open.activate()
      return
    }
    if (root.appLibrary) root.appLibrary.launch(entry.id, entry.name)
  }

  function iconFor(entry) {
    var icon = entry ? entry.icon : ""
    return root.appLibrary ? root.appLibrary.iconSource(icon) : Quickshell.iconPath(String(icon || "application-x-executable"), true)
  }

  // ----------------------------------------------------------------- window

  Variants {
    model: root.screens

    PanelWindow {
      id: home
      required property var modelData

      readonly property real cellWidth: Math.floor(width / root.columns)
      // The pages run to the bottom edge, so Today's cards can scroll the
      // whole height; app icons keep to the room above the dots and dock.
      readonly property real appAreaHeight: Math.max(0, dots.y - pages.y)
      // 1 on Today, 0 a page away: the dock and dots fade out as Today
      // comes in, as they are no use there.
      readonly property real todayAmount: root.hasToday && pages.width > 0
        ? Math.max(0, Math.min(1, 1 - (pages.contentX - pages.originX) / pages.width)) : 0
      readonly property int perPage: HomeModel.rowsFor(home.appAreaHeight, root.cellHeight, root.rowSpacing, root.pageTopMargin) * root.columns
      // The app pages: the user's, or every loose app cut to size.
      readonly property var appPages: {
        if (root.pageIds) {
          var out = []
          for (var p = 0; p < root.pageIds.length; p++) out.push(root.itemsFor(root.pageIds[p]).slice(0, home.perPage))
          return out
        }
        return HomeModel.paginate(root.looseItems, home.perPage)
      }

      screen: modelData
      color: "transparent"
      anchors { top: true; bottom: true; left: true; right: true }
      // Ignores every exclusive zone and leaves room for the (top) bar itself:
      // respecting zones also obeyed the on-screen keyboard's, so the dock
      // jumped up with it and the full-screen surface was resized each time.
      exclusionMode: ExclusionMode.Ignore
      readonly property real topInset: {
        var bar = root.shell ? root.shell.bar : null
        if (!bar) return Style.bar.sizeHorizontal
        if (bar.barHidden) return 0
        var size = typeof bar.barSizeFor === "function" ? bar.barSizeFor(modelData.name) : 0
        return size > 0 ? size : bar.barSize
      }
      WlrLayershell.namespace: "omarchy-home"
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      // A pull down on a page opens search; sideways is the pages' own flick.
      DragHandler {
        // Not on Today, where a pull down scrolls its cards.
        enabled: !(root.hasToday && pages.currentIndex === 0)
        target: null
        xAxis.enabled: false
        dragThreshold: 16
        property real dy: 0
        onTranslationChanged: if (active && translation.y !== 0) dy = translation.y
        onActiveChanged: {
          if (active) { dy = 0; return }
          if (dy > 60) root.openSearch()
          dy = 0
        }
      }

      ListView {
        id: pages
        anchors.top: parent.top
        anchors.topMargin: home.topInset
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        orientation: ListView.Horizontal
        snapMode: ListView.SnapOneItem
        // Under an open folder nothing on the pages takes a tap or a swipe.
        enabled: !root.openFolder
        highlightRangeMode: ListView.StrictlyEnforceRange
        boundsBehavior: Flickable.StopAtBounds
        highlightMoveDuration: 250
        cacheBuffer: 0
        clip: true
        // An int property, so a recount that comes to the same number is no
        // change: a new model value resets the view to the first page.
        property int pageCount: HomeModel.pageCount(root.hasToday, home.appPages.length)
        model: pageCount
        onCurrentIndexChanged: root.todayShown = root.hasToday && currentIndex === 0
        function goHome() {
          pages.currentIndex = root.homeIndex
          pages.positionViewAtIndex(root.homeIndex, ListView.Beginning)
        }
        Connections {
          target: root
          function onHomeRequested() { pages.currentIndex = root.homeIndex }
          // Today came or went: the home page moved with it.
          function onHomeIndexChanged() { pages.goHome() }
        }
        // Start on the home page, not Today, once the view has its pages
        // (it has no size until the surface is configured).
        Timer {
          running: true
          interval: 300
          onTriggered: pages.goHome()
        }

        delegate: Item {
          id: page
          required property int index
          readonly property bool today: root.hasToday && index === 0
          readonly property int appPage: index - root.homeIndex - 1
          width: pages.width
          height: pages.height

          // The home page is the desktop: a double tap there picks a
          // wallpaper, as it does on the bare background.
          TapHandler {
            enabled: page.index === root.homeIndex
            onDoubleTapped: root.openWallpapers()
          }

          // Today: a scrolling stack of cards, each its panel's pageContent
          // and as tall as its content, in home.today's order.
          Flickable {
            visible: page.today
            anchors.fill: parent
            anchors.margins: 10
            // Clear of the bottom edge, where labwc's swipe starts.
            anchors.bottomMargin: 18
            contentHeight: todayColumn.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Column {
              id: todayColumn
              width: parent.width
              spacing: 12
              Repeater {
                model: page.today ? root.todayIds : []
                delegate: Rectangle {
                  id: todayCard
                  required property string modelData
                  readonly property var content: root.todayContents[modelData] || null
                  width: todayColumn.width
                  height: cardContent.item ? Math.min(cardContent.item.implicitHeight + 16, pages.height - 28) : 60
                  radius: Style.cornerRadius
                  color: Commons.Color.popups.background
                  border.color: Commons.Color.popups.border
                  border.width: 2
                  clip: true
                  Loader {
                    id: cardContent
                    anchors.fill: parent
                    anchors.margins: 8
                    active: !!todayCard.content
                    sourceComponent: todayCard.content
                  }
                }
              }
            }
          }

          Grid {
            visible: page.appPage >= 0
            y: root.pageTopMargin
            columns: root.columns
            rowSpacing: root.rowSpacing
            Repeater {
              model: page.appPage >= 0 && page.appPage < home.appPages.length ? home.appPages[page.appPage] : []
              delegate: Loader {
                id: tile
                required property var modelData
                width: home.cellWidth
                height: root.cellHeight
                sourceComponent: tile.modelData.folder !== undefined ? folderTile : appTile
                Component {
                  id: appTile
                  AppIcon { entry: tile.modelData.entry; showLabel: true }
                }
                Component {
                  id: folderTile
                  FolderIcon { folder: tile.modelData }
                }
              }
            }
          }
        }
      }

      // The Search pill above the dock.
      Rectangle {
        id: searchPill
        visible: !(root.hasToday && pages.currentIndex === 0)
        enabled: !root.openFolder
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: pages.count > 1 ? dots.top : dock.top
        anchors.bottomMargin: 10
        width: 108
        height: 30
        radius: 15
        color: Qt.rgba(0, 0, 0, pillTap.pressed ? 0.6 : 0.45)
        Row {
          anchors.centerIn: parent
          spacing: 6
          Text {
            text: "⌕"
            color: "white"
            font.pixelSize: 16
            anchors.verticalCenter: parent.verticalCenter
          }
          Text {
            text: Commons.I18n.t("launcher.searchShort", "Search")
            color: "white"
            font.family: Style.font.menuFamily
            font.pixelSize: 13
            anchors.verticalCenter: parent.verticalCenter
          }
        }
        TapHandler { id: pillTap; onTapped: root.openSearch() }
      }

      Row {
        id: dots
        visible: pages.count > 1 && opacity > 0
        opacity: 1 - home.todayAmount
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: dock.top
        anchors.bottomMargin: 10
        height: 8
        spacing: 9
        Repeater {
          model: pages.count
          delegate: Rectangle {
            required property int index
            width: 8
            height: 8
            radius: 4
            color: "white"
            opacity: index === pages.currentIndex ? 0.95 : 0.4
          }
        }
      }

      Rectangle {
        id: dock
        visible: root.dockItems.length > 0 && opacity > 0
        enabled: !root.openFolder
        opacity: 1 - home.todayAmount
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        // Clear of the bottom edge, where labwc's swipe starts.
        anchors.bottomMargin: 18
        // Its room is kept while it fades out on Today: the app pages are
        // sized above it.
        height: root.dockItems.length > 0 ? root.iconSize + 24 : 0
        radius: 18
        color: Qt.rgba(0, 0, 0, 0.45)

        Row {
          anchors.centerIn: parent
          Repeater {
            model: root.dockItems
            delegate: Loader {
              id: dockTile
              required property var modelData
              width: (dock.width - 8) / root.columns
              height: dock.height
              sourceComponent: dockTile.modelData.folder !== undefined ? dockFolder : dockApp
              Component {
                id: dockApp
                AppIcon { entry: dockTile.modelData.entry; showLabel: false }
              }
              Component {
                id: dockFolder
                FolderIcon { folder: dockTile.modelData; showLabel: false }
              }
            }
          }
        }
      }

      // An open folder: its apps over the dimmed home screen. A tap beside
      // it closes it, as do Home, Search and starting an app.
      Rectangle {
        id: folderView
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.5)
        opacity: root.openFolder ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 160 } }
        // The folder last shown, kept while it fades out.
        property var shown: null
        Connections {
          target: root
          function onOpenFolderChanged() { if (root.openFolder) folderView.shown = root.openFolder }
        }

        // Beside the panel only: a tap between its icons leaves it open.
        TapHandler {
          onTapped: function(point) {
            var p = folderPanel.mapFromItem(folderView, point.position.x, point.position.y)
            if (p.x < 0 || p.y < 0 || p.x > folderPanel.width || p.y > folderPanel.height) root.openFolder = null
          }
        }

        Text {
          anchors.bottom: folderPanel.top
          anchors.bottomMargin: 14
          anchors.horizontalCenter: parent.horizontalCenter
          text: folderView.shown ? folderView.shown.folder : ""
          textFormat: Text.PlainText
          color: "white"
          font.family: Style.font.menuFamily
          font.pixelSize: Math.round(Style.font.body * 1.6)
          font.bold: true
        }

        Rectangle {
          id: folderPanel
          anchors.centerIn: parent
          width: parent.width - 28
          height: Math.min(folderGrid.height + 36, parent.height * 0.6)
          radius: 22
          color: Qt.rgba(0.12, 0.12, 0.14, 0.92)
          scale: root.openFolder ? 1 : 0.9
          Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

          Flickable {
            anchors.fill: parent
            anchors.margins: 18
            contentHeight: folderGrid.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Grid {
              id: folderGrid
              columns: root.columns
              rowSpacing: root.rowSpacing
              Repeater {
                model: folderView.shown ? folderView.shown.entries : []
                delegate: AppIcon {
                  required property var modelData
                  entry: modelData
                  width: Math.floor((folderPanel.width - 36) / root.columns)
                  height: root.cellHeight
                  showLabel: true
                }
              }
            }
          }
        }
      }
    }
  }

  // A folder's tile: up to four of its apps' icons in a square, its name
  // under it. A tap opens it.
  component FolderIcon: Item {
    id: folderCell
    property var folder: null
    property bool showLabel: true

    Rectangle {
      id: box
      anchors.horizontalCenter: parent.horizontalCenter
      y: folderCell.showLabel ? 0 : (folderCell.height - height) / 2
      width: root.iconSize
      height: root.iconSize
      radius: 14
      color: Qt.rgba(1, 1, 1, 0.22)
      border.color: Qt.rgba(1, 1, 1, 0.18)
      scale: folderTap.pressed ? 0.88 : 1
      Behavior on scale { NumberAnimation { duration: 90 } }

      Grid {
        anchors.centerIn: parent
        columns: 2
        spacing: 5
        Repeater {
          model: folderCell.folder ? folderCell.folder.entries.slice(0, 4) : []
          delegate: Image {
            required property var modelData
            width: Math.round(root.iconSize * 0.34)
            height: width
            sourceSize: Qt.size(width * 2, height * 2)
            source: root.iconFor(modelData)
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
          }
        }
      }
    }

    Text {
      visible: folderCell.showLabel
      anchors.top: box.bottom
      anchors.topMargin: 6
      anchors.horizontalCenter: parent.horizontalCenter
      width: parent.width - 6
      text: folderCell.folder ? folderCell.folder.folder : ""
      textFormat: Text.PlainText
      color: "white"
      style: Text.Outline
      styleColor: Qt.rgba(0, 0, 0, 0.6)
      font.family: Style.font.menuFamily
      font.pixelSize: Math.max(12, Style.font.body)
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
      maximumLineCount: 1
    }

    TapHandler {
      id: folderTap
      gesturePolicy: TapHandler.DragThreshold
      onTapped: root.openFolder = folderCell.folder
    }
  }

  component AppIcon: Item {
    id: cell
    property var entry: null
    property bool showLabel: true

    Image {
      id: icon
      anchors.horizontalCenter: parent.horizontalCenter
      y: cell.showLabel ? 0 : (cell.height - height) / 2
      width: root.iconSize
      height: root.iconSize
      sourceSize: Qt.size(root.iconSize * 2, root.iconSize * 2)
      source: root.iconFor(cell.entry)
      fillMode: Image.PreserveAspectFit
      smooth: true
      mipmap: true
      scale: tap.pressed ? 0.88 : 1
      Behavior on scale { NumberAnimation { duration: 90 } }
    }

    Text {
      visible: cell.showLabel
      anchors.top: icon.bottom
      anchors.topMargin: 6
      anchors.horizontalCenter: parent.horizontalCenter
      width: parent.width - 6
      text: cell.entry && root.appLibrary ? root.appLibrary.entryName(cell.entry) : (cell.entry ? String(cell.entry.name || "") : "")
      textFormat: Text.PlainText
      color: "white"
      style: Text.Outline
      styleColor: Qt.rgba(0, 0, 0, 0.6)
      font.family: Style.font.menuFamily
      font.pixelSize: Math.max(12, Style.font.body)
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
      maximumLineCount: 1
    }

    // A press that turns into a swipe never launches; the page takes it.
    TapHandler {
      id: tap
      gesturePolicy: TapHandler.DragThreshold
      onTapped: root.launch(cell.entry)
    }
  }
}
