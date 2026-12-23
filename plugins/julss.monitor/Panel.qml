import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons
import "Model.js" as Model

Panel {
  id: root
  moduleName: "omarchy.monitor"
  ipcTarget: "omarchy.monitor"
  manageIpc: false

  // manageIpc: false so this panel can own the single IpcHandler the target
  // permits — needed for the brightness + state methods below.
  property int brightnessPercent: 0
  property int pendingBrightnessPercent: 0
  property bool brightnessSetQueued: false
  property bool brightnessAvailable: false
  property string internalMonitor: ""
  property string externalMonitor: ""
  property string focusedMonitor: ""
  property bool internalEnabled: false
  property bool mirrorEnabled: false
  property string monitorScale: ""
  property var displays: []
  property int enabledDisplayCount: 0

  // julss: apariencia (tema, fondo, paleta GTK, iconos, cursor) vía
  // ~/.local/bin/julss-appearance, que devuelve opciones y valores en JSON.
  // Incluye también el estado de julss-display (clave display): un solo
  // proceso para todo lo que no es brillo/pantallas.
  property var appearance: ({})
  property string appearanceRaw: ""
  property bool appearanceBusy: false

  // Colores y fuente que usan casi todos los elementos: se calculan una vez.
  // (`bar` aún no está puesto en el instante de creación.)
  readonly property color fg: (root.bar && root.bar.foreground) || Color.foreground || "#cacccc"
  readonly property color dim: Qt.darker(fg, 1.4)
  readonly property string ff: (root.bar && root.bar.fontFamily) || Style.font.family


  // Carry sub-notch touchpad deltas between wheel events.
  property real wheelAccumulator: 0

  // Cursor model shared by keyboard and mouse. Sections:
  //   "brightness" - single slider row, selectedIndex = -1 sentinel
  //                  (mirrors Audio's slider rows). Only present if a
  //                  controllable backlight was detected.
  //   "scale"      - 6 Button scale presets; treated as a single
  //                  horizontal row from j/k's perspective. h/l moves
  //                  between presets, identical to bluetooth's header.
  //   "monitors"   - vertical display row list for enabling/disabling displays;
  //                  j/k walks each row.
  // Mouse hover on a target updates root state via the components' `hovered`
  // signal so keyboard cursor and pointer share one highlight.
  readonly property var scalePresets: ["1", "1.25", "1.6", "2", "3", "4"]
  readonly property var scaleValues: {
    for (var i = 0; i < displays.length; i++) {
      var display = displays[i]
      if (display && display.focused)
        return Model.availableScales(scalePresets, display.width, display.height)
    }
    return scalePresets
  }
  property string focusSection: "scale"
  property int selectedIndex: 0
  property bool cursorActive: false

  // Text size slider — curated macOS-style notches (px). The panel snaps to
  // these stops; the CLI (omarchy-display-text-size) accepts any integer in range.
  readonly property var textSizeStops: [9, 10, 11, 12, 14, 16, 20]
  // While a change is in flight, the chosen stop index overrides the live
  // base-size so the knob doesn't snap back during the file round-trip. -1 =
  // no pending change; follow Style.font.baseSize.
  property int textSizePreviewIndex: -1

  // A text-size change reflows the whole panel (both font and spacing scale),
  // which slides rows under a stationary pointer and fires synthetic hover.
  // While true, hover is not allowed to hijack the keyboard focus section —
  // otherwise h/l on the text-size slider can jump focus to another row.
  property bool reflowingText: false
  function markReflowing() {
    root.reflowingText = true
    reflowSettle.restart()
  }

  readonly property var visibleSections: {
    var list = []
    if (brightnessAvailable) list.push("brightness")
    list.push("textsize")
    list.push("scale")
    if (displays.length > 1) list.push("monitors")
    return list
  }

  function sectionCount(section) {
    if (section === "brightness") return 0  // only the slider sentinel at -1
    if (section === "textsize") return 0    // slider sentinel at -1, like brightness
    if (section === "scale") return scaleValues.length
    if (section === "monitors") return displays.length
    return 0
  }

  function sectionIsSingleRow(section) {
    // brightness and text size are lone sliders; scale presets sit horizontally.
    return section === "brightness" || section === "textsize" || section === "scale"
  }

  function sectionFirstIndex(section) {
    if (section === "brightness" || section === "textsize") return -1
    return 0
  }

  function moveCursor(delta) {
    var sections = visibleSections
    if (!sections || sections.length === 0) return
    var sIdx = sections.indexOf(focusSection)
    if (sIdx < 0) {
      focusSection = sections[0]
      selectedIndex = sectionFirstIndex(focusSection)
      return
    }
    var inSingleRow = sectionIsSingleRow(focusSection)
    var max = inSingleRow ? 0 : sectionCount(focusSection) - 1

    if (delta > 0) {
      if (!inSingleRow && selectedIndex < max) { selectedIndex = selectedIndex + 1; return }
      if (sIdx < sections.length - 1) {
        focusSection = sections[sIdx + 1]
        selectedIndex = sectionFirstIndex(focusSection)
      }
    } else {
      if (!inSingleRow && selectedIndex > 0) { selectedIndex = selectedIndex - 1; return }
      if (sIdx > 0) {
        var prev = sections[sIdx - 1]
        focusSection = prev
        // Coming up from below — land on the last navigable row of the prev
        // section, or its sentinel for single-row sections.
        selectedIndex = sectionIsSingleRow(prev) ? sectionFirstIndex(prev) : sectionCount(prev) - 1
      }
    }
  }

  // h/l: in scale section, walks the preset row; everywhere else, no-op
  // because adjustBrightness handles horizontal motion on the brightness
  // slider.
  function moveCursorH(delta) {
    if (focusSection !== "scale") return
    var next = selectedIndex + delta
    if (next < 0) next = 0
    if (next > scaleValues.length - 1) next = scaleValues.length - 1
    selectedIndex = next
  }

  function adjustBrightness(delta) {
    if (focusSection !== "brightness") return
    if (!brightnessAvailable) return
    setBrightness(root.brightnessPercent + delta)
  }

  function activateCursor() {
    if (focusSection === "scale" && selectedIndex >= 0 && selectedIndex < scaleValues.length) {
      setScale(scaleValues[selectedIndex])
      return
    }
    if (focusSection === "monitors" && selectedIndex >= 0 && selectedIndex < displays.length) {
      var d = displays[selectedIndex]
      if (d) toggleDisplay(d.name, d.enabled)
    }
    // brightness: no separate action; the slider value is the action.
  }

  function clampCursor() {
    var sections = visibleSections
    if (!sections || !sections.length) return
    if (sections.indexOf(focusSection) < 0) {
      focusSection = sections[0]
      selectedIndex = sectionFirstIndex(focusSection)
      return
    }
    var count = sectionCount(focusSection)
    if (sectionIsSingleRow(focusSection)) {
      // brightness/text size use the -1 sentinel; scale clamps into the presets.
      if (focusSection === "brightness" || focusSection === "textsize") selectedIndex = -1
      else if (selectedIndex < 0 || selectedIndex >= count) selectedIndex = 0
      return
    }
    if (count === 0) {
      var sIdx = sections.indexOf(focusSection)
      focusSection = sIdx > 0 ? sections[sIdx - 1] : sections[0]
      selectedIndex = sectionFirstIndex(focusSection)
      return
    }
    if (selectedIndex > count - 1) selectedIndex = count - 1
    if (selectedIndex < 0) selectedIndex = 0
  }

  // Keep the keyboard-focused row inside the viewport when the panel grows
  // taller than its allotted height (lots of displays). Mirrors audio's
  // ensureCursorVisible helper.
  function ensureCursorVisible(item) {
    var scrollArea = panel.loadedContent ? panel.loadedContent.scrollArea : null
    if (!item || !scrollArea) return
    var flick = scrollArea.contentItem
    if (!flick || flick.contentY === undefined) return
    var pt = item.mapToItem(flick.contentItem || flick, 0, 0)
    var top = pt.y
    var bottom = top + (item.height || 0)
    var viewTop = flick.contentY
    var viewBottom = viewTop + flick.height
    var margin = 6
    var maxY = Math.max(0, flick.contentHeight - flick.height)
    if (top < viewTop + margin) flick.contentY = Math.max(0, top - margin)
    else if (bottom > viewBottom - margin)
      flick.contentY = Math.min(maxY, bottom + margin - flick.height)
  }

  function brightnessIpc(percent) {
    var value = Number(percent)
    root.setBrightness(value)
    return "got " + root.pendingBrightnessPercent
  }

  function stateIpc() {
    return JSON.stringify({
      brightness: root.brightnessPercent,
      brightnessAvailable: root.brightnessAvailable,
      focusedMonitor: root.focusedMonitor,
      scale: root.monitorScale,
      displays: root.displays
    })
  }

  ShellIpc {
    target: "omarchy.monitor"

    function brightness(percent: string): string { return root.brightnessIpc(percent) }
    function state(): string { return root.stateIpc() }
    function open() { root.open() }
    function close() { root.close() }
    function toggle() { root.toggle() }
    function show() { root.open() }
    function hide() { root.close() }
  }

  // Abre el plugin Monitor Layout; la regla de Hyprland en hyprland.lua lo
  // pone flotante y centrado.
  function openMonitorLayout() {
    root.close()
    Quickshell.execDetached(["omarchy-shell", "shell", "summon", "io.github.cjgarcia1229.monitor-layout", "{}"])
  }

  // Un desplegable abierto se queda con las teclas; al cerrarse vuelven al panel.
  function popupToggled(isOpen) {
    root.openPopups = Math.max(0, root.openPopups + (isOpen ? 1 : -1))
    if (!isOpen && root.opened && panel.loadedContent) panel.loadedContent.forceActiveFocus()
  }

  // ---- Lecturas de estado ----
  // Brillo y pantallas (omarchy-monitor-state): al arrancar, al abrir y cada
  // 5 s con el panel abierto. La rueda sobre el icono lo necesita.
  function refreshMonitors() {
    if (!stateProc.running) stateProc.running = true
  }

  // Apariencia, tipografías, ventanas, resolución y animaciones
  // (julss-appearance state): solo al abrir y tras un cambio. Nada lo cambia
  // por fuera mientras el panel está abierto, así que no se sondea.
  function refreshAppearance() {
    if (!appearanceProc.running) appearanceProc.running = true
  }

  function refresh() {
    refreshMonitors()
    refreshAppearance()
  }

  // Al pasar el ratón por el icono se construye el contenido y se pide el
  // estado, para que el clic lo encuentre todo hecho.
  function prewarm() {
    panel.ensureContent()
    if (root.appearanceRaw === "") refreshAppearance()
  }

  // ---- Escrituras ----
  // Una cada vez y en orden: dos cambios seguidos no pueden pisarse un
  // fichero. Si llegan varias con el mismo id (arrastrando un deslizador),
  // solo cuenta la última.
  property var pendingWrites: []
  property bool sliderDragging: false
  property int openPopups: 0

  function writesBusy() {
    return writeProc.running || root.pendingWrites.length > 0 || root.sliderDragging
  }

  function queueWrite(id, command, settleMs) {
    var queue = root.pendingWrites.filter(function(w) { return w.id !== id })
    queue.push({ id: id, command: command })
    root.pendingWrites = queue
    // Lo elegido ya se ve en el panel; el estado se relee cuando se deja de
    // tocar, y esa lectura debe aplicarse aunque el texto no haya cambiado.
    root.appearanceRaw = ""
    settle.interval = Math.max(settle.running ? settle.interval : 0, settleMs || 800)
    settle.restart()
    root.runWrites()
  }

  function runWrites() {
    if (writeProc.running || !root.pendingWrites.length) return
    var next = root.pendingWrites[0]
    root.pendingWrites = root.pendingWrites.slice(1)
    writeProc.command = next.command
    writeProc.running = true
  }

  // ---- Resolución y animaciones (julss, vía ~/.local/bin/julss-display) ----
  readonly property var displayState: appearance.display || ({ monitors: [], animations: {}, layout: { default: "dwindle", current: "dwindle" } })
  readonly property var resolutionMonitor: {
    var mons = displayState.monitors || []
    for (var i = 0; i < mons.length; i++)
      if (mons[i].focused) return mons[i]
    return mons.length ? mons[0] : null
  }
  readonly property var resolutionOptions: {
    var opts = resolutionMonitor ? resolutionMonitor.options : []
    return opts.map(function(o) {
      return { value: o.value, label: o.label,
               tip: o.value.replace("x", "×") + (o.native ? " (nativa)" : " (escalada: más fluida, más pixelada)") }
    })
  }
  readonly property var animLevels: [
    { value: "off", label: "No" },
    { value: "fast", label: "Rápida" },
    { value: "normal", label: "Normal" },
    { value: "slow", label: "Lenta" }
  ]
  readonly property var animGroups: [
    { group: "workspaces", label: "Escritorios", tip: "Deslizamiento al cambiar de escritorio" },
    { group: "windows", label: "Ventanas", tip: "Abrir, cerrar y mover ventanas" },
    { group: "layers", label: "Paneles", tip: "Barra, menús y paneles al aparecer" }
  ]
  readonly property var layoutModes: [
    { value: "dwindle", label: "Mosaico" },
    { value: "floating", label: "Flotante" },
    { value: "scrolling", label: "Desplazable" }
  ]
  readonly property var layoutState: root.displayState.layout || ({ default: "dwindle", current: "dwindle" })

  function setWorkspaceLayout(scope, mode) {
    if (!mode || root.layoutState[scope] === mode) return
    var layout = Object.assign({}, root.layoutState)
    layout[scope] = mode
    root.setDisplayState({ layout: layout })
    var command = scope === "default"
      ? ["omarchy-hyprland-workspace-layout-default", mode]
      : ["omarchy-hyprland-workspace-layout-toggle", mode]
    root.queueWrite("layout-" + scope, command, 600)
  }

  function setDisplayState(change) {
    var next = Object.assign({}, root.appearance)
    next.display = Object.assign({}, root.displayState, change)
    root.appearance = next
  }

  function setResolution(value) {
    var mon = root.resolutionMonitor
    if (!mon || mon.current === value) return
    root.setDisplayState({ monitors: (root.displayState.monitors || []).map(function(m) {
      return m.name === mon.name ? Object.assign({}, m, { current: value }) : m
    }) })
    // Hyprland tarda un poco en recargar tras cambiar la resolución.
    root.queueWrite("res", ["julss-display", "res", mon.name, value], 1800)
  }

  function setAnimation(group, level) {
    var animations = Object.assign({}, root.displayState.animations || {})
    animations[group] = level
    root.setDisplayState({ animations: animations })
    root.queueWrite("anim-" + group, ["julss-display", "anim", group, level])
  }

  // ---- Barra, ventanas y barras de título (julss-appearance set) ----
  readonly property var barPositions: [
    { value: "top", label: "Arriba" },
    { value: "bottom", label: "Abajo" },
    { value: "left", label: "Izquierda" },
    { value: "right", label: "Derecha" }
  ]

  // Barra de título de las ventanas flotantes (plugin de Omarchy). El primer
  // valor de cada fila es el de Omarchy.
  readonly property var titlebar: appearance.titlebars || ({})
  readonly property bool titlebarShown: (titlebar.show || "on") === "on"
  readonly property bool titlebarHasTitle: titlebar.content === "title" || titlebar.content === "both"
  readonly property var titlebarRows: [
    { key: "show", label: "Mostrar", tip: "Barra de título en las ventanas flotantes y diálogos",
      options: [{ value: "on", label: "Sí" }, { value: "off", label: "No" }] },
    { key: "height", label: "Altura", tip: "Alto de la barra de título",
      options: [{ value: "24", label: "Baja" }, { value: "30", label: "Normal" }, { value: "36", label: "Alta" }] },
    { key: "content", label: "Contenido", tip: "Qué se ve a la izquierda de la barra",
      options: [{ value: "icon", label: "Icono" }, { value: "title", label: "Título" },
                { value: "both", label: "Ambos" }, { value: "none", label: "Nada" }] },
    { key: "buttons", label: "Botones", tip: "Lado de cerrar, mosaico, maximizar y minimizar",
      options: [{ value: "left", label: "Izquierda" }, { value: "right", label: "Derecha" }] },
    { key: "align", label: "Título", tip: "Alineación del título (si se muestra)",
      options: [{ value: "left", label: "Izquierda" }, { value: "center", label: "Centro" }] }
  ]

  readonly property var localKeys: ({
    "bar-position": "barPosition",
    "bar-transparency": "barTransparency",
    "foot-transparency": "footTransparency",
    "win-active": "winActiveTransparency",
    "win-inactive": "winInactiveTransparency",
    "bar-color": "barColor",
    "border-color": "borderColor"
  })

  function setBar(key, value) {
    // Se refleja ya en el panel; si se esperase a releer el estado, el
    // control volvería un instante al valor anterior.
    var next = Object.assign({}, root.appearance)
    if (key.indexOf("titlebar-") === 0) {
      var bars = Object.assign({}, next.titlebars || {})
      bars[key.slice(9)] = String(value)
      next.titlebars = bars
    } else if (key.indexOf("-color") > 0) {
      next[root.localKeys[key]] = value === "theme" ? "" : value
    } else if (key === "bar-position") {
      next.barPosition = value
    } else {
      next[root.localKeys[key]] = Number(value)
    }
    root.appearance = next
    root.queueWrite(key, ["julss-appearance", "set", key, String(value)])
  }

  // Selectores visuales de Omarchy (con vista previa). Solo devuelven lo
  // elegido, así que se aplica después, igual que el menú de Omarchy.
  function openPicker(command) {
    root.close()
    Quickshell.execDetached(["bash", "-c", command])
  }

  function openDir(args) {
    root.close()
    Quickshell.execDetached(["julss-appearance"].concat(args))
  }

  // Tema, fondo, GTK, iconos, cursor y tipografías: tardan, así que van por
  // su propio proceso con el aviso «APLICANDO…».
  property var appearanceQueue: []

  function setAppearance(key, value) {
    if (!value || value === root.appearance[key]) return
    var cmd = ["julss-appearance", "set", key, value]
    // De uno en uno: dos a la vez se pisaban la configuración.
    if (appearanceSetProc.running) { root.appearanceQueue = root.appearanceQueue.concat([cmd]); return }
    root.appearanceBusy = true
    appearanceSetProc.command = cmd
    appearanceSetProc.running = true
  }

  function setBrightness(value) {
    var percent = Model.clampBrightness(value)
    root.brightnessPercent = percent
    root.pendingBrightnessPercent = percent

    if (setBrightnessProc.running) {
      root.brightnessSetQueued = true
      return
    }

    root.brightnessSetQueued = false
    setBrightnessProc.command = ["omarchy-brightness-display", "--no-osd", "--monitor", root.focusedMonitor, percent + "%"]
    setBrightnessProc.running = true
  }

  function previewBrightness(value) {
    root.brightnessPercent = Model.clampBrightness(value)
    brightnessDebounce.restart()
  }

  function showBrightnessOsd(percent) {
    if (!bar || !bar.shell) return
    bar.shell.summon("omarchy.osd", JSON.stringify({
      icon: "brightness",
      value: percent
    }))
  }

  function normalizeScale(scale) {
    return Model.normalizeScale(scale)
  }

  function activeScaleIndex() {
    for (var i = 0; i < displays.length; i++) {
      var display = displays[i]
      if (display && display.focused)
        return Model.matchingScaleIndex(scaleValues, monitorScale, display.width, display.height)
    }
    return -1
  }

  function effectiveScale(scale) {
    for (var i = 0; i < displays.length; i++) {
      var display = displays[i]
      if (display && display.focused)
        return Model.cleanScale(scale, display.width, display.height)
    }
    return normalizeScale(scale)
  }

  // Playful mood-name for a given brightness percent. Bands intentionally
  // span ~10–20 points so casual tweaks change the label, while small
  // nudges within one band don't.
  function brightnessName(percent) {
    return Model.brightnessName(percent)
  }

  function updateDisplays(displaysJson) {
    var parsed = Model.parseDisplays(displaysJson)
    root.displays = parsed.displays
    root.enabledDisplayCount = parsed.enabledDisplayCount
  }

  function toggleDisplay(name, enabled) {
    if (!name) return
    if (enabled && root.enabledDisplayCount <= 1) return

    // hyprctl keyword is rejected under the Lua config ("non-legacy parsers"),
    // so drive the monitor through the hl.monitor eval API instead.
    var output = '"' + name.replace(/[\\"]/g, "\\$&") + '"'
    // hl.monitor updates the existing rule. Keep its mode, position and scale
    // when bringing the display back.
    var expr = enabled
      ? 'hl.monitor({ output = ' + output + ', disabled = true })'
      : 'hl.monitor({ output = ' + output + ', disabled = false })'
    root.runAction(["hyprctl", "eval", expr])
  }

  function setScale(scale) {
    root.runAction(["bash", "-c", "omarchy-hyprland-monitor-scaling " + scale])
  }

  // Una pulsación mientras corre la anterior se perdía: ahora espera su turno.
  property var actionQueue: []
  function runAction(cmd) {
    if (actionProc.running) { root.actionQueue = root.actionQueue.concat([cmd]); return }
    actionProc.command = cmd
    actionProc.running = true
  }

  // ---- Text size (shell base font + GTK text-scaling, via one CLI) ----
  function nearestTextStop(px) {
    var best = 0
    var bestDist = 1e9
    for (var i = 0; i < textSizeStops.length; i++) {
      var d = Math.abs(textSizeStops[i] - px)
      if (d < bestDist) { bestDist = d; best = i }
    }
    return best
  }

  // Effective stop index: the pending choice while a change is in flight,
  // otherwise whatever Style's live base-size rounds to.
  function currentTextIndex() {
    return textSizePreviewIndex >= 0 ? textSizePreviewIndex : nearestTextStop(Style.font.baseSize)
  }

  // px shown in the header: the pending stop if any, else the true base-size
  // (which may be an off-notch value set from the CLI).
  function displayedTextPx() {
    return textSizePreviewIndex >= 0 ? textSizeStops[textSizePreviewIndex] : Style.font.baseSize
  }

  function setTextSize(px) {
    textScaleProc.command = ["omarchy-display-text-size", String(px)]
    if (!textScaleProc.running) textScaleProc.running = true
  }

  function adjustTextSize(deltaSteps) {
    var idx = currentTextIndex() + deltaSteps
    if (idx < 0) idx = 0
    if (idx > textSizeStops.length - 1) idx = textSizeStops.length - 1
    markReflowing()
    textSizePreviewIndex = idx
    setTextSize(textSizeStops[idx])
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Al arrancar la shell solo se lee lo que necesita el icono de la barra.
  Component.onCompleted: refreshMonitors()

  // KeyboardPanel primes focus at open-time, so SUPER-bound IPC summons land
  // with j/k ready to navigate. Keep a default landing point, but don't paint
  // the cursor until hover or the first navigation key.
  onOpenedChanged: {
    if (opened) {
      refresh()
      if (brightnessAvailable) {
        focusSection = "brightness"
        selectedIndex = -1
      } else {
        focusSection = "scale"
        selectedIndex = 0
      }
      cursorActive = false
    }
  }

  onBrightnessAvailableChanged: clampCursor()
  onDisplaysChanged: clampCursor()
  onScaleValuesChanged: clampCursor()
  onVisibleSectionsChanged: clampCursor()

  // Only poll while the panel is open; the bar glyph tracks monitor count via
  // Quickshell.screens. External brightness changes are reflected whenever
  // the panel is open.
  Timer {
    interval: 5000
    running: root.opened
    repeat: true
    onTriggered: root.refreshMonitors()
  }

  Process {
    id: stateProc
    command: ["omarchy-monitor-state"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = String(text || "").split("\n")
        var brightness = String(lines[0] || "").trim()
        root.brightnessAvailable = brightness !== "unavailable" && brightness !== ""
        root.brightnessPercent = root.brightnessAvailable ? Math.max(0, Math.min(100, parseInt(brightness, 10))) : 0
        root.internalMonitor = String(lines[1] || "").trim()
        root.externalMonitor = String(lines[2] || "").trim()
        root.internalEnabled = String(lines[3] || "").trim() !== ""
        root.mirrorEnabled = String(lines[4] || "").trim() === root.externalMonitor && root.externalMonitor !== ""
        root.focusedMonitor = String(lines[5] || "").trim()
        root.monitorScale = root.normalizeScale(String(lines[6] || "").trim())
        // Sin cambios no se toca la lista: no hay nada que volver a pintar.
        var displaysJson = String(lines[7] || "[]").trim()
        if (displaysJson !== root.displaysRaw) {
          root.displaysRaw = displaysJson
          root.updateDisplays(displaysJson)
        }
      }
    }
  }
  property string displaysRaw: ""

  Process {
    id: appearanceProc
    command: ["julss-appearance", "state"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        // Mientras se escribe, lo elegido manda sobre lo leído; `settle`
        // vuelve a leer al terminar.
        if (root.writesBusy()) return
        var raw = String(text || "")
        // Mismo texto que la última vez: no hay nada que reconstruir.
        if (raw === "" || raw === root.appearanceRaw) return
        var parsed
        try { parsed = JSON.parse(raw) } catch (e) { return }
        root.appearanceRaw = raw
        root.appearance = parsed
      }
    }
  }

  Process {
    id: writeProc
    onRunningChanged: if (!running) root.runWrites()
  }

  // Relee el estado cuando se deja de tocar (el cambio en sí ya se ve al
  // momento). Mientras se arrastra o se escribe, espera.
  Timer {
    id: settle
    interval: 800
    onTriggered: {
      if (root.writesBusy()) { settle.restart(); return }
      settle.interval = 800
      root.refreshAppearance()
    }
  }

  Process {
    id: appearanceSetProc
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: if (!running) {
      if (root.appearanceQueue.length > 0) {
        var next = root.appearanceQueue[0]
        root.appearanceQueue = root.appearanceQueue.slice(1)
        Qt.callLater(function() { appearanceSetProc.command = next; appearanceSetProc.running = true })
        return
      }
      root.appearanceBusy = false
      root.refreshAppearance()
    }
  }

  Timer {
    id: brightnessDebounce
    interval: 180
    repeat: false
    onTriggered: root.setBrightness(root.brightnessPercent)
  }

  Process {
    id: setBrightnessProc
    stdout: StdioCollector { waitForEnd: true }
    // Do NOT call refresh() after a brightness set completes. The local
    // brightnessPercent we just wrote is authoritative; re-reading via
    // `omarchy-brightness-display` races the hardware/driver and can
    // return an empty string, which the parser then coerces to 0 —
    // visible as a "bounce to zero" after h/l keypresses. External
    // brightness changes are still picked up by the 5s periodic refresh
    // and the open-time refresh.
    onRunningChanged: {
      if (running) return
      if (root.brightnessSetQueued) {
        root.setBrightness(root.pendingBrightnessPercent)
      }
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: if (!running) {
      root.refresh()
      if (root.actionQueue.length === 0) return
      var next = root.actionQueue[0]
      root.actionQueue = root.actionQueue.slice(1)
      Qt.callLater(function() { root.runAction(next) })
    }
  }

  // Applies text size via the CLI, which rewrites the shell override file;
  // Style picks the new base-size up through its own file watch, so there's
  // nothing to refresh here.
  Process {
    id: textScaleProc
    stdout: StdioCollector { waitForEnd: true }
  }

  // Clears the hover-suppression flag once the reflow triggered by a text-size
  // change has settled.
  Timer {
    id: reflowSettle
    interval: 300
    repeat: false
    onTriggered: root.reflowingText = false
  }

  // Once Style's base-size catches up to the pending choice, drop the preview
  // so the slider tracks the live value again. The change itself reflows the
  // panel, so suppress hover for a beat while it lands.
  Connections {
    target: Style
    function onFontBaseSizeChanged() {
      root.markReflowing()
      if (root.textSizePreviewIndex >= 0
          && root.nearestTextStop(Style.font.baseSize) === root.textSizePreviewIndex)
        root.textSizePreviewIndex = -1
    }
  }

  BarIconButton {
    // julss: ranura más estrecha que la de Omarchy para juntar los iconos
    // de la derecha (la flecha de la bandeja chocaba con los indicadores).
    slotSize: Style.bar.iconSlot - Style.space(4)
    id: button
    anchors.fill: parent
    bar: root.bar
    text: Quickshell.screens.length > 1 ? "󰍺" : "󰍹"
    onPressed: function(b) { root.toggle() }
    onTooltipHoveredChanged: if (tooltipHovered) root.prewarm()
    onWheelMoved: function(delta) {
      if (!root.brightnessAvailable) return
      var wheel = Util.wheelSteps(root.wheelAccumulator, delta)
      root.wheelAccumulator = wheel.remainder
      if (wheel.steps === 0) return
      root.setBrightness(root.brightnessPercent + wheel.steps * 5)
      root.showBrightnessOsd(root.brightnessPercent)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(1180))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(820))

    // Contenido perezoso: no se construye al arrancar la shell (ni una vez
    // por pantalla), sino la primera vez que hace falta; luego se conserva.
    content: PanelKeyCatcher {
      id: keyCatcher
      property alias scrollArea: scrollArea
      implicitHeight: panelColumn.implicitHeight
      anchors.fill: parent
      // Con un desplegable abierto las teclas son suyas (buscar una fuente
      // no debe mover los deslizadores).
      blocked: root.openPopups > 0
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        if (dy !== 0) root.moveCursor(dy)
        else if (dx !== 0) {
          if (root.focusSection === "brightness") root.adjustBrightness(dx * 5)
          else if (root.focusSection === "textsize") root.adjustTextSize(dx)
          else if (root.focusSection === "scale") root.moveCursorH(dx)
        }
      }
      onActivateRequested: if (root.cursorActive) root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: panelColumn.implicitHeight > height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        Binding {
          target: scrollArea.contentItem
          property: "interactive"
          value: panelColumn.implicitHeight > scrollArea.height
        }

        Column {
          id: panelColumn
          width: scrollArea.availableWidth
          spacing: Style.space(14)

          // ---------- Hero: display icon · title/status ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight)

            Text {
              id: heroIcon
              textFormat: Text.PlainText
              text: root.displays.length > 1 ? "󰍺" : "󰍹"
              color: root.fg
              font.family: root.ff
              font.pixelSize: Style.font.display
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              id: heroLabels
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                textFormat: Text.PlainText
                text: "Pantalla"
                color: root.fg
                font.family: root.ff
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
              }

              Caption {
                text: root.brightnessAvailable
                  ? root.brightnessName(brightnessSlider.dragging ? brightnessSlider.liveValue : root.brightnessPercent).toUpperCase()
                  : "BRILLO FIJO"
                font.letterSpacing: 1.2
                elide: Text.ElideRight
                width: parent.width
              }
            }
          }

          // julss: tres columnas para que quepa todo sin scroll.
          Row {
            id: columnsRow
            width: parent.width
            spacing: Style.space(24)
            readonly property real columnWidth: (width - spacing * 2) / 3

            // ============ Pantalla: brillo, texto, escala, resolución ============
            Column {
              width: columnsRow.columnWidth
              spacing: Style.space(14)

              Section {
                title: "BRILLO"
                detail: Math.round(brightnessSlider.dragging ? brightnessSlider.liveValue : root.brightnessPercent) + "%"
                visible: root.brightnessAvailable

                CursorSurface {
                  id: brightnessRow
                  width: parent.width
                  height: brightnessSlider.implicitHeight + Style.spacing.controlGap
                  hasCursor: root.cursorActive && root.focusSection === "brightness" && root.selectedIndex === -1
                  onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(brightnessRow)
                  foreground: root.fg
                  outline: true

                  PanelSlider {
                    id: brightnessSlider
                    bar: root.bar
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(6)
                    anchors.rightMargin: Style.space(6)
                    minimum: 1
                    maximum: 100
                    step: 1
                    value: root.brightnessPercent
                    integer: true
                    onMoved: function(v) { root.previewBrightness(v) }
                    onReleased: function(v) {
                      brightnessDebounce.stop()
                      root.setBrightness(v)
                    }
                  }

                  HoverHandler {
                    onHoveredChanged: if (hovered && !root.reflowingText) {
                      root.cursorActive = true
                      root.focusSection = "brightness"
                      root.selectedIndex = -1
                    }
                  }
                }
              }

              // Tamaño (omarchy-display-text-size) y tipografías.
              Section {
                title: "TEXTO"
                detail: (textSizeSlider.dragging
                         ? root.textSizeStops[Math.round(textSizeSlider.liveValue)]
                         : root.displayedTextPx()) + "px"

                CursorSurface {
                  id: textSizeRow
                  width: parent.width
                  height: textSizeSlider.implicitHeight + Style.spacing.controlGap
                  hasCursor: root.cursorActive && root.focusSection === "textsize" && root.selectedIndex === -1
                  onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(textSizeRow)
                  foreground: root.fg
                  outline: true

                  PanelSlider {
                    id: textSizeSlider
                    bar: root.bar
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(6)
                    anchors.rightMargin: Style.space(6)
                    minimum: 0
                    maximum: root.textSizeStops.length - 1
                    step: 1
                    integer: true
                    tickCount: root.textSizeStops.length
                    value: root.currentTextIndex()
                    onReleased: function(v) { root.setTextSize(root.textSizeStops[Math.round(v)]) }
                  }

                  HoverHandler {
                    onHoveredChanged: if (hovered && !root.reflowingText) {
                      root.cursorActive = true
                      root.focusSection = "textsize"
                      root.selectedIndex = -1
                    }
                  }
                }

                // Monoespaciada de Omarchy: barra, paneles, terminales y barras
                // de título (omarchy-font-set, que reinicia la shell).
                Field {
                  label: "Tipografía del sistema (barra, paneles, terminal)"
                  FontDropdown { key: "font"; options: root.appearance.fonts || []; width: parent.width }
                }

                // Interfaz de las aplicaciones GTK y Qt; la toman al abrirse.
                Field {
                  label: "Tipografía de las aplicaciones"
                  FontDropdown { key: "appFont"; options: root.appearance.appFonts || []; width: parent.width }
                }
              }

              Section {
                title: "ESCALA"
                // Only worth naming the monitor when more than one is in play.
                detail: root.enabledDisplayCount > 1 ? root.focusedMonitor : ""

                Row {
                  id: scaleRow
                  width: parent.width
                  spacing: Style.spacing.xs
                  readonly property int count: Math.max(1, root.scaleValues.length)
                  readonly property real cellWidth: (width - spacing * (count - 1)) / count

                  Repeater {
                    model: root.scaleValues

                    ScalePill {
                      required property string modelData
                      required property int index

                      scaleValue: modelData
                      scaleIndex: index
                      width: scaleRow.cellWidth
                    }
                  }
                }
              }

              Section {
                title: "RESOLUCIÓN"
                visible: root.resolutionMonitor !== null
                detail: root.resolutionMonitor ? root.resolutionMonitor.current.replace("x", "×")
                  + (root.enabledDisplayCount > 1 ? " · " + root.resolutionMonitor.name : "") : ""

                PillRow {
                  options: root.resolutionOptions
                  current: root.resolutionMonitor ? root.resolutionMonitor.current : ""
                  onPicked: function(value) { root.setResolution(value) }
                }
              }

              Section {
                title: "PANTALLAS"
                visible: root.displays.length > 1

                Repeater {
                  model: root.displays

                  MonitorRow {
                    required property var modelData
                    required property int index

                    width: parent ? parent.width : 0
                    display: modelData
                    rowIndex: index
                  }
                }
              }

              // Monitor Layout (plugin io.github.cjgarcia1229.monitor-layout)
              PanelSeparator { foreground: root.fg }

              Button {
                width: parent.width
                iconText: "󰍺"
                text: "Distribución de pantallas"
                tooltipText: "Abrir Distribución de pantallas"
                foreground: root.fg
                fontFamily: root.ff
                bordered: true
                onClicked: root.openMonitorLayout()
              }

              Section {
                title: "ESCRITORIO"

                PillRow {
                  label: "Por defecto"
                  tip: "Distribución de los escritorios nuevos o vacíos"
                  options: root.layoutModes
                  current: root.layoutState.default
                  onPicked: function(value) { root.setWorkspaceLayout("default", value) }
                }

                PillRow {
                  label: "Actual"
                  tip: "Cambia la distribución del escritorio activo (Super + L)"
                  options: root.layoutModes
                  current: root.layoutState.current
                  onPicked: function(value) { root.setWorkspaceLayout("current", value) }
                }
              }
            }

            // ============ Apariencia: temas y barra ============
            Column {
              width: columnsRow.columnWidth
              spacing: Style.space(14)

              Section {
                title: "APARIENCIA"
                detail: root.appearanceBusy ? "APLICANDO…" : ""

                Field {
                  label: "Tema de Omarchy"
                  AppearanceDropdown {
                    id: themeDropdown
                    key: "theme"
                    options: root.appearance.themes || []
                    width: parent.width - themePicker.width - parent.spacing
                  }
                  PickerButton {
                    id: themePicker
                    height: themeDropdown.height
                    iconText: "󰏘"
                    tooltipText: "Elegir tema con vista previa"
                    onClicked: root.openPicker('theme=$(omarchy-theme-switcher); [[ -n $theme ]] && omarchy-theme-set "$theme"')
                  }
                }

                // Fondo + botón para abrir ~/.config/omarchy/backgrounds/<tema>,
                // donde van los fondos extra de ese tema.
                Field {
                  label: "Fondo de pantalla"
                  AppearanceDropdown {
                    id: bgDropdown
                    key: "bg"
                    options: root.appearance.bgs || []
                    width: parent.width - bgPicker.width - bgFolder.width - parent.spacing * 2
                  }
                  PickerButton {
                    id: bgPicker
                    height: bgDropdown.height
                    iconText: "󰋩"
                    tooltipText: "Elegir fondo con vista previa"
                    onClicked: root.openPicker('background=$(omarchy-theme-bg-switcher); [[ -n $background ]] && omarchy-theme-bg-set "$background"')
                  }
                  PickerButton {
                    id: bgFolder
                    height: bgDropdown.height
                    iconText: "󰉋"
                    tooltipText: "Abrir la carpeta de fondos extra de este tema"
                    onClicked: root.openDir(["open-bg-dir"])
                  }
                }

                FolderDropdown { label: "Tema GTK"; key: "gtk"; folder: "gtk"; folderTip: "Abrir la carpeta de temas GTK (~/.local/share/themes)"; options: root.appearance.gtks || [] }
                FolderDropdown { label: "Iconos"; key: "icons"; folder: "icons"; folderTip: "Abrir la carpeta de iconos (~/.local/share/icons)"; options: root.appearance.iconThemes || [] }
                FolderDropdown { label: "Cursor"; key: "cursor"; folder: "cursors"; folderTip: "Abrir la carpeta de cursores (~/.local/share/icons)"; options: root.appearance.cursors || [] }
              }

              Section {
                title: "BARRA"

                PillRow {
                  options: root.barPositions
                  current: root.appearance.barPosition || "top"
                  onPicked: function(value) { root.setBar("bar-position", value) }
                }

                TransparencySlider { label: "Transparencia"; key: "bar-transparency"; stateKey: "barTransparency" }

                // La «T» es el color del tema (quita el propio); al cambiar
                // de tema vuelve el del tema.
                ColorPicker {
                  label: "Color de fondo"
                  setKey: "bar-color"
                  themeColor: root.appearance.themeBarColor || "#000000"
                  current: root.appearance.barColor || ""
                }
              }
            }

            // ============ Ventanas: opacidad, barra de título, animaciones ============
            Column {
              width: columnsRow.columnWidth
              spacing: Style.space(14)

              Section {
                title: "VENTANAS"

                TransparencySlider { label: "Transparencia del terminal foot"; key: "foot-transparency"; stateKey: "footTransparency" }
                TransparencySlider { label: "Transparencia de la ventana activa"; key: "win-active"; stateKey: "winActiveTransparency" }
                TransparencySlider { label: "Transparencia de las inactivas"; key: "win-inactive"; stateKey: "winInactiveTransparency" }

                ColorPicker {
                  label: "Borde activo (ventanas y paneles)"
                  setKey: "border-color"
                  themeColor: root.appearance.themeBorderColor || Color.accent
                  current: root.appearance.borderColor || ""
                }
              }

              // Barra de título que Omarchy pone a las ventanas flotantes
              // (diálogos, emergentes, Super + T).
              Section {
                title: "BARRA DE TÍTULO"
                detail: "FLOTANTES"
                visible: root.appearance.titlebarsAvailable === true

                Repeater {
                  model: root.titlebarRows

                  PillRow {
                    required property var modelData
                    readonly property bool applies: modelData.key === "show"
                      || (root.titlebarShown && (modelData.key !== "align" || root.titlebarHasTitle))

                    label: modelData.label
                    tip: modelData.tip
                    options: modelData.options
                    current: root.titlebar[modelData.key] || modelData.options[0].value
                    enabled: applies
                    opacity: applies ? 1 : 0.4
                    onPicked: function(value) { root.setBar("titlebar-" + modelData.key, value) }
                  }
                }
              }

              Section {
                title: "ANIMACIONES"

                Repeater {
                  model: root.animGroups

                  PillRow {
                    required property var modelData

                    label: modelData.label
                    tip: modelData.tip
                    options: root.animLevels
                    current: (root.displayState.animations || {})[modelData.group] || "normal"
                    onPicked: function(value) { root.setAnimation(modelData.group, value) }
                  }
                }
              }

            }
          }

          Item {
            width: parent.width
            height: Style.space(4)
          }
        }
      }
    }
  }

  // ---------- Componentes ----------

  // Texto secundario: etiquetas y valores.
  component Caption: Text {
    textFormat: Text.PlainText
    color: root.dim
    font.family: root.ff
    font.pixelSize: Style.font.caption
    font.bold: true
  }

  // Separador + cabecera (título a la izquierda, dato a la derecha) + cuerpo.
  component Section: Column {
    id: section
    property string title: ""
    property string detail: ""
    default property alias body: sectionBody.data

    width: parent ? parent.width : 0
    spacing: Style.space(14)

    PanelSeparator { foreground: root.fg }

    Column {
      id: sectionBody
      width: parent.width
      spacing: Style.space(10)

      Item {
        width: parent.width
        implicitHeight: Math.max(sectionTitle.implicitHeight, sectionDetail.implicitHeight)

        PanelSectionHeader {
          id: sectionTitle
          text: section.title
          foreground: root.fg
          fontFamily: root.ff
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
        }

        Caption {
          id: sectionDetail
          text: section.detail
          visible: text !== ""
          anchors.right: parent.right
          anchors.rightMargin: Style.space(6)
          anchors.verticalCenter: parent.verticalCenter
        }
      }
    }
  }

  // Etiqueta con una fila de controles debajo.
  component Field: Column {
    id: field
    property string label: ""
    default property alias controls: fieldRow.data

    width: parent ? parent.width : 0
    spacing: Style.spacing.labelGap

    Caption {
      text: field.label
      width: parent.width
      elide: Text.ElideRight
    }

    Row {
      id: fieldRow
      width: parent.width
      spacing: Style.spacing.xs
    }
  }

  component Pill: Button {
    fontSize: Style.font.caption
    foreground: root.fg
    fontFamily: root.ff
    horizontalPadding: Style.spacing.xs
    verticalPadding: Style.spacing.controlPaddingY
    bordered: true
  }

  // Fila de opciones excluyentes [{ value, label, tip? }], con etiqueta
  // opcional a la izquierda.
  component PillRow: Row {
    id: pillRow
    property string label: ""
    property string tip: ""
    property var options: []
    property string current: ""
    signal picked(string value)

    width: parent ? parent.width : 0
    spacing: Style.spacing.xs

    Caption {
      id: pillLabel
      visible: pillRow.label !== ""
      width: pillRow.width * 0.26
      anchors.verticalCenter: parent.verticalCenter
      text: pillRow.label
      elide: Text.ElideRight
    }

    Row {
      id: pills
      width: pillRow.width - (pillLabel.visible ? pillLabel.width + pillRow.spacing : 0)
      spacing: Style.spacing.xs
      readonly property int count: Math.max(1, pillRow.options.length)
      readonly property real cellWidth: (width - spacing * (count - 1)) / count

      Repeater {
        model: pillRow.options

        Pill {
          required property var modelData
          width: pills.cellWidth
          text: modelData.label
          tooltipText: modelData.tip || pillRow.tip
          active: pillRow.current === modelData.value
          onClicked: pillRow.picked(modelData.value)
        }
      }
    }
  }

  // Deslizador 0–100 % (barra, foot y ventanas); escribe mientras se arrastra
  // (con pausa corta) y al soltar.
  component TransparencySlider: Column {
    id: tslider
    required property string label
    required property string key
    required property string stateKey
    property int preview: -1
    readonly property int current: preview >= 0 ? preview : (root.appearance[stateKey] || 0)

    width: parent ? parent.width : 0
    spacing: Style.space(4)

    Timer {
      id: tsliderDebounce
      interval: 150
      onTriggered: root.setBar(tslider.key, tslider.preview)
    }

    Connections {
      target: root
      function onAppearanceChanged() {
        if (!tsliderControl.dragging && root.appearance[tslider.stateKey] === tslider.preview) tslider.preview = -1
      }
    }

    Item {
      width: parent.width
      implicitHeight: tsliderLabel.implicitHeight

      Caption {
        id: tsliderLabel
        text: tslider.label
      }

      Caption {
        anchors.right: parent.right
        anchors.rightMargin: Style.space(6)
        text: Math.round(tsliderControl.dragging ? tsliderControl.liveValue : tslider.current) + "%"
      }
    }

    PanelSlider {
      id: tsliderControl
      bar: root.bar
      width: parent.width - Style.space(12)
      x: Style.space(6)
      minimum: 0
      maximum: 100
      step: 5
      integer: true
      value: tslider.current
      onDraggingChanged: root.sliderDragging = dragging
      onMoved: function(v) {
        tslider.preview = Math.round(v)
        tsliderDebounce.restart()
      }
      onReleased: function(v) {
        tsliderDebounce.stop()
        tslider.preview = Math.round(v)
        root.setBar(tslider.key, Math.round(v))
      }
    }
  }

  // Muestras de la paleta del tema + campo #rrggbb.
  component ColorPicker: Column {
    id: picker
    required property string setKey
    property string label: ""
    property string themeColor: "#000000"
    property string current: ""

    width: parent ? parent.width : 0
    spacing: Style.space(10)

    function applyHex() {
      var hex = String(hexField.text || "").trim()
      if (hex.charAt(0) !== "#") hex = "#" + hex
      if (/^#[0-9a-fA-F]{6}$/.test(hex)) root.setBar(picker.setKey, hex.toLowerCase())
    }

    Caption { text: picker.label }

    Flow {
      width: parent.width
      spacing: Style.spacing.xs

      Swatch {
        setKey: picker.setKey
        swatchColor: picker.themeColor
        isTheme: true
        selected: picker.current === ""
      }

      Repeater {
        model: root.appearance.barSwatches || []

        Swatch {
          required property string modelData
          setKey: picker.setKey
          swatchColor: modelData
          selected: picker.current === modelData
        }
      }
    }

    Row {
      width: parent.width
      spacing: Style.spacing.xs

      TextField {
        id: hexField
        width: parent.width - hexApply.width - parent.spacing
        placeholderText: "#rrggbb"
        text: picker.current
        foreground: root.fg
        font.family: root.ff
        font.pixelSize: Style.font.body
        onAccepted: picker.applyHex()
      }

      Button {
        id: hexApply
        text: "Aplicar"
        height: hexField.height
        fontSize: Style.font.caption
        foreground: root.fg
        fontFamily: root.ff
        bordered: true
        onClicked: picker.applyHex()
      }
    }
  }

  component Swatch: Rectangle {
    id: swatch
    property string swatchColor: "#000000"
    property bool isTheme: false
    property bool selected: false
    property string setKey: "bar-color"

    width: Style.space(26)
    height: Style.space(26)
    radius: Style.cornerRadius
    color: swatchColor
    border.width: selected ? Math.max(2, Style.space(2)) : 1
    border.color: selected ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.35)

    // La muestra del tema lleva una «T» para distinguirla.
    Text {
      anchors.centerIn: parent
      visible: swatch.isTheme
      textFormat: Text.PlainText
      text: "T"
      color: Qt.colorEqual(swatch.swatchColor, "transparent") ? root.fg
        : ((swatch.color.r * 0.299 + swatch.color.g * 0.587 + swatch.color.b * 0.114) > 0.55 ? "#000000" : "#ffffff")
      font.family: root.ff
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: root.setBar(swatch.setKey, swatch.isTheme ? "theme" : swatch.swatchColor)
    }
  }

  // Botón cuadrado con icono junto a un desplegable.
  component PickerButton: Button {
    width: height
    foreground: root.fg
    fontFamily: root.ff
    bordered: true
  }

  // Desplegable ligado a una clave del estado. Dropdown rompe el binding de
  // `value` al elegir, así que se reasigna cada vez que llega estado nuevo.
  component AppearanceDropdown: Dropdown {
    id: appearanceDropdown
    required property string key

    showLabel: false
    foreground: root.fg
    fontFamily: root.ff
    function sync() { value = root.appearance[key] || "" }
    Component.onCompleted: sync()
    onChanged: function(v) { root.setAppearance(key, v) }
    onPopupOpenChanged: root.popupToggled(popupOpen)

    Connections {
      target: root
      function onAppearanceChanged() { appearanceDropdown.sync() }
    }
  }

  // Igual, con buscador: las listas de fuentes son largas.
  component FontDropdown: SearchableDropdown {
    id: fontDropdown
    required property string key

    showLabel: false
    placeholderText: "Buscar fuente…"
    emptyText: "Ninguna coincide"
    foreground: root.fg
    fontFamily: root.ff
    function sync() { value = root.appearance[key] || "" }
    Component.onCompleted: sync()
    onChanged: function(v) { root.setAppearance(key, v) }
    onPopupOpenChanged: root.popupToggled(popupOpen)

    Connections {
      target: root
      function onAppearanceChanged() { fontDropdown.sync() }
    }
  }

  // Desplegable con etiqueta y botón para abrir la carpeta de usuario donde
  // se instalan esos temas (julss-appearance open-dir).
  component FolderDropdown: Field {
    id: folderField
    required property string key
    property string folder: ""
    property string folderTip: ""
    property alias options: folderDropdown.options

    AppearanceDropdown {
      id: folderDropdown
      key: folderField.key
      width: parent.width - folderButton.width - parent.spacing
    }

    PickerButton {
      id: folderButton
      height: folderDropdown.height
      iconText: "󰉋"
      tooltipText: folderField.folderTip
      onClicked: root.openDir(["open-dir", folderField.folder])
    }
  }

  component ScalePill: Pill {
    id: pill
    required property string scaleValue
    required property int scaleIndex

    text: root.effectiveScale(scaleValue) + "x"
    horizontalPadding: Style.spacing.sm

    active: root.activeScaleIndex() === scaleIndex
    hasCursor: root.cursorActive && root.focusSection === "scale" && root.selectedIndex === scaleIndex

    onClicked: root.setScale(scaleValue)
    onHovered: function(isHovered) {
      if (!isHovered || root.reflowingText) return
      root.cursorActive = true
      root.focusSection = "scale"
      root.selectedIndex = pill.scaleIndex
    }
  }

  component MonitorRow: CursorSurface {
    id: monitorRow
    required property var display
    required property int rowIndex

    readonly property bool isFocused: display && display.focused
    readonly property bool canToggle: display && (!display.enabled || root.enabledDisplayCount > 1)

    hasCursor: root.cursorActive && root.focusSection === "monitors" && root.selectedIndex === rowIndex
    onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(monitorRow)
    current: isFocused
    foreground: root.fg
    fill: Style.hoverFillFor(root.fg, Color.accent)
    currentFill: Style.selectedFillFor(root.fg, Color.accent)
    implicitHeight: monitorInner.implicitHeight + Style.spacing.xl
    opacity: canToggle ? 1.0 : 0.45

    Row {
      id: monitorInner
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(6)
      anchors.rightMargin: Style.space(6)
      spacing: Style.space(8)

      Text {
        text: "󰍹"
        color: root.fg
        font.family: root.ff
        font.pixelSize: Style.font.title
        width: Style.space(22)
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        textFormat: Text.PlainText
        text: monitorRow.display.name + (monitorRow.display.focused ? " · activa" : "")
        color: root.fg
        font.family: root.ff
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
        width: parent.width - Style.space(22) - Style.space(14) - Style.space(16)
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        textFormat: Text.PlainText
        text: monitorRow.display.enabled ? "󰄬" : ""
        color: root.fg
        font.family: root.ff
        font.pixelSize: Style.font.subtitle
        width: Style.space(14)
        horizontalAlignment: Text.AlignRight
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: monitorRow.canToggle ? Qt.PointingHandCursor : Qt.ArrowCursor
      onContainsMouseChanged: if (containsMouse && !root.reflowingText) {
        root.cursorActive = true
        root.focusSection = "monitors"
        root.selectedIndex = monitorRow.rowIndex
      }
      onClicked: if (monitorRow.canToggle) root.toggleDisplay(monitorRow.display.name, monitorRow.display.enabled)
    }
  }
}
