# Phone pointer probe

Native Android QA for the SDK phone controller. Observes real accelerometer and
gyroscope samples and displays the receiver's posture and pointer policy result.
The two controller links run in the same process: this does **not** test Bluetooth,
Wi-Fi, latency, optical calibration or the other phone's position. No camera is
opened by the posture gate.

Generate local overrides with `python3 tool/use_sdk.py --sdk-root <sdk-directory>`.
The source manifest has no machine-specific dependency paths. Build with Flutter
and launch on a phone. Choose the right control's **Láser** mode, then move that
pad. Hold the phone in landscape with the display upright; lower it flat or turn
it to portrait and inspect the label. An inactive/centered Vista pad stays hidden.

A side-of-body grip is also valid: hold the phone in landscape at your right or
left side, display upright toward your body and rear camera outward. It need not
be in front of your chest. Laying it display-up/camera-down must hide the pointer.
Changing world yaw alone does not change the gravity-based qualification.

The one-handed fullscreen laser remains available in controller settings. Its
automatic layout shortcut is opt-in; normal users keep their chosen controls.
Posture does not establish absolute yaw or prove which device the camera faces.
