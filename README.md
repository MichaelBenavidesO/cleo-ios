# Cleo para iPhone (versión de prueba 0.1)

Port para iOS de [Cleo Baquiano](https://github.com/Afecheverri/Cleo-Baquiano) (Android): muestra mapa y guía
giro a giro en el tablero **Tripper Dash** de la Royal Enfield Guerrilla 450.

> No oficial. Sin relación con Royal Enfield, Google ni Apple. Licencia AGPL-3.0, como el original.

## Qué hace esta versión

| Función | Estado |
|---|---|
| Conexión cifrada con el Tripper (RSA + AES, igual que Android) | ✅ programada, **sin probar en moto** |
| Mapa en el tablero (video H.264 528×304, 4 fps) | ✅ programada, sin probar |
| Rutas en moto (Valhalla) y búsqueda de lugares (Apple Maps) | ✅ |
| Burbuja de giro, distancia, distancia total, hora de llegada en el tablero | ✅ sin probar |
| Recalcular si te sales de la ruta | ✅ |
| Hora, batería, clima en el tablero | ✅ sin probar |
| Zoom con el joystick del tablero | ✅ sin probar |
| Aviso de llamada en el tablero (sin nombre: iOS no lo da) | ✅ sin probar |
| Leer mensajes de WhatsApp/SMS | ❌ iOS no lo permite |
| Música en el tablero | ❌ todavía no |
| Funcionar con la pantalla apagada | ❌ iOS no deja dibujar el mapa en segundo plano |

## 1. Compilar el IPA (sin Mac, con GitHub)

1. Crea una cuenta gratis en <https://github.com> y un repositorio nuevo, por ejemplo `cleo-ios`
   (puede ser **privado**).
2. Sube esta carpeta completa al repositorio (con `git push`, o arrastrando los archivos en la web
   de GitHub con *Add file → Upload files*; incluye la carpeta oculta `.github`).
3. Ve a la pestaña **Actions** del repositorio. Se ejecuta "Compilar IPA" (unos 5-10 minutos).
4. Cuando termine en verde, el archivo `CleoBaquiano.ipa` está en **Releases → Última compilación**
   (o dentro de la ejecución, en *Artifacts*).
5. Si sale en rojo: abre la ejecución, copia las líneas con `error:` y envíaselas a quien te ayuda
   con el código.

## 2. Instalar en el iPhone con Sideloadly (Windows)

1. Instala **iTunes** e **iCloud** desde la web de Apple (no la Microsoft Store) y luego
   [Sideloadly](https://sideloadly.io).
2. Conecta el iPhone por cable y toca **Confiar en este computador**.
3. Arrastra `CleoBaquiano.ipa` a Sideloadly, escribe tu Apple ID y dale a **Start**.
4. En el iPhone: **Ajustes → General → VPN y gestión de dispositivos** → confía en tu Apple ID.
5. iOS 16 o superior: **Ajustes → Privacidad y seguridad → Modo de desarrollador** → activar y reiniciar.
6. Con Apple ID gratis la app **caduca a los 7 días**: vuelve a pasarla con Sideloadly.

## 3. Primera prueba en la moto

1. Abre Cleo → ⚙️ **Ajustes** → escribe el nombre exacto del Wi-Fi del Tripper (`RE_…`).
   Lo ves en Ajustes → Wi-Fi del iPhone con la moto encendida.
2. Acepta los permisos: **Ubicación** (mientras se usa) y **Red local** (¡importante!).
3. Con la moto encendida: **Ajustes del iPhone → Wi-Fi → `RE_…`**, clave `12345678`.
   iOS dirá "Sin conexión a internet": es normal.
4. Recomendado: **Ajustes → Datos móviles → Asistencia para Wi-Fi: activada** (así el mapa y
   las rutas siguen bajando por datos móviles).
5. En Cleo toca **Conectar al Tripper** y espera: *Saludando al tablero… → Proyectando en el Tripper*.
6. Busca un destino, toca **Iniciar guía** y da una vuelta corta.
7. Deja **Cleo abierta en la pantalla** todo el tiempo (puedes bajar el brillo).

## 4. Qué enviar después de cada prueba

En Cleo toca **Registro** (arriba a la izquierda) → **Copiar** y pégalo en el chat, junto con:

- ¿Qué mostró el tablero? (nada, "conectado", pantalla negra, mapa congelado, mapa en movimiento…)
- ¿Salió la burbuja de giro con la distancia?
- Si cambiaste algo en Ajustes (modo de envío, fps).

Activa **Registro detallado** en Ajustes para pruebas largas.

### Si no conecta

- *"No estás en el Wi-Fi del Tripper"*: el iPhone no tiene IP 192.168.1.x. Únete de nuevo a la red `RE_…`.
- *"El tablero no respondió"*: prueba **Ajustes → Envío de comandos → Directo** y luego **Broadcast**.
  iOS puede bloquear el broadcast sin un permiso especial de Apple; es el riesgo principal de este port.
- *"Respondió pero no confirmó la clave"*: el nombre del Wi-Fi en Ajustes no es exacto.

## Cómo está hecho

- `Sources/Dash`: protocolo K1G del Tripper (portado de `DashCommands.kt`, `DashSession.kt`,
  `DashAuth.kt`, `K1GPacket.kt` de Cleo Baquiano/REau, que a su vez se basan en better-dash).
- `Sources/Video`: captura del mapa (264×152 pt a escala 2 = 528×304 px), H.264 Baseline por
  VideoToolbox (SPS forzado a `67 42 00 29`, SPS/PPS pegados a cada IDR) y RTP a `192.168.1.1:5000`.
- `Sources/Nav`: rutas Valhalla (moto), seguimiento sobre la ruta, glifos de maniobra del tablero.
- Proyecto generado con [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`).
