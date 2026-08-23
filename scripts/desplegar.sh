#!/usr/bin/env bash
# ==============================================================================
# Despliegue sin cortar el servicio.
#
# La idea: levantar el relevo antes de retirar al que está sirviendo. Durante
# unos segundos conviven los dos, Traefik reparte entre ambos, y solo cuando el
# nuevo responde que está sano se retira el viejo. Si el nuevo no arranca, el
# viejo sigue en pie y nadie se entera.
#
#   ./scripts/desplegar.sh
# ==============================================================================
set -Eeuo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

[ -f .env ] || { echo "Falta el fichero .env. Copia .env.example y rellénalo."; exit 1; }

VERSION="$(git rev-parse --short HEAD 2>/dev/null || date +%Y%m%d%H%M%S)"
IMAGEN="$(grep -E '^APP_IMAGE=' .env | cut -d= -f2- || true)"
IMAGEN="${IMAGEN:-laravel-app}"
ESPERA_MAX=120

export APP_VERSION="$VERSION"

paso() { printf '\n\033[1;35m▸ %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
aviso(){ printf '  \033[33m!\033[0m %s\n' "$1"; }

contenedores_app() {
  docker ps --filter "label=com.docker.compose.service=app" \
            --filter "label=com.docker.compose.project=$(grep -E '^APP_NAME=' .env | cut -d= -f2-)" \
            --format '{{.ID}} {{.Image}}'
}

paso "Construyendo la versión $VERSION"
docker compose build app
docker tag "${IMAGEN}:${APP_VERSION}" "${IMAGEN}:anterior" 2>/dev/null || true
ok "imagen ${IMAGEN}:${VERSION}"

paso "Guardando el estado actual, por si hay que volver"
ANTERIORES="$(contenedores_app | cut -d' ' -f1 | tr '\n' ' ')"
ok "${ANTERIORES:-ninguno en marcha}"

paso "Aplicando migraciones"
# Se ejecutan ANTES de levantar el relevo, con la imagen nueva y en un
# contenedor de usar y tirar. Ojo: durante el relevo conviven el código viejo
# y el nuevo, así que una migración que borre o renombre una columna en uso
# romperá al viejo. Añadir primero, retirar en el despliegue siguiente.
docker compose run --rm --no-deps app php artisan migrate --force
ok "base de datos al día"

paso "Levantando el relevo"
docker compose up -d --no-deps --no-recreate --scale app=2 app

paso "Esperando a que el relevo responda"
transcurrido=0
while :; do
  sanos="$(docker ps --filter "label=com.docker.compose.service=app" \
                     --filter "health=healthy" --format '{{.ID}}' | wc -l | tr -d ' ')"
  [ "$sanos" -ge 2 ] && break
  if [ "$transcurrido" -ge "$ESPERA_MAX" ]; then
    aviso "el relevo no ha respondido en ${ESPERA_MAX}s. Se deshace el cambio."
    nuevo="$(contenedores_app | grep -F "${IMAGEN}:${VERSION}" | cut -d' ' -f1 || true)"
    [ -n "$nuevo" ] && docker rm -f $nuevo >/dev/null
    docker compose logs --tail=40 app || true
    echo
    echo "La versión anterior sigue sirviendo. No se ha cortado el servicio."
    exit 1
  fi
  sleep 3
  transcurrido=$((transcurrido + 3))
done
ok "sano tras ${transcurrido}s"

paso "Retirando la versión anterior"
for id in $ANTERIORES; do
  # Se marca como de retirada: su comprobación de salud empieza a responder
  # que no está disponible y Traefik deja de mandarle peticiones nuevas.
  docker exec "$id" touch /app/public/apagando 2>/dev/null || true
  # Traefik comprueba cada 3 segundos; se le dan dos vueltas de margen
  sleep 7
  # Y ahora sí, con quince segundos para terminar lo que tenga entre manos
  docker stop -t 15 "$id" >/dev/null && docker rm "$id" >/dev/null
  ok "retirado $id"
done

paso "Reiniciando colas y programador"
# Estos no admiten relevo: se reinician con la imagen nueva. Las colas esperan
# a terminar el trabajo en curso gracias a stop_grace_period.
docker compose up -d --no-deps --force-recreate worker scheduler
ok "al día"

paso "Limpiando"
docker image prune -f --filter "until=168h" >/dev/null 2>&1 || true

printf '\n\033[1;32m  Desplegada la versión %s sin cortar el servicio.\033[0m\n\n' "$VERSION"
