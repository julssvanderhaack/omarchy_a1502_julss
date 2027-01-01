import QtQuick
import Quickshell.Io
import qs.Ui

// Un plugin de terceros no recibe el servicio omarchy.nightlight
// (firstPartyServiceFor devuelve null): estado y cambio van por IPC.
BarIndicator {
  id: root

  property bool nightlight: false

  active: nightlight
  activeText: "󰔎"
  inactiveText: "󰔎"
  activeTooltipText: "Luz de día"
  inactiveTooltipText: "Luz nocturna"

  function refresh() { if (!statusProc.running) statusProc.running = true }

  Component.onCompleted: refresh()

  Process {
    id: statusProc
    command: ["omarchy-shell", "nightlight", "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try { root.nightlight = JSON.parse(text).enabled === true } catch (e) { }
      }
    }
  }

  Process {
    id: toggleProc
    command: ["omarchy-shell", "nightlight", "toggle"]
    onExited: recheck.restart()
  }

  Timer {
    id: recheck
    interval: 400
    onTriggered: root.refresh()
  }

  Connections {
    target: root.indicatorHost
    ignoreUnknownSignals: true
    function onRefreshRequested() { root.refresh() }
    function onRevealInactiveIndicatorsChanged() {
      if (root.indicatorHost.revealInactiveIndicators) root.refresh()
    }
  }

  onPressed: function() { if (!toggleProc.running) toggleProc.running = true }
}
