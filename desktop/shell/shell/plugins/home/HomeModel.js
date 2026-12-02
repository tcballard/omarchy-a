// Pure helpers for the home screen: where it shows, which apps it holds and
// how its pages are laid out. Kept apart from Home.qml so they read (and test)
// without a window.

// A screen whose shorter side is narrower than this is a phone's, as the
// launcher, the control center and the lock screen count it.
var PHONE_WIDTH = 600

// The home screen shows on a touch screen too small for a desktop: a phone's.
// With no keyboard and mouse, and no room for windows side by side, apps run
// one at a time and full screen, so the screen behind them is the place to
// find and start them, as on any phone. A tablet's or a laptop's screen keeps
// its desktop, where windows, the launcher and (on Hyprland) the dock already
// do that; a mouse-driven screen of any size needs no finger-sized grid.
function shownOn(touchMode, width, height) {
  return !!touchMode && width > 0 && height > 0 && Math.min(width, height) < PHONE_WIDTH
}

function normalizeId(id) {
  return String(id || "").trim().replace(/\.desktop$/, "")
}

// The `home:` subtree of shell.json, or the default config's when the user's
// shell.json has none (as the dock reads its `dock:` subtree).
function homeConfig(userConfig, defaultsConfig) {
  function home(config) {
    return config && typeof config.home === "object" && config.home !== null && !Array.isArray(config.home)
      ? config.home : null
  }
  return home(userConfig) || home(defaultsConfig) || {}
}

function uniqueIds(list) {
  var out = []
  for (var i = 0; i < list.length; i++) {
    var id = normalizeId(list[i])
    if (id && out.indexOf(id) === -1) out.push(id)
  }
  return out
}

// The dock's apps, as desktop ids, at most one row of them.
function dockIds(config, columns) {
  var ids = Array.isArray(config.dock) ? uniqueIds(config.dock) : []
  return ids.slice(0, Math.max(0, columns))
}

// The app pages the user laid out, as lists of desktop ids, or null to lay
// every app out by name.
// Today's cards, in order: the panels a phone most wants at a glance. The
// user's home.today replaces the list (an empty one turns Today off).
var TODAY = ["omarchy.agents", "omarchy.weather", "omarchy.clock"]

function todayIds(config) {
  var out = []
  var ids = Array.isArray(config.today) ? config.today : TODAY
  for (var i = 0; i < ids.length; i++) {
    var id = String(ids[i] || "").trim()
    if (id && out.indexOf(id) === -1) out.push(id)
  }
  return out
}

function pageIds(config) {
  if (!Array.isArray(config.pages)) return null
  var out = []
  for (var i = 0; i < config.pages.length; i++)
    if (Array.isArray(config.pages[i])) out.push(uniqueIds(config.pages[i]))
  return out
}

// The folders of home.folders: [{name, apps, categories}]. A folder holds the
// apps it names (desktop ids) and every app in one of its categories (the
// desktop entries' Categories, e.g. "Game"), so new games land in a Games
// folder by themselves. Names are unique; a folder with neither is dropped.
function folders(config) {
  var out = []
  var names = {}
  var list = Array.isArray(config.folders) ? config.folders : []
  for (var i = 0; i < list.length; i++) {
    var f = list[i]
    if (!f || typeof f !== "object") continue
    var name = String(f.name || "").trim()
    if (!name || names[name.toLowerCase()]) continue
    var apps = Array.isArray(f.apps) ? uniqueIds(f.apps) : []
    var categories = []
    var given = Array.isArray(f.categories) ? f.categories : []
    for (var c = 0; c < given.length; c++) {
      var category = String(given[c] || "").trim().toLowerCase()
      if (category && categories.indexOf(category) === -1) categories.push(category)
    }
    if (apps.length === 0 && categories.length === 0) continue
    names[name.toLowerCase()] = true
    out.push({ name: name, apps: apps, categories: categories })
  }
  return out
}

// The folder an app belongs to, by index, or -1. An app a folder names
// belongs there before any folder that takes its category.
function folderOf(list, id, categories) {
  var key = normalizeId(id)
  for (var i = 0; i < list.length; i++)
    if (list[i].apps.indexOf(key) >= 0) return i
  var cats = (categories || []).map(function(c) { return String(c).toLowerCase() })
  for (var j = 0; j < list.length; j++)
    for (var k = 0; k < list[j].categories.length; k++)
      if (cats.indexOf(list[j].categories[k]) >= 0) return j
  return -1
}

function byName(a, b) {
  var x = String(a).toLowerCase()
  var y = String(b).toLowerCase()
  return x < y ? -1 : x > y ? 1 : 0
}

// Apps ({id, name, categories}, in their order by name) laid out with
// folders: an app in a folder leaves the list, and each folder that holds
// any stands where its name sorts among the rest. Items are
// {app: index} or {folder: name, apps: [index, ...]}, members in name order.
function group(apps, list) {
  var members = list.map(function() { return [] })
  var loose = []
  for (var i = 0; i < apps.length; i++) {
    var f = folderOf(list, apps[i].id, apps[i].categories)
    if (f >= 0) members[f].push(i)
    else loose.push(i)
  }
  var tiles = []
  for (var j = 0; j < list.length; j++) {
    if (members[j].length === 0) continue
    members[j].sort(function(a, b) { return byName(apps[a].name, apps[b].name) })
    tiles.push({ folder: list[j].name, apps: members[j] })
  }
  tiles.sort(function(a, b) { return byName(a.folder, b.folder) })
  var out = []
  var t = 0
  for (var k = 0; k < loose.length; k++) {
    while (t < tiles.length && byName(tiles[t].folder, apps[loose[k]].name) <= 0) out.push(tiles[t++])
    out.push({ app: loose[k] })
  }
  while (t < tiles.length) out.push(tiles[t++])
  return out
}

// A page entry of home.pages that places a folder: "folder:Games".
function folderToken(id) {
  var s = String(id || "").trim()
  return s.toLowerCase().indexOf("folder:") === 0 ? s.substring(7).trim() : ""
}

// How many rows of icons fit a page of this height.
function rowsFor(height, cellHeight, rowSpacing, topMargin) {
  return Math.max(1, Math.floor((height - topMargin + rowSpacing) / (cellHeight + rowSpacing)))
}

// A list cut into pages of perPage; an empty list is no page at all.
function paginate(list, perPage) {
  var size = Math.max(1, perPage)
  var out = []
  for (var i = 0; i < list.length; i += size) out.push(list.slice(i, i + size))
  return out
}

// The pages from left to right: Today (when it has something to show), the
// home page (the wallpaper and the dock), then the app pages. Home is where
// the screen starts and where the Home button comes back to.
function homeIndex(hasToday) {
  return hasToday ? 1 : 0
}

function pageCount(hasToday, appPages) {
  return homeIndex(hasToday) + 1 + Math.max(0, appPages)
}

if (typeof module !== "undefined") {
  module.exports = {
    PHONE_WIDTH: PHONE_WIDTH,
    shownOn: shownOn,
    normalizeId: normalizeId,
    homeConfig: homeConfig,
    dockIds: dockIds,
    todayIds: todayIds,
    TODAY: TODAY,
    pageIds: pageIds,
    folders: folders,
    folderOf: folderOf,
    group: group,
    folderToken: folderToken,
    rowsFor: rowsFor,
    paginate: paginate,
    homeIndex: homeIndex,
    pageCount: pageCount
  }
}
