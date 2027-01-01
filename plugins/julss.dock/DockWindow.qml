import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DockModel.js" as DockModel

// One screen's dock. Mapped only while this screen is on a workspace that has
// one, so a session with the tiled dock turned off holds no live layer surface
// and dmabuf swapchain on its tiled workspaces. Under a fullscreen window it
// stays mapped and as it was, since the compositor keeps it out of sight:
// mapping it again would bring the dock in several frames late on the way
// back to a workspace that shows it.
PanelWindow {
  id: window
  visible: window.present
  // Right-to-left languages read this window mirrored.
  Binding { target: window.contentItem; property: "LayoutMirroring.enabled"; value: Commons.I18n.rightToLeft }
  Binding { target: window.contentItem; property: "LayoutMirroring.childrenInherit"; value: true }


  property var dock: null

  readonly property string position: dock ? dock.position : "bottom"
  readonly property bool vertical: dock ? dock.vertical : false
  readonly property var monitor: Hyprland.monitorFor(screen)
  readonly property var workspace: monitor ? monitor.activeWorkspace : null
  readonly property int workspaceId: workspace ? workspace.id : -1
  // The most fullscreen window on the workspace, as Hyprland counts it: 1 is
  // maximized, and 2 or 3 fullscreen.
  readonly property int fullscreenMode: currentFullscreenMode()

  function currentFullscreenMode() {
    var mode = 0
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var toplevel = toplevels[i]
      if (!toplevel.workspace || toplevel.workspace.id !== workspaceId) continue
      var ipc = toplevel.lastIpcObject
      mode = Math.max(mode, ipc && ipc.fullscreen ? ipc.fullscreen : 0)
    }
    return mode
  }

  // Whether a fullscreen window is over the dock, worked out afresh: asked in
  // the middle of a switch of workspace, the properties above may not have
  // caught up with it yet.
  function covered() {
    return currentFullscreenMode() >= 2
  }
  readonly property bool floating: !!dock && dock.isFloating(workspaceId)
  // Whether the workspace has a window on it. One minimized to the dock waits
  // on a workspace of its own, so it does not count.
  readonly property bool occupied: {
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      if (toplevels[i].workspace && toplevels[i].workspace.id === workspaceId) return true
    }
    return false
  }
  // An auto dock is glassy once its workspace has a window, and clear on
  // the wallpaper of an empty one.
  readonly property bool glassy: !!dock && (dock.background === "glassy" || (dock.background === "auto" && occupied))
  // julss: only floating workspaces get the dock; tiled and scrolling ones do not.
  readonly property bool present: !!dock && dock.visibility !== "off" && floating
  readonly property bool shown: present && fullscreenMode < 2
  // A hidden dock waits off screen until the pointer reaches its edge, and
  // stays while the pointer, a menu, or a drag still needs it. As it comes, the
  // dock stays out on an empty workspace, where it is the way to start
  // something, and hides once the workspace has a window. It can also be set to
  // stay out always or to hide always. A maximized window hides it either way,
  // so it can still be called up.
  readonly property bool autohide: !!dock && (dock.visibility === "hidden" || fullscreenMode === 1 || (dock.visibility === "first-app" && overlapped))
  // julss: "first-app" is the smart mode here: the dock hides only while a
  // window of its workspace reaches the place where it stands.
  readonly property bool overlapped: {
    if (!occupied || !monitor || !screen) return false
    var depth = gap + slotDepth
    var length = vertical ? body.height : body.width
    var reserved = monitor.lastIpcObject && monitor.lastIpcObject.reserved ? monitor.lastIpcObject.reserved : [0, 0, 0, 0]
    var w = vertical ? depth : length
    var h = vertical ? length : depth
    var x = monitor.x + (position === "left" ? reserved[0] : position === "right" ? screen.width - reserved[2] - w : (screen.width - w) / 2)
    var y = monitor.y + (position === "top" ? reserved[1] : position === "bottom" ? screen.height - reserved[3] - h : (screen.height - h) / 2)
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var ipc = toplevels[i].lastIpcObject
      if (!toplevels[i].workspace || toplevels[i].workspace.id !== workspaceId || !ipc || !ipc.at || !ipc.size) continue
      if (ipc.at[0] < x + w && ipc.at[0] + ipc.size[0] > x && ipc.at[1] < y + h && ipc.at[1] + ipc.size[1] > y) return true
    }
    return false
  }

  // The smart dock has to hear of windows moving, while it is on screen with
  // any; see watchPlaces.
  readonly property bool followsPlaces: shown && occupied && dock.visibility === "first-app"
  onFollowsPlacesChanged: if (dock) dock.watchPlaces()
  property bool revealed: false
  readonly property bool menuOpen: menuItem !== null || settingsMenu || folderMenu !== ""
  readonly property var folders: dock ? dock.folders : []
  // The folder whose menu is open.
  property string folderMenu: ""
  readonly property bool tucked: autohide && !(revealed || menuOpen || dragging || movingDock || holdOpen || insertIndex >= 0 || dock.settingsScreen || dock.stack || folderDrop.containsDrag)
  readonly property bool contentShown: shown && !tucked

  readonly property var look: dock ? dock.look : ({ iconSize: 42, magnification: true, magnificationSize: 60, cornerRadius: 65, opacity: 45, bounce: true, indicators: true, names: true })
  readonly property int gap: Style.spacing.md
  readonly property int iconSize: Math.round(look.iconSize * Style.fontScale)
  // Each slot includes the gap at the screen edge. These offsets keep the
  // icons and shelf inset when the extra space comes before them.
  readonly property int iconInset: Style.spacing.md
  readonly property int slotSize: iconSize + iconInset * 2
  // julss: room between the icons and the screen edge for the dots of running
  // apps, which makes the dock deeper than its slots are long.
  readonly property int foot: Style.spacing.xs
  readonly property int slotDepth: slotSize + foot
  readonly property int leftInset: position === "left" ? gap + foot : 0
  readonly property int topInset: position === "top" ? gap + foot : 0

  // julss: macOS's magnification. Icons grow as the pointer comes near and push
  // the rest outward by what they grow, so the icon under the pointer is always
  // the one whose slot it is in: the slots, and all the pointer handling that
  // reckons by them, never move.
  readonly property real magnifyBy: look.magnification ? look.magnificationSize / 100 : 0
  readonly property real magnifyReach: slotSize * 2.5
  property Item hoverSlot: null
  property real pointerAt: 0
  readonly property bool magnified: hoverSlot !== null && contentShown && !hoverStale && !dragging && !movingDock && !menuOpen && insertIndex < 0
  property real magnify: magnified ? 1 : 0
  Behavior on magnify { NumberAnimation { duration: Style.duration(window.magnified ? 140 : 180); easing.type: Easing.OutCubic } }
  // How far a magnified icon reaches inward past its slot, where it can still
  // be clicked.
  readonly property int overhang: magnified ? Math.max(0, Math.round(iconSize * magnifyBy) - iconInset) : 0

  function scaleAt(along) {
    var d = Math.abs(along - pointerAt)
    return d >= magnifyReach ? 1 : 1 + magnify * magnifyBy * (1 + Math.cos(Math.PI * d / magnifyReach)) / 2
  }

  // The same two for every slot in one go as the pointer moves, which costs a
  // fraction of each slot working them out.
  function magnifySlots() {
    var reach = magnifyReach, half = magnify * magnifyBy / 2, at = pointerAt
    var all = slots.children
    for (var i = 0; i < all.length; i++) {
      var slot = all[i]
      if (slot.magnification === undefined) continue
      var d = slot.along - at
      if (half === 0 || d <= -reach || d >= reach) {
        slot.push = half === 0 ? 0 : d < 0 ? -half * reach : half * reach
        slot.magnification = 1
      } else {
        var turn = Math.PI * d / reach
        slot.push = half * (d + reach / Math.PI * Math.sin(turn))
        slot.magnification = 1 + half * (1 + Math.cos(turn))
      }
    }
  }
  onPointerAtChanged: magnifySlots()
  onMagnifyChanged: magnifySlots()
  onMagnifyByChanged: magnifySlots()
  onMagnifyReachChanged: magnifySlots()

  // The growth between the pointer and a point, which is how far it is pushed.
  function pushAt(along) {
    var d = Math.max(-magnifyReach, Math.min(magnifyReach, along - pointerAt))
    return magnify * magnifyBy / 2 * (d + magnifyReach / Math.PI * Math.sin(Math.PI * d / magnifyReach))
  }

  // Where running apps that are not kept in the dock begin, for the divider
  // before them; -1 when there are none or they are mixed in among the others.
  readonly property int dividerIndex: {
    var items = dock ? dock.items : []
    var at = -1
    for (var i = 0; i < items.length; i++) {
      if (!items[i].pinned && at < 0) at = i
      else if (items[i].pinned && at >= 0) return -1
    }
    return at > 0 ? at : -1
  }
  // julss: room inward of the dock for what a magnified or bouncing icon and its
  // name take. The surface is no bigger than that, since all of it is drawn
  // and blurred each time anything moves, and never changes as the dock is
  // used: the compositor shows a few frames of it out of place when it does.
  // The menus have a window of their own.
  readonly property int hoverRoom: Math.round(iconSize * Math.max(0.45, magnifyBy)) + Style.spacing.lg * 2
    + (vertical ? Style.space(260) : Style.font.body * 2)
  // The size icons are drawn at, in device pixels: enough for the largest they
  // get, in few steps so that trying out sizes seldom loads them again.
  readonly property int iconPixels: {
    var needed = iconSize * (1 + magnifyBy) * Screen.devicePixelRatio
    var steps = [64, 96, 128, 192, 256, 384]
    for (var i = 0; i < steps.length; i++) if (steps[i] >= needed) return steps[i]
    return 512
  }

  // Icons pop away from the screen edge.
  readonly property int popOrigin: position === "top" ? Item.Top
    : position === "left" ? Item.Left
    : position === "right" ? Item.Right
    : Item.Bottom

  // The app being dragged along the dock, how far the pointer has taken it,
  // and the slot it would land in.
  property int dragIndex: -1
  property int dropIndex: -1
  property real dragOffset: 0
  readonly property bool dragging: dragIndex >= 0
  // Off while a drop resets the slots: they snap to where the reorder puts
  // them rather than sliding back from where they stepped aside. Set before
  // the drag state changes, so the slots never see the reset animated.
  property bool animateShifts: true
  // After a drop the slots have moved under a pointer that has not, so what
  // they think is hovered is stale until it moves again.
  property bool hoverStale: false
  property point dropPoint
  // Where an app dragged in from the app grid would land, or -1.
  property int insertIndex: -1
  // The apps button dragged toward another screen edge moves the dock there,
  // to any edge but the bar's.
  property bool movingDock: false
  // A dock that has just moved stays out a moment, auto-hide or not, so it is
  // seen to have arrived rather than vanishing as it lands.
  property bool holdOpen: false

  function holdOpenBriefly() {
    window.holdOpen = true
    holdTimer.restart()
  }

  // A move asked for here: by the drag or the Position menu. The saved
  // position lands a moment later, so the dock is held open from the request
  // and again from its arrival. A position that arrives unasked, as the saved
  // one does at startup, holds nothing open.
  property bool moveRequested: false

  function moveTo(edge) {
    window.moveRequested = true
    window.holdOpenBriefly()
    Util.execDetached("omarchy-dock position " + edge)
  }

  onPositionChanged: {
    if (!window.moveRequested) return
    window.moveRequested = false
    window.holdOpenBriefly()
  }

  Timer {
    id: holdTimer
    interval: 1000
    onTriggered: {
      window.holdOpen = false
      if (window.autohide) hideTimer.restart()
    }
  }

  // The edge the pointer is nearest while the dock is dragged, shown by the
  // outline that previews the move.
  function trackMove(point) {
    if (!window.dock) return
    window.dock.moveScreen = window.screen
    window.dock.moveLength = window.vertical ? body.height : body.width
    window.dock.moveThickness = window.slotDepth
    window.dock.moveEdge = DockModel.nearestEdge(point.x, point.y, window.screen.width, window.screen.height, window.barEdge)
  }

  function endMove() {
    window.movingDock = false
    if (!window.dock) return
    window.dock.moveEdge = ""
    window.dock.moveScreen = null
  }
  // The bar's edge, which the dock keeps off. A hidden bar holds none.
  readonly property string barEdge: dock && dock.shell && dock.shell.bar && !dock.shell.bar.barHidden ? String(dock.shell.bar.position || "top") : ""

  // Where this window sits on its screen, which a point from the app grid's
  // fullscreen surface is given in: against its edge, clear of the space
  // other surfaces such as the bar reserve. Hyprland lists that space as
  // left, top, right, bottom.
  function origin() {
    var reserved = monitor && monitor.lastIpcObject && monitor.lastIpcObject.reserved ? monitor.lastIpcObject.reserved : [0, 0, 0, 0]
    var left = reserved[0] || 0, top = reserved[1] || 0, right = reserved[2] || 0, bottom = reserved[3] || 0
    var x = window.position === "right" ? screen.width - right - window.width : left
    var y = window.position === "bottom" ? screen.height - bottom - window.height : top
    return Qt.point(x, y)
  }

  // An app from the app grid lands where the pointer is, once it is over the
  // dock or close to it on the inward side.
  function moveExternalDrag(screenX, screenY) {
    var at = window.origin()
    var point = Qt.point(screenX - at.x - body.x, screenY - at.y - body.y)
    var reach = window.slotSize
    var along = window.vertical ? point.y : point.x
    var across = window.vertical ? point.x : point.y
    var length = window.vertical ? body.height : body.width
    var depth = window.vertical ? body.width : body.height
    var near = along >= -window.slotSize && along <= length + window.slotSize && across >= -reach && across <= depth + reach
    if (window.shown && window.autohide && near) window.revealed = true
    window.insertIndex = window.shown && near ? window.slotIndexAt(point) : -1
  }

  function dropExternalDrag(screenX, screenY, key) {
    window.moveExternalDrag(screenX, screenY)
    window.settleShifts()
    if (window.insertIndex >= 0 && key && window.dock) window.dock.pinAt(key, window.insertIndex)
    window.endExternalDrag()
  }

  function endExternalDrag() {
    window.insertIndex = -1
    if (window.autohide) hideTimer.restart()
  }

  // The slot a point along the dock falls before, counting from the first app,
  // which comes after the apps button.
  function slotIndexAt(point) {
    var along = window.vertical ? point.y : point.x
    var first = window.slotSize
    var count = window.dock ? window.dock.itemModel.count : 0
    return Math.max(0, Math.min(count, Math.round((along - first) / window.slotSize)))
  }
  property var menuItem: null
  property Item menuSlot: null
  // The apps button's menu: where the dock sits, the layout, and when the dock
  // is out. Each opens its choices in a submenu beside it, on hover as a menu
  // bar's do, or on a click.
  property bool settingsMenu: false
  property string openSubmenu: ""

  onWorkspaceIdChanged: if (dock) dock.readMode(workspaceId)
  onShownChanged: {
    if (shown) return
    closeMenu()
    endMove()
    window.revealed = false
  }
  Component.onCompleted: if (dock) dock.readMode(workspaceId)

  function openFolderMenu(path, slot) {
    window.menuItem = null
    window.settingsMenu = false
    window.openSubmenu = ""
    window.folderMenu = path
    window.menuSlot = slot
  }

  // Opens a folder as a click on it does, or closes it.
  function openStackAt(path) {
    if (window.dock.stack) {
      window.dock.stack = null
      return
    }
    var index = window.folders.indexOf(path)
    var slot = index < 0 ? null : folderRepeater.itemAt(index)
    if (slot) window.openStack(path, slot)
  }

  function openStack(path, slot) {
    window.closeMenu()
    var at = window.origin()
    window.dock.stack = {
      path: path,
      screen: window.screen,
      edge: window.position,
      along: window.vertical ? at.y + body.y + slot.along : at.x + body.x + slot.along,
      depth: window.gap + window.slotDepth + (window.position === "top" ? at.y : window.position === "left" ? at.x : 0)
    }
  }

  function openMenu(item, slot) {
    window.settingsMenu = false
    window.folderMenu = ""
    window.menuItem = item
    window.menuSlot = slot
  }

  function openSettingsMenu(slot) {
    window.menuItem = null
    window.folderMenu = ""
    window.openSubmenu = ""
    window.settingsMenu = true
    window.menuSlot = slot
  }

  // The layout picked here goes to the workspace the dock is on and becomes
  // the default every workspace uses, as under Appearance > Workspace Layout.
  // Other workspaces with windows on them keep the layout they have. The
  // layout commands act on the focused workspace, so a choice on another
  // screen's dock focuses that screen first. The default is saved only when
  // it changes, as saving it reloads Hyprland, and not at all for a workspace
  // that cannot take a layout, such as a named one.
  function setLayout(mode) {
    var command = "omarchy-hyprland-workspace-layout-toggle " + mode
      + " && if [[ $(omarchy-hyprland-workspace-layout-default) != \"" + mode + "\" ]]; then omarchy-hyprland-workspace-layout-default " + mode + "; fi"
    if (window.monitor && !window.monitor.focused)
      command = "hyprctl dispatch " + Util.shellQuote("hl.dsp.focus({ monitor = \"" + window.monitor.name + "\" })") + " >/dev/null && { " + command + "; }"
    Util.execDetached(command)
  }

  function settleShifts() {
    window.animateShifts = false
    Qt.callLater(function() { window.animateShifts = true })
  }

  function endDrag() {
    window.settleShifts()
    window.hoverStale = true
    window.dragIndex = -1
    window.dropIndex = -1
    window.dragOffset = 0
  }

  function closeMenu() {
    window.menuItem = null
    window.folderMenu = ""
    window.settingsMenu = false
    window.openSubmenu = ""
    window.menuSlot = null
    if (window.autohide) hideTimer.restart()
  }

  color: "transparent"
  WlrLayershell.namespace: "omarchy-dock"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  // Kept clear of the bar's reserved edge, without reserving one of its own:
  // floating windows go where they are put.
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0

  anchors {
    top: window.position !== "bottom"
    bottom: window.position !== "top"
    left: window.position !== "right"
    right: window.position !== "left"
  }

  implicitWidth: window.vertical ? window.gap + window.slotDepth + window.hoverRoom : 0
  implicitHeight: window.vertical ? 0 : window.gap + window.slotDepth + window.hoverRoom

  mask: Region {
    item: window.contentShown ? body : null

    Region { item: window.shown && window.autohide ? edgeTrigger : null }
    Region { item: window.overhang > 0 ? overhangArea : null }
  }

  onAutohideChanged: window.revealed = false

  Timer {
    id: hideTimer
    // Long enough to cross a gap between the edge and the icons, no longer.
    interval: 150
    onTriggered: {
      if (!bodyHover.hovered && !window.hoverSlot && !edgeHover.hovered && !window.menuOpen && !window.dragging && !window.movingDock && !window.holdOpen) window.revealed = false
    }
  }

  // The zone that brings an auto-hidden dock back and keeps it out. Tucked, it
  // is a strip along the screen edge, running past both ends of the dock so a
  // pointer aimed at the last icon still lands in it. Out, it reaches around
  // the dock by half its depth, so a pointer straying just off the icons does
  // not send the dock away.
  Item {
    id: edgeTrigger

    readonly property int margin: Math.round((window.slotDepth + window.gap) / 2)
    readonly property int depth: window.tucked ? (window.gap + Style.spacing.xxs) * 2 : window.gap + window.slotDepth + margin
    readonly property int length: (window.vertical ? body.height : body.width) + margin * 2

    x: window.position === "left" ? 0 : window.position === "right" ? window.width - depth : body.x - margin
    y: window.position === "top" ? 0 : window.position === "bottom" ? window.height - depth : body.y - margin
    width: window.vertical ? depth : length
    height: window.vertical ? length : depth

    // A folder dropped on the dock is kept in it.
    DropArea {
      id: folderDrop
      anchors.fill: parent
      keys: ["text/uri-list"]
      onEntered: function(drag) { if (!drag.hasUrls) drag.accepted = false }
      onContainsDragChanged: if (!containsDrag && window.autohide) hideTimer.restart()
      onDropped: function(drop) {
        var paths = []
        for (var i = 0; i < drop.urls.length; i++) {
          var url = String(drop.urls[i])
          if (url.indexOf("file://") === 0) paths.push(decodeURIComponent(url.slice(7)))
        }
        drop.accept(Qt.CopyAction)
        window.dock.addFolders(paths)
      }
    }

    HoverHandler {
      id: edgeHover
      onHoveredChanged: {
        if (hovered) window.revealed = true
        else hideTimer.restart()
      }
    }
  }

  LazyLoader {
    id: menuLoader
    active: window.menuOpen && window.contentShown

    DockMenu {
      screen: window.screen
      host: window
    }
  }

  HyprlandFocusGrab {
    active: window.menuOpen
    windows: menuLoader.item ? [window, menuLoader.item] : [window]
    onCleared: window.closeMenu()
  }

  // A glassy dock stands its icons on a see-through shelf of the theme's
  // background, which Hyprland blurs behind (the dock-glassy toggle, as for a
  // glassy bar); a clear one leaves them bare on whatever is under them. An
  // auto dock goes by its workspace having a window and not by what the
  // dock is over: any choice made by that was wrong on some window.
  //
  // The shelf belongs to the dock, and slides and dims with it. It wraps the
  // icons and not the slots the icons sit in, so it is slim and stands clear
  // of the screen edge, with more room past the ends than across: equal
  // room looks tighter at the ends, where the icons' own shapes fall away.
  // Along a side it is as wide as the slots: icons are as wide as they get
  // more often than as tall, and a slim shelf pinches them.
  Rectangle {
    readonly property int past: Style.spacing.sm

    id: shelf

    // The window that makes an auto dock glassy can also send the dock
    // off, and the shelf would flash onto it as it left. A dock on its way out
    // stays as it was, and has the shelf the next time it comes. Asked once
    // everything the window changes has settled, in whichever order the
    // bindings update.
    property bool on: false
    readonly property bool leaving: window.tucked && body.tuck < body.tuckTarget

    function place() {
      if (!(window.glassy && leaving)) on = window.glassy
    }

    onLeavingChanged: place()
    Component.onCompleted: place()

    Connections {
      target: window
      function onGlassyChanged() { Qt.callLater(shelf.place) }
    }

    visible: on && window.present && body.tuck < window.slotDepth + window.gap
    opacity: body.opacity
    // julss: a macOS shelf: rounder, as deep as the slots, with a hairline
    // edge, and as long as the magnified icons need.
    color: Util.alpha(Commons.Color.background, window.look.opacity / 100)
    radius: Math.round(window.slotDepth / 2 * window.look.cornerRadius / 100)
    border.width: 1
    border.color: folderDrop.containsDrag ? Commons.Color.accent : Util.alpha(Commons.Color.foreground, 0.22)
    readonly property real length: window.vertical ? body.height : body.width
    readonly property real start: window.pushAt(0) - past
    readonly property real extent: length + window.pushAt(length) - window.pushAt(0) + past * 2
    x: window.vertical ? body.x + (window.position === "left" ? window.gap : 0) : body.x + start
    y: window.vertical ? body.y + start : body.y + (window.position === "top" ? window.gap : 0)
    width: window.vertical ? window.slotDepth : extent
    height: window.vertical ? extent : window.slotDepth
  }

  // Where magnified icons reach past the dock, which takes the pointer too.
  Item {
    id: overhangArea
    x: body.x - (window.position === "right" ? window.overhang : 0)
    y: body.y - (window.position === "bottom" ? window.overhang : 0)
    width: body.width + (window.vertical ? window.overhang : 0)
    height: body.height + (window.vertical ? 0 : window.overhang)
  }

  // A hairline between two slots, before the one at this place along the dock.
  component Divider: Rectangle {
    property int before: 0
    readonly property real at: before * window.slotSize
    readonly property int length: Math.round(window.iconSize * 0.8)
    readonly property int inward: window.iconInset + Math.round((window.iconSize - length) / 2)

    opacity: body.opacity
    color: Util.alpha(Commons.Color.foreground, 0.3)
    x: window.vertical ? body.x + window.leftInset + inward : Math.round(body.x + at + window.pushAt(at))
    y: window.vertical ? Math.round(body.y + at + window.pushAt(at)) : body.y + window.topInset + inward
    width: window.vertical ? length : 1
    height: window.vertical ? 1 : length
  }

  readonly property bool dividersShown: contentShown && !dragging && insertIndex < 0

  Divider {
    visible: window.dividerIndex > 0 && window.dividersShown
    before: window.dividerIndex + 1
  }

  Divider {
    visible: window.folders.length > 0 && window.dividersShown
    before: appRepeater.count + 1
  }

  // The hovered app's name, over its icon.
  Rectangle {
    id: nameTag

    readonly property Item slot: window.hoverSlot
    readonly property real at: slot ? slot.along + window.pushAt(slot.along) : 0
    // From the dock's inward edge to past the top of the icon as it is now.
    readonly property real clear: (slot ? window.iconSize * (window.scaleAt(slot.along) - 1) : 0) - window.iconInset + Style.spacing.lg

    visible: window.look.names && window.magnified && !!slot && slot.label !== ""
    opacity: window.magnify
    width: nameText.implicitWidth + Style.spacing.lg * 2
    height: nameText.implicitHeight + Style.spacing.sm * 2
    radius: Math.round(height * 0.3)
    color: Util.alpha(Commons.Color.background, 0.9)
    border.width: 1
    border.color: Util.alpha(Commons.Color.foreground, 0.22)
    x: window.position === "left" ? body.x + body.width + clear
      : window.position === "right" ? body.x - clear - width
      : Math.round(Math.max(window.gap, Math.min(window.width - width - window.gap, body.x + at - width / 2)))
    y: window.position === "top" ? body.y + body.height + clear
      : window.position === "bottom" ? body.y - clear - height
      : Math.round(body.y + at - height / 2)

    Text {
      id: nameText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: nameTag.slot ? nameTag.slot.label : ""
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
  }

  Item {
    id: body

    // Dimmed while the dock is being dragged to another edge.
    opacity: window.movingDock ? 0.45 : 1
    Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

    // The strip keeps its order in every language, like the bar: drags and
    // drops reckon slots along x from the first app. Only the menu mirrors.
    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    width: slots.implicitWidth
    height: slots.implicitHeight
    // How far the dock is tucked past its edge. Auto-hide slides it, but only
    // on the workspace it was already out on: a dock that was not shown, or
    // one arriving with a switch of workspace, is where it belongs at once.
    // Switching happens all day, and a dock sliding off as the windows come
    // in says nothing about where either went.
    readonly property real tuckTarget: window.tucked ? window.slotDepth + window.gap : 0
    property real tuck: 0
    // The workspace the dock has been placed on. It follows a switch only
    // once everything the switch changes has settled, so whatever comes of
    // the switch finds the two apart, in whichever order the bindings update.
    property int tuckWorkspace: -1

    // Under a fullscreen window the dock is out of sight and stays where it
    // was on the workspace before. The compositor brings a layer it hid back
    // as last drawn, some frames before the shell can draw it again, and the
    // workspace gone back to is most often the one just left: tucked here, the
    // wallpaper would stand without its dock for those frames.
    function placeTuck() {
      if (window.covered()) return
      tuckMotion.stop()
      if (window.present && tuckWorkspace === window.workspaceId) {
        tuckMotion.to = tuckTarget
        tuckMotion.start()
      } else {
        tuck = tuckTarget
      }
    }

    function catchUpTuck() {
      if (window.covered()) return
      tuckMotion.stop()
      tuck = tuckTarget
    }

    function settleWorkspace() {
      tuckWorkspace = window.workspaceId
    }

    onTuckTargetChanged: placeTuck()
    Component.onCompleted: {
      settleWorkspace()
      tuck = tuckTarget
    }

    Connections {
      target: window
      function onWorkspaceIdChanged() { Qt.callLater(body.settleWorkspace) }
      function onShownChanged() { body.catchUpTuck() }
    }

    // Tucking away is quicker than coming back, though not so quick that the
    // dock seems to vanish rather than slide off. A gentler curve than
    // Style.easeOut, which crosses the short slide in a frame or two.
    NumberAnimation {
      id: tuckMotion
      target: body
      property: "tuck"
      duration: Style.duration(tuckMotion.to > 0 ? 156 : 180)
      easing.type: Easing.OutCubic
    }

    x: window.position === "left" ? -tuck
      : window.position === "right" ? window.width - width + tuck
      : Math.round((window.width - width) / 2)
    y: window.position === "top" ? -tuck
      : window.position === "bottom" ? window.height - height + tuck
      : Math.round((window.height - height) / 2)

    HoverHandler {
      id: bodyHover
      onHoveredChanged: if (!hovered && window.autohide) hideTimer.restart()
      // Only a real move clears it: the release itself reports the pointer too.
      onPointChanged: {
        if (!window.hoverStale || window.dragging) return
        var at = point.position
        if (Math.hypot(at.x - window.dropPoint.x, at.y - window.dropPoint.y) > Style.space(4)) window.hoverStale = false
      }
    }

    Grid {
      id: slots
      anchors.centerIn: parent
      columns: window.vertical ? 1 : appRepeater.count + 1 + window.folders.length

      AppsSlot {}

      Repeater {
        id: appRepeater
        model: window.dock ? window.dock.itemModel : null

        delegate: AppSlot {}
      }

      Repeater {
        id: folderRepeater
        model: window.folders

        delegate: FolderSlot {}
      }
    }
  }

  component Slot: Item {
    id: slot

    // Only the dragged icon is lifted while a drag is on; none of the others
    // pop as it passes over them.
    property bool hovered: mouse.containsMouse && !window.hoverStale && !window.dragging
    property bool pressed: mouse.pressed
    property alias mouse: mouse
    property string label: ""
    // Its middle, along the dock.
    readonly property real along: window.vertical ? y + height / 2 : x + width / 2
    // Set by the window for all the slots at once; see magnifySlots.
    property real push: 0
    property real magnification: 1
    onAlongChanged: window.magnifySlots()

    Component.onDestruction: if (window.hoverSlot === slot) window.hoverSlot = null

    width: window.vertical ? window.slotDepth + window.gap : window.slotSize
    height: window.vertical ? window.slotSize : window.slotDepth + window.gap

    MouseArea {
      id: mouse
      anchors.fill: parent
      anchors.topMargin: window.position === "bottom" ? -window.overhang : 0
      anchors.bottomMargin: window.position === "top" ? -window.overhang : 0
      anchors.leftMargin: window.position === "right" ? -window.overhang : 0
      anchors.rightMargin: window.position === "left" ? -window.overhang : 0

      function follow() {
        var at = mouse.mapToItem(body, mouse.mouseX, mouse.mouseY)
        window.pointerAt = window.vertical ? at.y : at.x
      }

      onPositionChanged: if (containsMouse) follow()
      onContainsMouseChanged: {
        if (containsMouse) {
          follow()
          window.hoverSlot = slot
        } else if (window.hoverSlot === slot) {
          window.hoverSlot = null
          if (window.autohide) hideTimer.restart()
        }
      }
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    }
  }

  component AppsSlot: Slot {
    id: appsSlot

    label: "Aplicaciones"

    property real displayedShift: window.insertIndex >= 0 ? -window.slotSize / 2 : 0
    property point pressPoint
    property bool dragged: false

    mouse.cursorShape: window.movingDock ? Qt.ClosedHandCursor : Qt.PointingHandCursor
    onHoveredChanged: if (hovered && window.dock) window.dock.prepareApps()

    // Where the pointer is on the screen, which the dock's edge is chosen by.
    function screenPoint(event) {
      var at = window.origin()
      var point = appsSlot.mouse.mapToItem(window.contentItem, event.x, event.y)
      return Qt.point(at.x + point.x, at.y + point.y)
    }

    // Only the left button drags; another pressed meanwhile is no part of it.
    // A drag dropped away from the button is followed by no click to clear
    // its mark, so any press outside a drag starts clean.
    mouse.onPressed: function(event) {
      if (!window.movingDock) appsSlot.dragged = false
      if (event.button === Qt.LeftButton) appsSlot.pressPoint = Qt.point(event.x, event.y)
    }

    // Past a short way from where it was pressed, the press is a move of the
    // whole dock rather than a click. From then on the dock dims and an
    // outline shows the edge it would land on.
    mouse.onPositionChanged: function(event) {
      if (!(appsSlot.mouse.pressedButtons & Qt.LeftButton)) return
      if (!window.movingDock) {
        if (Math.hypot(event.x - appsSlot.pressPoint.x, event.y - appsSlot.pressPoint.y) < Style.space(6)) return
        window.closeMenu()
        appsSlot.dragged = true
        window.movingDock = true
      }
      window.trackMove(appsSlot.screenPoint(event))
    }

    mouse.onReleased: function(event) {
      if (!window.movingDock || event.button !== Qt.LeftButton) return
      window.trackMove(appsSlot.screenPoint(event))
      var edge = window.dock ? window.dock.moveEdge : ""
      window.endMove()
      if (edge && edge !== window.position) window.moveTo(edge)
      else if (window.autohide) hideTimer.restart()
    }

    mouse.onCanceled: {
      window.endMove()
      if (window.autohide) hideTimer.restart()
    }

    Behavior on displayedShift {
      enabled: window.animateShifts
      NumberAnimation { duration: Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    transform: Translate {
      x: window.vertical ? 0 : appsSlot.displayedShift + appsSlot.push
      y: window.vertical ? appsSlot.displayedShift + appsSlot.push : 0
    }

    mouse.onClicked: function(event) {
      // A drag ends in a release over the button, which is not a click on it.
      if (appsSlot.dragged) {
        appsSlot.dragged = false
        return
      }
      if (event.button === Qt.RightButton) {
        window.openSettingsMenu(appsSlot)
        return
      }
      window.closeMenu()
      if (window.dock) window.dock.openApps()
    }

    // A grid of app squares reads as "all apps" in any icon theme. Drawn
    // rather than taken from a font, so its edges stay crisp on the
    // transparent dock and it fills its slot like the app icons beside it.
    Item {
      x: window.leftInset + window.iconInset
      y: window.topInset + window.iconInset
      width: window.iconSize
      height: window.iconSize
      scale: appsSlot.magnification
      transformOrigin: window.popOrigin

      Grid {
        // Snapped to device pixels, so a scaled display can use its half steps.
        readonly property real square: Math.round(window.iconSize * 0.185 * Screen.devicePixelRatio) / Screen.devicePixelRatio
        // A theme change fades it with the bar's palette.
        property color tint: Commons.Color.bar.text

        Behavior on tint { ColorAnimation { duration: Style.duration(250); easing.type: Easing.OutCubic } }

        anchors.centerIn: parent
        columns: 3
        spacing: Math.round(window.iconSize * 0.09)

        Repeater {
          model: 9

          delegate: Rectangle {
            width: parent.square
            height: parent.square
            radius: Math.max(1, Math.round(parent.square * 0.2))
            color: parent.tint
          }
        }
      }
    }
  }

  component AppSlot: Slot {
    id: appSlot

    required property int index
    required property string key
    readonly property var modelData: window.dock ? window.dock.itemFor(key) : null
    readonly property bool launching: !!window.dock && window.dock.isLaunching(key)
    readonly property bool lifted: window.dragIndex === index
    property point pressPoint
    property bool dragged: false
    property real bounce: 0

    readonly property var entry: window.dock && modelData ? window.dock.entryFor(modelData) : null
    label: entry ? entry.name : key

    // Slots between where the dragged app was and where it would land step
    // aside to make room; the dragged one follows the pointer.
    readonly property real shift: window.insertIndex >= 0 ? (index >= window.insertIndex ? 1 : -1) * window.slotSize / 2
      : !window.dragging ? 0
      : lifted ? window.dragOffset
      : (window.dragIndex < index && index <= window.dropIndex) ? -window.slotSize
      : (window.dropIndex <= index && index < window.dragIndex) ? window.slotSize
      : 0
    property real displayedShift: shift

    // Only while dragging: once the drop reorders the slots, they are already
    // where they were shown.
    Behavior on displayedShift {
      enabled: window.animateShifts && ((window.dragging && !appSlot.lifted) || window.insertIndex >= 0)
      NumberAnimation { duration: Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    z: lifted ? 1 : 0

    // The slot, and the pointer handling in it, stays where it is; only the
    // icon moves. Reading the pointer through a slot that moves with it would
    // feed each move back into the next.
    function bodyPoint(event) {
      return appSlot.mouse.mapToItem(body, event.x, event.y)
    }

    mouse.onPressed: function(event) {
      appSlot.dragged = false
      if (event.button === Qt.LeftButton) appSlot.pressPoint = appSlot.bodyPoint(event)
    }

    mouse.onPositionChanged: function(event) {
      if (!(appSlot.mouse.pressedButtons & Qt.LeftButton)) return
      var point = appSlot.bodyPoint(event)
      var delta = window.vertical ? point.y - appSlot.pressPoint.y : point.x - appSlot.pressPoint.x
      // A press that wanders is a drag in the making, not a click.
      if (Math.hypot(point.x - appSlot.pressPoint.x, point.y - appSlot.pressPoint.y) > Style.space(4)) appSlot.dragged = true
      if (!window.dragging) {
        if (Math.abs(delta) < Style.space(6)) return
        window.closeMenu()
        // The landing slot first: with the dragged slot set and no landing
        // slot yet, every slot before it would count as in between and step
        // aside for a moment.
        window.dropIndex = appSlot.index
        window.dragIndex = appSlot.index
      }
      if (!appSlot.lifted) return
      window.dragOffset = delta
      window.dropIndex = DockModel.dropIndex(appSlot.index, delta, window.slotSize, appRepeater.count)
    }

    mouse.onReleased: function(event) {
      if (!appSlot.lifted) return
      window.dropPoint = appSlot.mouse.mapToItem(body, event.x, event.y)
      var from = window.dragIndex
      var to = window.dropIndex
      appSlot.dragged = true
      window.endDrag()
      window.dock.moveItem(from, to)
    }

    mouse.onCanceled: if (appSlot.lifted) window.endDrag()

    mouse.onClicked: function(event) {
      // A drag ends in a release over the app, which is not a click on it.
      if (appSlot.dragged) {
        appSlot.dragged = false
        return
      }
      if (event.button === Qt.RightButton) {
        window.openMenu(appSlot.modelData, appSlot)
        return
      }
      window.closeMenu()
      if (event.button === Qt.MiddleButton) window.dock.launch(appSlot.modelData)
      else window.dock.activate(appSlot.modelData)
    }

    // Apps are drawn in full, running or not, and one that is starting bounces.
    AppIcon {
      x: window.leftInset + window.iconInset
      y: window.topInset + window.iconInset
      width: window.iconSize
      height: window.iconSize
      source: window.dock && appSlot.modelData ? window.dock.iconFor(appSlot.modelData) : ""
      transform: Translate {
        x: window.vertical ? (window.position === "left" ? appSlot.bounce : -appSlot.bounce) : appSlot.displayedShift + appSlot.push
        y: window.vertical ? appSlot.displayedShift + appSlot.push : window.position === "top" ? appSlot.bounce : -appSlot.bounce
      }
      scale: appSlot.lifted ? 1.15 : appSlot.magnification
      transformOrigin: window.popOrigin

      // Magnification follows the pointer by itself.
      Behavior on scale {
        enabled: window.dragging
        NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
      }
    }

    // A running app's dot, in the strip by the screen edge.
    Rectangle {
      readonly property int across: window.iconInset + window.iconSize + Math.round((window.iconInset + window.foot - height) / 2)

      visible: window.look.indicators && !!appSlot.modelData && appSlot.modelData.windows.length > 0
      width: Style.spacing.sm
      height: width
      radius: width / 2
      color: Util.alpha(Commons.Color.foreground, 0.85)
      x: window.position === "left" ? window.gap + window.slotDepth - across - width
        : window.position === "right" ? across
        : Math.round((appSlot.width - width) / 2) + appSlot.displayedShift + appSlot.push
      y: window.position === "top" ? window.gap + window.slotDepth - across - height
        : window.position === "bottom" ? across
        : Math.round((appSlot.height - height) / 2) + appSlot.displayedShift + appSlot.push
    }

    // With animations off it holds still rather than spinning through
    // zero-length steps.
    SequentialAnimation {
      running: appSlot.launching && window.look.bounce && !Style.reduceMotion
      loops: Animation.Infinite
      onRunningChanged: if (!running) appSlot.bounce = 0

      NumberAnimation { target: appSlot; property: "bounce"; from: 0; to: window.iconSize * 0.45; duration: Style.duration(300); easing.type: Easing.OutQuad }
      NumberAnimation { target: appSlot; property: "bounce"; to: 0; duration: Style.duration(300); easing.type: Easing.InQuad }
    }
  }

  // julss: a folder kept in the dock. A click opens what it holds, a middle
  // click the folder itself.
  component FolderSlot: Slot {
    id: folderSlot

    required property string modelData
    // Aside with the last app while one from the app grid is about to land.
    property real displayedShift: window.insertIndex >= 0 ? window.slotSize / 2 : 0

    label: window.dock ? window.dock.folderName(modelData) : ""
    readonly property bool stacked: !!window.dock && window.dock.folderOption(modelData, "display") === "stack"

    Behavior on displayedShift {
      enabled: window.animateShifts
      NumberAnimation { duration: Style.duration(150); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    mouse.onClicked: function(event) {
      if (event.button === Qt.RightButton) {
        window.openFolderMenu(folderSlot.modelData, folderSlot)
      } else if (event.button === Qt.MiddleButton) {
        window.closeMenu()
        window.dock.openPath(folderSlot.modelData)
      } else {
        window.openStack(folderSlot.modelData, folderSlot)
      }
    }

    AppIcon {
      x: window.leftInset + window.iconInset
      y: window.topInset + window.iconInset
      width: window.iconSize
      height: window.iconSize
      visible: !pile.visible
      source: window.dock ? window.dock.folderIcon(folderSlot.modelData) : ""
      transform: Translate {
        x: window.vertical ? 0 : folderSlot.displayedShift + folderSlot.push
        y: window.vertical ? folderSlot.displayedShift + folderSlot.push : 0
      }
      scale: folderSlot.magnification
      transformOrigin: window.popOrigin
    }

    FolderContents {
      id: contents
      path: folderSlot.stacked ? folderSlot.modelData : ""
      sort: window.dock ? window.dock.folderOption(folderSlot.modelData, "sort") : "added"
    }

    // macOS's stack: the first things in the folder, one behind another.
    Item {
      id: pile
      visible: folderSlot.stacked && contents.entries.length > 0
      x: window.leftInset + window.iconInset
      y: window.topInset + window.iconInset
      width: window.iconSize
      height: window.iconSize
      transform: Translate {
        x: window.vertical ? 0 : folderSlot.displayedShift + folderSlot.push
        y: window.vertical ? folderSlot.displayedShift + folderSlot.push : 0
      }
      scale: folderSlot.magnification
      transformOrigin: window.popOrigin

      Repeater {
        model: pile.visible ? contents.entries.slice(0, 3).reverse() : []

        delegate: FilePreview {
          required property var modelData
          required property int index
          readonly property int behind: Math.min(3, contents.entries.length) - 1 - index

          dock: window.dock
          entry: modelData
          piled: true
          pixels: window.iconPixels
          width: Math.round(window.iconSize * (0.78 - behind * 0.09))
          height: width
          x: Math.round((window.iconSize - width) / 2)
          y: Math.round(window.iconSize * (0.96 - behind * 0.17)) - height
        }
      }
    }
  }

  // A theme switch redraws Omarchy's app icons. The icon on screen stays until
  // its successor has loaded, rather than blanking while it loads, and the new
  // one fades in over it like the bar's palette.
  component AppIcon: Item {
    id: appIcon

    property url source
    // Themed icons are drawn by size on screen, and files by device pixels.
    readonly property int pixels: String(source).indexOf("image://") === 0 ? Math.ceil(window.iconPixels / Screen.devicePixelRatio) : window.iconPixels

    function reveal() {
      if (current.status !== Image.Loading && previous.source.toString() !== "") fadeIn.restart()
    }

    onSourceChanged: {
      fadeIn.stop()
      // Set while the current image still holds it, so it comes from the
      // cache. One still loading leaves the icon on screen where it is.
      if (current.status === Image.Ready) previous.source = current.source
      current.opacity = previous.source.toString() !== "" ? 0 : 1
      current.source = appIcon.source
      appIcon.reveal()
    }
    Component.onCompleted: current.source = appIcon.source

    Image {
      id: previous
      anchors.fill: parent
      sourceSize: current.sourceSize
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      mipmap: true
    }

    Image {
      id: current
      anchors.fill: parent
      sourceSize: Qt.size(appIcon.pixels, appIcon.pixels)
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      // Not for the mipmaps: it keeps the image out of a texture atlas as wide
      // as the screen, which takes 8 MB to hold a dozen small icons.
      mipmap: true
      onStatusChanged: appIcon.reveal()
    }

    NumberAnimation {
      id: fadeIn
      target: current
      property: "opacity"
      to: 1
      duration: Style.duration(250)
      easing.type: Easing.OutCubic
      onFinished: previous.source = ""
    }
  }
}
