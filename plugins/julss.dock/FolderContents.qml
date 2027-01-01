import QtQuick
import Qt.labs.folderlistmodel
import Quickshell.Io
import qs.Commons
import "FolderModel.js" as FolderModel

// What a folder holds, in order, and kept up to date as it changes.
Item {
  id: root

  property string path: ""
  property string sort: "added"
  property var found: []
  // Whether the folder has been read since its path was set.
  property bool ready: false
  readonly property var entries: FolderModel.sorted(found, sort)

  function read() {
    if (!root.path) return
    if (reader.running) {
      reader.again = true
      return
    }
    reader.again = false
    reader.folder = root.path
    reader.command = ["find", "-H", root.path, "-mindepth", "1", "-maxdepth", "1", "!", "-name", ".*", "-printf", FolderModel.FORMAT]
    reader.running = true
  }

  onPathChanged: {
    root.ready = false
    root.found = []
    root.read()
  }
  Component.onCompleted: read()

  Process {
    id: reader

    property string folder: ""
    property bool again: false

    stdout: StdioCollector {
      onStreamFinished: {
        if (reader.folder !== root.path) return
        root.found = FolderModel.parse(reader.folder, text)
        root.ready = true
      }
    }
    // Deferred: the process still reports running while it signals exit.
    onExited: if (reader.again || reader.folder !== root.path) Qt.callLater(root.read)
  }

  // It lists the folder too, without the dates to sort by, but is told of
  // every change to it.
  FolderListModel {
    id: watcher
    folder: root.path ? Util.fileUrl(root.path) : ""
    showDirs: true
    showHidden: false
  }

  Connections {
    target: watcher
    function onRowsInserted() { settle.restart() }
    function onRowsRemoved() { settle.restart() }
    function onDataChanged() { settle.restart() }
    function onModelReset() { settle.restart() }
  }

  Timer {
    id: settle
    interval: 300
    onTriggered: root.read()
  }
}
