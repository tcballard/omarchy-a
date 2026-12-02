// Cellular: the modem as ModemManager reports it (`mmcli -m N -J`), read
// into one plain object the bar, the control center and the page share.
// mmcli prints every value as a string and "--" for none.

function value(v) {
  if (v === undefined || v === null) return ""
  var s = String(v)
  return s === "--" ? "" : s
}

function list(v) {
  if (Array.isArray(v)) return v.map(value).filter(function(s) { return s !== "" })
  var s = value(v)
  return s === "" ? [] : s.split(/,\s*/)
}

// The first modem's D-Bus path in `mmcli -L -J`, or "".
function firstModem(json) {
  var data
  try { data = typeof json === "string" ? JSON.parse(json) : json } catch (e) { return "" }
  var modems = data && Array.isArray(data["modem-list"]) ? data["modem-list"] : []
  return modems.length > 0 ? value(modems[0]) : ""
}

// A modem's state from `mmcli -m N -J`; null when it does not parse.
function parseModem(json) {
  var data
  try { data = typeof json === "string" ? JSON.parse(json) : json } catch (e) { return null }
  var modem = data && data.modem
  if (!modem) return null
  var generic = modem.generic || {}
  var gpp = modem["3gpp"] || {}
  var quality = generic["signal-quality"] || {}
  var signal = parseInt(value(quality.value), 10)
  return {
    state: value(generic.state),
    failedReason: value(generic["state-failed-reason"]),
    powerState: value(generic["power-state"]),
    signal: isNaN(signal) ? 0 : Math.max(0, Math.min(100, signal)),
    signalRecent: value(quality.recent) === "yes",
    technologies: list(generic["access-technologies"]),
    sim: value(generic.sim),
    manufacturer: value(generic.manufacturer),
    model: value(generic.model),
    ownNumbers: list(generic["own-numbers"]),
    operatorName: value(gpp["operator-name"]),
    operatorCode: value(gpp["operator-code"]),
    registration: value(gpp["registration-state"]),
    imei: value(gpp.imei)
  }
}

// No SIM: ModemManager fails the modem with this reason, or a modem that is
// up has no SIM object at all.
function simMissing(m) {
  if (!m) return false
  return m.failedReason === "sim-missing" || (m.state === "failed" && m.sim === "")
}

function registered(m) {
  return !!m && (m.registration === "home" || m.registration === "roaming")
}

function connected(m) {
  return !!m && m.state === "connected"
}

// The newest generation among the access technologies, as a phone's bar
// names it.
function technology(m) {
  var techs = m ? m.technologies : []
  var rank = [
    ["5gnr", "5G"], ["lte", "LTE"], ["lte-cat-m", "LTE"], ["lte-nb-iot", "LTE"],
    ["hspa-plus", "H+"], ["hspa", "H"], ["hsupa", "H"], ["hsdpa", "H"], ["umts", "3G"],
    ["edge", "E"], ["gprs", "G"], ["gsm", "2G"], ["gsm-compact", "2G"],
    ["evdo0", "3G"], ["evdoa", "3G"], ["evdob", "3G"], ["1xrtt", "1X"]
  ]
  for (var i = 0; i < rank.length; i++) if (techs.indexOf(rank[i][0]) >= 0) return rank[i][1]
  return ""
}

// The bar's glyph: bars for signal while registered, a SIM with a cross
// without a SIM, the crossed signal otherwise (radio off, searching, failed).
var GLYPH_NO_SIM = "\u{f04a9}"
var GLYPH_OFF = "\u{f0783}"
var GLYPH_BARS = ["\u{f08bf}", "\u{f08bc}", "\u{f08bd}", "\u{f08be}"]

function bars(signal) {
  if (signal >= 70) return 3
  if (signal >= 40) return 2
  if (signal >= 10) return 1
  return 0
}

function icon(m, dataEnabled) {
  if (!m) return ""
  if (simMissing(m)) return GLYPH_NO_SIM
  if (!dataEnabled || !registered(m)) return GLYPH_OFF
  return GLYPH_BARS[bars(m.signal)]
}

// What the control center's tile says under "Mobile data": a key into the
// shell's strings, or the operator's own name (prefixed "=").
function subtitleKey(m, dataEnabled) {
  if (!m) return "cellular.noModem"
  if (simMissing(m)) return "cellular.noSim"
  if (!dataEnabled) return "controlCenter.off"
  if (m.state === "locked") return "cellular.simLocked"
  if (registered(m)) return m.operatorName !== "" ? "=" + m.operatorName : "cellular.registered"
  if (m.state === "searching" || m.registration === "searching") return "cellular.searching"
  return "cellular.noService"
}

if (typeof module !== "undefined") {
  module.exports = {
    firstModem: firstModem,
    parseModem: parseModem,
    simMissing: simMissing,
    registered: registered,
    connected: connected,
    technology: technology,
    bars: bars,
    icon: icon,
    subtitleKey: subtitleKey,
    GLYPH_NO_SIM: GLYPH_NO_SIM,
    GLYPH_OFF: GLYPH_OFF,
    GLYPH_BARS: GLYPH_BARS
  }
}
