import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The dock's settings, laid out like macOS's: sizes as sliders, then where it
// is and when it shows, then switches. Every change shows on the dock at once.
// It takes the pointer only over its own card, so the dock can be tried out
// with the settings open; its close button and Escape put it away.
PanelWindow {
  id: window

  property var dock: null
  readonly property var look: dock ? dock.look : ({})
  // Which of its two pages it is on: the dock's, or that of its folders.
  readonly property string page: dock ? dock.settingsPage : "dock"

  color: "transparent"
  WlrLayershell.namespace: "omarchy-dock-settings"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0
  mask: Region { item: card }

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }

  onVisibleChanged: {
    if (!visible) return
    card.moved = Qt.point(0, 0)
    Qt.callLater(function() { keys.forceActiveFocus() })
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  // A group of settings, one under another with hairlines between.
  component Group: Rectangle {
    default property alias rows: groupColumn.data

    width: parent ? parent.width : 0
    height: groupColumn.implicitHeight + Style.spacing.sm * 2
    radius: Math.max(Style.cornerRadius, Style.space(8))
    color: Util.alpha(Commons.Color.popups.text, 0.05)
    border.width: 1
    border.color: Util.alpha(Commons.Color.popups.text, 0.1)

    Column {
      id: groupColumn
      x: Style.space(14)
      y: Style.spacing.sm
      width: parent.width - x * 2
    }
  }

  component Row_: Item {
    id: row

    property string title: ""
    property bool last: false
    default property alias controls: controlRow.data

    width: parent ? parent.width : 0
    height: Math.max(Style.space(36), controlRow.implicitHeight + Style.spacing.sm * 2)

    Label {
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: row.title
    }

    Row {
      id: controlRow
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.spacing.lg
    }

    Rectangle {
      visible: !row.last
      anchors.bottom: parent.bottom
      width: parent.width
      height: 1
      color: Util.alpha(Commons.Color.popups.text, 0.08)
    }
  }

  component SliderRow: Row_ {
    id: sliderRow

    property string key: ""
    property real from: 0
    property real to: 100
    property string unit: "%"
    property bool on: true

    PanelSlider {
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(190)
      enabled: sliderRow.on
      opacity: sliderRow.on ? 1 : 0.35
      minimum: sliderRow.from
      maximum: sliderRow.to
      integer: true
      step: 1
      trackColor: Util.alpha(Commons.Color.popups.text, 0.2)
      fillColor: Commons.Color.accent
      knobColor: Commons.Color.popups.text
      value: Number(window.look[sliderRow.key]) || 0
      onMoved: function(value) { window.dock.previewLook(sliderRow.key, Math.round(value)) }
      onReleased: function(value) { window.dock.saveLook(sliderRow.key, Math.round(value)) }
    }

    Label {
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(44)
      horizontalAlignment: Text.AlignRight
      opacity: sliderRow.on ? 0.7 : 0.3
      text: Math.round(Number(window.look[sliderRow.key]) || 0) + " " + sliderRow.unit
    }
  }

  // One of the ways folders can be shown, for all of them.
  component ChoiceRow: Row_ {
    id: choiceRow

    property string option: ""
    // Shorter names for those too long to sit side by side.
    property var names: ({})

    ButtonGroup {
      foreground: Commons.Color.popups.text
      spacing: Style.spacing.sm
      value: String(window.look[window.dock.folderLookKeys[choiceRow.option]] || "")
      options: window.dock.folderChoices[choiceRow.option].map(function(choice) { return { value: choice[0], label: choiceRow.names[choice[0]] || choice[1] } })
      onChanged: function(value) { window.dock.setAllFolders(choiceRow.option, value) }
    }
  }

  component SwitchRow: Row_ {
    id: switchRow

    property string key: ""

    ToggleSwitch {
      anchors.verticalCenter: parent.verticalCenter
      rounded: true
      cursorRing: false
      foreground: Commons.Color.popups.text
      checked: window.look[switchRow.key] === true
      onToggled: window.dock.saveLook(switchRow.key, !checked)
    }
  }

  BorderSurface {
    id: card

    property point moved: Qt.point(0, 0)

    width: Style.space(560)
    height: column.implicitHeight + Style.space(18) * 2
    x: Math.max(0, Math.min(window.width - width, Math.round((window.width - width) / 2) + moved.x))
    y: Math.max(0, Math.min(window.height - height, Math.round((window.height - height) * 0.3) + moved.y))
    radius: Math.max(Style.cornerRadius, Style.space(12))
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)

    Item {
      id: keys
      focus: true
      Keys.onEscapePressed: window.dock.settingsScreen = null
    }

    Column {
      id: column
      x: Style.space(18)
      y: Style.space(18)
      width: parent.width - x * 2
      spacing: Style.space(12)

      // Dragging the title moves the card, as a window's would.
      Item {
        width: parent.width
        height: Style.space(28)

        MouseArea {
          property point from
          anchors.fill: parent
          cursorShape: pressed ? Qt.ClosedHandCursor : Qt.ArrowCursor
          onPressed: function(event) {
            var at = mapToItem(null, event.x, event.y)
            from = Qt.point(at.x - card.moved.x, at.y - card.moved.y)
          }
          onPositionChanged: function(event) {
            var at = mapToItem(null, event.x, event.y)
            card.moved = Qt.point(at.x - from.x, at.y - from.y)
          }
        }

        Label {
          anchors.verticalCenter: parent.verticalCenter
          text: "Dock"
          font.pixelSize: Style.font.heading
          font.bold: true
        }

        ButtonGroup {
          anchors.centerIn: parent
          foreground: Commons.Color.popups.text
          value: window.page
          options: [{ value: "dock", label: "General" }, { value: "folders", label: "Carpetas" }]
          onChanged: function(value) { window.dock.settingsPage = value }
        }

        Button {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: "✕"
          foreground: Commons.Color.popups.text
          onClicked: window.dock.settingsScreen = null
        }
      }

      Group {
        visible: window.page === "dock"
        SliderRow { title: "Tamaño"; key: "iconSize"; from: 28; to: 72; unit: "px" }
        SwitchRow { title: "Ampliación"; key: "magnification" }
        SliderRow { title: "Cuánto amplía"; key: "magnificationSize"; from: 10; to: 100; on: window.look.magnification === true }
        SliderRow { title: "Redondez de las esquinas"; key: "cornerRadius" }
        SliderRow { title: "Opacidad del fondo"; key: "opacity"; last: true }
      }

      Group {
        visible: window.page === "dock"
        Row_ {
          title: "Posición"
          ButtonGroup {
            foreground: Commons.Color.popups.text
            value: window.dock ? window.dock.position : ""
            options: [{ value: "left", label: "Izquierda" }, { value: "bottom", label: "Abajo" }, { value: "right", label: "Derecha" }]
            onChanged: function(value) { Util.execDetached("omarchy-dock position " + Util.shellQuote(value)) }
          }
        }
        Row_ {
          title: "Mostrar"
          last: true
          ButtonGroup {
            foreground: Commons.Color.popups.text
            value: window.dock ? window.dock.visibility : ""
            options: [{ value: "always", label: "Siempre" }, { value: "first-app", label: "Inteligente" }, { value: "hidden", label: "Oculto" }]
            onChanged: function(value) { Util.execDetached("omarchy-dock visibility " + Util.shellQuote(value)) }
          }
        }
      }

      Group {
        visible: window.page === "dock"
        SwitchRow { title: "Animar las apps al abrirlas"; key: "bounce" }
        SwitchRow { title: "Indicador en las apps abiertas"; key: "indicators" }
        SwitchRow { title: "Nombre al pasar el ratón"; key: "names"; last: true }
      }

      Group {
        visible: window.page === "folders"
        ChoiceRow { title: "Ver como"; option: "view" }
        ChoiceRow { title: "En el dock"; option: "display" }
        ChoiceRow { title: "Ordenar por"; option: "sort"; names: ({ added: "Añadido", modified: "Modificado", created: "Creado" }) }
        SliderRow { title: "Tamaño de las vistas previas"; key: "previewSize"; from: 40; to: 112; unit: "px"; last: true }
      }

      Label {
        visible: window.page === "folders"
        width: parent.width
        wrapMode: Text.Wrap
        opacity: 0.6
        font.pixelSize: Style.font.caption
        text: "Vale para todas las carpetas. Para cambiar solo una, clic derecho sobre ella en el dock."
      }

      Group {
        visible: window.page === "folders"
        // Six at a time, and the rest by scrolling.
        ListView {
          width: parent.width
          height: Math.min(6, count) * Style.space(36)
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          model: window.dock ? window.dock.folders : []

          delegate: Row_ {
            id: folderRow
            required property string modelData
            width: ListView.view.width
            title: modelData.replace(Quickshell.env("HOME"), "~")

            Button {
              anchors.verticalCenter: parent.verticalCenter
              text: "✕"
              foreground: Commons.Color.popups.text
              onClicked: window.dock.removeFolder(folderRow.modelData)
            }
          }
        }
        Row_ {
          title: "Carpetas"
          last: true
          Button {
            text: "Añadir…"
            bordered: true
            foreground: Commons.Color.popups.text
            onClicked: window.dock.chooseFolder()
          }
        }
      }

      Button {
        anchors.right: parent.right
        text: window.page === "folders" ? "Restablecer las carpetas" : "Restablecer el aspecto"
        bordered: true
        foreground: Commons.Color.popups.text
        onClicked: window.dock.resetLook(window.page === "folders")
      }
    }
  }
}
