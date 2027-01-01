#!/bin/bash

# Lo que el dock necesita saber de sus apps, y solo de ellas:
#   iconos.sh nombre…
#     icon<TAB>nombre<TAB>ruta    el mejor fichero para ese icono
#     click<TAB>modo<TAB>id       su X-Omarchy-Dock-Click, de cualquier app
# Elige los iconos con el mismo criterio que la AppLibrary de Omarchy, que los
# lista todos: SVG antes que PNG, el orden de las carpetas XDG, Adwaita y
# hicolor antes que otros temas, y el PNG más grande.

data="${XDG_DATA_HOME:-$HOME/.local/share}"
IFS=":" read -ra system <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"

declare -A seen=()
for dir in "$data" "${system[@]}" "$HOME/.nix-profile/share"; do
  [[ -d $dir/applications ]] || continue
  while IFS= read -r file; do
    id=${file#"$dir/applications/"}
    id=${id%.desktop}
    id=${id//\//-}
    [[ -n ${seen[$id]+set} ]] && continue
    seen[$id]=1
    mode=$(sed -n 's/\r$//; s/^X-Omarchy-Dock-Click=//p' "$file" | head -n 1)
    printf 'click\t%s\t%s\n' "$mode" "$id"
  done < <(grep -rlE --include='*.desktop' '^X-Omarchy-Dock-Click=' "$dir/applications" 2>/dev/null)
done

(( $# )) || exit 0
shopt -s nullglob

# Una línea por icono encontrado, con la carpeta XDG de la que sale delante. Se
# prueban las rutas en las que puede estar: recorrer los temas enteros, con sus
# decenas de miles de ficheros, tarda diez veces más.
dir=0
{
  for base in "$HOME/.icons" "$data/icons" "${system[@]/%//icons}"; do
    (( ++dir ))
    for folder in "$base"/*/*/{apps,devices} "$base"/*/{apps,devices}/* "$base"/*/{apps,devices}; do
      for name in "$@"; do
        for file in "$folder/$name".{svg,png}; do
          [[ -f $file ]] && printf '%s\t%s\n' "$dir" "$file"
        done
      done
    done
    for file in "$base"/*/*/mimetypes/application-x-executable.png; do printf '%s\t%s\n' "$dir" "$file"; done
  done
  for name in "$@"; do
    for file in "/usr/share/pixmaps/$name".{svg,png}; do
      [[ -f $file ]] && printf '%s\t%s\n' "$(( dir + 1 ))" "$file"
    done
  done
} | awk -F'\t' '
  {
    dir = $1 + 0; path = $2
    name = path; sub(/^.*\//, "", name); sub(/\.[^.]+$/, "", name)
    png = path !~ /\.svg$/
    tier = (path ~ /\/(Adwaita|AdwaitaLegacy|hicolor)\//) ? 0 : (path ~ /\/HighContrast\//) ? 2 : 1
    size = match(path, /\/[0-9]+x[0-9]+[@\/]/) ? substr(path, RSTART + 1) + 0 : 0
    # Entre SVG iguales, el primero que encontraría la AppLibrary.
    if (!png) size = -size
    if (!(name in best) || (!png && is_png[name]) \
        || (png == is_png[name] && (dir < in_dir[name] || (dir == in_dir[name] && (tier < in_tier[name] || (tier == in_tier[name] && size > in_size[name])))))) {
      best[name] = path; is_png[name] = png; in_dir[name] = dir; in_tier[name] = tier; in_size[name] = size
    }
  }
  END { for (name in best) printf "icon\t%s\t%s\n", name, best[name] }
'
