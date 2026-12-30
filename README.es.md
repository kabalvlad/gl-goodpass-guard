[Русский](README.md) | [English](README.en.md) | [中文](README.zh.md) | **Español**

# gpx — protección y acceso remoto para routers GL.iNet con GoodPass

## Acerca del proyecto

**gpx** es un único programa de consola con un menú numerado sencillo (1, 2, 3…) para tres tipos de dispositivos:

| Dispositivo | Qué hace gpx |
|---|---|
| **Router** GL.iNet (módem) | Envía todo el tráfico de internet de los dispositivos conectados solo a través del túnel cifrado de GoodPass. Si el túnel se cae, no hay internet y la IP real nunca se filtra (kill switch). Bloquea las actualizaciones de firmware no deseadas, cambia el rol de GoodPass y mantiene un túnel SSH permanente hacia tu servidor |
| **Ordenador del usuario** | Muestra todos los routers conectados mediante túneles gpx y su estado: en línea/desconectado, protección, actualizaciones, rol, firmware. Abre SSH a cualquier router con un solo comando y comprueba la conexión |
| **Servidor intermedio** | Un VPS o un PC con IP pública. Los routers y los ordenadores se encuentran allí, aunque todos estén detrás de NAT |

### Para qué sirve

- **Ocultar tu IP real.** Los dispositivos detrás del router salen a internet solo a través del nodo GoodPass elegido, por ejemplo en otro país. Si el túnel se corta, internet se detiene en lugar de salir directamente.
- **Sin configuración manual.** Lo que antes era una guía larga con decenas de comandos ahora es una sola opción del menú con comprobación incluida.
- **Llegar a routers lejanos.** Un router en casa de un familiar o en otro país suele estar detrás del NAT del proveedor y no es accesible. gpx mantiene un túnel hacia tu servidor y entras por nombre: `ssh gpx-tbilisi`.
- **Verlo todo de un vistazo.** Desde tu ordenador ves qué routers están en línea y si su protección está activada.
- **Routers ya configurados.** gpx reconoce una configuración hecha antes a mano y no la rompe.

---

## Instalación — una línea en cualquier dispositivo

Router (terminal SSH o GoodCloud → Terminal), ordenador o VPS — el mismo comando:

```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/kabalvlad/gl-goodpass-guard/main/install.sh)"
```

Tras la instalación, gpx pregunta **una sola vez** el idioma de la interfaz (Русский, English, 中文, Español), luego qué tipo de dispositivo es, y recuerda las respuestas:

```
  1) Router (módem GL.iNet)       — protección, actualizaciones, túnel al servidor
  2) Ordenador del usuario        — SSH a los routers, comprobación de conexión
  3) Servidor intermedio          — VPS o PC con IP pública que conecta a todos
```

Después basta con ejecutar `gpx`. El tipo se cambia desde el menú o con `gpx device router|pc|server`; el idioma, con la opción «Idioma» o `gpx lang ru|en|zh|es`.

- La instalación **no cambia nada**: la protección, el bloqueo de actualizaciones y los túneles los activas tú.
- **Arranque automático.** En un router el túnel y la protección vuelven solos tras reiniciar. En el servidor gpx activa el arranque automático de sshd, así que los routers se reconectan solos. En el ordenador no arranca nada: el menú solo sirve para ver y entrar.
- En un router se instala en `/etc/gpguard` y sobrevive a reinicios y actualizaciones de firmware. En un ordenador se instala en `~/.local/share/gpx`, sin root.
- Actualizar: opción del menú «Actualizar gpx» o `gpx update`.

---

## Menú del router

| Opción | Qué hace |
|---|---|
| 1. Protección | Candado 1: sin salida directa lan→wan. Candado 2 (`KS_FWD`): «solo por el túnel», funciona aunque se abra el candado 1. Candado DNS, IPv6 y UPnP desactivados. Los candados se activan y desactivan **por separado** — desactive uno N minutos para probar el otro y vuelve solo. Comprobación, prueba en vivo con un «cliente virtual», tráfico por dispositivo (túnel / directo) |
| 2. Actualizaciones | El router no busca ni descarga actualizaciones si tú no lo pides. GoodCloud sigue funcionando |
| 3. Rol | Convertir un MT3000 en nodo GoodPass (el firmware 4.11.1 no lo permite) o en cliente, con reversión |
| 4. Acceso SSH | Túnel permanente al servidor intermedio. Conectar requiere copiar y pegar dos veces |

## Menú del ordenador

La pantalla principal lista los routers conectados mediante túneles gpx (en línea / desconectado). Opciones: conectar a un router, tabla detallada, comprobación de conexión, enviar tu clave a un router (acceso sin contraseña), configurar el servidor intermedio, añadir un router, dar nombre a un túnel sin nombre, actualizar `~/.ssh/config`, otros hosts de `~/.ssh/config`.

```
#   ROUTER           CONEXIÓN   GP  C1  C2  ACT  PING     ROL      FIRMWARE
1   tbilisi          ✓ online   ✓   ✓   ✗   ✓    41 ms    cliente  4.11.1
2   minsk            ✗ offline  -
```

---

## SSH a routers lejanos a través del servidor intermedio

```
 ordenador ──ssh──► servidor intermedio ◄══túnel══ router «tbilisi»
                    (IP pública)        ◄══túnel══ router «minsk»
```

Tanto el router como el ordenador se conectan al servidor **por sí mismos** (conexiones salientes), así que el NAT en cualquiera de los lados no importa.

| Servidor intermedio | Cuándo | Cómo |
|---|---|---|
| **Este ordenador** | tiene IP pública, o el router del proveedor le redirige un puerto | ordenador: `gpx` → 5 → 2 |
| **VPS** | el ordenador no tiene IP pública | ordenador: `gpx` → 5 → 1 (gpx se instala solo en el VPS) |
| **Ambos** | quieres un camino de reserva: si el PC está apagado o falla la redirección, el acceso va por el VPS | ordenador: `gpx` → 5 → 3 |

**La IP pública pertenece al router de casa, no al ordenador.** Para que los paquetes lleguen al PC, el router de casa necesita dos ajustes: una dirección fija para el PC (reserva DHCP por MAC) y una redirección del puerto externo (p. ej. 2222, TCP) a esa dirección. `gpx` → 5 → 4 muestra la IP, la MAC y la dirección del router de tu red. La redirección no se puede comprobar desde dentro de tu propia red; si también hay un VPS, la opción 3 comprueba el puerto desde fuera. Con CGNAT del proveedor la redirección no sirve: usa un VPS.

En el modo «ambos» el router mantiene dos túneles. `GPX-JOIN` se pega una sola vez y la respuesta `GPX-OK` llega en una línea para los dos servidores. gpx elige solo el camino que funciona; `~/.ssh/config` recibe `gpx-NOMBRE` y uno de reserva `gpx-NOMBRE-vps`.

En el servidor se crea el usuario `rtunnel`: sin contraseña ni shell, solo túneles, un puerto por router. Requiere Linux con OpenSSH 8.2+.

### Conectar un router — copiar y pegar dos veces

1. **Router:** `gpx` → 4 → 1. Introduce un nombre (p. ej. `tbilisi`) y la dirección del servidor. Obtienes una línea `GPX-JOIN v1 tbilisi ssh-ed25519 AAAA...`
2. **Ordenador:** `gpx` → 6, pega esa línea. Obtienes la respuesta `GPX-OK v1 tbilisi 203.0.113.10 22 rtunnel 2223`
3. **Router:** `gpx` → 4 → 2, pega la respuesta. El túnel se levanta y se restablece solo tras cortes y reinicios.

Después, en el ordenador: `gpx` → 4 (acceso sin contraseña), `gpx` → 8, y `ssh gpx-tbilisi` funciona desde cualquier terminal.
Un router conectado a mano antes de gpx aparece como `port-2223`; la opción 7 le da un nombre sin cambiar nada.

---

## Acceso sin contraseña y estado de los routers

**La clave se pone una vez.** En el servidor `gpx-hub` → 8 (o `gpx-hub key all`), en el ordenador `gpx` → 4 (o `gpx key`).
El programa crea la clave si no existe y pide la contraseña root de cada router una sola vez; los routers donde la clave ya funciona se omiten.
La clave está donde la busca `ssh`: `~/.ssh/id_ed25519` del usuario que ejecuta el programa (con `sudo gpx-hub` — su usuario, no root).
Por eso `ssh NOMBRE` funciona también sin gpx. El acceso con contraseña al router se mantiene. Si la clave se pierde, al conectar el programa ofrece ponerla de nuevo o entrar con contraseña.

**Estado de los routers.** El servidor (VPS o «este PC») consulta los routers cada minuto (cron, `/etc/cron.d/gpx-hub`) y lo muestra en la lista:

```
#   NOMBRE            PUERTO CONEXIÓN   GP  C1  C2  ACT  PING     VERSIÓN SALIDA
1   tbcl              2223   ✓ online   ✓   ✓   ✓   ✓    38 ms
2   lecmin            2224   ✓ online   ✓   ✓   ✗   ✓    52 ms
3   dmitri            2225   ✓ online   sin clave: opción 8 o gpx-hub key dmitri
estado de routers: hace 3 min (el servidor consulta cada minuto)
```

GP — túnel GoodPass, C1/C2 — candados, ACT — actualizaciones bloqueadas, PING — del router al servidor. SALIDA — la IP y el país con los que salen a internet los dispositivos detrás del router: un nodo muestra su propia IP pública, un cliente la IP al final de su túnel GoodPass (es decir, la de su nodo), así se ve por qué nodo va cada cliente. El router consulta `1.1.1.1/cdn-cgi/trace` (Cloudflare); hace falta gpx 0.7.5 o más reciente en los routers. Consultar al momento: opción 9 en el servidor, **o** en el ordenador (`gpx poll`). La opción 2 del ordenador muestra además IP PROPIA — la IP pública del router en su proveedor. El ordenador toma el mismo estado del servidor y no ejecuta nada en segundo plano.

**Claves de todos los dispositivos — con un botón.** Cada dispositivo guarda su propia clave. Las claves privadas nunca se copian, así que perder un dispositivo no abre el acceso a los demás. El servidor guarda una lista con las claves públicas de todos sus dispositivos.
- Servidor: `gpx-hub` → **s** pone todas las claves de la lista en cada router, con su propia clave y sin contraseñas.
- Ordenador: `gpx` → **s** añade la clave del PC a la lista del servidor y trae las claves del servidor. Luego el servidor las reparte a sus routers, el PC las añade donde solo él tiene acceso y se actualiza `~/.ssh/config`. También se hace solo después de configurar el servidor en el PC.
- Resultado: un router añadido en un dispositivo es accesible con `ssh NOMBRE` en el otro después de «s». El acceso con contraseña se mantiene en todas partes.

**Actualizar gpx en todos los routers — con un botón.** Servidor: `gpx-hub` → **u**, ordenador: `gpx` → **u** (Enter — todos, o un nombre). En cada router se ejecuta `gpx update` con la clave, se muestra la versión «antes → después» y luego se actualiza el estado. Los routers reciben la misma versión que tiene el servidor u ordenador donde se pulsó el botón: actualícelo primero. La columna VERSIÓN muestra qué routers van atrasados.

**Camino directo PC ⇄ router sin el VPS.** Si el PC tiene IP pública (modo «ambos»), `gpx` → **p** da a los routers un segundo túnel — a este PC. Todo va con las claves a través del VPS, sin copiar GPX-JOIN: el PC registra el router en su propio gpx-hub y le entrega la respuesta con `gpx link add`. El túnel al VPS no se reinicia. La pantalla principal del PC muestra cada router en una línea con una columna y ping por camino, p. ej. `PC ✓ 3 ms   VPS ✓ 49 ms`. `ssh NOMBRE` usa el camino que funciona, primero el directo. Un router en la misma red que el PC puede no alcanzar su propia IP pública (el router del proveedor no tiene hairpin NAT) — en casa use entonces su dirección local.

**Reiniciar routers.** Servidor: `gpx-hub` → **r**, ordenador: `gpx` → **r** (Enter — todos, o un nombre). Siempre pregunta antes. Los túneles y la protección vuelven solos.

**Actualizar.** `gpx update` en cada dispositivo (router, servidor, ordenador). Los túneles, las claves y las reglas del firewall no se tocan. Un router con un gpx antiguo sigue en la lista: sus candados siguen el estado general de la protección y GP muestra un guion.

---

### Bot de Telegram: avisos

El bot funciona en el servidor (`gpx-hub`) y escribe a las personas invitadas cuando:

- un router o nodo no está disponible más de 3 minutos, y cuando vuelve;
- un cliente sale a internet con una IP que no es de ningún nodo o con su propia IP real (fuga);
- GoodPass no funciona, el candado 1 o 2 está abierto, el ping es alto o un router no responde;
- un cliente pasó a otro nodo;
- se activaron las actualizaciones de firmware en un router.

Si un nodo está sin conexión, el bot enumera los clientes que salen por él. El ping de un cliente es todo el camino: servidor → router más router → túnel → nodo → internet (`1.1.1.1`); el límite por defecto es 250 ms.

Configuración: cree un bot en @BotFather, ejecute `sudo gpx-hub bot setup` en el servidor y pegue el token. Recibirá un enlace de propietario de un solo uso. Todo se maneja con botones bajo el chat: estado, registro (quién está en línea ahora, cuándo se cayó cada uno y cuándo volvió, en 24 horas, 7 o 30 días), silencio, ayuda y, para el propietario, invitar, personas y límite de ping. El propietario invita a los demás con el botón «Invitar» (una persona por enlace, 24 horas). A los desconocidos el bot no les responde. Los comandos también funcionan: `/status`, `/mute 12`, `/ping 250`.

**Guardia de candados e informes de fallos.** `sudo gpx-hub guard on`: tras cada consulta el servidor activa los candados 1 y 2 que estén desactivados en los routers cliente (nunca en los nodos). Para abrir un candado por un tiempo indique los minutos: `gpx protect lock2 off 30`; la guardia no lo toca hasta entonces. En cada fallo el servidor recoge un informe del router con la causa probable: reinicio, proveedor, GoodPass, nodo, candados. Los informes se guardan 90 días en `/var/lib/gpx-hub/reports`; véalos con `gpx-hub reports` o con el botón Informes del bot.

El bot es un contenedor Docker, `gpx-bot`, sin permisos de root: solo lee el estado y nunca entra en los routers. Requiere Docker con compose. Todo está en `/opt/gpx-bot`: puede editar `docker-compose.yml` (las actualizaciones conservan sus cambios), `.env` tiene la zona horaria, el idioma y la hora de la copia, `secrets/` el token, `data/` las personas y el registro. Los datos se actualizan cada minuto y los túneles se comprueban cada minuto. Para un router sin conexión, el bot muestra si su última IP pública responde al ping (salvo que el proveedor lo bloquee). Si el propio servidor no funciona, no hay avisos.

Cada noche a las 4:00 el bot envía al propietario una copia de seguridad: un archivo con las personas, el registro y los ajustes, sin el token. Si falla, dice por qué y lo intenta de nuevo en 10 minutos. Para restaurar: `sudo gpx-hub bot restore ARCHIVO`.

## Comandos sin menú

```text
gpx | gpx device [router|pc|server] | help | version | update [versión]
Ordenador: gpx routers [--full] | connect NOMBRE | net-check | key [NOMBRE|all] | update-routers [NOMBRE|all] | poll | sync | direct | reboot-routers [NOMBRE|all]
Router:    gpx status | check | summary | protect on|off|status | test up|run|down|clients
           gpx protect lock1|lock2 on|off [min]   (off 10 = desactivar 10 minutos)
           gpx noupdate on|off|status | role status|node|client|restore
           gpx link request NOMBRE SERVIDOR[:PUERTO] | answer 'GPX-OK ...' | on | off | status
Servidor:  gpx-hub list | add 'GPX-JOIN ...' | ssh NOMBRE | remove NOMBRE | import NOMBRE PUERTO | init
           gpx-hub key NOMBRE|all | poll | cron | update-routers [NOMBRE|all] | sync | trust - | keys | reboot-routers [NOMBRE|all]
```

Opciones antes del comando: `-n` muestra qué se haría sin cambiar nada; `-y` omite las preguntas.
Todo lo que cambia la protección, el rol o el acceso primero indica qué va a cambiar y pregunta `[y/N]`.

## Seguridad

- El instalador descarga el código de GitHub por HTTPS y lo ejecuta. No hay firma. Fija una etiqueta para tener la misma versión en todas partes: `sh -c "$(curl -fsSL .../install.sh)" - v0.7.4`.
- En el servidor cada router tiene su propia clave y su propio puerto (`restrict,port-forwarding,permitlisten="PUERTO"`), así que no puede ocupar el puerto de otro. `rtunnel` no tiene shell ni contraseña.
- El router acepta la clave del servidor en la primera conexión, igual que `ssh`. Conéctate la primera vez cuando estés seguro de que la dirección es tu servidor.
- La clave del router `/etc/gpguard/id_dropbear` acaba en las copias de seguridad de su configuración. Si una copia se filtra: `gpx-hub remove NOMBRE` y vuelve a conectar el router.
- «Enviar clave» / «Permitir clave» dan a esa clave acceso **root** al router. Usa solo tus propias claves.

## Limitaciones

- `curl ifconfig.me` en la consola del router muestra la IP del proveedor: es el tráfico propio del router, no una fuga. Prueba los dispositivos con el menú 1 → 4.
- La redirección de puertos a dispositivos detrás del router no funciona con la protección activada.
- Un dispositivo con una segunda salida a internet (datos móviles, otra Wi-Fi) evita el router.
- Probado en GL-MT3000 con firmware 4.11.x. Otros modelos GL.iNet probablemente funcionan, pero no se han probado.

## Desarrollo

```sh
sh tests/run.sh                                         # pruebas: simulaciones en lugar de uci, iptables, ssh
SHELL_UNDER_TEST="busybox sh" busybox sh tests/run.sh   # como en el router
```

POSIX sh: funciona en busybox ash (router), dash y bash. Licencia MIT.
