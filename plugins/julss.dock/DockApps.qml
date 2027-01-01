import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// What the dock has to know of the apps in it: their icons, how a click on
// them answers, and how to start them. Omarchy's AppLibrary does this too, but
// by keeping a list of every icon on the system; that one is loaded only for
// the grid of every app.
Item {
  id: root

  // The icon names to look up.
  property var names: []
  property var files: ({})
  property var clickModes: ({})
  // Until the first look no icon is known, and showing a guess meanwhile would
  // load most of them twice.
  property bool ready: false
  property int themeRevision: 0
  property string linksRevision: ""

  readonly property string home: Quickshell.env("HOME")
  readonly property string userIcons: (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/icons/"

  onNamesChanged: {
    for (var i = 0; i < names.length; i++) {
      if (!scan.asked[names[i]]) {
        refresh()
        return
      }
    }
  }
  Component.onCompleted: refresh()

  function refresh() { settle.restart() }

  function iconSource(candidates) {
    if (!root.ready) return ""
    var all = candidates.concat(["application-x-executable"])
    for (var i = 0; i < all.length; i++) {
      var name = String(all[i] || "")
      if (!name) continue
      if (name.indexOf("file://") === 0 || name.indexOf("image://") === 0) return name
      if (name.charAt(0) === "/") return Util.fileUrl(name)
      var path = root.files[name]
      // Omarchy redraws its own icons in place when the theme changes.
      if (path) return Util.fileUrl(path) + (path.indexOf(root.userIcons) === 0 ? "?theme=" + root.themeRevision : "")
      var themed = Quickshell.iconPath(name, true)
      if (themed) return themed
    }
    return ""
  }

  function take(found) {
    var files = {}, modes = {}
    found.split("\n").forEach(function(line) {
      var fields = line.split("\t")
      if (fields[0] === "icon") files[fields[1]] = fields[2]
      else if (fields[0] === "click") modes[fields[2]] = fields[1]
    })
    root.files = files
    root.clickModes = modes
    root.ready = true
  }

  // What was found last time, to start with: the look that follows changes
  // nothing unless something has changed.
  FileView {
    id: kept
    path: (Quickshell.env("XDG_CACHE_HOME") || root.home + "/.cache") + "/julss-dock-iconos.tsv"
    blockLoading: true
    printErrors: false
    onLoaded: if (!root.ready && text()) root.take(text())
  }

  function dockClickMode(id) { return root.clickModes[id] || "" }

  // As AppLibrary starts them: terminal apps through Omarchy's launcher, which
  // names their window, and the rest in a scope of their own.
  function launch(id) {
    if (!id) return
    var entry = DesktopEntries.byId(id)
    var command = entry && entry.runInTerminal ? (entry.command || []).filter(function(word) { return !/^%[a-zA-Z]$/.test(String(word)) }) : []
    Util.execArgv(command.length > 0 ? ["omarchy-launch-tui"].concat(command) : ["uwsm-app", "--", "gtk-launch", "--", id + ".desktop"])
  }

  Timer {
    id: settle
    interval: root.ready ? 300 : 0
    onTriggered: {
      if (scan.running) {
        scan.again = true
        return
      }
      var wanted = root.names.filter(function(name) { return name && name.charAt(0) !== "/" && name.indexOf("://") < 0 && name.indexOf("/") < 0 })
      scan.again = false
      scan.asking = {}
      root.names.forEach(function(name) { scan.asking[name] = true })
      scan.command = [decodeURIComponent(String(Qt.resolvedUrl("iconos.sh")).replace(/^file:\/\//, ""))].concat(wanted)
      scan.running = true
    }
  }

  Process {
    id: scan

    property var asked: ({})
    property var asking: ({})
    property bool again: false

    stdout: StdioCollector {
      onStreamFinished: {
        scan.asked = scan.asking
        if (root.ready && text === kept.text()) return
        root.take(text)
        kept.setText(text)
      }
    }
    // Deferred: the process still reports running while it signals exit.
    onExited: if (again) Qt.callLater(root.refresh)
  }

  // An installed or removed app may bring or take its icon.
  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { root.refresh() }
  }

  FileView {
    property bool seen: false

    path: root.home + "/.local/state/omarchy/current/icons.revision"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: seen = true
    onLoaded: {
      var links = String(text() || "").trim().split(/\s+/)[1] || ""
      if (seen) {
        root.themeRevision++
        // New links are icons that were not there to be found before.
        if (!links || links !== root.linksRevision) root.refresh()
      }
      seen = true
      root.linksRevision = links
    }
  }
}
