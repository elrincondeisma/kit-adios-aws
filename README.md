# El kit Adiós AWS

**Despliega tu aplicación Laravel en tu propio servidor por menos de lo que
cuesta un café.**

Un servidor de 5 € al mes aguanta de sobra la mayoría de proyectos Laravel.
Lo que frena a casi todo el mundo no es el precio: es que montar HTTPS, colas,
copias de seguridad y despliegues sin cortar el servicio da bastante trabajo la
primera vez.

Esto es ese trabajo, ya hecho.

---

## Qué te llevas

| | |
|---|---|
| **HTTPS automático** | Traefik pide y renueva el certificado solo. No vuelves a tocarlo |
| **Despliegue sin cortes** | El relevo se levanta antes de retirar al que sirve. Si falla, no se corta nada |
| **Colas y tareas** | Con reinicio ordenado: termina el trabajo en curso antes de morir |
| **Copias que se comprueban** | Cada copia se restaura sobre una base temporal antes de darla por buena |
| **Servidor cerrado** | Cortafuegos, fail2ban y actualizaciones de seguridad automáticas |
| **Una revisión** | `comprobar.sh` te dice qué falta antes de que lo descubra un usuario |

Sin Kubernetes, sin panel de control, sin cuota mensual. Seis contenedores y
cinco guiones que puedes leer enteros en una tarde.

---

## Empezar

### 1 · El servidor

Cualquier VPS con Ubuntu 24.04 o Debian 12. Con 2 GB de memoria va sobrado.

```bash
ssh root@LA-IP-DE-TU-SERVIDOR
curl -fsSL https://raw.githubusercontent.com/elrincondeisma/kit-adios-aws/main/scripts/instalar.sh | bash
```

Instala Docker, cierra todos los puertos menos SSH, 80 y 443, activa fail2ban y
añade memoria de intercambio si tu servidor va justo.

> **Antes de nada, instala tu clave**: `ssh-copy-id root@LA-IP`. El script solo
> desactiva el acceso por contraseña si encuentra una clave. Sin ella la deja
> puesta, porque quedarse fuera del propio servidor es un mal día.

### 2 · El dominio

Un registro **A** apuntando a la IP de tu servidor. Sin esto, Let's Encrypt no
puede emitir el certificado.

### 3 · Tu proyecto

Copia el kit dentro de tu proyecto Laravel:

```bash
cd mi-proyecto
curl -fsSL https://github.com/elrincondeisma/kit-adios-aws/archive/main.tar.gz \
  | tar xz --strip-components=1 --exclude='README.md' --exclude='docs'

cp .env.example .env
```

Rellena el `.env`. Para las contraseñas:

```bash
openssl rand -base64 32
```

### 4 · Desplegar

```bash
./scripts/desplegar.sh
```

Construye la imagen, aplica las migraciones, levanta el relevo, espera a que
responda y retira el anterior. Tu aplicación está en `https://tu-dominio.com`.

### 5 · Programar las copias

```bash
crontab -e
```

```cron
0 3 * * * cd /ruta/a/tu-proyecto && ./scripts/copia.sh >> copias/registro.log 2>&1
```

Y comprueba que todo está en su sitio:

```bash
./scripts/comprobar.sh
```

---

## El día a día

```bash
./scripts/desplegar.sh              # publicar una versión nueva
./scripts/comprobar.sh              # revisión completa
./scripts/copia.sh                  # copia manual
./scripts/restaurar.sh              # ver copias disponibles
./scripts/restaurar.sh 2026-08-24_0300

docker compose logs -f app          # ver qué pasa
docker compose exec app php artisan tinker
```

---

## Lo que conviene saber antes

**Las migraciones deben poder convivir con el código anterior.** Durante el
relevo, y solo durante unos segundos, hay dos versiones sirviendo a la vez. Una
migración que renombre o borre una columna en uso romperá la versión antigua
mientras se retira. La regla es sencilla: **primero se añade, y se retira en el
despliegue siguiente**.

**Guarda las copias fuera del servidor.** Una copia que vive en la misma máquina
que los datos no es una copia: el día que se pierde el servidor se pierden las
dos. Configura `BACKUP_REMOTE` con [rclone](https://rclone.org) apuntando a
Backblaze B2 o similar. Cuestan céntimos al mes.

**Un servidor solo es un servidor.** Esto no sustituye a un servicio gestionado
con réplicas en varios centros de datos. Sustituye a pagar 60 € al mes por algo
que atiende a doscientas personas. Sé honesto contigo mismo sobre cuál de los
dos casos es el tuyo.

**Comprueba tu copia de verdad, una vez.** `copia.sh` verifica que el volcado se
puede restaurar, pero al menos una vez en la vida conviene levantar un servidor
nuevo y restaurar entero. Es la única forma de saber que el plan funciona.

---

## Cómo se ha comprobado que no corta

«Sin cortes» es fácil de escribir y difícil de sostener, así que se midió: un
proceso pidiendo la página sin descanso mientras se desplegaba encima.

| | |
|---|---|
| Peticiones durante tres despliegues | **9.000** |
| Peticiones perdidas | **0** |
| En reposo, para comparar | 655 peticiones, 0 fallos, 52 ms el peor caso |

Las primeras versiones **sí perdían una petición en cada despliegue**. La causa
resultó ser sutil: al apagar el contenedor antiguo, el proxy reutilizaba una
conexión ya abierta hacia él. Esa petición no se rechazaba —lo que habría
permitido reintentarla en el relevo— sino que se quedaba colgada hasta expirar.

De ahí la retirada ordenada: antes de apagar nada, el contenedor que se va
empieza a responder que no está disponible **solo en la comprobación de
salud**. El proxy deja de mandarle peticiones nuevas mientras sigue atendiendo
con normalidad las que ya estaban en camino. Después, y solo después, se apaga.

---

## Qué hay dentro

```
compose.yml            los seis servicios
Dockerfile             la imagen de tu aplicación, en tres etapas
docker/php/            Caddyfile, php.ini de producción y el arranque
scripts/
  instalar.sh          prepara el servidor
  desplegar.sh         publica sin cortar el servicio
  copia.sh             copia de seguridad verificada
  restaurar.sh         vuelve atrás
  comprobar.sh         revisión de todo
```

---

## ¿Se te atasca?

Las dudas de este kit se resuelven en el foro de **El Rincón de Isma**, en la
categoría *Cloud y VPS*: <https://www.elrincondeisma.com/es/comunidad>

Pregunta ahí en vez de por privado: lo que respondas o preguntes le sirve a
quien venga detrás con el mismo problema.
