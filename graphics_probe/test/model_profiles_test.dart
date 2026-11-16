import 'dart:typed_data';

import 'package:flutter_scene/scene.dart' as fs;
import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_probe/case_loader.dart';
import 'package:graphics_probe/model_profiles.dart';

void main() {
  const bands = [ProbeBand('lod0', 0), ProbeBand('lod1', 18)];
  test('public mesh counter uses six indices, not four shared vertices', () {
    final mesh = fs.MeshData.build(
      positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0]),
      indices: [0, 1, 2, 0, 2, 3],
    );
    expect(mesh.vertexCount, 4);
    expect(mesh.triangleCount, 2);
  });
  test('one declared root remains visible and selection reverses cleanly', () {
    final near = fs.Node(name: 'lod0'), far = fs.Node(name: 'lod1');
    final root = fs.Node()
      ..add(near)
      ..add(far);
    selectModelBand(root, bands, 0);
    expect(near.visible, isTrue);
    expect(far.visible, isFalse);
    selectModelBand(root, bands, 1);
    expect(near.visible, isFalse);
    expect(far.visible, isTrue);
  });
  test('rejects missing, repeated and nested roots', () {
    final missing = fs.Node()..add(fs.Node(name: 'lod0'));
    final repeated = fs.Node()
      ..add(fs.Node(name: 'lod0'))
      ..add(fs.Node(name: 'lod0'))
      ..add(fs.Node(name: 'lod1'));
    final nested = fs.Node()
      ..add(fs.Node(name: 'lod0')..add(fs.Node(name: 'lod1')));
    for (final root in [missing, repeated, nested]) {
      expect(() => selectModelBand(root, bands, 0), throwsFormatException);
    }
  });
  test('single no-LOD model is accepted; invalid selections fail', () {
    final root = fs.Node();
    selectModelBand(root, [const ProbeBand(null, 0)], 0);
    expect(root.visible, isTrue);
    expect(() => selectModelBand(root, bands, 2), throwsFormatException);
  });
}
