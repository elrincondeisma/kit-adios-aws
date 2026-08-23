#!/usr/bin/env bash
# ==============================================================================
# Revisión de todo lo que suele fallar, en un vistazo.
#
#   ./scripts/comprobar.sh
# ==============================================================================
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
set -a; . ./.env 2>/dev/null; set +a

FALLOS=0
bien()  { printf '  \033[32m✓\033[0m %-34s %s\n' "$1" "${2:-}"; }
mal()   { printf '  \033[31m✗\033[0m %-34s %s\n' "$1" "${2:-}"; FALLOS=$((FALLOS+1)); }
duda()  { printf '  \033[33m!\033[0m %-34s %s\n' "$1" "${2:-}"; }
titulo(){ printf '\n\033[1;35m%s\033[0m\n' "$1"; }

titulo "Configuración"
[ -f .env ] && bien ".env" "presente" || mal ".env" "no existe"
grep -q '^APP_KEY=base64:' .env 2>/dev/null \
  && bien "clave de la aplicación" "generada" \
  || mal "clave de la aplicación" "ejecuta: php artisan key:generate"
if grep -qE '^APP_DEBUG=(true|1)' .env 2>/dev/null; then
  mal "modo depuración" "ACTIVADO · enseña rutas y credenciales en cada error"
else
  bien "modo depuración" "desactivado"
fi
for clave in DB_PASSWORD DB_ROOT_PASSWORD REDIS_PASSWORD; do
  valor="$(grep -E "^${clave}=" .env 2>/dev/null | cut -d= -f2-)"
  if [ -z "$valor" ]; then mal "$clave" "vacía"
  elif [ "${#valor}" -lt 16 ]; then duda "$clave" "solo ${#valor} caracteres"
  else bien "$clave" "${#valor} caracteres"; fi
done

titulo "Servicios"
for s in traefik app worker scheduler mysql redis; do
  estado="$(docker compose ps --format '{{.State}}' "$s" 2>/dev/null | head -1)"
  salud="$(docker compose ps --format '{{.Health}}' "$s" 2>/dev/null | head -1)"
  case "$estado" in
    running) [ "$salud" = "unhealthy" ] && mal "$s" "en marcha pero no responde" \
                                        || bien "$s" "${salud:-en marcha}" ;;
    "")      mal "$s" "no existe" ;;
    *)       mal "$s" "$estado" ;;
  esac
done

titulo "Dominio y certificado"
if [ -n "${APP_DOMAIN:-}" ]; then
  IP_DOMINIO="$(getent hosts "$APP_DOMAIN" 2>/dev/null | awk '{print $1}' | head -1)"
  IP_SERVIDOR="$(curl -fsS --max-time 6 https://api.ipify.org 2>/dev/null || echo '')"
  if [ -z "$IP_DOMINIO" ]; then mal "$APP_DOMAIN" "no resuelve"
  elif [ "$IP_DOMINIO" = "$IP_SERVIDOR" ]; then bien "$APP_DOMAIN" "apunta aquí ($IP_DOMINIO)"
  else duda "$APP_DOMAIN" "apunta a $IP_DOMINIO, no a $IP_SERVIDOR"; fi

  CADUCA="$(echo | openssl s_client -servername "$APP_DOMAIN" -connect "$APP_DOMAIN:443" 2>/dev/null \
            | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)"
  if [ -n "$CADUCA" ]; then
    RESTAN=$(( ( $(date -d "$CADUCA" +%s 2>/dev/null || date -jf '%b %d %T %Y %Z' "$CADUCA" +%s 2>/dev/null) - $(date +%s) ) / 86400 ))
    [ "$RESTAN" -lt 15 ] && duda "certificado" "caduca en ${RESTAN} días" \
                         || bien "certificado" "válido ${RESTAN} días más"
  else
    mal "certificado" "no se pudo leer"
  fi

  CODIGO="$(curl -fsS -o /dev/null -w '%{http_code}' --max-time 10 "https://${APP_DOMAIN}/up" 2>/dev/null)"
  [ "$CODIGO" = "200" ] && bien "la aplicación responde" "HTTPS 200" \
                        || mal "la aplicación responde" "código ${CODIGO:-sin respuesta}"
fi

titulo "Copias de seguridad"
DESTINO="${BACKUP_PATH:-./copias}"
ULTIMA="$(ls -1t "$DESTINO"/bd_*.sql.gz 2>/dev/null | head -1)"
if [ -z "$ULTIMA" ]; then
  mal "copias" "no hay ninguna"
else
  HORAS=$(( ( $(date +%s) - $(stat -c %Y "$ULTIMA" 2>/dev/null || stat -f %m "$ULTIMA") ) / 3600 ))
  [ "$HORAS" -gt 48 ] && duda "última copia" "hace ${HORAS} h" \
                      || bien "última copia" "hace ${HORAS} h · $(du -h "$ULTIMA" | cut -f1)"
fi
[ -n "${BACKUP_REMOTE:-}" ] && bien "copia fuera del servidor" "$BACKUP_REMOTE" \
                            || duda "copia fuera del servidor" "sin configurar · si se pierde la máquina, se pierde todo"
crontab -l 2>/dev/null | grep -q 'copia.sh' \
  && bien "copia automática" "programada" \
  || duda "copia automática" "no programada · ver el README"

titulo "Recursos"
USO="$(df -P . | awk 'NR==2{print $5}' | tr -d '%')"
[ "$USO" -gt 85 ] && mal "disco" "${USO}% ocupado" || bien "disco" "${USO}% ocupado"
LIBRE="$(free -m 2>/dev/null | awk '/^Mem:/{print $7}')"
[ -n "$LIBRE" ] && { [ "$LIBRE" -lt 200 ] && duda "memoria" "${LIBRE} MB libres" || bien "memoria" "${LIBRE} MB libres"; }

echo
[ "$FALLOS" -eq 0 ] && printf '\033[1;32m  Todo en orden.\033[0m\n\n' \
                    || printf '\033[1;31m  %s cosas que arreglar.\033[0m\n\n' "$FALLOS"
exit "$FALLOS"
