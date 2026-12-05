import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Live CPU and memory readout for the bar.
//
// /proc/stat and /proc/meminfo are re-read on a timer instead of watched:
// procfs does not emit inotify changes, so a watched FileView would only ever
// show the sample taken when the shell started. A CPU percentage needs two
// samples, so the first tick after startup only primes the baseline.
//
// The panel is loaded lazily and reads this widget's `snapshot`, which keeps
// one poller for both surfaces. Icons: U+F2DB (microchip) and U+F035B (memory).
BarWidget {
  id: root
  moduleName: "yassine.sysmon"

  // ---- Sampling state, read by SysMonPanel.qml through `hostWidget`. ----
  property var snapshot: ({
    cpu: 0,
    cores: [],
    mem: { total: 0, available: 0, used: 0, swapTotal: 0, swapUsed: 0 },
    load: [0, 0, 0]
  })
  property bool statsAvailable: false
  property var previousCpu: null

  readonly property int refreshSeconds: {
    var value = Number(setting("refreshIntervalSec", 2))
    if (!isFinite(value)) return 2
    return Math.max(1, Math.min(30, Math.round(value)))
  }
  readonly property bool showLabel: boolSetting("showLabel", true)
  readonly property bool showRam: boolSetting("showRam", true)
  readonly property int warnThreshold: {
    var value = Number(setting("warnThreshold", 90))
    if (!isFinite(value)) return 90
    return Math.max(50, Math.min(100, Math.round(value)))
  }

  readonly property int cpuPercent: Math.round(clamp01(snapshot.cpu) * 100)
  readonly property int ramPercent: {
    var mem = snapshot.mem
    if (!mem || !(Number(mem.total) > 0)) return 0
    return Math.round(clamp01(Number(mem.used) / Number(mem.total)) * 100)
  }
  readonly property real loadOne: {
    var load = snapshot.load
    return load && load.length > 0 ? Number(load[0]) || 0 : 0
  }
  readonly property bool hot: cpuPercent >= warnThreshold || ramPercent >= warnThreshold

  // Named by codepoint rather than pasted in, so the source stays unambiguous.
  readonly property string cpuGlyph: String.fromCodePoint(0xF2DB)
  readonly property string ramGlyph: String.fromCodePoint(0xF035B)

  // Omarchy 4.5 / 4.6+ can put the bar on any edge. A vertical bar is only
  // `root.barSize` (28 px) wide, so the icon-plus-label row does not fit:
  // stack the glyph over the percentages instead, one line each. The widget
  // never grows sideways, so the default centered `root.fixedEdge` stays
  // correct in both orientations and the readout does not jump when a section
  // places it against an edge.
  readonly property string barText: {
    if (!statsAvailable || !showLabel) return cpuGlyph
    var cpu = percentText(cpuPercent)
    if (root.vertical) {
      var lines = [cpuGlyph, cpu]
      if (showRam) lines.push(percentText(ramPercent))
      return lines.join("\n")
    }
    if (!showRam) return cpuGlyph + " " + cpu
    return cpuGlyph + " " + cpu + " " + ramGlyph + " " + percentText(ramPercent)
  }

  readonly property string tooltipText: {
    if (!statsAvailable) return strings.t("bar.waiting")
    return strings.t("bar.tooltip")
      .arg(Commons.I18n.formatNumber(cpuPercent))
      .arg(Commons.I18n.formatNumber(ramPercent))
      .arg(Commons.I18n.formatNumber(loadOne, 2))
  }

  function clamp01(value) {
    var n = Number(value)
    if (!isFinite(n)) return 0
    return Math.max(0, Math.min(1, n))
  }

  // shell.json may be hand-edited, where a boolean can arrive as a string.
  function boolSetting(name, fallback) {
    var value = setting(name, fallback)
    if (value === true || value === "true") return true
    if (value === false || value === "false") return false
    return fallback
  }

  // A leading figure space keeps one-digit and two-digit readings the same
  // width in the monospace bar font, so the row stops twitching.
  function percentText(value) {
    var text = Commons.I18n.formatNumber(Math.max(0, Math.min(100, Math.round(Number(value) || 0))))
    return (text.length < 2 ? "\u2007" : "") + text + "%"
  }

  function refreshNow() {
    statFile.reload()
    memFile.reload()
    loadFile.reload()
  }

  function applyStat(text) {
    var sample = Model.parseStat(text)
    if (!sample) {
      statsAvailable = false
      return
    }

    var next = { cpu: snapshot.cpu, cores: snapshot.cores, mem: snapshot.mem, load: snapshot.load }
    if (previousCpu) {
      next.cpu = Model.usage(previousCpu.total, sample.total)
      next.cores = Model.usageSeries(previousCpu, sample)
      statsAvailable = true
    } else {
      // One sample is not a percentage yet; say so rather than showing 0%.
      statsAvailable = false
    }
    previousCpu = sample
    snapshot = next
  }

  function applyMem(text) {
    var mem = Model.parseMeminfo(text)
    if (!mem) return
    snapshot = { cpu: snapshot.cpu, cores: snapshot.cores, mem: mem, load: snapshot.load }
  }

  function applyLoad(text) {
    var load = Model.parseLoadavg(text)
    snapshot = { cpu: snapshot.cpu, cores: snapshot.cores, mem: snapshot.mem, load: load }
  }

  // Right click flips the label and writes the choice to shell.json, so the
  // bar keeps it; the bar hands the same value back through `settings`.
  function toggleLabel() {
    var entry = { id: root.moduleName }
    for (var key in root.settings) if (key !== "id") entry[key] = root.settings[key]
    entry.showLabel = !root.showLabel
    root.settings = entry
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function openTop() {
    if (root.bar) root.bar.run("omarchy-launch-or-focus-tui btop")
  }

  // ---- Popup plumbing. Shape contract for shell.summon/hide/toggle:
  //      Bar.findPanelWidget requires open/close/opened on the widget root.
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false
  readonly property real openPanelIndicatorWidth: button.labelWidth

  function open() { if (panelLoader.item) panelLoader.item.open() }
  function close() { if (panelLoader.item) panelLoader.item.close() }
  function togglePanel() { if (panelLoader.item) panelLoader.item.toggle() }
  function closeForPopoutSwitch() { if (panelLoader.item) panelLoader.item.closeForPopoutSwitch() }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  // The host forces a vertical widget to barSize width; keep the implicit
  // width matching it so a standalone preview (and the drag ghost) agrees.
  implicitWidth: root.vertical ? root.barSize : button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  FileView {
    id: statFile
    path: "/proc/stat"
    blockLoading: true
    printErrors: false
    watchChanges: false
    onLoaded: root.applyStat(text())
    onLoadFailed: root.statsAvailable = false
  }

  FileView {
    id: memFile
    path: "/proc/meminfo"
    blockLoading: true
    printErrors: false
    watchChanges: false
    onLoaded: root.applyMem(text())
  }

  FileView {
    id: loadFile
    path: "/proc/loadavg"
    blockLoading: true
    printErrors: false
    watchChanges: false
    onLoaded: root.applyLoad(text())
  }

  Timer {
    interval: root.refreshSeconds * 1000
    running: true
    repeat: true
    onTriggered: root.refreshNow()
  }

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("SysMonPanel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  ShellIpc {
    target: "yassine.sysmon"

    function refresh(): void { root.refreshNow() }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barText
    labelVisible: true
    hasVisualContent: true
    // The stacked vertical readout uses the smaller caption face so "100%"
    // stays inside the 28 px bar; the horizontal row keeps the body size.
    fontSize: root.vertical ? Style.font.caption : Style.font.body
    horizontalMargin: root.vertical ? 2 : 7
    active: root.hot
    tooltipText: root.tooltipText

    onPressed: function(b) {
      if (b === Qt.RightButton) root.toggleLabel()
      else if (b === Qt.MiddleButton) root.openTop()
      else root.togglePanel()
    }
  }
}
