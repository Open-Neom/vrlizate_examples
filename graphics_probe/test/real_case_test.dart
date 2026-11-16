import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_probe/case_loader.dart';

/// Opt-in local evidence cases. No paths are committed or downloaded by tests.
void main() {
  const roots = String.fromEnvironment('GRAPHICS_PROBE_CASE_DIRS');
  if (roots.isEmpty) {
    test(
      'real world admission requires explicitly staged local cases',
      () {},
      skip: 'Pass --dart-define=GRAPHICS_PROBE_CASE_DIRS=/case/a|/case/b',
    );
    return;
  }
  for (final path in roots.split('|')) {
    test(
      'SDK admission and matched profiles: ${Directory(path).uri.pathSegments.where((s) => s.isNotEmpty).last}',
      () async {
        final result = await GraphicsCaseLoader(Directory(path)).load();
        expect(result.before.glb, isNotEmpty);
        expect(result.after.glb, isNotEmpty);
        expect(result.bands, isNotEmpty);
        expect(result.before.worldId, result.after.worldId);
        expect(result.before.prototypeId, result.after.prototypeId);
        expect(result.before.bands, result.after.bands);
        // No GPU scenes, physical sensors, screenshots or FPS are exercised here.
      },
    );
  }
}
