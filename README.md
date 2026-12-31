# Pato para iPhone (versión de prueba 0.3)

Port para iOS de [Cleo Baquiano](https://github.com/Afecheverri/Cleo-Baquiano) (Android): muestra mapa y guía
giro a giro en el tablero **Tripper Dash** de la Royal Enfield Guerrilla 450.

> No oficial. Sin relación con Royal Enfield, Google ni Apple. Licencia AGPL-3.0, como el original.

## Qué hace esta versión

| Función | Estado |
|---|---|
| Conexión cifrada con el Tripper (RSA + AES, igual que Android) | ✅ probada en la moto |
| Mapa propio de Pato en el tablero (video H.264 528×304, 4 fps) | ✅ el envío está probado; **el dibujo nuevo, sin probar en la moto** |
| Tema del mapa: Automático (según el sol), Día o Noche | ✅ sin probar en la moto |
| Mapa sin señal: guarda solas las calles de la ruta y de alrededor | ✅ sin probar en la moto |
| Tarjeta del giro arriba del mapa, hora de llegada y distancia que falta | ✅ sin probar en la moto |
| Anillo del clima y de la batería baja, cuando no hay ruta | ✅ sin probar en la moto |
| Cámaras de velocidad (OpenStreetMap), con aviso 500 m antes y su límite | ✅ sin probar en la moto |
| Voz de los giros y las cámaras, solo en un casco o intercomunicador Bluetooth | ✅ sin probar en la moto |
| Rutas en moto (Valhalla) y búsqueda de lugares (Apple) | ✅ |
| Recalcular si te sales de la ruta | ✅ |
| Hora, batería y clima en el tablero | ✅ |
| Joystick: izquierda aleja, derecha acerca, abajo abre un menú (Casa, Trabajo, Gasolina, quitar la ruta, anillo) y el centro elige | ✅ sin probar en la moto |
| Aviso de llamada en el tablero (sin nombre: iOS no lo da) | ✅ sin probar en la moto |
| Viajes: recorrido, tiempo, velocidad máxima y dónde quedó la moto | ✅ sin probar en la moto |
| Waze o Google Maps en el tablero | ❌ no se puede en iOS (abajo se explica) |
| Leer mensajes de WhatsApp/SMS | ❌ iOS no lo permite |
| Apple Music (se activa en Ajustes): el centro del joystick pasa el tablero al modo de música y ahí los lados cambian de canción; también está en el menú | ✅ sin probar en la moto |
| Spotify | ❌ todavía no: exige registrar la app con Spotify |
| Funcionar con la pantalla apagada | 🧪 en prueba: depende de que iOS deje codificar el video así |

### Por qué no hay Waze ni Google Maps

En Android, Cleo se hace pasar por el equipo de un carro con Android Auto: Waze y Google Maps le mandan su
pantalla y Cleo la reenvía al tablero. En el iPhone eso sería CarPlay, y CarPlay solo le habla a equipos con un
chip de autenticación certificado por Apple. Tampoco hay forma de que una app lea la pantalla de otra y la
siga enviando desde el fondo. Por eso en iOS Pato usa siempre su mapa propio.

### Sobre los radares

Vienen de OpenStreetMap: puede faltar alguno o estar mal el límite. El mapa no conoce el tráfico, los cierres ni
el pico y placa. Mandan las señales de la vía.

## 1. Compilar el IPA (sin Mac, con GitHub)

1. Crea una cuenta gratis en <https://github.com> y un repositorio nuevo, por ejemplo `cleo-ios`
   (puede ser **privado**).
2. Sube esta carpeta completa al repositorio (con `git push`, o arrastrando los archivos en la web
   de GitHub con *Add file → Upload files*; incluye la carpeta oculta `.github`).
3. Ve a la pestaña **Actions** del repositorio. Se ejecuta "Compilar IPA" (unos 5-10 minutos).
4. Cuando termine en verde, el archivo `Pato.ipa` está en **Releases → Pato para iPhone (última compilación)**
   (o dentro de la ejecución, en *Artifacts*).
5. Si sale en rojo: abre la ejecución, copia las líneas con `error:` y envíaselas a quien te ayuda
   con el código.

## 2. Instalar en el iPhone con Sideloadly (Windows)

1. Instala **iTunes** e **iCloud** desde la web de Apple (no la Microsoft Store) y luego
   [Sideloadly](https://sideloadly.io).
2. Conecta el iPhone por cable y toca **Confiar en este computador**.
3. Arrastra `Pato.ipa` a Sideloadly, escribe tu Apple ID y dale a **Start**.
4. En el iPhone: **Ajustes → General → VPN y gestión de dispositivos** → confía en tu Apple ID.
5. iOS 16 o superior: **Ajustes → Privacidad y seguridad → Modo de desarrollador** → activar y reiniciar.
6. Con Apple ID gratis la app **caduca a los 7 días**: vuelve a pasarla con Sideloadly.

## 3. Primera prueba en la moto

1. Abre Pato → **Ajustes** (abajo) → **Wi-Fi del tablero** → escribe el nombre exacto del Wi-Fi del Tripper (`RE_…`).
   Lo ves en Ajustes → Wi-Fi del iPhone con la moto encendida.
2. Acepta los permisos: **Ubicación** (mientras se usa) y **Red local** (¡importante!).
3. Con la moto encendida: **Ajustes del iPhone → Wi-Fi → `RE_…`**, clave `12345678`.
   iOS dirá "Sin conexión a internet": es normal.
4. Recomendado: **Ajustes → Datos móviles → Asistencia para Wi-Fi: activada** (así el mapa y
   las rutas siguen bajando por datos móviles).
5. En **Inicio** toca el círculo **Conectar** y espera a que diga **En marcha**. Para terminar, tócalo otra vez.
6. Toca **¿A dónde vas?**, escribe el lugar y elígelo: la guía arranca sola. Casa, Trabajo y Gasolina salen con un toque.
7. Antes de salir a una vía sin señal, espera a que diga **Mapa guardado: funciona sin señal**.
8. Pantalla apagada: antes de salir, en casa, usa **Ajustes → Avanzado → Probar con la pantalla apagada**. Si dice
   **Funciona**, puedes apagarla con el botón lateral después de conectar; no cierres Pato. Si dice que no, déjala
   prendida con el brillo bajo.

## 4. Qué enviar después de cada prueba

En Pato ve a **Ajustes → Registro → Copiar** y pégalo en el chat, junto con fotos del tablero y:

- ¿Qué mostró el tablero? (nada, "conectado", pantalla negra, mapa congelado, mapa en movimiento…)
- ¿Salió arriba la tarjeta del giro, y desapareció la burbuja del tablero?
- ¿Se leen bien los nombres de las calles, de día y de noche?
- ¿El joystick acerca y aleja el mapa?
- Si cambiaste algo en Ajustes (modo de envío, fps).

Activa **Registro detallado** en Ajustes → Avanzado para pruebas largas.

### Si no conecta

- *"No estás en el Wi-Fi del Tripper"*: el iPhone no tiene IP 192.168.1.x. Únete de nuevo a la red `RE_…`.
- *"El tablero no respondió"*: prueba **Ajustes → Avanzado → Envío de comandos → Directo** y luego **Broadcast**.
  iOS puede bloquear el broadcast sin un permiso especial de Apple; es el riesgo principal de este port.
- *"Respondió pero no confirmó la clave"*: el nombre del Wi-Fi en Ajustes no es exacto.

## Cómo está hecho

- `Sources/Dash`: protocolo K1G del Tripper (portado de `DashCommands.kt`, `DashSession.kt`,
  `DashAuth.kt`, `K1GPacket.kt` de Cleo Baquiano/REau, que a su vez se basan en better-dash).
- `Sources/Map`: el mapa propio, portado de `maps/` y `video/` de Cleo Baquiano. Lee las teselas vectoriales de
  OpenFreeMap, las guarda en disco y dibuja con CoreGraphics el cuadro de 528×304 (526×300 útiles): `MapInk.swift` el
  mapa, `DashCards.swift` la tarjeta y el anillo. Un cuadro que saldría igual al anterior no se vuelve a dibujar.
- `Sources/Video`: H.264 Baseline por
  VideoToolbox (SPS forzado a `67 42 00 29`, SPS/PPS pegados a cada IDR) y RTP a `192.168.1.1:5000`.
- `Sources/Nav`: rutas Valhalla (moto), seguimiento sobre la ruta, glifos de maniobra del tablero, cámaras
  (Overpass, por cuadros de medio grado que se guardan 14 días), voz y viajes.
- `Sources/UI`: la pantalla del teléfono, portada de `ui/Cleo*.kt`.
- `Herramientas`: dibuja en un Mac de GitHub los cuadros del tablero con calles reales de Medellín y Bogotá, y toma
  capturas de la app en el simulador (`.github/workflows/vista-previa.yml`).
- Proyecto generado con [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`).

## Créditos

- [Cleo Baquiano](https://github.com/Afecheverri/Cleo-Baquiano), de Afecheverri, y REau, de Murkiriel. AGPL-3.0.
- Mapa: [OpenFreeMap](https://openfreemap.org) © [OpenMapTiles](https://openmaptiles.org), datos ©
  [colaboradores de OpenStreetMap](https://www.openstreetmap.org/copyright). Cámaras: OpenStreetMap (ODbL) por Overpass.
- Rutas: [Valhalla](https://valhalla.openstreetmap.de), servidor de FOSSGIS. Clima: [Open-Meteo](https://open-meteo.com).
- Letras: Hanken Grotesk y Fraunces, licencia OFL (en `Sources/Resources/Fonts`).
