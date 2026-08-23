#!/bin/sh
# Se ejecuta cada vez que arranca un contenedor, antes de servir nada.
#
# El cacheo no puede hacerse al construir la imagen: depende del .env del
# servidor, que no existe en el momento de construir. Y sin cachear, Laravel
# vuelve a leer y recomponer la configuración en cada petición.
set -e

if [ "${APP_ENV}" = "production" ]; then
  php artisan config:cache
  php artisan route:cache
  php artisan view:cache
  php artisan event:cache
fi

# El enlace a los ficheros públicos se pierde con cada imagen nueva
php artisan storage:link --quiet 2>/dev/null || true

# El de la imagen base, que sabe cómo arrancar FrankenPHP
exec docker-php-entrypoint "$@"
