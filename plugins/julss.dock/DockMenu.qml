import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The dock's menus, in a window of their own beside it that is there only while
// one is open: an app's, the apps button's and a folder's, and the choices each
// row opens next to it. What they act on, and which is open, is the dock
// window's to say.
PanelWindow {
  id: window

  property var host: null
  readonly property string position: host.position
  readonly property int gap: host.gap
  // Whether the submenu opens on the near side of the menu, for the rows'
  // marks to point that way.
  readonly property bool submenuBefore: submenu.x < menu.x
  // As wide as the widest choice any of the submenus holds, so the window does
  // not resize as one opens.
  readonly property int submenuRoom: Math.max(Style.space(140), Math.ceil(submenu.widestOf(false))) + Style.spacing.sm * 2 + Style.normalBorderWidth * 2
  // The middle of the slot it was opened on, along the dock. A slot stays put
  // while its menu is open.
  readonly property real along: {
    if (!host.menuSlot) return 0
    var center = host.menuSlot.mapToItem(host.contentItem, host.menuSlot.width / 2, host.menuSlot.height / 2)
    return host.vertical ? center.y : center.x
  }

  Binding { target: window.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
  Binding { target: window.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }

  color: "transparent"
  // The dock's own, for the compositor to treat both alike.
  WlrLayershell.namespace: "omarchy-dock"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0

  // Along the same edge as the dock, just inward of it.
  anchors {
    top: window.position !== "bottom"
    bottom: window.position !== "top"
    left: window.position !== "right"
    right: window.position !== "left"
  }
  margins {
    top: window.position === "top" ? host.gap + host.slotDepth : 0
    bottom: window.position === "bottom" ? host.gap + host.slotDepth : 0
    left: window.position === "left" ? host.gap + host.slotDepth : 0
    right: window.position === "right" ? host.gap + host.slotDepth : 0
  }
  implicitWidth: host.vertical ? menu.width + submenuRoom + gap * 2 : 0
  implicitHeight: host.vertical ? 0 : Style.spacing.popupRowHeight * 6 + Style.spacing.sm * 2 + Style.normalBorderWidth * 2 + gap * 2

  mask: Region {
    item: menu

    Region { item: submenu.visible ? submenu : null }
  }

  // Inward of the dock, centered on the slot.
  function popupX() {
    if (window.position === "left") return window.gap
    if (window.position === "right") return window.width - window.gap - menu.width
    return Math.max(window.gap, Math.min(window.width - menu.width - window.gap, window.along - menu.width / 2))
  }

  function popupY() {
    if (window.position === "top") return window.gap
    if (window.position === "bottom") return window.height - window.gap - menu.height
    return Math.max(window.gap, Math.min(window.height - menu.height - window.gap, window.along - menu.height / 2))
  }

  // A submenu sits beside the menu, away from the dock, with its first row
  // level with the row that opened it, as far as the room allows. It overlaps
  // the menu by a border, as macOS's do, so the two share one edge rather than
  // standing a sliver apart.
  function submenuX(popup) {
    var after = menu.x + menu.width - Style.normalBorderWidth
    var before = menu.x - popup.width + Style.normalBorderWidth
    if (window.position === "left") return after
    if (window.position === "right") return before
    if (Commons.I18n.rightToLeft) return before >= window.gap ? before : after
    return after + popup.width <= window.width - window.gap ? after : before
  }

  function submenuY(row, popup) {
    if (!row) return 0
    return Math.max(window.gap, Math.min(window.height - popup.height - window.gap, menu.y + menuColumn.y + row.y - popup.contentTopInset))
  }

  BorderSurface {
    id: menu

    readonly property var item: host.menuItem
    readonly property bool hasEntry: !!item && !!host.dock && !!host.dock.entryFor(item)
    readonly property bool running: !!item && item.windows.length > 0
    // julss: wide enough for its longest row.
    readonly property real widest: {
      var width = 0
      for (var i = 0; i < menuColumn.children.length; i++) {
        var choice = menuColumn.children[i]
        if (choice.visible && choice.contentWidth > width) width = choice.contentWidth
      }
      return width
    }

    visible: !!item || host.settingsMenu || host.folderMenu !== ""
    width: Math.max(Style.space(140), Math.ceil(widest)) + padding * 2
    height: menuColumn.implicitHeight + padding * 2
    x: window.popupX()
    y: window.popupY()
    radius: Style.cornerRadius
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)
    padding: Style.spacing.sm

    Column {
      id: menuColumn
      x: menu.contentLeftInset
      y: menu.contentTopInset
      width: menu.width - menu.contentLeftInset - menu.contentRightInset

      PopupMenuRow {
        id: positionRow
        visible: host.settingsMenu
        text: Commons.I18n.t("dock.position")
        submenu: true
        submenuBefore: window.submenuBefore
        highlighted: host.openSubmenu === "position"
        onHoveredChanged: if (hovered) host.openSubmenu = "position"
        onTriggered: host.openSubmenu = "position"
      }

      PopupMenuRow {
        id: layoutRow
        visible: host.settingsMenu
        text: Commons.I18n.t("dock.layout")
        submenu: true
        submenuBefore: window.submenuBefore
        highlighted: host.openSubmenu === "layout"
        onHoveredChanged: if (hovered) host.openSubmenu = "layout"
        onTriggered: host.openSubmenu = "layout"
      }

      PopupMenuRow {
        id: visibilityRow
        visible: host.settingsMenu
        text: Commons.I18n.t("dock.visibility")
        submenu: true
        submenuBefore: window.submenuBefore
        highlighted: host.openSubmenu === "visibility"
        onHoveredChanged: if (hovered) host.openSubmenu = "visibility"
        onTriggered: host.openSubmenu = "visibility"
      }

      PopupMenuRow {
        id: backgroundRow
        visible: host.settingsMenu
        text: Commons.I18n.t("dock.background")
        submenu: true
        submenuBefore: window.submenuBefore
        highlighted: host.openSubmenu === "background"
        onHoveredChanged: if (hovered) host.openSubmenu = "background"
        onTriggered: host.openSubmenu = "background"
      }

      PopupMenuRow {
        id: viewRow
        visible: host.folderMenu !== ""
        text: "Ver contenido como"
        submenu: true
        submenuBefore: window.submenuBefore
        highlighted: host.openSubmenu === "view"
        onHoveredChanged: if (hovered) host.openSubmenu = "view"
        onTriggered: host.openSubmenu = "view"
      }

      PopupMenuRow {
        id: displayRow
        visible: host.folderMenu !== ""
        text: "Mostrar como"
        submenu: true
        submenuBefore: window.submenuBefore
        highlighted: host.openSubmenu === "display"
        onHoveredChanged: if (hovered) host.openSubmenu = "display"
        onTriggered: host.openSubmenu = "display"
      }

      PopupMenuRow {
        id: sortRow
        visible: host.folderMenu !== ""
        text: "Ordenar por"
        submenu: true
        submenuBefore: window.submenuBefore
        highlighted: host.openSubmenu === "sort"
        onHoveredChanged: if (hovered) host.openSubmenu = "sort"
        onTriggered: host.openSubmenu = "sort"
      }

      PopupMenuRow {
        visible: host.folderMenu !== ""
        text: "Abrir carpeta"
        onHoveredChanged: if (hovered) host.openSubmenu = ""
        onTriggered: {
          host.dock.openPath(host.folderMenu)
          host.closeMenu()
        }
      }

      PopupMenuRow {
        visible: host.folderMenu !== ""
        text: Commons.I18n.t("dock.removeFromDock")
        onHoveredChanged: if (hovered) host.openSubmenu = ""
        onTriggered: {
          host.dock.removeFolder(host.folderMenu)
          host.closeMenu()
        }
      }

      PopupMenuRow {
        visible: host.folderMenu !== ""
        text: "Ajustes de las carpetas…"
        onHoveredChanged: if (hovered) host.openSubmenu = ""
        onTriggered: {
          host.closeMenu()
          host.dock.openSettings(host.screen, "folders")
        }
      }

      PopupMenuRow {
        visible: host.settingsMenu
        text: "Añadir carpeta…"
        onHoveredChanged: if (hovered) host.openSubmenu = ""
        onTriggered: {
          host.closeMenu()
          host.dock.chooseFolder()
        }
      }

      PopupMenuRow {
        text: "Ajustes del dock…"
        visible: host.settingsMenu
        onHoveredChanged: if (hovered) host.openSubmenu = ""
        onTriggered: {
          host.closeMenu()
          host.dock.openSettings(host.screen)
        }
      }

      PopupMenuRow {
        visible: menu.hasEntry && menu.running
        text: Commons.I18n.t("dock.newWindow")
        onTriggered: {
          host.dock.launch(menu.item)
          host.closeMenu()
        }
      }

      PopupMenuRow {
        visible: menu.hasEntry
        text: menu.item && menu.item.pinned ? Commons.I18n.t("dock.removeFromDock") : Commons.I18n.t("dock.keepInDock")
        onTriggered: {
          host.dock.setPinned(menu.item.key, !menu.item.pinned)
          host.closeMenu()
        }
      }

      PopupMenuRow {
        visible: menu.running
        text: Commons.I18n.t("dock.quit")
        onTriggered: {
          host.dock.quit(menu.item)
          host.closeMenu()
        }
      }
    }
  }

  BorderSurface {
    id: submenu

    // Wide enough for its longest choice with its tick, which a translation
    // can make longer than any in English: of the choices showing, or of every
    // submenu's.
    function widestOf(showing) {
      var width = 0
      for (var i = 0; i < submenuColumn.children.length; i++) {
        var choice = submenuColumn.children[i]
        if ((choice.visible || !showing) && choice.contentWidth > width) width = choice.contentWidth
      }
      return width
    }
    readonly property Item row: host.openSubmenu === "position" ? positionRow
      : host.openSubmenu === "layout" ? layoutRow
      : host.openSubmenu === "visibility" ? visibilityRow
      : host.openSubmenu === "background" ? backgroundRow
      : host.openSubmenu === "view" ? viewRow
      : host.openSubmenu === "display" ? displayRow
      : host.openSubmenu === "sort" ? sortRow
      : null

    visible: menu.visible && (host.settingsMenu || host.folderMenu !== "") && !!row
    width: Math.max(Style.space(140), Math.ceil(widestOf(true))) + padding * 2
    height: submenuColumn.implicitHeight + padding * 2
    x: window.submenuX(submenu)
    y: window.submenuY(row, submenu)
    radius: Style.cornerRadius
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)
    padding: Style.spacing.sm

    Column {
      id: submenuColumn
      x: submenu.contentLeftInset
      y: submenu.contentTopInset
      width: submenu.width - submenu.contentLeftInset - submenu.contentRightInset

      Repeater {
        model: [["top", Commons.I18n.t("dock.positionTop")], ["bottom", Commons.I18n.t("dock.positionBottom")], ["left", Commons.I18n.t("dock.positionLeft")], ["right", Commons.I18n.t("dock.positionRight")]]

        // Each row acts, then closes the menu: the actions read its item.
        delegate: PopupMenuRow {
          required property var modelData

          // The bar's edge is no place for the dock, so it isn't offered.
          visible: host.openSubmenu === "position" && modelData[0] !== host.barEdge
          text: modelData[1]
          checked: host.position === modelData[0]
          onTriggered: {
            if (modelData[0] !== host.position) host.moveTo(modelData[0])
            host.closeMenu()
          }
        }
      }

      Repeater {
        model: [["dwindle", Commons.I18n.t("dock.layoutTiling")], ["floating", Commons.I18n.t("dock.layoutFloating")], ["scrolling", Commons.I18n.t("dock.layoutScrolling")]]

        delegate: PopupMenuRow {
          required property var modelData

          visible: host.openSubmenu === "layout"
          text: modelData[1]
          // The layout of the workspace being looked at, which picking one
          // switches along with the default.
          checked: !!host.dock && (host.dock.modes[host.workspaceId] || "dwindle") === modelData[0]
          onTriggered: {
            host.setLayout(modelData[0])
            host.closeMenu()
          }
        }
      }

      // A folder's own choices: which one they are of, and its value and name.
      Repeater {
        model: {
          var choices = host.dock ? host.dock.folderChoices : ({})
          var rows = []
          for (var key in choices) choices[key].forEach(function(choice) { rows.push([key, choice[0], choice[1]]) })
          return rows
        }

        delegate: PopupMenuRow {
          required property var modelData

          visible: host.folderMenu !== "" && host.openSubmenu === modelData[0]
          text: modelData[2]
          checked: !!host.dock && host.folderMenu !== "" && host.dock.folderOption(host.folderMenu, modelData[0]) === modelData[1]
          onTriggered: {
            host.dock.setFolderOption(host.folderMenu, modelData[0], modelData[1])
            host.closeMenu()
          }
        }
      }

      Repeater {
        model: [["always", Commons.I18n.t("dock.visibilityAlways")], ["first-app", "Inteligente"], ["hidden", Commons.I18n.t("dock.visibilityHidden")]]

        delegate: PopupMenuRow {
          required property var modelData

          visible: host.openSubmenu === "visibility"
          text: modelData[1]
          checked: !!host.dock && host.dock.visibility === modelData[0]
          onTriggered: {
            Util.execDetached("omarchy-dock visibility " + modelData[0])
            host.closeMenu()
          }
        }
      }

      Repeater {
        model: [["auto", Commons.I18n.t("dock.backgroundAuto")], ["glassy", Commons.I18n.t("dock.backgroundGlassy")], ["none", Commons.I18n.t("dock.backgroundClear")]]

        delegate: PopupMenuRow {
          required property var modelData

          visible: host.openSubmenu === "background"
          text: modelData[1]
          checked: !!host.dock && host.dock.background === modelData[0]
          onTriggered: {
            Util.execDetached("omarchy-dock background " + modelData[0])
            host.closeMenu()
          }
        }
      }
    }
  }
}
