#!/bin/bash
# Ir a la app que mandó una notificación del panel: enfoca su ventana si ya
# está abierta, si no la lanza.
#   open-app.sh <app> <appIcon> <webHost> <execArgvJson>
# webHost = "web.whatsapp.com" etc. para notificaciones de web-apps de Chromium.
# execArgvJson = acción propia (omarchy-action); si viene, se ejecuta tal cual.

app="$1" app_icon="$2" host="$3" exec_json="$4"

if [[ -n $exec_json && $exec_json != "[]" ]]; then
  mapfile -d '' -t argv < <(jq -j '.[] | . + "\u0000"' <<<"$exec_json" 2>/dev/null)
  # Proceso caído: diagnosticar con un agente que tenga tokens.
  [[ ${argv[0]:-} == omarchy-agent-crash && -x $HOME/.local/bin/julss-agent-crash ]] && argv[0]=$HOME/.local/bin/julss-agent-crash
  ((${#argv[@]})) && exec setsid "${argv[@]}"
fi

clients=$(hyprctl clients -j)

focus() { # $1 = jq filter over a client ($v = datos, nunca código), $2 = JSON de $v
  local addr
  addr=$(jq -r --argjson v "$2" "[.[] | select($1)][0].address // empty" <<<"$clients")
  [[ -n $addr ]] || return 1
  hyprctl dispatch "hl.dsp.focus({ window = \"address:$addr\" })" >/dev/null 2>&1 ||
    hyprctl dispatch focuswindow "address:$addr" >/dev/null
  exit 0
}

launch_desktop() {
  # Ids con espacios (juegos de Steam, etc.) no son ids válidos para uwsm.
  [[ $(basename "$1") == *" "* ]] && exec setsid gio launch "$1"
  exec setsid uwsm-app -- "$(basename "$1")"
}

app_dirs=("${XDG_DATA_HOME:-$HOME/.local/share}/applications")
IFS=: read -ra sys <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
for d in "${sys[@]}"; do app_dirs+=("$d/applications"); done
desktops() { find "${app_dirs[@]}" -maxdepth 1 -name '*.desktop' 2>/dev/null; }

if [[ -n $host ]]; then
  # Web-app de Chromium: ventana propia con clase chrome-<host>__-<perfil>.
  focus '(.class | startswith($v)) or (.initialClass | startswith($v))' "$(jq -n --arg v "chrome-${host}__" '$v')"
  file=$(desktops | xargs -r -d '\n' grep -l -- "^Exec=.*$host" 2>/dev/null | head -n1)
  [[ -n $file ]] && launch_desktop "$file"
  # Pestaña normal del navegador: ir al navegador, o abrir la web.
  b=$(tr '[:upper:]' '[:lower:]' <<<"$app")
  focus '(.class | ascii_downcase) == $v' "$(jq -n --arg v "$b" '$v')"
  exec setsid xdg-open "https://$host/"
fi

lower=$(tr '[:upper:]' '[:lower:]' <<<"$app")
squashed=${lower// /}
first=${lower%% *}

# .desktop de la app: por nombre, por id, o por el icono si es un nombre.
file=""
icon_id=""
[[ -n $app_icon && $app_icon != /* && $app_icon != *://* ]] && icon_id="$app_icon"
while read -r f; do
  id=$(basename "$f" .desktop)
  name=$(grep -m1 '^Name=' "$f" | cut -d= -f2- | tr '[:upper:]' '[:lower:]')
  if [[ ${id,,} == "${icon_id,,}" && -n $icon_id ]] || [[ $name == "$lower" ]] || [[ ${id,,} == "$squashed" ]]; then
    file="$f"; break
  fi
  [[ -z $file && -n $first && ${#first} -ge 4 && ( $name == "$first" || ${id,,} == *".$first"* || ${id,,} == "$first"* ) ]] && cand="${cand:-$f}"
done < <(desktops)
file="${file:-$cand}"

classes=("$squashed" "$first")
if [[ -n $file ]]; then
  wm=$(grep -m1 '^StartupWMClass=' "$file" | cut -d= -f2-)
  classes+=("$(basename "$file" .desktop)" "$wm")
fi
[[ -n $icon_id ]] && classes+=("$icon_id")

wanted=()
for c in "${classes[@]}"; do
  c=${c,,}
  [[ -z $c || ${#c} -lt 3 ]] && continue
  wanted+=("$c")
done
((${#wanted[@]})) && focus '(.class | ascii_downcase) as $c | (.initialClass | ascii_downcase) as $i | any($v[]; . == $c or . == $i)' \
  "$(jq -n '$ARGS.positional' --args -- "${wanted[@]}")"
# Parecido más laxo: la clase contiene el nombre (org.telegram.desktop ↔ telegram).
[[ ${#first} -ge 4 ]] && focus '(.class | ascii_downcase | contains($v))' "$(jq -n --arg v "$first" '$v')"

[[ -n $file ]] && launch_desktop "$file"
exit 1
