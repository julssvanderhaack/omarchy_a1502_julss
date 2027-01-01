// Folders as Luna draws them in its icon view: a flat shape with a slanted tab,
// in a tone just off the background, and the line symbol of the place it is.
// Shapes and colour rules are those of Luna's tiles.rs, theme.rs and
// lineicons.rs, whose place symbols are on a grid of 24.
.pragma library

var SYMBOLS = {
  home: "M4 11L12 4L20 11M6 9.5V20H18V9.5M10 20V15H14V20",
  desktop: "M6 4H18A2 2 0 0 1 20 6V13A2 2 0 0 1 18 15H6A2 2 0 0 1 4 13V6A2 2 0 0 1 6 4ZM9 20H15M12 15V20",
  documents: "M6 3H14L18 7V21H6ZM14 3V7H18M9 12H15M9 16H15",
  downloads: "M12 4V15M7 10L12 15L17 10M4 20H20",
  music: "M9 17V5L20 3V15M4 17A2.5 2.5 0 1 0 9 17A2.5 2.5 0 1 0 4 17M15 15A2.5 2.5 0 1 0 20 15A2.5 2.5 0 1 0 15 15",
  pictures: "M5 5H19A2 2 0 0 1 21 7V17A2 2 0 0 1 19 19H5A2 2 0 0 1 3 17V7A2 2 0 0 1 5 5ZM3.5 16L8 11L12 15L15 12L20.5 17.5M14.8 9A1.2 1.2 0 1 0 17.2 9A1.2 1.2 0 1 0 14.8 9",
  videos: "M5 5H19A2 2 0 0 1 21 7V17A2 2 0 0 1 19 19H5A2 2 0 0 1 3 17V7A2 2 0 0 1 5 5ZM10 9V15L15 12Z"
}

function mix(from, to, amount) {
  // Before the theme is read there are no colours yet.
  if (!from || !to) return { r: 0, g: 0, b: 0 }

  function channel(a, b) { return Math.floor((a + (b - a) * amount) * 255 + 0.5) / 255 }
  return { r: channel(from.r, to.r), g: channel(from.g, to.g), b: channel(from.b, to.b) }
}

function luminance(c) {
  if (!c) return 0
  function linear(v) { return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
  return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
}

function contrast(a, b) {
  var x = luminance(a), y = luminance(b)
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}

// The first tone on the way to white, or to black on a light theme, that stands
// out from the background enough.
function folderFill(background, foreground) {
  var base = mix(background, foreground, 0.08)
  var far = luminance(background) > 0.179 ? { r: 0, g: 0, b: 0 } : { r: 1, g: 1, b: 1 }
  for (var i = 0; i <= 255; i++) {
    var tone = mix(base, far, i / 255)
    if (contrast(tone, background) >= 1.4) return tone
  }
  return far
}

function hex(c) {
  return "#" + [c.r, c.g, c.b].map(function(v) { return ("0" + Math.round(v * 255).toString(16)).slice(-2) }).join("")
}

// An image URL of a folder this many pixels wide, which its lines keep to a
// minimum of 1.6 pixels at.
function folder(place, pixels, background, foreground) {
  var fill = folderFill(background, foreground)
  var shape = "M5.55 87A5.55 5.55 0 0 1 0 81.45V18.55A5.55 5.55 0 0 1 5.55 13H34L40.1 18.55H94.45A5.55 5.55 0 0 1 100 24.1V81.45A5.55 5.55 0 0 1 94.45 87Z"
  var symbol = ""
  if (SYMBOLS[place]) {
    var stroke = Math.max(34 * 0.068, 1.6 * 100 / pixels) / 1.7
    symbol = '<path transform="translate(29.6 32.375) scale(1.7)" d="' + SYMBOLS[place] + '" fill="none" stroke="' + hex(mix(fill, foreground, 0.6)) + '" stroke-width="' + stroke.toFixed(2) + '"/>'
  }
  return "data:image/svg+xml;utf8," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><path d="' + shape + '" fill="' + hex(fill) + '"/>' + symbol + "</svg>")
}

// What each kind of file has on its page, on a grid of 24, as Luna draws them
// (several are Folio's, MIT, David Heinemeier Hansson).
var KIND_SYMBOLS = {
  "": "M5 7H19M5 12H19M5 17H14",
  pdf: "M5 7H19M5 12H19M5 17H14",
  document: "M5 7H19M5 12H19M5 17H14",
  spreadsheet: "M5 4H19Q21 4 21 6V18Q21 20 19 20H5Q3 20 3 18V6Q3 4 5 4ZM3 9.5H21M3 14.5H21M9 9.5V20M15 9.5V20",
  presentation: "M5 4H19Q21 4 21 6V14Q21 16 19 16H5Q3 16 3 14V6Q3 4 5 4ZM12 16V19M8 21L12 19L16 21M7.5 13V11M12 13V8M16.5 13V9.5",
  image: SYMBOLS.pictures,
  video: SYMBOLS.videos,
  audio: SYMBOLS.music,
  archive: "M12 3L20 7.5V16.5L12 21L4 16.5V7.5ZM12 12L20 7.5M12 12V21M12 12L4 7.5",
  script: "M8 8L4 12L8 16M16 8L20 12L16 16M13.5 6L10.5 18",
  program: "M5 4H19Q21 4 21 6V18Q21 20 19 20H5Q3 20 3 18V6Q3 4 5 4ZM7 10L10 12.5L7 15M12 15H17"
}

// An image URL of a file of this kind: a page with a folded corner.
function file(kind, background, foreground) {
  var fill = folderFill(background, foreground)
  var page = "M24 6H60L82 28V88A6 6 0 0 1 76 94H24A6 6 0 0 1 18 88V12A6 6 0 0 1 24 6Z"
  var fold = "M60 6L82 28H66A6 6 0 0 1 60 22Z"
  return "data:image/svg+xml;utf8," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><path d="' + page + '" fill="' + hex(fill) + '"/><path d="' + fold + '" fill="' + hex(mix(fill, foreground, 0.35)) + '"/>'
    + '<path transform="translate(30.8 41) scale(1.6)" d="' + (KIND_SYMBOLS[kind] || KIND_SYMBOLS[""]) + '" fill="none" stroke="' + hex(mix(fill, foreground, 0.65)) + '" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/></svg>')
}
