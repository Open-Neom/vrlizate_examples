# Native VRLW graphics probe

Developer-only, local comparison host for the mobile VRlizate renderer. It is an
example, not a new SDK module or the public app launcher. Load two raw `.vrlw`
worlds, inspect one packaged model at a time with identical virtual camera/light
settings, and explicitly switch Before/After, neutral/case light, front/oblique
view and declared LOD band.

The UI reports the **applied** case, model, band and model-only triangle count.
Counts use the renderer's public index-aware `MeshData.triangleCount`; the QA
ground is excluded. They are not FPS, physical VRAM, tracking or calibration
measurements. LODs are selected manually to inspect their geometry; this does not
measure distance-triggered transitions in the full app.

## Portable setup

Use Flutter supporting Flutter GPU (the development environment used Flutter
3.50 pre-release), Android SDK/JDK 17, and a complete VRlizate SDK extracted from
a verified distribution. The committed pubspec contains version constraints,
never paths from the author's computer. A local checkout can be configured with:

```sh
python3 tool/use_sdk.py --sdk-root /path/to/extracted/vrlizate-sdk
flutter pub get --offline
flutter analyze
flutter test
python3 -m unittest discover -s test_python -v
```

The helper checks the SDK manifest and package names, and generates an ignored
`pubspec_overrides.yaml`; it does not download, compile or execute SDK code. For a
fresh dependency cache, install the required packages separately under your
normal development policy. Local overrides do not establish package provenance;
verify the distribution SHA before extracting it.

The Android toolchain is pinned to Gradle 8.14, AGP 8.11.1 and Kotlin 2.2.20, with
legacy Kotlin integration, JDK 17, a 2 GiB Gradle heap, no heap dumps and
`org.gradle.daemon=false`. Gradle dependency resolution defaults offline. A fresh
cache requires deliberate provisioning; `VRLIZATE_QA_GRADLE_OFFLINE=false` opts in
to Gradle resolution online. The settings flag cannot prevent a missing Gradle
wrapper distribution from downloading before settings are evaluated.

Before building, check reservations, cached wrapper/SDK/dependencies and free
disk space. The GFX035 run requires at least 1800 MiB free before starting, with an
external watchdog aborting below 700 MiB or after 300 seconds. These are operational
guards, not guarantees of build success or peak storage. This example does not
delete caches automatically. Build only when the shared compiler slot is free:

```sh
flutter build apk --profile --target-platform android-arm64
```

Verify the resulting APK manifest's package, activity, Flutter GPU metadata and
`debuggable=true` before installing. The Android applicationId intentionally
remains `com.example.vrlizate_ceiba_probe`, replacing the existing isolated QA
host with `adb install -r` when signed by the same developer key. No uninstall is
required and private staged cases survive a normal update. The portable source
namespace/activity is `dev.openneom.graphics_probe.MainActivity`; the app label is
“VRlizate Graphics QA”. This is a debug-signed developer host, not a distribution
artifact. A signature conflict requires resolving the signing identity, not
silently uninstalling the existing host. This project declares no camera or
tracking feature. Standard debug/profile manifests enable Flutter development
network access; inspect merged permissions from transitive plugins.

## Publish a case without rebuilding

After the one-time host install and successful `run-as ... id` check, use an
explicit authorized device serial. The publisher makes no discovery calls.

```sh
python3 tool/stage_case.py --serial DEVICE_SERIAL --case-id fern-035-01 \
  --before /path/to/before.vrlw --after /path/to/after.vrlw \
  --before-model /path/to/before-model.glb --after-model /path/to/after-model.glb \
  --config tool/case_config.example.json
```

The two local GLBs supply expected hashes of the models **inside** the worlds;
they are not transferred separately. Edit `modelId` in the config to the actual
resource ID (for example `model.plant`). World IDs, prototype binding, LOD root
names, distance thresholds and hysteresis must agree between stages. Geometry,
normals/materials and actual triangle counts may differ.

The host's application-support directory contains:

```text
qa_models/
  active.json
  fern-035-01/
    before.vrlw
    after.vrlw
```

On Android this is the app's private `files/qa_models` directory. Generation IDs
match `[a-z0-9][a-z0-9_-]{0,47}`. They are immutable: attempting to publish an
existing generation fails. The script sends bytes through stdin using escaped
`run-as` shell arguments, renames each temporary world, then atomically renames
the manifest **last**. A failed transfer leaves the previous active manifest.
Incomplete generations are not activated and may be removed manually when no
reader uses them; no automatic pruning is implemented.

Press **Recargar** explicitly. The loader rejects unexpected manifest fields,
paths/symlinks, worlds above 32 MiB, manifests above 8 KiB, nonfinite/out-of-range
camera/light settings, and mismatched lengths/hashes. It checks both the world
SHA and the selected model SHA using the public SDK helper. It then invokes
`VrlzPackage.decode` and `worldBundle.openWorld`, letting SDK admission validate
the entire package before renderer import. Readers close after copying the
selected resource. This is an integrity-checked private QA workflow, not an
untrusted-download sandbox or a signature trust system.

For declared LODs, the renderer exposes exactly one named root per selected
band. Missing/duplicate/nested roots or geometry outside the declared branches
are rejected. Importer handedness transforms are preserved beneath a placement
node. Only accepted, complete scenes replace the applied labels/data. Stale
asynchronous results are disposed; failures preserve the previous comparison.
Retired scenes dispose after widget replacement. Fixed virtual cameras and two
identical light options make screenshots comparable; no device orientation,
physical movement, cast, microphone or network tracking is used.

Manifest formatVersion 1 includes `caseId`, `modelId`, `before`/`after` entries
(`file`, `bytes`, lowercase `sha256`, lowercase `modelSha256`), camera (`eye`,
`secondEye`, `target`, `modelPosition`) and light (`color`, `direction`,
`intensity`). Coordinates are virtual meters within ±1024; colors are 0..1 and
light intensity 0..8. Both camera rays stay within ±1.45 radians of horizontal,
preventing the fixed rig from silently clamping vertical views or retaining an
earlier yaw. The host caps selected geometry at 20,000 triangles and imports
textures at a 256 pixel ceiling for this controlled QA comparison. This ceiling is
a probe setting, not the production world's texture quality.

## Validation scope

Loader tests generate original tiny indexed GLBs and VRLW bundles through the
public SDK, exercising admission, profile matching, hashes, bounds, symlinks and
malformed containers without GPU. Root-selection and async ownership tests are
separate. Python tests replace subprocess completely; they never contact ADB.
The publisher only identifies raw world magic; full model validation belongs
to SDK admission on load. Native compilation and actual screenshots are separate
gates and must be recorded with the exact SDK/Flutter/APK/case hashes. A green
host test does not establish mobile image quality or performance.
