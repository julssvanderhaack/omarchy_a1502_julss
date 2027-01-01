// What a folder kept in the dock holds: read from find's output, and put in the
// order the folder is set to.
.pragma library

// The kinds files are told apart by.
var KINDS = [
  { id: "pdf", suffixes: /^pdf$/i },
  { id: "document", suffixes: /^(docx?|odt|rtf|xopp)$/i },
  { id: "spreadsheet", suffixes: /^(xlsx?|ods|csv)$/i },
  { id: "presentation", suffixes: /^(pptx?|odp)$/i },
  { id: "image", suffixes: /^(png|jpe?g|webp|gif|bmp|svg|heic|heif|avif|jxl|tiff?|ico)$/i },
  { id: "video", suffixes: /^(mp4|mkv|avi|mov|webm|m4v|wmv|mpe?g|ogv|flv)$/i },
  { id: "audio", suffixes: /^(mp3|flac|ogg|opus|wav|m4a|aac|wma)$/i },
  { id: "archive", suffixes: /^(zip|gz|xz|zst|bz2|7z|rar|tar|deb|rpm|pkg|apk|flatpak|iso)$/i },
  { id: "script", suffixes: /^(sh|py|lua|js|rs|c|cpp|h|qml)$/i },
  { id: "program", suffixes: /^(appimage|run|bin)$/i }
]
// Those that can show what is in them rather than an icon.
var PICTURED = ["pdf", "document", "spreadsheet", "presentation", "image", "video", "audio"]

function kindIndex(suffix) {
  for (var i = 0; i < KINDS.length; i++) {
    if (KINDS[i].suffixes.test(suffix)) return i
  }
  return -1
}

function kindOf(suffix) {
  var index = kindIndex(suffix)
  return index < 0 ? "" : KINDS[index].id
}

function canPicture(entry) {
  return !!entry && !entry.isDir && PICTURED.indexOf(kindOf(entry.suffix)) >= 0
}

// What find prints for each thing in the folder. A name is the one field that
// could hold anything but a slash, so slashes separate them all.
var FORMAT = "%Y/%T@/%C@/%B@/%s/%f/"

function parse(folder, raw) {
  var fields = String(raw).split("/")
  var base = folder === "/" ? "/" : folder + "/"
  var entries = []
  for (var i = 0; i + 5 < fields.length; i += 6) {
    var name = fields[i + 5]
    var dot = name.lastIndexOf(".")
    var modified = Number(fields[i + 1]) || 0
    entries.push({
      name: name,
      path: base + name,
      isDir: fields[i] === "d",
      suffix: dot > 0 ? name.slice(dot + 1) : "",
      modified: modified,
      // A file's own times change when it is moved or renamed into place,
      // which is as near to when it was added as they tell.
      added: Number(fields[i + 2]) || modified,
      created: Number(fields[i + 3]) || modified,
      size: Number(fields[i + 4]) || 0
    })
  }
  return entries
}

// By name as people order them: 2 before 10, and case aside.
function compareNames(a, b) {
  var x = a.name.toLowerCase().match(/\d+|\D+/g) || []
  var y = b.name.toLowerCase().match(/\d+|\D+/g) || []
  for (var i = 0; i < Math.min(x.length, y.length); i++) {
    if (x[i] === y[i]) continue
    var numbers = /^\d/.test(x[i]) && /^\d/.test(y[i])
    var order = numbers ? Number(x[i]) - Number(y[i]) : x[i].localeCompare(y[i])
    if (order !== 0) return order
  }
  return x.length - y.length
}

function kindRank(entry) {
  if (entry.isDir) return -1
  var index = kindIndex(entry.suffix)
  return index < 0 ? KINDS.length : index
}

function sorted(entries, sort) {
  return entries.slice().sort(function(a, b) {
    if (sort === "modified" || sort === "created" || sort === "added") return b[sort] - a[sort] || compareNames(a, b)
    if (sort === "kind") return kindRank(a) - kindRank(b) || a.suffix.toLowerCase().localeCompare(b.suffix.toLowerCase()) || compareNames(a, b)
    return compareNames(a, b)
  })
}

// The name a picture is known by: a file that changes gets another.
function pictureKey(entry) { return entry.path + "|" + entry.modified }
