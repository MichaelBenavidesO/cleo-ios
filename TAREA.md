# Tarea para la sesión en la nube

Hacer que esta app de iOS se vea y funcione como Cleo Baquiano de Android, en este orden y un paso a la vez.
Después de cada paso: hacer commit, hacer push a `main`, revisar con la API de GitHub el resultado del workflow `.github/workflows/build-ipa.yml`
y corregir todos los errores de compilación antes de pasar al siguiente paso. No hay Mac: GitHub Actions es el único compilador.

Código de referencia (Kotlin, paquete `com.reau.app`):
https://github.com/Afecheverri/Cleo-Baquiano/releases/download/v1.6/Codigo-fuente.zip

1. **Mapa propio de Cleo en vez de Apple MapKit**, tanto en la imagen que va al tablero como en la vista previa del teléfono.
   - Portar `maps/MapInk.kt` (paletas planas DAY/NIGHT, calles gruesas, ruta azul, tramo ya recorrido en gris,
     flecha naranja del motociclista, nombres de calles con halo), `maps/VectorTile.kt`, `maps/Tiles.kt` y `maps/MapView.kt`.
   - Teselas vectoriales de OpenFreeMap (https://tiles.openfreemap.org/), guardadas en disco.
   - Ajuste de tema: Automático (según el sol, ver `service/DayNight.kt` y `SunPlace`), Día y Noche.
   - Dibujar con CoreGraphics directo en el cuadro de 528x304 (`captureFrame` en `Sources/App/AppModel.swift`, y `Sources/Video/H264Encoder.swift`)
     y eliminar la captura del MKMapView con `drawHierarchy`. Debe ser liviano: corre a 4 fps.
2. **Lo que Cleo dibuja encima del mapa del tablero**: el anillo, el título, los textos de los lados y de abajo, y las tarjetas.
   Ver `video/DashCompositor.kt`, `ui/CleoMap.kt`, `dash/OwnScreens.kt` y los campos `left`/`right`/`foot` de `MapScene`.
   Usar las coordenadas del cuadro del tablero (526x300).
3. **Pantalla del teléfono rediseñada como la de Cleo** (`ui/MainScreen.kt`, `MainLook.kt`, `CleoScreen.kt`, `CleoPreview.kt`):
   colores, fuentes, tarjetas y botones de modo, todo en español.
4. **Cámaras y radares de velocidad** en la ruta, con avisos, como Cleo (paquete `cameras`, consultas a Overpass).

## Reglas

- NO modificar el protocolo del tablero en `Sources/Dash/*`: está confirmado en la moto real
  (el iPhone se conecta y el mapa sale en video en el Tripper).
- Mantener Swift 5 con verificación de concurrencia mínima. No agregar `@MainActor` en sitios que rompan lo que ya existe.
- Actualizar `README.md` con lo que cambie.
- Waze no se puede en iOS: en Android, Cleo lo pone en el tablero haciéndose pasar por un equipo de Android Auto,
  y CarPlay exige hardware certificado por Apple. No intentarlo, y explicarlo en el README.

## Cuándo está terminado

- Los 4 pasos están subidos a `main`.
- La última compilación salió en verde y el IPA está en Releases con la etiqueta `latest-build`.
- Al final, un resumen corto en español para el usuario: qué cambió, qué falta comprobar en la moto
  y qué debe probar y enviar (el texto de Registro → Copiar dentro de la app, y fotos del tablero).

Contexto: Royal Enfield Guerrilla 450, iPhone con la app instalada sin firma mediante Sideloadly.
En la primera prueba se conectó y el mapa apareció en el tablero, pero se ve muy distinto a Cleo de Android y al usuario le parece feo.
