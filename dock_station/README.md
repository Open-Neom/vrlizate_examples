# Dock Station para macOS

Host de desarrollo que reutiliza `VrDesktopBeaconPage` y
`VrDesktopBeaconStation` del SDK para unir visor, mando y computadora. Incluye
un adaptador propio para AVFoundation y Vision. Se puede compilar sin la
aplicación privada de VRlizate.

Arranca como Dock Station de red, con cámara, asistencia sintética, marcador de monitor,
autonomía, casting y Media Vault apagados. El enlace funciona aunque no haya
webcam o se deniegue el permiso de cámara.

## Preparar y compilar

Se requiere macOS, Xcode, CocoaPods y Flutter compatible con el SDK elegido.
Utiliza una extracción del SDK que incluya `sdk.manifest.json` y los paquetes
de seguimiento actualizados. El ejemplo acepta cualquier ubicación del SDK.

```sh
python3 tool/use_sdk.py --sdk-root /ruta/al/vrlizate-sdk-1.0.0
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build macos --release --no-pub
```

El helper valida nombres y genera los overrides de todos los paquetes del
manifiesto. `pubspec_overrides.yaml`, el lock y las salidas de compilación son
configuración local ignorada. El runner de macOS registra
`DockDesktopVisionPlugin.swift` junto con los plugins generados por Flutter.
Conserva el registro, los permisos de cámara y la referencia en
`project.pbxproj` si actualizas la plantilla de Flutter.

El producto queda en `build/macos/Build/Products/Release/vrlizate_dock_station.app`.
La aplicación conserva el sandbox, los permisos de cliente y servidor de red,
y el permiso de cámara. No solicita micrófono. Si macOS muestra el aviso de red
local, permite el acceso para enlazar teléfonos en LAN.

## Probar el Dock Station

1. Abre la aplicación y deja la cámara apagada. Vincula el visor y el mando
   con sus invitaciones respectivas. Comprueba la conexión de cada extremo y
   que aumenten los contadores de transporte.
2. Con una cámara integrada o USB conectada, pulsa **Activar cámara**. Acepta
   el permiso de macOS. Si lo denegaste, revisa **Ajustes del Sistema →
   Privacidad y seguridad → Cámara**. En un Mac mini se prefiere la webcam
   externa. La detección usa la cámara seleccionada por el sistema como
   alternativa.
3. Espera **Cámara en vivo**. Este estado solo indica recepción de cuadros
   recientes. En el panel de la estación comprueba que aumente el contador de
   cuadros y que los indicadores de cuerpo y manos respondan al entrar y salir
   del encuadre. Apunta sin pinzar y comprueba después una pinza breve por mano.
   Compara siempre el resultado con el visor. Una conexión activa por sí sola
   no demuestra calibración ni distancias físicas.
4. Para delegar el análisis del mando, activa el modo autónomo del puente.
   El Dock Station espera dos capturas recientes y distintas de ambas manos con los
   índices identificados. Mantén el índice extendido al apuntar. Para abrir
   Apps o Configuración, relájalo y mantén el pellizco derecho o izquierdo,
   respectivamente. La cámara del mando se recupera al perder la observación.
5. Pulsa **Apagar cámara**. Comprueba que se apague el indicador de captura,
   que dejen de llegar cuadros y que los enlaces de red sigan funcionando.

Vision procesa localmente el cuerpo, hasta dos manos y marcadores de VRlizate.
El adaptador descarta cuadros tardíos y limita el inicio de cada análisis a un
intervalo mínimo de 48 ms. No guarda ni transmite vídeo de la webcam. El SDK
recibe puntos normalizados, señales de pinza, estado del índice y marcadores.
Un índice oculto o ambiguo no cuenta como índice relajado. El tiempo de captura
`timestampMicros` usa el reloj monotónico de la Mac, con la entrada al callback
como alternativa si falta la marca de origen. `captureAgeUs` incluye la espera
hasta entregar el evento al canal nativo. No mide el trayecto hasta el visor.

## Diagnóstico local

Dentro de Application Support del contenedor se crea `diagnostics/` con dos archivos.

- `status.json` resume cada 500 ms el transporte, los extremos enlazados y la
  cámara. `webcamNativeActive` indica que se inició la sesión. `nativeVisionLive`
  requiere cuadros recientes. El archivo no contiene PIN, invitaciones ni
  coordenadas de las manos.
  `handPacketsSent` cuenta datagramas enviados con una observación nueva de
  una o ambas manos. Las predicciones y los cuadros sin manos quedan fuera
  del contador. `lastHandCaptureToSendUs` estima en microsegundos el tiempo
  desde la captura hasta el envío del último cuadro de manos. Suma la edad
  informada por la cámara y el procesamiento del Dock Station en Dart. Excluye la
  cola del canal nativo, la red y la presentación del visor. Vale `null` si
  falta la medición, la cámara deja de entregar cuadros o se pierde el visor.
- `invites.json` guarda las invitaciones privadas de visor y mando. Contienen
  el PIN de emparejamiento. No publiques este archivo ni lo adjuntes a reportes.

Las instantáneas usan reemplazo de archivo y no abren un servidor adicional.
La bandera `trackingValidated` permanece falsa porque este host no certifica
pruebas físicas. Las pruebas de widgets usan una cámara simulada y las de red
usan sockets locales. Ninguna mide FPS ni confirma el seguimiento real.
Al cerrar la app se detienen diagnóstico y estación.

El nombre visible es Dock Station. El bundle generado es
`dev.openneom.vrlizateDockStation`. Conserva el nombre de ejecutable y los
targets generados para mantener `TEST_HOST`. Puede renombrarse solo la carpeta
`.app` al instalarla, manteniendo intacto su contenido.
