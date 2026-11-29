import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The popup behind the system monitor widget: CPU and memory at a glance,
// per-core load, swap when the machine has any, and the busiest processes.
//
// SysMonBar.qml owns the /proc poller and hands this panel its `snapshot`
// through `hostWidget`, so both surfaces share one sample and one timer.
// Process data is the exception: ps only runs while the panel is open.
Panel {
  id: root
  moduleName: "yassine.sysmon"
  ipcTarget: "yassine.sysmon"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null

  // The bar tracks the widget mounted in its slot — SysMonBar.qml — not this
  // nested panel. Everything the bar identifies a panel by has to be that
  // widget: the popout coordinator compares against `slot.activeItem`, and
  // switchPanelFrom looks the slot up the same way.
  readonly property var barIdentity: hostWidget || root

  readonly property var snapshot: hostWidget ? hostWidget.snapshot : ({})
  readonly property var mem: snapshot && snapshot.mem ? snapshot.mem : ({})
  readonly property var load: snapshot && snapshot.load ? snapshot.load : [0, 0, 0]
  readonly property var cores: snapshot && snapshot.cores ? snapshot.cores : []
  readonly property bool statsAvailable: hostWidget ? hostWidget.statsAvailable === true : false

  readonly property real memTotalKb: Math.max(0, Number(mem.total) || 0)
  readonly property real memUsedKb: Math.max(0, Number(mem.used) || 0)
  readonly property real swapTotalKb: Math.max(0, Number(mem.swapTotal) || 0)
  readonly property real swapUsedKb: Math.max(0, Number(mem.swapUsed) || 0)

  readonly property real cpuFraction: Math.max(0, Math.min(1, Number(snapshot.cpu) || 0))
  readonly property int cpuPercent: Math.round(cpuFraction * 100)
  readonly property int ramPercent: memTotalKb > 0 ? Math.round(memUsedKb / memTotalKb * 100) : 0

  readonly property int warnThreshold: hostWidget ? hostWidget.warnThreshold : 90
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.45)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color cpuColor: cpuPercent >= warnThreshold ? urgent : foreground
  readonly property color ramColor: ramPercent >= warnThreshold ? urgent : foreground

  property var topProcesses: []

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function refreshNow() {
    if (root.hostWidget && typeof root.hostWidget.refreshNow === "function") root.hostWidget.refreshNow()
  }

  function openTop() {
    if (root.bar) root.bar.run("omarchy-launch-or-focus-tui btop")
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ps only while the panel is open: a process list is the expensive part and
  // nothing behind a closed popup needs it.
  Timer {
    id: processTimer
    interval: 3000
    repeat: true
    running: root.opened
    triggeredOnStart: true
    onTriggered: if (!psProcess.running) psProcess.running = true
  }

  Process {
    id: psProcess
    running: false
    command: ["ps", "-eo", "pid=,comm=,%cpu=,%mem=", "--sort=-%cpu"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.topProcesses = Model.parseTopProcesses(text, 5)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(340))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: column.implicitHeight

      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) {
        if (text === "r" || text === "R") root.refreshNow()
        else if (text === "b" || text === "B") root.openTop()
      }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(12)

        Text {
          width: parent.width
          visible: !root.statsAvailable
          textFormat: Text.PlainText
          text: strings.t("panel.waiting")
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        // ---------- Hero: CPU percentage · memory in use ----------
        Item {
          width: parent.width
          implicitHeight: Math.max(cpuHero.implicitHeight, memHero.implicitHeight)

          Column {
            id: cpuHero
            spacing: Style.space(2)

            Text {
              textFormat: Text.PlainText
              text: Commons.I18n.formatNumber(root.cpuPercent) + "%"
              color: root.cpuColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.displayLarge
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText
              text: strings.t("panel.cpu")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          Column {
            id: memHero
            anchors.right: parent.right
            anchors.top: parent.top
            spacing: Style.space(2)

            Text {
              textFormat: Text.PlainText
              text: Model.formatBytes(root.memUsedKb, Commons.I18n.formatNumber)
              color: root.ramColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
            }

            Text {
              textFormat: Text.PlainText
              text: strings.t("panel.ofTotal")
                .arg(Model.formatBytes(root.memTotalKb, Commons.I18n.formatNumber))
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        // ---------- CPU: total, then each core ----------
        Meter {
          label: strings.t("panel.cpu")
          valueText: Commons.I18n.formatNumber(root.cpuPercent) + "%"
          fraction: root.cpuFraction
          fillColor: root.cpuColor
        }

        Grid {
          id: coresGrid
          width: parent.width
          visible: root.cores.length > 0
          columns: 4
          columnSpacing: Style.space(8)
          rowSpacing: Style.space(6)

          Repeater {
            model: root.cores

            delegate: Column {
              required property real modelData
              required property int index

              width: Math.floor((coresGrid.width - coresGrid.columnSpacing * (coresGrid.columns - 1)) / coresGrid.columns)
              spacing: Style.space(2)

              Text {
                textFormat: Text.PlainText
                text: strings.t("panel.core").arg(Commons.I18n.formatNumber(index + 1))
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Rectangle {
                width: parent.width
                height: Style.space(3)
                radius: height / 2
                color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.14)

                Rectangle {
                  width: parent.width * Math.max(0, Math.min(1, modelData))
                  height: parent.height
                  radius: parent.radius
                  color: modelData * 100 >= root.warnThreshold ? root.urgent : root.foreground

                  Behavior on width {
                    NumberAnimation {
                      duration: Style.duration(220)
                      easing.type: Easing.Bezier
                      easing.bezierCurve: Style.easeOut
                    }
                  }
                }
              }
            }
          }
        }

        PanelSeparator { foreground: root.foreground }

        // ---------- Memory and swap ----------
        Meter {
          label: strings.t("panel.memory")
          valueText: strings.t("panel.usedOf")
            .arg(Model.formatBytes(root.memUsedKb, Commons.I18n.formatNumber))
            .arg(Model.formatBytes(root.memTotalKb, Commons.I18n.formatNumber))
          fraction: root.memTotalKb > 0 ? root.memUsedKb / root.memTotalKb : 0
          fillColor: root.ramColor
        }

        Meter {
          visible: root.swapTotalKb > 0
          label: strings.t("panel.swap")
          valueText: strings.t("panel.usedOf")
            .arg(Model.formatBytes(root.swapUsedKb, Commons.I18n.formatNumber))
            .arg(Model.formatBytes(root.swapTotalKb, Commons.I18n.formatNumber))
          fraction: root.swapTotalKb > 0 ? root.swapUsedKb / root.swapTotalKb : 0
          fillColor: root.foreground
        }

        // ---------- Load average ----------
        Item {
          width: parent.width
          implicitHeight: loadLabel.implicitHeight

          Text {
            id: loadLabel
            textFormat: Text.PlainText
            text: strings.t("panel.load")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Text {
            anchors.right: parent.right
            textFormat: Text.PlainText
            text: Commons.I18n.formatNumber(root.load[0] || 0, 2)
              + "  " + Commons.I18n.formatNumber(root.load[1] || 0, 2)
              + "  " + Commons.I18n.formatNumber(root.load[2] || 0, 2)
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
        }

        PanelSeparator { foreground: root.foreground }

        // ---------- Busiest processes ----------
        Column {
          width: parent.width
          spacing: Style.space(6)

          PanelSectionHeader {
            text: strings.t("panel.processes")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Text {
            width: parent.width
            visible: root.topProcesses.length === 0
            textFormat: Text.PlainText
            text: strings.t("panel.noProcesses")
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Repeater {
            model: root.topProcesses

            delegate: Item {
              required property var modelData

              width: parent.width
              implicitHeight: Math.max(processName.implicitHeight, processCpu.implicitHeight)

              Text {
                id: processName
                textFormat: Text.PlainText
                text: modelData.name
                width: Math.max(0, parent.width - processCpu.implicitWidth - Style.space(8))
                elide: Text.ElideRight
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Text {
                id: processCpu
                anchors.right: parent.right
                textFormat: Text.PlainText
                text: Commons.I18n.formatNumber(modelData.cpu, 1) + "%"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }
            }
          }
        }
      }
    }
  }

  // Label, value, and a thin track. Shared by CPU, memory, and swap so the
  // three read as one block.
  component Meter: Column {
    id: meter
    property string label: ""
    property string valueText: ""
    property real fraction: 0
    property color fillColor: root.foreground

    width: parent ? parent.width : 0
    spacing: Style.space(4)

    Row {
      width: parent.width
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: meter.label
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }

      Item {
        width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth - parent.spacing * 2)
        height: 1
      }

      Text {
        textFormat: Text.PlainText
        text: meter.valueText
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
    }

    Rectangle {
      width: parent.width
      height: Style.space(4)
      radius: height / 2
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.14)

      Rectangle {
        width: parent.width * Math.max(0, Math.min(1, meter.fraction))
        height: parent.height
        radius: parent.radius
        color: meter.fillColor

        Behavior on width {
          NumberAnimation {
            duration: Style.duration(220)
            easing.type: Easing.Bezier
            easing.bezierCurve: Style.easeOut
          }
        }
      }
    }
  }
}
