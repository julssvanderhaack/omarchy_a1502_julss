import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Cajón de aplicaciones: pantalla de inicio en cuadrícula con carpetas (al
// estilo del iPhone: arrastra una app encima de otra para crear carpeta),
// pestañas de categorías abajo que muestran sus apps en lista, y búsqueda que
// sugiere mientras escribes. La lista de apps sale de scripts/list-apps (se
// relee en cada apertura); la disposición, los usos y las categorías
// cambiadas a mano se guardan en ~/.local/state/julss-apps/state.json.
//
//   omarchy-shell shell toggle julss.apps '{}'
//   omarchy-shell shell summon julss.apps '{"tab":"games"}'
//   omarchy-shell shell summon julss.apps '{"search":"lib"}'
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  property string tab: "home"
  property string query: ""
  property int selIndex: -1
  property bool keyNav: false

  property var apps: []
  property var appsById: ({})
  property bool appsLoaded: false

  // Estado guardado.
  property var layout: []
  property var usage: ({})
  property var overrides: ({})
  property bool stateLoaded: false

  // Carpeta abierta (id) y su selección con teclado.
  property string openFolderId: ""
  property int folderSel: -1

  // Arrastre.
  property bool dragging: false
  property string dragSource: ""       // "home" | "folder"
  property int dragIndex: -1
  property var dragItem: null
  property point dragPos: Qt.point(0, 0)
  property int dropMerge: -1
  property int dropInsert: -1
  property bool dropOutside: false

  // Menú contextual.
  property bool menuOpen: false
  property var menuActions: []
  property point menuPos: Qt.point(0, 0)
  property string menuTitle: ""
  property int menuSel: -1

  readonly property string homeDir: Quickshell.env("HOME")
  readonly property string stateDir: homeDir + "/.local/state/julss-apps"
  readonly property string listScript: localPath(Qt.resolvedUrl("scripts/list-apps"))

  readonly property color fg: Color.popups.text
  readonly property color bg: Color.popups.background
  readonly property color borderColor: Color.popups.border
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.6)
  readonly property color faint: Qt.rgba(fg.r, fg.g, fg.b, 0.10)
  readonly property color accent: Color.accent
  readonly property color accentSoft: Qt.rgba(accent.r, accent.g, accent.b, 0.16)
  readonly property string fontFamily: Style.font.family
  readonly property real tileRadius: Math.max(Style.cornerRadius, Style.space(4)) * 2

  readonly property var homeItems: Model.reconcile(root.layout, root.apps)
  readonly property var openFolder: {
    var i = Model.folderIndex(root.homeItems, root.openFolderId)
    return i >= 0 ? root.homeItems[i] : null
  }
  readonly property string view: root.query.trim() !== "" ? "search" : (root.tab === "home" ? "home" : "list")
  readonly property var listApps: root.view === "search"
    ? Model.search(root.apps, root.query, root.usage, 60)
    : (root.view === "list" ? Model.byCategory(root.apps, root.tab, root.overrides) : [])

  readonly property var counts: {
    var c = {}
    for (var i = 0; i < root.apps.length; i++) {
      var k = Model.categoryFor(root.apps[i], root.overrides)
      c[k] = (c[k] || 0) + 1
    }
    return c
  }
  readonly property var tabs: Model.CATEGORIES.filter(function(t) { return t.key === "home" || (root.counts[t.key] || 0) > 0 })

  function glyph(cp) { return String.fromCodePoint(cp) }

  function localPath(url) {
    var value = String(url || "")
    if (value.indexOf("file://") === 0) value = value.substring(7)
    try { return decodeURIComponent(value) } catch (error) { return value }
  }

  function iconSource(icon) {
    var value = String(icon || "")
    if (value.charAt(0) === "/") return "file://" + value
    var themed = value ? Quickshell.iconPath(value, true) : ""
    return themed || Quickshell.iconPath("application-x-executable", true)
  }

  function appName(id) {
    var a = root.appsById[id]
    return a ? a.name : id
  }

  // ---------- Ciclo de vida ----------
  function open(payloadJson) {
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) {}
    root.opened = true
    root.closeMenu()
    root.openFolderId = ""
    root.cancelDrag()
    root.tab = payload.tab && Model.categoryLabel(String(payload.tab)) !== String(payload.tab) ? String(payload.tab) : "home"
    searchField.text = payload.search ? String(payload.search) : ""
    root.selIndex = root.view === "search" ? 0 : -1
    root.keyNav = false
    homeGrid.contentY = 0
    root.reloadApps()
    Qt.callLater(function() { if (root.opened) searchField.forceActiveFocus() })
  }

  function close() {
    root.opened = false
    root.closeMenu()
    root.cancelDrag()
    root.openFolderId = ""
  }

  function dismiss() {
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "julss.apps")
    else close()
  }

  function reloadApps() {
    if (listProc.running) return
    listProc.collected = ""
    listProc.running = true
  }

  property string lastAppsRaw: ""

  function applyApps(raw) {
    // Sin cambios no se rehace la cuadrícula ni se recargan los iconos.
    if (raw === root.lastAppsRaw) return
    var parsed = []
    try { parsed = JSON.parse(String(raw || "[]")) } catch (e) { return }
    if (!Array.isArray(parsed)) return
    var byId = {}
    for (var i = 0; i < parsed.length; i++) byId[parsed[i].id] = parsed[i]
    root.appsById = byId
    root.apps = parsed
    root.appsLoaded = true
    root.lastAppsRaw = raw
  }

  function saveState() {
    if (!root.stateLoaded) return
    stateFile.setText(JSON.stringify({
      version: 1,
      layout: Model.reconcile(root.layout, root.apps),
      usage: root.usage,
      overrides: root.overrides
    }, null, 2) + "\n")
  }

  function setLayout(next) {
    root.layout = next
    root.saveState()
  }

  function launch(appId) {
    if (!appId) return
    var u = Object.assign({}, root.usage)
    u[appId] = { n: ((u[appId] && u[appId].n) || 0) + 1, last: Date.now() }
    root.usage = u
    root.saveState()
    root.dismiss()
    Quickshell.execDetached(["uwsm-app", "--", "gtk-launch", appId + ".desktop"])
  }

  // ---------- Pestañas / navegación ----------
  function setTab(key) {
    root.closeMenu()
    root.openFolderId = ""
    if (searchField.text !== "") searchField.text = ""
    root.tab = key
    root.selIndex = -1
    root.keyNav = false
    homeGrid.contentY = 0
    appList.contentY = 0
  }

  function cycleTab(delta) {
    var i = 0
    for (var k = 0; k < root.tabs.length; k++) if (root.tabs[k].key === root.tab) i = k
    i = (i + delta + root.tabs.length) % root.tabs.length
    root.setTab(root.tabs[i].key)
  }

  function currentCount() {
    if (root.openFolder) return root.openFolder.apps.length
    if (root.view === "home") return root.homeItems.length
    return root.listApps.length
  }

  function moveSel(dx, dy) {
    var count = root.currentCount()
    if (count === 0) return
    var cols = root.openFolder ? folderGrid.columns : (root.view === "home" ? homeGrid.columns : 1)
    var cur = root.openFolder ? root.folderSel : root.selIndex
    var next = cur < 0 ? 0 : Math.max(0, Math.min(count - 1, cur + dx + dy * cols))
    root.keyNav = true
    if (root.openFolder) {
      root.folderSel = next
    } else {
      root.selIndex = next
      if (root.view === "home") homeGrid.positionViewAtIndex(next, GridView.Contain)
      else appList.positionViewAtIndex(next, ListView.Contain)
    }
  }

  function activateSelection() {
    if (root.openFolder) {
      if (root.folderSel >= 0 && root.folderSel < root.openFolder.apps.length) root.launch(root.openFolder.apps[root.folderSel])
      return
    }
    if (root.view === "home") {
      var i = root.selIndex >= 0 ? root.selIndex : -1
      if (i < 0 || i >= root.homeItems.length) return
      root.activateHome(i)
    } else {
      var idx = Math.max(0, root.selIndex)
      if (idx < root.listApps.length) root.launch(root.listApps[idx].id)
    }
  }

  function activateHome(i) {
    var it = root.homeItems[i]
    if (!it) return
    if (it.type === "folder") root.openFolderView(it.id)
    else root.launch(it.id)
  }

  function openFolderView(id) {
    root.closeMenu()
    root.openFolderId = id
    root.folderSel = root.keyNav ? 0 : -1
  }

  function closeFolderView() {
    root.openFolderId = ""
    root.folderSel = -1
    searchField.forceActiveFocus()
  }

  // Ctrl+flechas: mover el elemento seleccionado sin ratón.
  function nudgeSelected(delta) {
    if (root.openFolder) {
      var f = root.folderSel
      var n = f + delta
      if (f < 0 || n < 0 || n >= root.openFolder.apps.length) return
      root.setLayout(Model.moveInFolder(root.homeItems, root.openFolderId, f, delta > 0 ? n + 1 : n))
      root.folderSel = n
      return
    }
    if (root.view !== "home") return
    var i = root.selIndex
    var j = i + delta
    if (i < 0 || j < 0 || j >= root.homeItems.length) return
    root.setLayout(Model.moveItem(root.homeItems, i, delta > 0 ? j + 1 : j))
    root.selIndex = j
    homeGrid.positionViewAtIndex(j, GridView.Contain)
  }

  function handleEscape() {
    if (root.menuOpen) root.closeMenu()
    else if (root.dragging) root.cancelDrag()
    else if (root.openFolder) root.closeFolderView()
    else if (searchField.text !== "") searchField.text = ""
    else root.dismiss()
  }

  // ---------- Arrastrar y soltar ----------
  function beginDrag(source, index, item, cardPoint) {
    root.closeMenu()
    root.dragSource = source
    root.dragIndex = index
    root.dragItem = item
    root.dragPos = cardPoint
    root.dropMerge = -1
    root.dropInsert = -1
    root.dropOutside = false
    root.dragging = true
  }

  function cancelDrag() {
    root.dragging = false
    root.dragIndex = -1
    root.dragItem = null
    root.dropMerge = -1
    root.dropInsert = -1
    root.dropOutside = false
  }

  // Calcula sobre qué celda de `grid` cae el punto (coordenadas de la tarjeta):
  // { index, merge } donde merge indica que está sobre el icono (centro).
  function hitGrid(grid, cardPoint) {
    var p = grid.mapFromItem(card, cardPoint.x, cardPoint.y)
    var cx = p.x + grid.contentX
    var cy = p.y + grid.contentY
    var count = grid.count
    if (p.x < 0 || p.y < 0 || p.x > grid.width || p.y > grid.height) return { index: -1, insert: -1, merge: false, inside: false }
    var col = Math.max(0, Math.min(grid.columns - 1, Math.floor(cx / grid.cellWidth)))
    var row = Math.floor(cy / grid.cellHeight)
    var idx = row * grid.columns + col
    var rx = (cx - col * grid.cellWidth) / grid.cellWidth
    var ry = (cy - row * grid.cellHeight) / grid.cellHeight
    if (idx >= count) return { index: -1, insert: count, merge: false, inside: true }
    var overIcon = rx > 0.22 && rx < 0.78 && ry < 0.68
    return { index: idx, insert: rx < 0.5 ? idx : idx + 1, merge: overIcon, inside: true }
  }

  function updateDrag(cardPoint) {
    root.dragPos = cardPoint
    if (root.dragSource === "home") {
      var h = root.hitGrid(homeGrid, cardPoint)
      // Una carpeta no se mete dentro de otra app/carpeta: solo se reordena.
      var canMerge = h.merge && h.index !== root.dragIndex && root.dragItem && root.dragItem.type === "app"
      root.dropMerge = canMerge ? h.index : -1
      root.dropInsert = canMerge || h.insert === root.dragIndex || h.insert === root.dragIndex + 1 ? -1 : h.insert
      dragScroll.edge = root.edgeOf(homeGrid, cardPoint)
    } else {
      var fp = folderPanel.mapFromItem(card, cardPoint.x, cardPoint.y)
      var inside = fp.x >= 0 && fp.y >= 0 && fp.x <= folderPanel.width && fp.y <= folderPanel.height
      root.dropOutside = !inside
      root.dropMerge = -1
      if (inside) {
        var f = root.hitGrid(folderGrid, cardPoint)
        root.dropInsert = f.insert === root.dragIndex || f.insert === root.dragIndex + 1 ? -1 : f.insert
      } else {
        root.dropInsert = -1
      }
      dragScroll.edge = 0
    }
  }

  function edgeOf(grid, cardPoint) {
    var p = grid.mapFromItem(card, cardPoint.x, cardPoint.y)
    var zone = Style.space(36)
    if (p.y < zone) return -1
    if (p.y > grid.height - zone) return 1
    return 0
  }

  function finishDrag() {
    if (!root.dragging) return
    var items = root.homeItems
    if (root.dragSource === "home") {
      if (root.dropMerge >= 0) {
        var target = items[root.dropMerge]
        var ids = (target.type === "folder" ? target.apps : [target.id]).concat([root.dragItem.id])
        var res = Model.merge(items, root.dragIndex, root.dropMerge, Model.suggestFolderName(ids, root.appsById, root.overrides))
        root.setLayout(res.layout)
      } else if (root.dropInsert >= 0) {
        root.setLayout(Model.moveItem(items, root.dragIndex, root.dropInsert))
      }
    } else if (root.openFolder) {
      var appId = root.openFolder.apps[root.dragIndex]
      if (root.dropOutside) {
        var wasLast = root.openFolder.apps.length <= 2
        root.setLayout(Model.removeFromFolder(items, appId))
        if (wasLast) root.closeFolderView()
      } else if (root.dropInsert >= 0) {
        root.setLayout(Model.moveInFolder(items, root.openFolderId, root.dragIndex, root.dropInsert))
      }
    }
    root.cancelDrag()
  }

  // ---------- Menú contextual ----------
  function showMenu(title, actions, cardPoint) {
    root.menuTitle = title
    root.menuActions = actions
    root.menuPos = cardPoint
    root.menuSel = root.keyNav ? 0 : -1
    root.menuOpen = true
  }

  function closeMenu() {
    root.menuOpen = false
    root.menuActions = []
  }

  function appMenu(appId, cardPoint) {
    var at = Model.locate(root.homeItems, appId)
    var actions = [{ label: "Abrir", icon: 0xF040A, run: function() { root.launch(appId) } }]
    if (at.folder) {
      actions.push({ label: "Sacar de la carpeta", icon: 0xF0256, run: function() {
        var wasLast = root.openFolder && root.openFolder.id === at.folder && root.openFolder.apps.length <= 2
        root.setLayout(Model.removeFromFolder(root.homeItems, appId))
        if (wasLast) root.closeFolderView()
      } })
    }
    actions.push({ label: "Nueva carpeta", icon: 0xF0257, run: function() {
      var res = Model.newFolderWith(root.homeItems, appId, Model.suggestFolderName([appId], root.appsById, root.overrides))
      root.setLayout(res.layout)
      root.setTab("home")
      root.openFolderView(res.folder)
      Qt.callLater(function() { folderName.forceActiveFocus(); folderName.selectAll() })
    } })
    var folders = root.homeItems.filter(function(it) { return it.type === "folder" && it.id !== at.folder })
    if (folders.length > 0) {
      actions.push({ label: "Mover a carpeta…", icon: 0xF024B, run: function() {
        root.showMenu("Mover a carpeta", folders.map(function(f) {
          return { label: f.name, icon: 0xF024B, run: function() {
            var wasLast = root.openFolder && root.openFolder.id === at.folder && root.openFolder.apps.length <= 2
            root.setLayout(Model.addToFolder(root.homeItems, appId, f.id))
            if (wasLast) root.closeFolderView()
          } }
        }), cardPoint)
        return true
      } })
    }
    actions.push({ label: "Cambiar categoría…", icon: 0xF0315, run: function() {
      var current = Model.categoryFor(root.appsById[appId], root.overrides)
      var opts = Model.CATEGORIES.filter(function(c) { return c.key !== "home" }).map(function(c) {
        return { label: c.label, icon: c.icon, checked: c.key === current, run: function() {
          var o = Object.assign({}, root.overrides)
          var natural = Model.categoryFor(root.appsById[appId], null)
          if (c.key === natural) delete o[appId]
          else o[appId] = c.key
          root.overrides = o
          root.saveState()
        } }
      })
      root.showMenu("Categoría de " + root.appName(appId), opts, cardPoint)
      return true
    } })
    root.showMenu(root.appName(appId), actions, cardPoint)
  }

  function folderMenu(folderId, cardPoint) {
    var fi = Model.folderIndex(root.homeItems, folderId)
    if (fi < 0) return
    var f = root.homeItems[fi]
    root.showMenu(f.name, [
      { label: "Abrir carpeta", icon: 0xF0770, run: function() { root.openFolderView(folderId) } },
      { label: "Renombrar", icon: 0xF03EB, run: function() {
        root.openFolderView(folderId)
        Qt.callLater(function() { folderName.forceActiveFocus(); folderName.selectAll() })
      } },
      { label: "Deshacer carpeta", icon: 0xF0256, run: function() {
        if (root.openFolderId === folderId) root.closeFolderView()
        root.setLayout(Model.dissolve(root.homeItems, folderId))
      } }
    ], cardPoint)
  }

  function optionsMenu(cardPoint) {
    var actions = [
      { label: "Agrupar por categorías", icon: 0xF0770, run: function() {
        root.setTab("home")
        root.setLayout(Model.autoGroup(root.homeItems, root.appsById, root.overrides))
      } },
      { label: "Quitar todas las carpetas", icon: 0xF0256, run: function() {
        root.setTab("home")
        root.setLayout(Model.flatten(root.apps))
      } }
    ]
    if (Object.keys(root.overrides).length > 0)
      actions.push({ label: "Restablecer categorías", icon: 0xF0450, run: function() { root.overrides = ({}); root.saveState() } })
    root.showMenu("Cajón", actions, cardPoint)
  }

  function runMenuAction(action) {
    var keepOpen = action.run ? action.run() === true : false
    if (!keepOpen) root.closeMenu()
    if (!folderName.activeFocus) searchField.forceActiveFocus()
  }

  // ---------- Procesos y estado ----------
  Process {
    id: listProc
    property string collected: ""
    command: ["python3", root.listScript]
    stdout: SplitParser {
      onRead: function(data) { listProc.collected += data + "\n" }
    }
    onExited: root.applyApps(listProc.collected)
  }

  Process {
    id: mkdirProc
    command: ["mkdir", "-p", root.stateDir]
    running: true
  }

  FileView {
    id: stateFile
    path: root.stateDir + "/state.json"
    printErrors: false
    onLoaded: {
      try {
        var s = JSON.parse(text())
        root.layout = Array.isArray(s.layout) ? s.layout : []
        root.usage = s.usage || ({})
        root.overrides = s.overrides || ({})
      } catch (e) {
        // Se aparta antes de que el próximo guardado lo machaque.
        Quickshell.execDetached(["cp", "-n", stateFile.path, stateFile.path + ".corrupto"])
      }
      root.stateLoaded = true
    }
    onLoadFailed: root.stateLoaded = true
  }

  Component.onCompleted: root.reloadApps()

  Timer {
    id: dragScroll
    property int edge: 0
    interval: 16
    repeat: true
    running: root.dragging && edge !== 0
    onTriggered: {
      var maxY = Math.max(0, homeGrid.contentHeight - homeGrid.height)
      homeGrid.contentY = Math.max(0, Math.min(maxY, homeGrid.contentY + edge * Style.space(8)))
      root.updateDrag(root.dragPos)
    }
  }

  // ---------- Piezas ----------
  component AppIcon: Item {
    id: appIcon
    property string icon: ""
    property real size: Style.space(56)
    implicitWidth: size
    implicitHeight: size

    Image {
      id: img
      anchors.fill: parent
      source: root.iconSource(appIcon.icon)
      sourceSize.width: Math.round(appIcon.size * 2)
      sourceSize.height: Math.round(appIcon.size * 2)
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      mipmap: true
    }

    Rectangle {
      anchors.fill: parent
      visible: img.status === Image.Error
      radius: root.tileRadius
      color: root.faint
      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: root.glyph(0xF003B)
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: appIcon.size * 0.5
      }
    }
  }

  // Icono de carpeta: cuadrado con hasta 9 miniaturas (3×3).
  component FolderIcon: Rectangle {
    id: folderIcon
    property var ids: []
    property real size: Style.space(56)
    width: size
    height: size
    radius: root.tileRadius
    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14)
    border.width: 1
    border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)

    Grid {
      anchors.centerIn: parent
      columns: 3
      spacing: folderIcon.size * 0.05
      Repeater {
        model: folderIcon.ids.slice(0, 9)
        AppIcon {
          required property var modelData
          size: folderIcon.size * 0.24
          icon: (root.appsById[modelData] || {}).icon || ""
        }
      }
    }
  }

  component Caption: Text {
    textFormat: Text.PlainText
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
    font.letterSpacing: 1.2
    elide: Text.ElideRight
  }

  // Celda de la cuadrícula (inicio o carpeta abierta).
  component Tile: Item {
    id: tile
    required property int index
    required property var modelData
    property string source: "home"
    property GridView grid: null
    readonly property bool isFolder: modelData.type === "folder"
    readonly property string appId: isFolder ? "" : (source === "folder" ? modelData : modelData.id)
    readonly property bool selected: source === "home" ? (index === root.selIndex && !root.openFolder) : index === root.folderSel
    readonly property bool beingDragged: root.dragging && root.dragSource === source && root.dragIndex === index
    readonly property bool mergeTarget: source === "home" && root.dropMerge === index
    readonly property real iconSize: Style.space(source === "home" ? 60 : 54)
    width: grid ? grid.cellWidth : 0
    height: grid ? grid.cellHeight : 0

    Rectangle {
      anchors.fill: parent
      anchors.margins: Style.space(3)
      radius: root.tileRadius
      color: tile.selected && root.keyNav ? root.accentSoft : (mouse.containsMouse && !root.dragging ? root.faint : "transparent")
      border.width: tile.selected && root.keyNav ? 1 : 0
      border.color: root.accent
    }

    // Sitio donde caería el elemento arrastrado (antes de esta celda o, en la
    // última, también después).
    Rectangle {
      visible: root.dragging && root.dragSource === tile.source && (root.dropInsert === tile.index || (root.dropInsert === tile.index + 1 && (tile.index + 1) % (tile.grid ? tile.grid.columns : 1) === 0) || (root.dropInsert === tile.index + 1 && tile.grid && tile.index === tile.grid.count - 1))
      x: root.dropInsert === tile.index ? -width / 2 : parent.width - width / 2
      y: Style.space(10)
      width: Style.space(4)
      height: tile.iconSize + Style.space(8)
      radius: width / 2
      color: root.accent
      z: 2
    }

    Item {
      id: iconBox
      anchors.horizontalCenter: parent.horizontalCenter
      y: Style.space(12)
      width: tile.iconSize
      height: tile.iconSize
      opacity: tile.beingDragged ? 0.25 : 1
      scale: tile.mergeTarget ? 1.12 : 1
      Behavior on scale { NumberAnimation { duration: 120 } }

      Rectangle {
        anchors.fill: parent
        anchors.margins: -Style.space(6)
        visible: tile.mergeTarget
        radius: root.tileRadius + Style.space(4)
        color: root.accentSoft
        border.width: 2
        border.color: root.accent
      }

      FolderIcon {
        visible: tile.isFolder
        size: tile.iconSize
        ids: tile.isFolder ? tile.modelData.apps : []
      }

      AppIcon {
        visible: !tile.isFolder
        anchors.fill: parent
        size: tile.iconSize
        icon: tile.isFolder ? "" : ((root.appsById[tile.appId] || {}).icon || "")
      }
    }

    Text {
      anchors.top: iconBox.bottom
      anchors.topMargin: Style.space(7)
      anchors.horizontalCenter: parent.horizontalCenter
      width: parent.width - Style.space(10)
      opacity: tile.beingDragged ? 0.25 : 1
      textFormat: Text.PlainText
      text: tile.isFolder ? tile.modelData.name : root.appName(tile.appId)
      color: root.fg
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: tile.isFolder
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.Wrap
      maximumLineCount: 2
      elide: Text.ElideRight
    }

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      preventStealing: true
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      property point pressPoint: Qt.point(0, 0)
      property bool armed: false

      onEntered: {
        if (root.dragging) return
        root.keyNav = false
        if (tile.source === "home") root.selIndex = tile.index
        else root.folderSel = tile.index
      }
      onPressed: function(m) {
        if (m.button !== Qt.LeftButton) return
        pressPoint = Qt.point(m.x, m.y)
        armed = true
      }
      onPositionChanged: function(m) {
        if (!armed || !pressed) return
        var p = mapToItem(card, m.x, m.y)
        if (!root.dragging) {
          if (Math.abs(m.x - pressPoint.x) + Math.abs(m.y - pressPoint.y) < Style.space(10)) return
          root.beginDrag(tile.source, tile.index, tile.isFolder ? tile.modelData : { type: "app", id: tile.appId }, p)
        }
        root.updateDrag(p)
      }
      onReleased: function(m) {
        if (m.button !== Qt.LeftButton) return
        armed = false
        if (root.dragging) { root.finishDrag(); return }
        if (root.menuOpen) { root.closeMenu(); return }
        if (tile.source === "home") root.activateHome(tile.index)
        else root.launch(tile.appId)
      }
      onCanceled: { armed = false; root.cancelDrag() }
      onClicked: function(m) {
        if (m.button !== Qt.RightButton) return
        var p = mapToItem(card, m.x, m.y)
        if (tile.isFolder) root.folderMenu(tile.modelData.id, p)
        else root.appMenu(tile.appId, p)
      }
    }
  }

  // ---------- Ventana ----------
  PanelWindow {
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "julss-apps"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(0, 0, 0, 0.5)
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: root.dismiss()
      }
    }

    Rectangle {
      id: card
      anchors.centerIn: parent
      width: Math.min(parent.width - Style.space(48), Style.space(1080))
      height: Math.min(parent.height - Style.space(48), Style.space(760))
      radius: Style.cornerRadius
      color: root.bg
      border.width: 1
      border.color: root.borderColor
      clip: true

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: { root.closeMenu(); searchField.forceActiveFocus() }
      }

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(20)
        anchors.bottomMargin: 0
        spacing: Style.space(14)

        // ---------- Búsqueda ----------
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(10)

          TextField {
            id: searchField
            Layout.fillWidth: true
            placeholderText: "Buscar aplicaciones…"
            leftPadding: Style.space(36)
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
            foreground: root.fg
            onTextChanged: {
              root.query = text
              root.closeMenu()
              if (text !== "" && root.openFolder) root.openFolderId = ""
              root.selIndex = text.trim() !== "" ? 0 : -1
              appList.contentY = 0
            }

            Text {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: root.glyph(0xF0349)
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
            }

            Keys.onPressed: function(event) {
              var ctrl = event.modifiers & Qt.ControlModifier
              var alt = event.modifiers & Qt.AltModifier
              var searching = root.view === "search"
              var gridMode = !searching && (root.view === "home" || root.openFolder)
              if (event.key === Qt.Key_Escape) root.handleEscape()
              else if (root.menuOpen && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
                var n = root.menuActions.length
                root.menuSel = root.menuSel < 0 ? 0 : (root.menuSel + (event.key === Qt.Key_Down ? 1 : -1) + n) % n
              }
              else if (root.menuOpen && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                if (root.menuSel >= 0 && root.menuSel < root.menuActions.length) root.runMenuAction(root.menuActions[root.menuSel])
              }
              else if (root.menuOpen && event.key !== Qt.Key_Menu) { root.closeMenu(); return }
              else if (event.key === Qt.Key_Tab) root.cycleTab(1)
              else if (event.key === Qt.Key_Backtab) root.cycleTab(-1)
              else if (ctrl && event.key === Qt.Key_PageDown) root.cycleTab(1)
              else if (ctrl && event.key === Qt.Key_PageUp) root.cycleTab(-1)
              else if (alt && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                var t = event.key - Qt.Key_1
                if (t < root.tabs.length) root.setTab(root.tabs[t].key)
              }
              else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.activateSelection()
              else if (event.key === Qt.Key_Down) root.moveSel(0, 1)
              else if (event.key === Qt.Key_Up) root.moveSel(0, -1)
              else if (gridMode && ctrl && event.key === Qt.Key_Left) root.nudgeSelected(-1)
              else if (gridMode && ctrl && event.key === Qt.Key_Right) root.nudgeSelected(1)
              else if (gridMode && searchField.text === "" && event.key === Qt.Key_Left) root.moveSel(-1, 0)
              else if (gridMode && searchField.text === "" && event.key === Qt.Key_Right) root.moveSel(1, 0)
              else if (event.key === Qt.Key_Menu) {
                var p = Qt.point(card.width / 2, card.height / 2)
                if (root.openFolder && root.folderSel >= 0) root.appMenu(root.openFolder.apps[root.folderSel], p)
                else if (root.view === "home" && root.selIndex >= 0) {
                  var it = root.homeItems[root.selIndex]
                  if (it.type === "folder") root.folderMenu(it.id, p)
                  else root.appMenu(it.id, p)
                } else if (root.view !== "home" && root.selIndex >= 0 && root.selIndex < root.listApps.length) root.appMenu(root.listApps[root.selIndex].id, p)
              }
              else return
              event.accepted = true
            }
          }

          Button {
            id: optionsButton
            iconText: root.glyph(0xF01D9)
            foreground: root.fg
            fontFamily: root.fontFamily
            tooltipText: "Organizar"
            focusable: false
            onClicked: root.optionsMenu(optionsButton.mapToItem(card, optionsButton.width - Style.space(220), optionsButton.height + Style.space(4)))
          }

          Button {
            iconText: root.glyph(0xF0156)
            foreground: root.fg
            fontFamily: root.fontFamily
            tooltipText: "Cerrar (Esc)"
            focusable: false
            onClicked: root.dismiss()
          }
        }

        // ---------- Contenido ----------
        Item {
          id: content
          Layout.fillWidth: true
          Layout.fillHeight: true

          // ===== Inicio =====
          GridView {
            id: homeGrid
            anchors.fill: parent
            visible: root.view === "home"
            clip: true
            readonly property int columns: Math.max(4, Math.floor(width / Style.space(118)))
            cellWidth: Math.floor(width / columns)
            cellHeight: Style.space(122)
            model: root.homeItems
            interactive: !root.dragging
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            delegate: Tile { source: "home"; grid: homeGrid }

            Text {
              anchors.centerIn: parent
              visible: root.appsLoaded && root.homeItems.length === 0
              textFormat: Text.PlainText
              text: "No hay aplicaciones"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
          }

          // ===== Lista (categoría o sugerencias) =====
          ColumnLayout {
            anchors.fill: parent
            visible: root.view !== "home"
            spacing: Style.space(8)

            Caption {
              Layout.fillWidth: true
              text: root.view === "search"
                ? (root.listApps.length > 0 ? "SUGERENCIAS" : "")
                : (Model.categoryLabel(root.tab).toUpperCase() + " · " + root.listApps.length)
            }

            ListView {
              id: appList
              Layout.fillWidth: true
              Layout.fillHeight: true
              clip: true
              spacing: Style.space(2)
              model: root.listApps
              boundsBehavior: Flickable.StopAtBounds
              ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

              delegate: Rectangle {
                id: rowItem
                required property int index
                required property var modelData
                readonly property bool sel: index === root.selIndex
                readonly property string folderName: {
                  var at = Model.locate(root.homeItems, modelData.id)
                  return at.folder ? root.homeItems[at.index].name : ""
                }
                width: ListView.view.width
                height: Style.space(54)
                radius: Style.cornerRadius
                color: sel ? root.accentSoft : "transparent"
                border.width: sel && root.keyNav ? 1 : 0
                border.color: root.accent

                RowLayout {
                  anchors.fill: parent
                  anchors.leftMargin: Style.space(12)
                  anchors.rightMargin: Style.space(14)
                  spacing: Style.space(12)

                  AppIcon { icon: rowItem.modelData.icon || ""; size: Style.space(36) }

                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(1)
                    Text {
                      Layout.fillWidth: true
                      textFormat: Text.PlainText
                      text: rowItem.modelData.name
                      color: root.fg
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      font.bold: rowItem.sel
                      elide: Text.ElideRight
                    }
                    Text {
                      Layout.fillWidth: true
                      visible: text !== ""
                      textFormat: Text.PlainText
                      text: rowItem.modelData.genericName || rowItem.modelData.comment || ""
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }

                  Text {
                    visible: rowItem.folderName !== ""
                    textFormat: Text.PlainText
                    text: root.glyph(0xF024B) + " " + rowItem.folderName
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }

                  Rectangle {
                    visible: root.view === "search"
                    implicitHeight: catText.implicitHeight + Style.space(6)
                    implicitWidth: catText.implicitWidth + Style.space(14)
                    radius: height / 2
                    color: root.faint
                    Text {
                      id: catText
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: root.glyph(Model.categoryIcon(Model.categoryFor(rowItem.modelData, root.overrides))) + "  "
                        + Model.categoryLabel(Model.categoryFor(rowItem.modelData, root.overrides))
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }

                  Text {
                    visible: rowItem.sel && root.keyNav
                    textFormat: Text.PlainText
                    text: "↵"
                    color: root.accent
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  acceptedButtons: Qt.LeftButton | Qt.RightButton
                  onEntered: { root.keyNav = false; root.selIndex = rowItem.index }
                  onClicked: function(m) {
                    if (m.button === Qt.RightButton) root.appMenu(rowItem.modelData.id, mapToItem(card, m.x, m.y))
                    else root.launch(rowItem.modelData.id)
                  }
                }
              }

              Text {
                anchors.centerIn: parent
                visible: root.view === "search" && root.listApps.length === 0
                width: parent.width - Style.space(40)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                text: "Ni rastro de «" + root.query.trim() + "». Prueba con otro nombre."
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }
            }
          }

          // ===== Carpeta abierta =====
          Rectangle {
            anchors.fill: parent
            visible: root.openFolder !== null
            color: Qt.rgba(root.bg.r, root.bg.g, root.bg.b, 0.82)
            MouseArea {
              anchors.fill: parent
              acceptedButtons: Qt.AllButtons
              onClicked: { if (root.menuOpen) root.closeMenu(); else root.closeFolderView() }
            }

            Rectangle {
              id: folderPanel
              anchors.centerIn: parent
              readonly property int cols: Math.max(3, Math.min(5, root.openFolder ? Math.ceil(Math.sqrt(root.openFolder.apps.length)) + 1 : 4))
              width: Math.min(parent.width - Style.space(40), cols * Style.space(112) + Style.space(40))
              height: Math.min(parent.height - Style.space(20),
                Style.space(76) + Math.ceil((root.openFolder ? root.openFolder.apps.length : 1) / cols) * Style.space(116) + Style.space(20))
              radius: root.tileRadius * 1.5
              color: root.bg
              border.width: root.dropOutside ? 2 : 1
              border.color: root.dropOutside ? root.accent : root.borderColor

              MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.closeMenu() }

              ColumnLayout {
                anchors.fill: parent
                anchors.margins: Style.space(20)
                spacing: Style.space(6)

                TextInput {
                  id: folderName
                  Layout.fillWidth: true
                  horizontalAlignment: TextInput.AlignHCenter
                  text: root.openFolder ? root.openFolder.name : ""
                  color: root.fg
                  selectionColor: root.accentSoft
                  selectedTextColor: root.fg
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.heading
                  font.bold: true
                  maximumLength: 40
                  selectByMouse: true
                  function commit() {
                    if (root.openFolder && text.trim() !== root.openFolder.name)
                      root.setLayout(Model.renameFolder(root.homeItems, root.openFolderId, text))
                  }
                  onEditingFinished: commit()
                  Keys.onReturnPressed: { commit(); searchField.forceActiveFocus() }
                  Keys.onEnterPressed: { commit(); searchField.forceActiveFocus() }
                  Keys.onEscapePressed: { text = root.openFolder ? root.openFolder.name : ""; searchField.forceActiveFocus() }

                  Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.bottom
                    width: Math.min(parent.width, parent.contentWidth + Style.space(16))
                    height: 1
                    color: parent.activeFocus ? root.accent : "transparent"
                  }
                }

                Caption {
                  Layout.fillWidth: true
                  horizontalAlignment: Text.AlignHCenter
                  text: root.dropOutside ? "SUELTA PARA SACARLA DE LA CARPETA"
                    : (root.openFolder ? root.openFolder.apps.length + " APPS · CLIC EN EL NOMBRE PARA CAMBIARLO" : "")
                }

                GridView {
                  id: folderGrid
                  Layout.fillWidth: true
                  Layout.fillHeight: true
                  Layout.topMargin: Style.space(6)
                  clip: true
                  readonly property int columns: folderPanel.cols
                  cellWidth: Math.floor(width / columns)
                  cellHeight: Style.space(116)
                  model: root.openFolder ? root.openFolder.apps : []
                  interactive: !root.dragging
                  boundsBehavior: Flickable.StopAtBounds
                  delegate: Tile { source: "folder"; grid: folderGrid }
                }
              }
            }
          }
        }

        // ---------- Pestañas de categorías ----------
        Rectangle {
          Layout.fillWidth: true
          Layout.leftMargin: -Style.space(20)
          Layout.rightMargin: -Style.space(20)
          implicitHeight: Style.space(64)
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.04)

          Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: root.faint }

          MouseArea {
            anchors.fill: parent
            onWheel: function(w) { root.cycleTab(w.angleDelta.y < 0 || w.angleDelta.x < 0 ? 1 : -1) }
          }

          Row {
            id: tabRow
            anchors.centerIn: parent
            readonly property real tabWidth: Math.min(Style.space(96), (parent.width - Style.space(24)) / Math.max(1, root.tabs.length))

            Repeater {
              model: root.tabs
              Item {
                id: tabItem
                required property var modelData
                required property int index
                readonly property bool active: root.tab === modelData.key && root.view !== "search"
                width: tabRow.tabWidth
                height: Style.space(56)

                Rectangle {
                  anchors.fill: parent
                  anchors.margins: Style.space(3)
                  radius: Style.cornerRadius
                  color: tabItem.active ? root.accentSoft : (tabMouse.containsMouse ? root.faint : "transparent")
                }

                Rectangle {
                  anchors.top: parent.top
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: parent.width * 0.4
                  height: Style.space(3)
                  radius: height / 2
                  color: root.accent
                  visible: tabItem.active
                }

                Column {
                  anchors.centerIn: parent
                  spacing: Style.space(3)
                  Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    textFormat: Text.PlainText
                    text: root.glyph(tabItem.modelData.icon)
                    color: tabItem.active ? root.accent : root.fg
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.heading
                  }
                  Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: tabItem.width - Style.space(6)
                    horizontalAlignment: Text.AlignHCenter
                    textFormat: Text.PlainText
                    text: tabItem.modelData.label
                    color: tabItem.active ? root.accent : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: tabItem.active
                    elide: Text.ElideRight
                  }
                }

                MouseArea {
                  id: tabMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  onClicked: { root.setTab(tabItem.modelData.key); searchField.forceActiveFocus() }
                }

                PanelToolTip {
                  visible: tabMouse.containsMouse && tabItem.modelData.key !== "home"
                  text: (root.counts[tabItem.modelData.key] || 0) + " apps · Alt+" + (tabItem.index + 1)
                }
              }
            }
          }
        }
      }

      // Lo que se arrastra.
      Item {
        visible: root.dragging && root.dragItem !== null
        x: root.dragPos.x - width / 2
        y: root.dragPos.y - height / 2
        width: Style.space(64)
        height: Style.space(64)
        z: 50
        opacity: 0.9
        scale: 1.08

        FolderIcon {
          visible: root.dragItem !== null && root.dragItem.type === "folder"
          size: parent.width
          ids: root.dragItem && root.dragItem.type === "folder" ? root.dragItem.apps : []
        }
        AppIcon {
          visible: root.dragItem !== null && root.dragItem.type === "app"
          anchors.fill: parent
          size: parent.width
          icon: root.dragItem && root.dragItem.type === "app" ? ((root.appsById[root.dragItem.id] || {}).icon || "") : ""
        }
      }

      // Menú contextual.
      Rectangle {
        id: menuCard
        visible: root.menuOpen
        z: 60
        width: Style.space(240)
        height: menuColumn.implicitHeight + Style.space(12)
        x: Math.max(Style.space(8), Math.min(card.width - width - Style.space(8), root.menuPos.x))
        y: Math.max(Style.space(8), Math.min(card.height - height - Style.space(8), root.menuPos.y))
        radius: Style.cornerRadius
        color: root.bg
        border.width: 1
        border.color: root.borderColor

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

        Column {
          id: menuColumn
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Style.space(6)
          spacing: Style.space(1)

          Caption {
            width: parent.width
            leftPadding: Style.space(10)
            topPadding: Style.space(4)
            bottomPadding: Style.space(6)
            text: root.menuTitle.toUpperCase()
          }

          Repeater {
            model: root.menuActions
            Rectangle {
              id: menuRow
              required property var modelData
              required property int index
              width: menuColumn.width
              height: Style.space(32)
              radius: Style.cornerRadius
              color: menuRow.index === root.menuSel ? root.accentSoft : (menuMouse.containsMouse ? root.faint : "transparent")

              Row {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: Style.space(10)
                spacing: Style.space(10)
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(18)
                  textFormat: Text.PlainText
                  text: menuRow.modelData.icon ? root.glyph(menuRow.modelData.icon) : ""
                  color: menuRow.modelData.checked ? root.accent : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: menuRow.width - Style.space(60)
                  textFormat: Text.PlainText
                  text: menuRow.modelData.label
                  color: menuRow.modelData.checked ? root.accent : root.fg
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: menuRow.modelData.checked === true
                  elide: Text.ElideRight
                }
              }

              Text {
                visible: menuRow.modelData.checked === true
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: Style.space(10)
                textFormat: Text.PlainText
                text: "✓"
                color: root.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              MouseArea {
                id: menuMouse
                anchors.fill: parent
                hoverEnabled: true
                onEntered: root.menuSel = menuRow.index
                onClicked: root.runMenuAction(menuRow.modelData)
              }
            }
          }
        }
      }
    }
  }
}
