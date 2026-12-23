#!/usr/bin/env bash
# Arma en GitHub el instalador para el cliente: un solo .exe con el programa y sus datos.
#
# Uso:
#   script/desktop/armar_instalador_cliente.sh 1.0.2 [base.sqlite3]
#
# La base, por defecto, es la que genera script/migrate_from_ec2.sh. Viaja en un release en
# borrador, que solo ve quien puede escribir en el repo: no pasa por un commit ni por los
# artefactos. El workflow la borra de ahí cuando deja listo MulticarnesSetup-cliente.exe.
set -euo pipefail

VERSION="${1:?Uso: $0 version [base.sqlite3]}"
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
BASE="${2:-$RAIZ/tmp_migrate/data/production.sqlite3}"
[ -s "$BASE" ] || { echo "No existe $BASE" >&2; exit 1; }

# VACUUM INTO incluye lo que haya quedado en el -wal, que una copia común perdería.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
sqlite3 "$BASE" "VACUUM INTO '$TMP/production.sqlite3'"

consulta() { sqlite3 "$TMP/production.sqlite3" "$1"; }
[ "$(consulta 'PRAGMA integrity_check')" = ok ] || { echo "La base está dañada." >&2; exit 1; }
[ -z "$(consulta 'PRAGMA foreign_key_check')" ] || { echo "La base tiene referencias rotas." >&2; exit 1; }
[ "$(consulta 'SELECT count(*) FROM users WHERE active')" -gt 0 ] || { echo "La base no tiene usuarios activos: nadie podría entrar." >&2; exit 1; }
[ "$(consulta 'SELECT count(*) FROM employees')" -gt 0 ] || { echo "La base no tiene empleados. ¿Es la correcta?" >&2; exit 1; }

echo "Empleados:         $(consulta 'SELECT count(*) FROM employees')"
echo "Nóminas:           $(consulta 'SELECT count(*) FROM payrolls')"
echo "Última marcación:  $(consulta "SELECT coalesce(max(date), 'ninguna') FROM events")"

cd "$RAIZ"
RAMA="$(git branch --show-current)"
RELEASE="cliente-$VERSION-$(date +%Y%m%d-%H%M%S)"
gh release create "$RELEASE" "$TMP/production.sqlite3" --draft --target "$RAMA" \
  --title "Multicarnes $VERSION para el cliente" --notes "Instalador con los datos del cliente."
gh workflow run build-windows.yml --ref "$RAMA" -f version="$VERSION" -f datos="$RELEASE"
echo "En unos 15 minutos queda MulticarnesSetup-cliente.exe en el borrador $RELEASE."
