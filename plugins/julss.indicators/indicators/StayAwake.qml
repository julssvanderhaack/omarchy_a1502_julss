import QtQuick
import Quickshell
import Quickshell.Io
import qs.Ui

// Un plugin de terceros no recibe el servicio omarchy.idle (firstPartyServiceFor
// devuelve null), así que el estado se lee de su fichero y se cambia por IPC.
BarIndicator {
  id: root

  property bool stayAwake: false

  active: stayAwake
  activeText: "󰅶"
  inactiveText: "󰅶"
  activeTooltipText: "Permitir bloqueo y salvapantallas"
  inactiveTooltipText: "Mantener despierto"

  function refresh() { stateFile.reload() }

  // El servicio crea o borra este fichero vacío.
  FileView {
    id: stateFile
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/indicators/stay-awake"
    watchChanges: true
    printErrors: false
    onLoaded: root.stayAwake = true
    onLoadFailed: root.stayAwake = false
    onFileChanged: reload()
  }

  Process {
    id: toggleProc
    command: ["omarchy-shell", "idle", "toggle"]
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
