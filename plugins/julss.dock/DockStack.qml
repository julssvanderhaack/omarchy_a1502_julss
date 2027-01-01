import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What a folder kept in the dock holds, opened over its icon like a macOS
// stack: a fan that curves up from the dock, a grid, or a list, as the folder
// is set to. A click opens a file; in the grid and the list it goes into a
// folder, in the fan it opens it. It covers the screen for as long as it is
// open, so a click anywhere else closes it. The arrows, Enter, Backspace and
// typing a name work in all three.
PanelWindow {
  id: window

  property var dock: null
  // Where it was opened from: { path, screen, edge, along, depth }.
  property var from: ({})
  property string path: from.path || ""
  readonly property string edge: from.edge || "bottom"

  readonly property int preview: Math.round((dock ? dock.look.previewSize : 56) * Style.fontScale)
  readonly property int margin: Style.spacing.lg
  // Room along the dock's depth, clear of the bar.
  readonly property int room: height - (edge === "bottom" || edge === "top" ? from.depth : 0) - margin * 2 - Style.space(30)

  readonly property string wanted: dock ? dock.folderOption(from.path, "view") : "grid"
  // macOS fans out a few things and lays more out in a grid. Only a dock at the
  // bottom has the height for a fan.
  readonly property int fanRoom: Math.max(1, Math.floor(room / fan.pitch) - 1)
  readonly property string view: {
    if (wanted === "list") return "list"
    if (wanted === "grid" || edge !== "bottom" || path !== from.path) return "grid"
    return wanted === "fan" || contents.entries.length <= Math.min(10, fanRoom) ? "fan" : "grid"
  }
  readonly property var entries: contents.entries
  // The fan's last place is the one that opens the folder.
  readonly property int places: view === "fan" ? fan.shown.length + 1 : entries.length
  // The one under the pointer or reached with the keyboard.
  property int current: -1
  onEntriesChanged: current = -1

  color: "transparent"
  WlrLayershell.namespace: "omarchy-dock-stack"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  exclusionMode: ExclusionMode.Ignore

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }

  function close() { window.dock.stack = null }

  function open(path) {
    window.dock.openPath(path)
    window.close()
  }

  function choose(index) {
    if (index < 0 || index >= window.places) return
    if (window.view === "fan" && index === fan.shown.length) {
      window.open(window.path)
      return
    }
    var entry = window.entries[index]
    if (entry.isDir && window.view !== "fan") window.path = entry.path
    else window.open(entry.path)
  }

  function up() {
    if (window.path === window.from.path) window.close()
    else window.path = window.path.replace(/\/[^\/]+$/, "") || "/"
  }

  function show(index) {
    if (window.places === 0) return
    window.current = Math.max(0, Math.min(window.places - 1, index))
    if (window.view === "grid") grid.positionViewAtIndex(window.current, GridView.Contain)
    else if (window.view === "list") list.positionViewAtIndex(window.current, ListView.Contain)
  }

  // A move from nowhere starts at the first.
  function step(by) { window.show(window.current < 0 ? 0 : window.current + by) }

  function find(text) {
    for (var i = 0; i < window.entries.length; i++) {
      if (window.entries[i].name.toLowerCase().indexOf(text.toLowerCase()) !== 0) continue
      if (window.view !== "fan" || i < fan.shown.length) window.show(i)
      return
    }
  }

  // The contents appear at once when they are in, rather than an empty card
  // that fills up.
  property real grown: 0
  NumberAnimation {
    id: grow
    target: window
    property: "grown"
    from: 0
    to: 1
    duration: Style.duration(200)
    easing.type: Easing.OutCubic
  }

  FolderContents {
    id: contents
    path: window.path
    sort: window.dock ? window.dock.folderOption(window.from.path, "sort") : "added"
    onReadyChanged: if (ready && window.grown === 0) grow.start()
  }

  Component.onCompleted: keys.forceActiveFocus()

  Item {
    id: keys

    property string typed: ""

    focus: true
    Keys.onPressed: function(event) {
      var fanned = window.view === "fan"
      var across = window.view === "grid" ? card.columns : 1
      event.accepted = true
      if (event.key === Qt.Key_Escape) window.close()
      else if (event.key === Qt.Key_Backspace) window.up()
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) window.choose(window.current)
      else if (event.key === Qt.Key_Down) window.step(fanned ? -1 : across)
      else if (event.key === Qt.Key_Up) window.step(fanned ? 1 : -across)
      else if (event.key === Qt.Key_Right && window.view === "grid") window.step(1)
      else if (event.key === Qt.Key_Left && window.view === "grid") window.step(-1)
      else if (event.key === Qt.Key_Right && window.view === "list") {
        if (window.current >= 0 && window.entries[window.current].isDir) window.choose(window.current)
      } else if (event.key === Qt.Key_Left && window.view === "list") {
        if (window.path !== window.from.path) window.up()
      } else if (event.text && event.text >= " " && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
        keys.typed += event.text
        forget.restart()
        window.find(keys.typed)
      } else event.accepted = false
    }

    Timer {
      id: forget
      interval: 900
      onTriggered: keys.typed = ""
    }
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    onClicked: window.close()
  }

  component Name: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    elide: Text.ElideRight
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  // One place in a view: lit while it is the current one, and clicked to open.
  component Place: MouseArea {
    required property int index
    readonly property bool lit: window.current === index

    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
    // Followed by its moves: the keyboard scrolling things under a pointer at
    // rest is not it pointing at them.
    onPositionChanged: window.current = index
    onExited: if (window.current === index) window.current = -1
    onClicked: function(event) {
      if (event.button === Qt.MiddleButton && index < window.entries.length) window.open(window.entries[index].path)
      else window.choose(index)
    }
  }

  // The fan: each thing above the last, curving away to the side and turning
  // with the curve, the first in the folder's order nearest the dock.
  Item {
    id: fan

    readonly property int pitch: window.preview + Style.space(8)
    readonly property var shown: window.view === "fan" ? window.entries.slice(0, window.fanRoom) : []
    readonly property int unseen: window.entries.length - shown.length
    // How much further to the side each place is than the one before.
    readonly property real bend: Style.space(1) * 0.7
    readonly property real reach: bend * shown.length * shown.length + window.preview / 2 + window.margin
    // To the right with the names on the left, as in macOS, unless the screen
    // ends there.
    readonly property int side: window.from.along + reach > window.width ? -1 : 1
    readonly property real nameRoom: (side > 0 ? window.from.along : window.width - window.from.along) - window.preview / 2 - window.margin * 2

    anchors.fill: parent
    visible: window.view === "fan" && contents.ready
    opacity: window.grown

    Repeater {
      model: fan.visible ? fan.shown.concat([null]) : []

      delegate: Item {
        id: blade

        required property int index
        required property var modelData
        readonly property bool last: modelData === null
        readonly property real out: index * window.grown

        width: window.preview
        height: window.preview
        x: window.from.along - width / 2 + fan.side * fan.bend * out * out
        y: window.height - window.from.depth - window.margin - height - fan.pitch * out
        rotation: fan.side * Math.atan(2 * fan.bend * out / fan.pitch) * 180 / Math.PI * 0.7

        Place {
          id: bladePlace
          index: blade.index
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          anchors.left: fan.side > 0 ? plate.left : parent.left
          anchors.right: fan.side > 0 ? parent.right : plate.right
        }

        FilePreview {
          visible: !blade.last
          anchors.fill: parent
          dock: window.dock
          entry: blade.modelData
          scale: bladePlace.lit ? 1.08 : 1
          Behavior on scale { NumberAnimation { duration: Style.duration(100); easing.type: Easing.OutCubic } }
        }

        Rectangle {
          visible: blade.last
          anchors.centerIn: parent
          width: Math.round(Math.min(parent.width, Style.space(48)) * 0.85)
          height: width
          radius: width / 2
          color: bladePlace.lit ? Commons.Color.accent : Commons.Color.popups.background
          border.width: 1
          border.color: Util.alpha(Commons.Color.popups.text, 0.3)

          Name {
            anchors.centerIn: parent
            text: "󰁜"
            color: bladePlace.lit ? Commons.Color.popups.background : Commons.Color.popups.text
            font.pixelSize: Math.round(parent.width * 0.5)
          }
        }

        Rectangle {
          id: plate
          anchors.verticalCenter: parent.verticalCenter
          x: fan.side > 0 ? -width - Style.spacing.md : parent.width + Style.spacing.md
          width: bladeName.width + Style.spacing.lg * 2
          height: bladeName.implicitHeight + Style.spacing.sm * 2
          radius: height / 2
          color: bladePlace.lit ? Commons.Color.accent : Commons.Color.popups.background
          border.width: 1
          border.color: Util.alpha(Commons.Color.popups.text, 0.15)

          Name {
            id: bladeName
            anchors.centerIn: parent
            width: Math.min(implicitWidth, Math.max(Style.space(60), Math.min(Style.space(280), fan.nameRoom)))
            elide: Text.ElideMiddle
            text: !blade.last ? blade.modelData.name : window.entries.length === 0 ? "La carpeta está vacía · Abrir" : fan.unseen > 0 ? fan.unseen + " más · Abrir carpeta" : "Abrir carpeta"
            color: bladePlace.lit ? Commons.Color.popups.background : Commons.Color.popups.text
          }
        }
      }
    }
  }

  BorderSurface {
    id: card

    readonly property bool listed: window.view === "list"
    readonly property int inset: Style.space(14)
    readonly property int cellWidth: Math.max(Style.space(104), window.preview + Style.space(36))
    readonly property int cellHeight: window.preview + Style.space(52)
    readonly property int rowIcon: Math.round(Math.max(Style.space(22), Math.min(Style.space(44), window.preview * 0.5)))
    readonly property int rowHeight: rowIcon + Style.space(10)
    readonly property int count: window.entries.length
    readonly property int widest: Math.max(1, Math.floor((window.width * 0.75 - inset * 2) / cellWidth))
    readonly property int columns: Math.max(3, Math.min(7, widest, Math.ceil(Math.sqrt(count * 1.6))))
    readonly property int tallest: Math.min(window.room, Math.round(window.height * 0.68)) - inset * 2 - header.height - Style.spacing.md
    // Cut across a thing rather than between two when there are more, so it
    // shows that there are.
    readonly property int viewHeight: {
      var each = listed ? rowHeight : cellHeight
      var needed = Math.max(1, listed ? count : Math.ceil(count / columns))
      return needed * each <= tallest ? needed * each : Math.round((Math.max(1, Math.floor(tallest / each - 0.4)) + 0.4) * each)
    }

    visible: window.view !== "fan" && contents.ready || window.path !== window.from.path
    width: (listed ? Style.space(340) : columns * cellWidth) + inset * 2
    height: inset * 2 + header.height + Style.spacing.md + viewHeight
    x: window.edge === "left" ? window.from.depth + window.margin
      : window.edge === "right" ? window.width - window.from.depth - window.margin - width
      : Math.max(window.margin, Math.min(window.width - width - window.margin, Math.round(window.from.along - width / 2)))
    y: window.edge === "top" ? window.from.depth + window.margin
      : window.edge === "bottom" ? window.height - window.from.depth - window.margin - height
      : Math.max(window.margin, Math.min(window.height - height - window.margin, Math.round(window.from.along - height / 2)))
    radius: Math.max(Style.cornerRadius, Style.space(12))
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)
    opacity: window.grown
    scale: 0.96 + 0.04 * window.grown
    transformOrigin: window.edge === "top" ? Item.Top : window.edge === "left" ? Item.Left : window.edge === "right" ? Item.Right : Item.Bottom

    // Keeps clicks on the card from reaching what closes it.
    MouseArea { anchors.fill: parent }

    Item {
      id: header
      x: card.inset
      y: card.inset
      width: parent.width - card.inset * 2
      height: Math.max(openButton.implicitHeight, Style.space(28))

      Button {
        id: backButton
        visible: window.path !== window.from.path
        anchors.verticalCenter: parent.verticalCenter
        text: "‹"
        foreground: Commons.Color.popups.text
        onClicked: window.up()
      }

      Name {
        anchors.left: backButton.visible ? backButton.right : parent.left
        anchors.leftMargin: backButton.visible ? Style.spacing.md : Style.spacing.sm
        anchors.right: openButton.left
        anchors.rightMargin: Style.spacing.md
        anchors.verticalCenter: parent.verticalCenter
        text: window.dock ? window.dock.folderName(window.path) : ""
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Button {
        id: openButton
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: "Abrir carpeta"
        bordered: true
        foreground: Commons.Color.popups.text
        onClicked: window.open(window.path)
      }
    }

    Name {
      visible: contents.ready && card.count === 0
      anchors.horizontalCenter: parent.horizontalCenter
      y: header.y + header.height + Style.spacing.md + Math.round((card.viewHeight - height) / 2)
      text: "La carpeta está vacía"
      opacity: 0.6
    }

    GridView {
      id: grid
      visible: !card.listed
      x: card.inset
      y: header.y + header.height + Style.spacing.md
      width: card.columns * card.cellWidth
      height: card.viewHeight
      cellWidth: card.cellWidth
      cellHeight: card.cellHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      model: window.view === "grid" ? window.entries : []

      delegate: Place {
        id: cell

        required property var modelData

        width: card.cellWidth
        height: card.cellHeight

        Rectangle {
          anchors.fill: parent
          anchors.margins: Style.spacing.xxs
          radius: Style.space(8)
          color: Util.alpha(Commons.Color.accent, cell.lit ? 0.28 : 0)
        }

        FilePreview {
          id: cellPreview
          anchors.horizontalCenter: parent.horizontalCenter
          y: Style.spacing.md
          width: window.preview
          height: window.preview
          dock: window.dock
          entry: cell.modelData
        }

        Name {
          anchors.top: cellPreview.bottom
          anchors.topMargin: Style.spacing.sm
          x: Style.spacing.sm
          width: parent.width - x * 2
          horizontalAlignment: Text.AlignHCenter
          text: cell.modelData.name
          wrapMode: Text.Wrap
          maximumLineCount: 2
          font.pixelSize: Style.font.caption
        }
      }
    }

    ListView {
      id: list
      visible: card.listed
      x: card.inset
      y: grid.y
      width: parent.width - card.inset * 2
      height: card.viewHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      model: card.listed ? window.entries : []

      delegate: Place {
        id: line

        required property var modelData

        width: ListView.view.width
        height: card.rowHeight

        Rectangle {
          anchors.fill: parent
          radius: Style.space(6)
          color: Util.alpha(Commons.Color.accent, line.lit ? 0.28 : 0)
        }

        FilePreview {
          id: linePreview
          x: Style.spacing.sm
          anchors.verticalCenter: parent.verticalCenter
          width: card.rowIcon
          height: card.rowIcon
          dock: window.dock
          entry: line.modelData
        }

        Name {
          anchors.left: linePreview.right
          anchors.leftMargin: Style.spacing.lg
          anchors.right: mark.left
          anchors.rightMargin: Style.spacing.sm
          anchors.verticalCenter: parent.verticalCenter
          elide: Text.ElideMiddle
          text: line.modelData.name
        }

        Name {
          id: mark
          anchors.right: parent.right
          anchors.rightMargin: Style.spacing.md
          anchors.verticalCenter: parent.verticalCenter
          opacity: 0.6
          text: line.modelData.isDir ? "›" : ""
        }
      }
    }
  }
}
