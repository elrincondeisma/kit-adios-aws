# ==============================================================================
# La imagen de tu aplicación.
#
# Se construye en tres etapas para que en la imagen final no quede ni Composer,
# ni Node, ni el código fuente de los assets: solo lo que hace falta para
# servir. El resultado ronda los 250 MB en vez de más de 1 GB.
#
# Sirve con FrankenPHP, que mete Caddy y PHP en el mismo proceso. Un contenedor
# menos que mantener y, sobre todo, algo que se puede duplicar para desplegar
# sin cortar el servicio.
# ==============================================================================

ARG PHP_VERSION=8.4

# --- 1 · Dependencias de PHP ---------------------------------------------------
FROM composer:2 AS vendor

WORKDIR /app
# Primero solo los manifiestos: mientras no cambien, Docker reutiliza la capa
# y la instalación no se repite en cada despliegue
COPY composer.json composer.lock ./
RUN composer install \
      --no-dev \
      --no-scripts \
      --no-autoloader \
      --prefer-dist \
      --no-interaction

COPY . .
RUN composer dump-autoload --no-dev --optimize --classmap-authoritative

# --- 2 · Assets ----------------------------------------------------------------
FROM node:22-alpine AS assets

WORKDIR /app
COPY package.json package-lock.json* pnpm-lock.yaml* yarn.lock* ./
RUN if [ -f pnpm-lock.yaml ]; then corepack enable && pnpm install --frozen-lockfile; \
    elif [ -f yarn.lock ]; then yarn install --frozen-lockfile; \
    elif [ -f package-lock.json ]; then npm ci; \
    else npm install; fi

COPY . .
COPY --from=vendor /app/vendor ./vendor
RUN npm run build

# --- 3 · La imagen que se despliega -------------------------------------------
FROM dunglas/frankenphp:1-php${PHP_VERSION}-alpine AS produccion

# curl lo usa la comprobación de salud; el resto son las extensiones que
# Laravel necesita en producción
RUN apk add --no-cache curl \
 && install-php-extensions \
      pdo_mysql \
      redis \
      intl \
      zip \
      gd \
      bcmath \
      opcache \
      pcntl

WORKDIR /app

# Nada de esto cambia entre despliegues, así que va antes que el código
COPY docker/php/php.ini /usr/local/etc/php/conf.d/app.ini
COPY docker/php/Caddyfile /etc/frankenphp/Caddyfile
COPY docker/php/arranque.sh /usr/local/bin/arranque
RUN chmod +x /usr/local/bin/arranque

COPY --chown=www-data:www-data . .
COPY --from=vendor  --chown=www-data:www-data /app/vendor       ./vendor
COPY --from=assets  --chown=www-data:www-data /app/public/build ./public/build

# Lo que Laravel necesita escribir, y nada más
RUN mkdir -p storage/framework/{cache,sessions,views} storage/logs bootstrap/cache \
 && chown -R www-data:www-data storage bootstrap/cache \
 && chmod -R 775 storage bootstrap/cache

# Servir como root sería regalar la máquina entera ante cualquier fallo de PHP
USER www-data

ENV SERVER_NAME=:8080

EXPOSE 8080

ENTRYPOINT ["arranque"]
CMD ["frankenphp", "run", "--config", "/etc/frankenphp/Caddyfile", "--adapter", "caddyfile"]
