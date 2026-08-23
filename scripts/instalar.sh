#!/usr/bin/env bash
# ==============================================================================
# Prepara un servidor recién creado.
#
# Pensado para Ubuntu 24.04 o Debian 12 limpios. Se puede volver a ejecutar sin
# miedo: comprueba antes de tocar nada.
#
#   curl -fsSL https://.../instalar.sh | sudo bash
#   o bien:  sudo ./scripts/instalar.sh
# ==============================================================================
set -Eeuo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Ejecútalo con sudo."; exit 1; }

paso() { printf '\n\033[1;35m▸ %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
aviso(){ printf '  \033[33m!\033[0m %s\n' "$1"; }

. /etc/os-release
case "${ID}" in
  ubuntu|debian) ;;
  *) echo "Este script es para Ubuntu o Debian. Aquí hay: ${PRETTY_NAME}"; exit 1;;
esac

export DEBIAN_FRONTEND=noninteractive

paso "Actualizando el sistema"
apt-get update -qq
apt-get upgrade -y -qq
apt-get install -y -qq ca-certificates curl gnupg git ufw fail2ban unattended-upgrades
ok "${PRETTY_NAME}"

# --- Memoria de intercambio ---------------------------------------------------
# Los servidores baratos vienen con 1 o 2 GB. Componer los assets o instalar
# dependencias se come esa memoria y el sistema mata el proceso a media faena.
paso "Comprobando la memoria"
RAM_MB=$(free -m | awk '/^Mem:/{print $2}')
if [ "$RAM_MB" -lt 3000 ] && ! swapon --show | grep -q .; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  # Con disco SSD conviene tirar de intercambio solo cuando aprieta de verdad
  sysctl -qw vm.swappiness=10
  grep -q 'vm.swappiness' /etc/sysctl.conf || echo 'vm.swappiness=10' >> /etc/sysctl.conf
  ok "${RAM_MB} MB de RAM · añadidos 2 GB de intercambio"
else
  ok "${RAM_MB} MB de RAM · suficiente"
fi

# --- Docker -------------------------------------------------------------------
paso "Instalando Docker"
if command -v docker >/dev/null; then
  ok "ya estaba: $(docker --version)"
else
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} ${VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -qq
  apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  systemctl enable --now docker
  ok "$(docker --version)"
fi

# Los registros de Docker llenan el disco hasta pararlo todo si nadie los limita
cat > /etc/docker/daemon.json <<'JSON'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true
}
JSON
systemctl restart docker
ok "registros limitados a 30 MB por contenedor"

# --- Cortafuegos --------------------------------------------------------------
paso "Cerrando puertos"
PUERTO_SSH="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')"
PUERTO_SSH="${PUERTO_SSH:-22}"
ufw --force reset >/dev/null 2>&1
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow "${PUERTO_SSH}"/tcp comment 'SSH' >/dev/null
ufw allow 80/tcp  comment 'HTTP'  >/dev/null
ufw allow 443/tcp comment 'HTTPS' >/dev/null
ufw --force enable >/dev/null
ok "abiertos ${PUERTO_SSH}, 80 y 443. El resto, cerrado."
aviso "Docker publica puertos saltándose ufw. En este kit solo Traefik publica, y publica 80 y 443."

# --- fail2ban -----------------------------------------------------------------
paso "Bloqueando a quien insista"
cat > /etc/fail2ban/jail.local <<JAIL
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
backend  = systemd

[sshd]
enabled = true
port    = ${PUERTO_SSH}
JAIL
systemctl enable --now fail2ban >/dev/null
systemctl restart fail2ban
ok "cinco intentos fallidos y fuera una hora"

# --- SSH ----------------------------------------------------------------------
# Solo se endurece si hay una clave instalada. Desactivar la contraseña sin
# clave es la forma más rápida de quedarse fuera del propio servidor.
paso "Revisando el acceso"
CLAVES=0
for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
  [ -f "$f" ] && CLAVES=$((CLAVES + $(grep -cE '^(ssh|ecdsa)-' "$f" 2>/dev/null || echo 0)))
done
if [ "$CLAVES" -gt 0 ]; then
  sed -i 's/^#*PasswordAuthentication.*/PasswordAuthentication no/'   /etc/ssh/sshd_config
  sed -i 's/^#*PermitRootLogin.*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config
  sshd -t && systemctl reload ssh 2>/dev/null || systemctl reload sshd
  ok "${CLAVES} clave(s) instaladas · contraseña desactivada"
else
  aviso "NO hay ninguna clave SSH instalada, así que se deja la contraseña activa."
  aviso "Instala una con 'ssh-copy-id' y vuelve a ejecutar este script."
fi

# --- Actualizaciones de seguridad --------------------------------------------
paso "Actualizaciones automáticas"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'CONF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
CONF
systemctl enable --now unattended-upgrades >/dev/null 2>&1 || true
ok "los parches de seguridad se instalan solos"

printf '\n\033[1;32m  Servidor listo.\033[0m\n\n'
echo "  Ahora:"
echo "    1. Apunta tu dominio (registro A) a la IP de esta máquina"
echo "    2. Copia el kit a tu proyecto y rellena el .env"
echo "    3. ./scripts/desplegar.sh"
echo
