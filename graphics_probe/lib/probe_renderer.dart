import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;

import 'case_loader.dart';
import 'model_profiles.dart';

/// Four fixed scenes: two lights × two stages, one selected LOD band each.
final class ProbeRenderSet {
  ProbeRenderSet._(this.data, this.band, this.scenes, this.triangles);
  final LoadedProbeCase data;
  final int band;
  final List<fs.Scene> scenes;
  final List<int> triangles;
  bool _disposed = false;

  static Future<ProbeRenderSet> create(LoadedProbeCase data, int band) async {
    if (band < 0 || band >= data.bands.length) {
      throw const FormatException('Unknown model profile.');
    }
    final scenes = <fs.Scene>[];
    final triangles = <int>[];
    final spec = data.spec;
    try {
      for (var light = 0; light < 2; light++) {
        var stage = 0;
        for (final model in [data.before, data.after]) {
          final scene = fs.Scene();
          scenes.add(scene);
          final root = await fs.Node.fromGlbBytes(
            model.glb,
            maxTextureSize: 256,
            onWarning: (warning) => throw FormatException('$warning'),
          );
          // Transfer ownership before further checks, including rejected LODs.
          scene.add(
            fs.Node()
              ..localTransform = vm.Matrix4.translationValues(
                spec.modelPosition[0],
                spec.modelPosition[1],
                spec.modelPosition[2],
              )
              ..add(root),
          );
          selectModelBand(root, model.bands, band);
          final count = selectedModelTriangles(root);
          if (count <= 0 || count > 20000) {
            throw const FormatException(
              'Selected profile has an invalid triangle count.',
            );
          }
          if (light == 0) {
            triangles.add(count);
          } else if (triangles[stage] != count) {
            throw const FormatException('Lighting changed the model geometry.');
          }
          stage++;
          scene.add(
            fs.Node(
                mesh: fs.Mesh(
                  fs.PlaneGeometry(width: 24, depth: 24),
                  fs.PhysicallyBasedMaterial()
                    ..baseColorFactor = vm.Vector4(.20, .29, .24, 1)
                    ..roughnessFactor = .95
                    ..vertexColorWeight = 0,
                ),
              )
              ..localTransform = vm.Matrix4.translationValues(
                0,
                -.02,
                spec.modelPosition[2] / 2,
              ),
          );
          scene.add(
            fs.Node()..addComponent(
              fs.DirectionalLightComponent.aimed(
                fs.DirectionalLight(
                  intensity: light == 0 ? 3 : spec.lightIntensity,
                  color: light == 0
                      ? vm.Vector3.all(1)
                      : vm.Vector3.array(spec.lightColor),
                  castsShadow: false,
                ),
                light == 0
                    ? vm.Vector3(-.4, -1, -.3)
                    : vm.Vector3.array(spec.lightDirection),
              ),
            ),
          );
        }
      }
      return ProbeRenderSet._(data, band, scenes, triangles);
    } catch (_) {
      for (final scene in scenes) {
        scene.dispose();
      }
      rethrow;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final scene in scenes) {
      scene.dispose();
    }
  }
}
