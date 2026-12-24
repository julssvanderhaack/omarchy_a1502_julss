#!/bin/bash
# Instala el ayudante de las teclas Fn. Ejecutar una vez con sudo.
set -euo pipefail

user=${SUDO_USER:-}
if [[ $EUID -ne 0 || -z $user || $user == root ]]; then
  echo "Ejecuta: sudo bash $0" >&2
  exit 1
fi

dir=$(dirname "$(readlink -f "$0")")
rule=$(mktemp)
trap 'rm -f "$rule"' EXIT
echo "$user ALL=(root) NOPASSWD: /usr/local/bin/julss-fnmode media, /usr/local/bin/julss-fnmode fkeys" > "$rule"
visudo -cqf "$rule"

install -Dm755 -o root -g root "$dir/julss-fnmode" /usr/local/bin/julss-fnmode
install -m440 -o root -g root "$rule" /etc/sudoers.d/julss-fnmode
echo "Listo: ya puedes cambiar las teclas Fn desde el panel del teclado."
