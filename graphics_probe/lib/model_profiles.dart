import 'package:flutter_scene/scene.dart' as fs;

import 'case_loader.dart';

/// Select exactly one SDK-declared root, without drawing both levels together.
void selectModelBand(fs.Node root, List<ProbeBand> bands, int selected) {
  if (selected < 0 || selected >= bands.length || bands.isEmpty) {
    throw const FormatException('Invalid selected model band.');
  }
  if (bands.length == 1 && bands.single.node == null) return;
  final names = bands.map((b) => b.node).toSet();
  if (names.contains(null) || names.length != bands.length) {
    throw const FormatException('Ambiguous model LOD roots.');
  }
  final found = <String, int>{};
  void visit(fs.Node node, String? owner) {
    final name = node.name;
    if (names.contains(name)) {
      if (owner != null) throw const FormatException('Nested model LOD roots.');
      owner = name;
      found[name] = (found[name] ?? 0) + 1;
      node.visible = name == bands[selected].node;
    }
    if (owner == null && (node.mesh?.primitives.isNotEmpty ?? false)) {
      throw const FormatException(
        'Geometry outside the selected LOD contract.',
      );
    }
    for (final child in node.children) {
      visit(child, owner);
    }
  }

  visit(root, null);
  if (names.any((name) => found[name] != 1)) {
    throw const FormatException('Missing or repeated model LOD root.');
  }
}

/// Only model geometry, excluding QA ground. MeshData counts indices correctly.
int selectedModelTriangles(fs.Node node) {
  if (!node.visible) return 0;
  var count = 0;
  for (final primitive in node.mesh?.primitives ?? <fs.MeshPrimitive>[]) {
    count += primitive.geometry.extractMeshData().triangleCount;
  }
  for (final child in node.children) {
    count += selectedModelTriangles(child);
  }
  return count;
}
