# VRlizate Faro para macOS

Host de desarrollo que reutiliza `VrDesktopBeaconPage` y
`VrDesktopBeaconStation` del SDK. Es una aplicación auxiliar de red para unir
visor, mando y computadora; no contiene la aplicación completa de VRlizate.

Arranca con webcam, asistencia sintética, marcador de monitor, autonomía,
casting y Media Vault apagados. Este runner no registra el plugin nativo de
visión del host completo. Un enlace de red correcto no demuestra calibración,
distancia, seguimiento físico, latencia ni FPS. La interfaz muestra ese límite
incluso cuando la página del SDK ofrece controles de sensores.

## Preparar y compilar

Se requiere macOS, Xcode, CocoaPods y Flutter compatible con el SDK elegido.
Utiliza una extracción del SDK que incluya `sdk.manifest.json`; no necesita una
ruta particular de esta computadora:

```sh
python3 tool/use_sdk.py --sdk-root /ruta/al/vrlizate-sdk-1.0.0
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build macos --release --no-pub
```

El helper valida nombres y genera los overrides de todos los paquetes del
manifiesto. `pubspec_overrides.yaml`, el lock y salidas de compilación son
configuración local ignorada. El runner de macOS se genera con `flutter create --platforms=macos
--project-name vrlizate_faro_desktop --org dev.openneom --no-pub .`;
`project.pbxproj`, el esquema y los targets de prueba conservan la identidad
generada. Pub y Flutter regeneran el registrante y los ajustes efímeros.

El producto queda en `build/macos/Build/Products/Release/vrlizate_faro_desktop.app`.
La aplicación conserva el sandbox y los permisos de cliente/servidor de red.
No incluye permisos de cámara o micrófono. Si macOS muestra el aviso de red local,
es necesario permitirlo para enlazar teléfonos en LAN.

## Diagnóstico local

Dentro del directorio Application Support del contenedor de la app se crea
`diagnostics/`:

- `status.json`: contadores de transporte y estado de ambos extremos cada 500 ms.
  No contiene PIN ni invitaciones.
- `invites.json`: invitaciones locales privadas de visor y mando. Contienen el
  PIN de emparejamiento; no publicar, adjuntar a reportes ni copiar a logs.

Las instantáneas usan reemplazo de archivo y no abren un servidor adicional.
La bandera `trackingValidated` permanece falsa: este host no certifica pruebas
físicas. Al cerrar la app se detienen diagnóstico y estación. La precisión y
compatibilidad dependen del snapshot de SDK usado y de las versiones instaladas
en los móviles; no se atribuyen a este ejemplo los resultados de otro snapshot.

El nombre visible es VRlizate Faro. El bundle generado es
`dev.openneom.vrlizateFaroDesktop`; conserva el nombre de ejecutable y targets
generados para no romper `TEST_HOST`. Puede renombrarse solo la carpeta `.app`
al instalarla, manteniendo intacto su contenido.
