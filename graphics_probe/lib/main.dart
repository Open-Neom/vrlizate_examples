import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart' as fs;
import 'package:path_provider/path_provider.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show HeadTracker;
import 'package:vrlizate_scene/vrlizate_scene.dart';

import 'case_loader.dart';
import 'latest_load.dart';
import 'probe_renderer.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  try {
    await fs.Scene.initializeStaticResources();
    if (!fs.Scene.isReadyToRender) throw StateError('GPU no disponible');
    final support = await getApplicationSupportDirectory();
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: GraphicsProbe(
          loader: GraphicsCaseLoader(Directory('${support.path}/qa_models')),
        ),
      ),
    );
  } catch (error, stack) {
    debugPrintStack(label: '$error', stackTrace: stack);
    runApp(
      MaterialApp(
        home: Scaffold(body: Center(child: Text('$error'))),
      ),
    );
  }
}

class _FixedTracker extends HeadTracker {
  _FixedTracker(StereoHeadRig rig) : super(target: rig);
  @override
  bool get canStart => false;
}

class GraphicsProbe extends StatefulWidget {
  const GraphicsProbe({super.key, required this.loader});
  final GraphicsCaseLoader loader;
  @override
  State<GraphicsProbe> createState() => _GraphicsProbeState();
}

class _GraphicsProbeState extends State<GraphicsProbe> {
  late final rig = StereoHeadRig(eyeCenter: vm.Vector3(0, 1.4, 0));
  late final tracker = _FixedTracker(rig);
  final profile = VrViewerProfile();
  late final LatestLoad<ProbeRenderSet> _load;
  int stage = 0, light = 0, view = 0;

  @override
  void initState() {
    super.initState();
    _load = LatestLoad<ProbeRenderSet>(
      disposeValue: (value) => value.dispose(),
      retireValue: (value) =>
          WidgetsBinding.instance.addPostFrameCallback((_) => value.dispose()),
      changed: () {
        if (!mounted) return;
        _setCamera();
        setState(() {});
      },
    );
    _reload();
  }

  Future<void> _reload() async {
    await _load.reload(() async {
      final data = await widget.loader.load();
      return ProbeRenderSet.create(data, 0);
    });
  }

  void _setCamera() {
    final spec = _load.value?.data.spec;
    if (spec == null) return;
    rig.cameraRig.position = vm.Vector3.array(
      view == 0 ? spec.eye : spec.secondEye,
    );
    rig.cameraRig.lookAt(vm.Vector3.array(spec.target));
  }

  void _select({int? nextStage, int? nextLight, int? nextView}) {
    setState(() {
      stage = nextStage ?? stage;
      light = nextLight ?? light;
      view = nextView ?? view;
      _setCamera();
    });
  }

  void _selectBand(int index) {
    final current = _load.value;
    if (_load.busy || current == null || current.band == index) return;
    _load.reload(() => ProbeRenderSet.create(current.data, index));
  }

  @override
  void dispose() {
    _load.close();
    tracker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = _load.value;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          if (current != null)
            Positioned.fill(
              child: VrViewerProfileScope(
                profile: profile,
                onChanged: (_) {},
                child: StereoSceneView(
                  key: ValueKey(
                    '${identityHashCode(current)}/$stage/$light/$view',
                  ),
                  scene: current.scenes[light * 2 + stage],
                  rig: rig,
                  headTracker: tracker,
                  quality: VrQualityPreset.low,
                  dynamicScaling: false,
                  touchFallback: false,
                  doubleTapToRecenter: false,
                  zenithRecenter: false,
                  enableTempleTap: false,
                  enableHandTracking: false,
                  enableHaptics: false,
                  gazeEnabled: false,
                  showReticle: false,
                  showHomeControl: false,
                  showControllerFeedback: false,
                  showAlignmentDivider: false,
                  locomotionEnabled: false,
                  lookInputEnabled: false,
                ),
              ),
            ),
          Positioned(
            top: 10,
            left: 16,
            right: 16,
            child: SafeArea(
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    onPressed: _load.busy ? null : _reload,
                    child: Text(_load.busy ? 'Cargando…' : 'Recargar'),
                  ),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Luz neutra')),
                      ButtonSegment(value: 1, label: Text('Luz del caso')),
                    ],
                    selected: {light},
                    onSelectionChanged: (v) => _select(nextLight: v.single),
                  ),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Frente')),
                      ButtonSegment(value: 1, label: Text('Oblicua')),
                    ],
                    selected: {view},
                    onSelectionChanged: (v) => _select(nextView: v.single),
                  ),
                  if (current != null)
                    DropdownButton<int>(
                      value: current.band,
                      items: [
                        for (var i = 0; i < current.data.bands.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text(current.data.bands[i].label),
                          ),
                      ],
                      onChanged: _load.busy
                          ? null
                          : (i) {
                              if (i != null) _selectBand(i);
                            },
                    ),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: 8,
            left: 16,
            right: 16,
            child: SafeArea(
              child: Card(
                color: const Color(0xee121923),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (current != null)
                        Text(
                          '${current.data.spec.caseId} · ${current.data.spec.modelId} · '
                          '${current.data.bands[current.band].label} · '
                          '${stage == 0 ? "ANTES" : "DESPUÉS"} · '
                          '${current.triangles[stage]} triángulos del modelo · Cámara virtual fija',
                        ),
                      if (current == null)
                        const Text(
                          'Publica un caso local con tool/stage_case.py y pulsa Recargar.',
                        ),
                      if (_load.error != null)
                        Text(
                          'Carga rechazada: ${_load.error}',
                          key: const Key('case-error'),
                          style: const TextStyle(color: Colors.amber),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton(
                            onPressed: current == null
                                ? null
                                : () => _select(nextStage: 0),
                            child: const Text('Antes'),
                          ),
                          const SizedBox(width: 16),
                          FilledButton(
                            onPressed: current == null
                                ? null
                                : () => _select(nextStage: 1),
                            child: const Text('Después'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
