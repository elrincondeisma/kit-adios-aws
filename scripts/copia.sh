#!/usr/bin/env bash
# ==============================================================================
# Copia de seguridad que se comprueba sola.
#
# Un fichero de copia no vale nada hasta que alguien demuestra que se puede
# restaurar. Casi todo el mundo lo descubre el día que lo necesita. Aquí, cada
# copia se restaura sobre una base de datos temporal y se cuentan las tablas
# antes de darla por buena.
#
#   ./scripts/copia.sh
# ==============================================================================
set -Eeuo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
set -a; . ./.env; set +a

DESTINO="${BACKUP_PATH:-./copias}"
CONSERVAR="${BACKUP_KEEP_DAYS:-14}"
SELLO="$(date +%Y-%m-%d_%H%M%S)"
mkdir -p "$DESTINO"

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
fallo(){ printf '  \033[31m✗\033[0m %s\n' "$1"; exit 1; }

# --- Base de datos ------------------------------------------------------------
SQL="$DESTINO/bd_${SELLO}.sql.gz"
# --single-transaction evita bloquear las tablas mientras se copia
docker compose exec -T -e MYSQL_PWD="${DB_ROOT_PASSWORD}" mysql mysqldump \
  --single-transaction --quick --routines --triggers --events \
  --default-character-set=utf8mb4 \
  -u root "${DB_DATABASE}" \
  | gzip -9 > "$SQL"

[ -s "$SQL" ] || fallo "el volcado ha salido vacío"
ok "base de datos · $(du -h "$SQL" | cut -f1)"

# --- La prueba de que sirve ---------------------------------------------------
# Se restaura sobre un esquema de usar y tirar y se cuentan las tablas. Si esto
# falla, la copia no vale y es mejor saberlo hoy que el día del desastre.
PRUEBA="verificacion_$(date +%s)"
docker compose exec -T -e MYSQL_PWD="${DB_ROOT_PASSWORD}" mysql mysql -u root \
  -e "create database \`${PRUEBA}\`;" 2>/dev/null

if gunzip -c "$SQL" | docker compose exec -T -e MYSQL_PWD="${DB_ROOT_PASSWORD}" mysql \
     mysql -u root "${PRUEBA}" 2>/dev/null; then
  TABLAS="$(docker compose exec -T -e MYSQL_PWD="${DB_ROOT_PASSWORD}" mysql mysql -N -B -u root \
    -e "select count(*) from information_schema.tables where table_schema='${PRUEBA}';" 2>/dev/null | tr -d '\r')"
else
  TABLAS=0
fi
docker compose exec -T -e MYSQL_PWD="${DB_ROOT_PASSWORD}" mysql mysql -u root \
  -e "drop database if exists \`${PRUEBA}\`;" 2>/dev/null

[ "${TABLAS:-0}" -gt 0 ] || fallo "la copia no se puede restaurar: 0 tablas. NO SIRVE."
ok "restauración comprobada · ${TABLAS} tablas"

# --- Ficheros subidos ---------------------------------------------------------
FICHEROS="$DESTINO/ficheros_${SELLO}.tar.gz"
docker run --rm \
  -v "$(docker volume ls -q --filter name="${APP_NAME}_storage" | head -1)":/datos:ro \
  -v "$(cd "$DESTINO" && pwd)":/salida \
  alpine tar czf "/salida/$(basename "$FICHEROS")" -C /datos . 2>/dev/null \
  && ok "ficheros · $(du -h "$FICHEROS" | cut -f1)" \
  || printf '  \033[33m!\033[0m sin ficheros que copiar todavía\n'

# --- Fuera del servidor -------------------------------------------------------
# Una copia que vive en la misma máquina que los datos no es una copia: si se
# pierde el servidor, se pierden las dos.
if [ -n "${BACKUP_REMOTE:-}" ] && command -v rclone >/dev/null; then
  rclone copy "$DESTINO" "${BACKUP_REMOTE}" --include "*_${SELLO}.*" --quiet \
    && ok "enviada a ${BACKUP_REMOTE}"
else
  printf '  \033[33m!\033[0m solo hay copia local. Configura BACKUP_REMOTE para sacarla del servidor.\n'
fi

# --- Rotación -----------------------------------------------------------------
find "$DESTINO" -name 'bd_*.sql.gz'       -mtime +"$CONSERVAR" -delete
find "$DESTINO" -name 'ficheros_*.tar.gz' -mtime +"$CONSERVAR" -delete
ok "conservando ${CONSERVAR} días"

printf '\n  Copia %s lista y verificada.\n\n' "$SELLO"
