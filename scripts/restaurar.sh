#!/usr/bin/env bash
# ==============================================================================
# Restaurar una copia.
#
#   ./scripts/restaurar.sh              lista lo que hay
#   ./scripts/restaurar.sh 2026-08-24_0300
# ==============================================================================
set -Eeuo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
set -a; . ./.env; set +a
DESTINO="${BACKUP_PATH:-./copias}"

if [ $# -eq 0 ]; then
  echo "Copias disponibles:"
  ls -1 "$DESTINO"/bd_*.sql.gz 2>/dev/null \
    | sed -E 's|.*/bd_(.*)\.sql\.gz|  \1|' || echo "  (ninguna)"
  echo
  echo "Uso: $0 <sello>"
  exit 0
fi

SELLO="$1"
SQL="$DESTINO/bd_${SELLO}.sql.gz"
[ -f "$SQL" ] || { echo "No existe $SQL"; exit 1; }

echo
echo "  Vas a SUSTITUIR la base de datos '${DB_DATABASE}' por la copia ${SELLO}."
echo "  Lo que haya ahora se perderá."
echo
printf "  Escribe el nombre de la base de datos para confirmar: "
read -r confirmacion
[ "$confirmacion" = "${DB_DATABASE}" ] || { echo "  Cancelado."; exit 1; }

# Las colas se paran: restaurar con trabajos en marcha deja la cola apuntando a
# filas que ya no existen
docker compose stop worker scheduler >/dev/null

gunzip -c "$SQL" | docker compose exec -T -e MYSQL_PWD="${DB_ROOT_PASSWORD}" mysql \
  mysql -u root "${DB_DATABASE}"

FICHEROS="$DESTINO/ficheros_${SELLO}.tar.gz"
if [ -f "$FICHEROS" ]; then
  docker run --rm \
    -v "$(docker volume ls -q --filter name="${APP_NAME}_storage" | head -1)":/datos \
    -v "$(cd "$DESTINO" && pwd)":/entrada:ro \
    alpine sh -c "rm -rf /datos/* && tar xzf /entrada/$(basename "$FICHEROS") -C /datos"
fi

docker compose start worker scheduler >/dev/null
docker compose exec -T app php artisan cache:clear >/dev/null 2>&1 || true

printf '\n  Restaurada la copia %s.\n\n' "$SELLO"
