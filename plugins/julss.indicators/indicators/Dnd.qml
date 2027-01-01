import QtQuick
import Quickshell
import Quickshell.Io
import qs.Ui

// Un plugin de terceros no recibe el servicio de notificaciones, así que el
// estado se lee de su fichero y se cambia por IPC.
BarIndicator {
  id: root

  property bool dnd: false

  active: dnd
  activeText: "󰂛"
  inactiveText: "󰂛"
  activeTooltipText: "Permitir notificaciones"
  inactiveTooltipText: "Silenciar notificaciones"

  function refresh() { stateFile.reload() }

  FileView {
    id: stateFile
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/notifications.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      try { root.dnd = JSON.parse(text() || "{}").dnd === true } catch (e) {}
    }
    onLoadFailed: root.dnd = false
    onFileChanged: reload()
  }

  Process {
    id: toggleProc
    command: ["omarchy-shell", "notifications", "toggleDnd"]
    onExited: recheck.restart()
  }

  Timer {
    id: recheck
    interval: 250
    onTriggered: root.refresh()
  }

  Connections {
    target: root.indicatorHost
    ignoreUnknownSignals: true
    function onRefreshRequested() { root.refresh() }
    function onRevealInactiveIndicatorsChanged() { root.refresh() }
  }

  onPressed: function() { if (!toggleProc.running) toggleProc.running = true }
}
