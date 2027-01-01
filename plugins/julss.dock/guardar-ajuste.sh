#!/bin/bash

# Guarda ajustes del dock en shell.json: guardar-ajuste.sh clave json [clave json…]
# Con «null» se quita la clave, que vuelve a su valor de fábrica.

set -euo pipefail
source omarchy-shell-config

# Dos guardados a la vez partirían del mismo fichero y se perdería uno.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/julss-dock-ajustes.lock"
flock 9

changes='{}'
while (( $# >= 2 )); do
  changes=$(jq -c --arg key "$1" --argjson value "$2" '. + {($key): $value}' <<<"$changes")
  shift 2
done
commit "$NORMALIZE | .dock = (((.dock // {}) + \$changes) | with_entries(select(.value != null)))" --argjson changes "$changes"
