.pragma library

// Lógica pura del cajón: categorías, búsqueda y operaciones sobre la
// disposición de la pantalla de inicio. La disposición es una lista de
// { type: "app", id } y { type: "folder", id, name, apps: [ids] }; todas las
// funciones de edición devuelven una lista nueva (no mutan la que reciben).

// Pestañas de abajo, en orden. "home" es la cuadrícula con carpetas.
var CATEGORIES = [
  { key: "home", label: "Inicio", icon: 0xF02DC },
  { key: "internet", label: "Internet", icon: 0xF059F },
  { key: "media", label: "Multimedia", icon: 0xF075A },
  { key: "graphics", label: "Gráficos", icon: 0xF03D8 },
  { key: "office", label: "Oficina", icon: 0xF0219 },
  { key: "dev", label: "Desarrollo", icon: 0xF0169 },
  { key: "games", label: "Juegos", icon: 0xF0297 },
  { key: "utils", label: "Utilidades", icon: 0xF1064 },
  { key: "system", label: "Sistema", icon: 0xF0493 },
  { key: "edu", label: "Educación", icon: 0xF0474 },
  { key: "other", label: "Otras", icon: 0xF003B }
]

// Categorías freedesktop → pestaña. Gana la primera de esta lista que tenga
// la app (Calculadora es Utility;Education → Utilidades).
var CATEGORY_RULES = [
  ["Game", "games"],
  ["Development", "dev"],
  ["IDE", "dev"],
  ["Office", "office"],
  ["Graphics", "graphics"],
  ["AudioVideo", "media"],
  ["Audio", "media"],
  ["Video", "media"],
  ["Network", "internet"],
  ["WebBrowser", "internet"],
  ["Utility", "utils"],
  ["Settings", "system"],
  ["System", "system"],
  ["Education", "edu"],
  ["Science", "edu"]
]

function categoryLabel(key) {
  for (var i = 0; i < CATEGORIES.length; i++)
    if (CATEGORIES[i].key === key) return CATEGORIES[i].label
  return key
}

function categoryIcon(key) {
  for (var i = 0; i < CATEGORIES.length; i++)
    if (CATEGORIES[i].key === key) return CATEGORIES[i].icon
  return 0xF003B
}

function categoryFor(app, overrides) {
  if (!app) return "other"
  if (overrides && overrides[app.id]) return overrides[app.id]
  var cats = app.categories || []
  for (var r = 0; r < CATEGORY_RULES.length; r++)
    if (cats.indexOf(CATEGORY_RULES[r][0]) >= 0) return CATEGORY_RULES[r][1]
  if (app.webapp) return "internet"
  return "other"
}

// ---------- Búsqueda ----------

// Minúsculas y sin tildes: "musica" encuentra "Música".
function fold(value) {
  var s = String(value || "").toLowerCase()
  try { s = s.normalize("NFD").replace(/[̀-ͯ]/g, "") } catch (e) { }
  return s
}

function words(value) {
  return fold(String(value || "").replace(/([a-z0-9])([A-Z])/g, "$1 $2"))
    .split(/[^a-z0-9ñ]+/).filter(function(w) { return w.length > 0 })
}

// Puntuación de una app para la consulta (ya plegada); -1 si no casa.
// Nombre que empieza por la consulta > palabra del nombre > iniciales >
// contiene > nombre genérico/palabras clave/descripción.
function score(app, query) {
  var q = fold(query).trim()
  if (!q) return 0
  var name = fold(app.name)
  var nameWords = words(app.name)
  var extra = fold([app.genericName, (app.keywords || []).join(" "), app.comment, app.id].join(" "))
  var terms = q.split(/\s+/)
  var total = 0
  for (var t = 0; t < terms.length; t++) {
    var term = terms[t]
    var s = -1
    if (name.indexOf(term) === 0) s = 100
    else if (nameWords.some(function(w) { return w.indexOf(term) === 0 })) s = 80
    else if (term.length >= 2 && nameWords.map(function(w) { return w.charAt(0) }).join("").indexOf(term) === 0) s = 70
    else if (name.indexOf(term) > 0) s = 60
    else if (words(app.genericName).some(function(w) { return w.indexOf(term) === 0 })) s = 45
    else if (extra.indexOf(term) >= 0) s = 30
    if (s < 0) return -1
    total += s
  }
  if (name === q) total += 50
  return total
}

// Sugerencias ordenadas: puntuación, luego uso, luego nombre.
function search(apps, query, usage, limit) {
  var out = []
  for (var i = 0; i < apps.length; i++) {
    var s = score(apps[i], query)
    if (s >= 0) out.push({ app: apps[i], score: s, uses: (usage && usage[apps[i].id]) ? usage[apps[i].id].n || 0 : 0 })
  }
  out.sort(function(a, b) {
    if (b.score !== a.score) return b.score - a.score
    if (b.uses !== a.uses) return b.uses - a.uses
    return compareNames(a.app, b.app)
  })
  if (limit && out.length > limit) out = out.slice(0, limit)
  return out.map(function(r) { return r.app })
}

function compareNames(a, b) {
  return fold(a.name).localeCompare(fold(b.name))
}

function byCategory(apps, key, overrides) {
  return apps.filter(function(a) { return categoryFor(a, overrides) === key }).sort(compareNames)
}

// ---------- Disposición del inicio ----------

function clone(layout) {
  return (layout || []).map(function(it) {
    return it.type === "folder" ? { type: "folder", id: it.id, name: it.name, apps: it.apps.slice() } : { type: "app", id: it.id }
  })
}

// Quita de la disposición las apps desinstaladas, añade al final (por orden
// alfabético) las nuevas y quita las carpetas vacías.
function reconcile(layout, apps) {
  var known = {}
  for (var i = 0; i < apps.length; i++) known[apps[i].id] = apps[i]
  var seen = {}
  var out = []
  var items = clone(layout)
  for (var j = 0; j < items.length; j++) {
    var it = items[j]
    if (it.type === "folder") {
      it.apps = it.apps.filter(function(id) { if (!known[id] || seen[id]) return false; seen[id] = true; return true })
      // Una carpeta recién creada empieza con una sola app; al sacar apps ya
      // la deshace detach().
      if (it.apps.length > 0) out.push(it)
    } else if (known[it.id] && !seen[it.id]) {
      seen[it.id] = true
      out.push(it)
    }
  }
  var fresh = apps.filter(function(a) { return !seen[a.id] }).sort(compareNames)
  for (var k = 0; k < fresh.length; k++) out.push({ type: "app", id: fresh[k].id })
  return out
}

function newFolderId() {
  return "f" + Date.now().toString(36) + Math.floor(Math.random() * 1000).toString(36)
}

function folderIndex(layout, folderId) {
  for (var i = 0; i < layout.length; i++)
    if (layout[i].type === "folder" && layout[i].id === folderId) return i
  return -1
}

// Dónde está una app: { index, folder } (folder = id de carpeta o "").
function locate(layout, appId) {
  for (var i = 0; i < layout.length; i++) {
    var it = layout[i]
    if (it.type === "app" && it.id === appId) return { index: i, folder: "" }
    if (it.type === "folder" && it.apps.indexOf(appId) >= 0) return { index: i, folder: it.id }
  }
  return { index: -1, folder: "" }
}

// Saca una app de donde esté. Si su carpeta se queda con una sola app, la
// carpeta se convierte en esa app (como en el iPhone).
function detach(layout, appId) {
  var out = clone(layout)
  var at = locate(out, appId)
  if (at.index < 0) return out
  if (!at.folder) {
    out.splice(at.index, 1)
    return out
  }
  var folder = out[at.index]
  folder.apps.splice(folder.apps.indexOf(appId), 1)
  if (folder.apps.length === 1) out[at.index] = { type: "app", id: folder.apps[0] }
  else if (folder.apps.length === 0) out.splice(at.index, 1)
  return out
}

// Mueve el elemento de inicio `from` para que quede en la posición `to`
// (índice de inserción en la lista original, 0..length).
function moveItem(layout, from, to) {
  var out = clone(layout)
  if (from < 0 || from >= out.length) return out
  var it = out.splice(from, 1)[0]
  if (to > from) to -= 1
  to = Math.max(0, Math.min(out.length, to))
  out.splice(to, 0, it)
  return out
}

// Suelta el elemento `from` encima de `target`: app sobre app crea carpeta,
// app sobre carpeta la mete dentro, carpeta sobre carpeta las fusiona.
// Devuelve { layout, folder } con el id de la carpeta resultante.
function merge(layout, from, target, name) {
  var out = clone(layout)
  if (from === target || from < 0 || target < 0 || from >= out.length || target >= out.length) return { layout: out, folder: "" }
  var dragged = out[from]
  var dest = out[target]
  var moving = dragged.type === "folder" ? dragged.apps : [dragged.id]
  var folderId
  if (dest.type === "folder") {
    dest.apps = dest.apps.concat(moving)
    folderId = dest.id
  } else {
    folderId = newFolderId()
    out[target] = { type: "folder", id: folderId, name: name || "Carpeta", apps: [dest.id].concat(moving) }
  }
  out.splice(from, 1)
  return { layout: out, folder: folderId }
}

// Mete una app (esté donde esté) en una carpeta existente.
function addToFolder(layout, appId, folderId) {
  var at = locate(layout, appId)
  if (at.folder === folderId) return clone(layout)
  var out = detach(layout, appId)
  var fi = folderIndex(out, folderId)
  if (fi < 0) return clone(layout)
  out[fi].apps.push(appId)
  return out
}

// Carpeta nueva con una app, en el sitio que ocupaba la app.
function newFolderWith(layout, appId, name) {
  var at = locate(layout, appId)
  var out = detach(layout, appId)
  var id = newFolderId()
  var pos = at.index < 0 ? out.length : Math.min(at.index, out.length)
  // Si la app estaba en una carpeta, la nueva va justo detrás de esa carpeta.
  if (at.folder) {
    var fi = folderIndex(out, at.folder)
    pos = fi >= 0 ? fi + 1 : pos
  }
  out.splice(pos, 0, { type: "folder", id: id, name: name || "Carpeta", apps: [appId] })
  return { layout: out, folder: id }
}

// Saca una app de su carpeta y la deja justo detrás de ella en el inicio.
function removeFromFolder(layout, appId) {
  var at = locate(layout, appId)
  if (!at.folder) return clone(layout)
  var out = detach(layout, appId)
  var fi = folderIndex(out, at.folder)
  var pos = fi >= 0 ? fi + 1 : Math.min(at.index + 1, out.length)
  out.splice(pos, 0, { type: "app", id: appId })
  return out
}

function moveInFolder(layout, folderId, from, to) {
  var out = clone(layout)
  var fi = folderIndex(out, folderId)
  if (fi < 0) return out
  var apps = out[fi].apps
  if (from < 0 || from >= apps.length) return out
  var id = apps.splice(from, 1)[0]
  if (to > from) to -= 1
  apps.splice(Math.max(0, Math.min(apps.length, to)), 0, id)
  return out
}

function renameFolder(layout, folderId, name) {
  var out = clone(layout)
  var fi = folderIndex(out, folderId)
  if (fi >= 0) out[fi].name = String(name || "").trim() || "Carpeta"
  return out
}

// Deshace una carpeta: sus apps quedan sueltas en su lugar.
function dissolve(layout, folderId) {
  var out = clone(layout)
  var fi = folderIndex(out, folderId)
  if (fi < 0) return out
  var apps = out[fi].apps.map(function(id) { return { type: "app", id: id } })
  Array.prototype.splice.apply(out, [fi, 1].concat(apps))
  return out
}

// Agrupa las apps sueltas en carpetas por categoría (si hay al menos 2 de esa
// categoría). Las carpetas que ya existían se respetan; si ya hay una carpeta
// con el nombre de la categoría, las apps van a esa.
function autoGroup(layout, appsById, overrides) {
  var out = clone(layout)
  var groups = {}
  var order = []
  for (var i = 0; i < out.length; i++) {
    var it = out[i]
    if (it.type !== "app") continue
    var cat = categoryFor(appsById[it.id], overrides)
    if (!groups[cat]) { groups[cat] = []; order.push(cat) }
    groups[cat].push(it.id)
  }
  var result = []
  var placed = {}
  var byName = {}
  for (var j = 0; j < out.length; j++)
    if (out[j].type === "folder") byName[fold(out[j].name)] = out[j]
  for (var k = 0; k < out.length; k++) {
    var item = out[k]
    if (item.type === "folder") { result.push(item); continue }
    var c = categoryFor(appsById[item.id], overrides)
    var members = groups[c]
    var existing = byName[fold(categoryLabel(c))]
    if (existing) { existing.apps.push(item.id); continue }
    if (members.length < 2) { result.push(item); continue }
    if (placed[c]) continue
    placed[c] = true
    var sorted = members.slice().sort(function(a, b) { return compareNames(appsById[a], appsById[b]) })
    result.push({ type: "folder", id: newFolderId() + c, name: categoryLabel(c), apps: sorted })
  }
  return result
}

// Todo suelto y en orden alfabético.
function flatten(apps) {
  return apps.slice().sort(compareNames).map(function(a) { return { type: "app", id: a.id } })
}

// Nombre sugerido para una carpeta nueva hecha con estas apps: la categoría
// común si la comparten, si no "Carpeta".
function suggestFolderName(ids, appsById, overrides) {
  var cat = ""
  for (var i = 0; i < ids.length; i++) {
    var c = categoryFor(appsById[ids[i]], overrides)
    if (cat && c !== cat) return "Carpeta"
    cat = c
  }
  return cat && cat !== "other" ? categoryLabel(cat) : "Carpeta"
}
