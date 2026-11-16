import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_probe/case_loader.dart';

import 'support/case_fixture.dart';

void main() {
  late Directory temporary;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('graphics_probe_test_');
  });
  tearDown(() async {
    await temporary.delete(recursive: true);
  });

  test(
    'public SDK admits original indexed model before any GPU import',
    () async {
      final fixture = await CaseFixture.create(temporary);
      final loaded = await GraphicsCaseLoader(temporary).load();
      expect(loaded.spec.caseId, fixture.manifest['caseId']);
      expect(loaded.before.glb, fixtureGlb());
      expect(loaded.bands, [const ProbeBand(null, 0)]);
      expect(loaded.before.prototypeId, 'test.sample');
    },
  );
  test('retains matching named LOD profiles from SDK index', () async {
    await CaseFixture.create(temporary, lod: true);
    final loaded = await GraphicsCaseLoader(temporary).load();
    expect(loaded.bands, [
      const ProbeBand('lod0', 0),
      const ProbeBand('lod1', 18),
    ]);
  });
  test('rejects a different after LOD threshold', () async {
    await CaseFixture.create(temporary, lod: true, afterFar: 25);
    await expectLater(
      GraphicsCaseLoader(temporary).load(),
      throwsFormatException,
    );
  });
  final invalid = <String, void Function(Map<String, dynamic>)>{
    'path traversal': (m) => m['caseId'] = '../escape',
    'unknown manifest field': (m) => m['url'] = 'https://invalid.test',
    'model path': (m) => m['modelId'] = 'model../sample',
    'swapped fixed filename': (m) => m['before']['file'] = 'after.vrlw',
    'world SHA mismatch': (m) => m['before']['sha256'] = '0' * 64,
    'model SHA mismatch': (m) => m['after']['modelSha256'] = '0' * 64,
    'negative bytes': (m) => m['before']['bytes'] = -1,
    'world larger than limit': (m) =>
        m['before']['bytes'] = maxProbeWorldBytes + 1,
    'float schema version': (m) => m['formatVersion'] = 1.0,
    'camera without direction': (m) =>
        m['camera']['eye'] = m['camera']['target'],
    'top-down first camera': (m) => m['camera']['eye'] = [0, 11, -5],
    'nearly vertical first camera': (m) => m['camera']['eye'] = [.01, 11, -5],
    'bottom-up second camera': (m) => m['camera']['secondEye'] = [0, -9, -5],
    'nearly vertical second camera': (m) =>
        m['camera']['secondEye'] = [.01, -9, -5],
    'invalid light': (m) => m['light']['intensity'] = 9,
    'zero light direction': (m) => m['light']['direction'] = [0, 0, 0],
    'missing model binding': (m) => m['modelId'] = 'model.missing',
  };
  for (final item in invalid.entries) {
    test('rejects ${item.key}', () async {
      final fixture = await CaseFixture.create(temporary);
      item.value(fixture.manifest);
      await fixture.saveManifest();
      await expectLater(
        GraphicsCaseLoader(temporary).load(),
        throwsFormatException,
      );
    });
  }
  test('rejects nonfinite camera before reading worlds', () {
    final manifest = <String, dynamic>{
      'formatVersion': 1,
      'caseId': 'finite',
      'modelId': 'model.sample',
      for (final stage in ['before', 'after'])
        stage: {
          'file': '$stage.vrlw',
          'bytes': 1,
          'sha256': '0' * 64,
          'modelSha256': '0' * 64,
        },
      'camera': {
        'eye': [double.nan, 1, 0],
        'secondEye': [1, 1, 0],
        'target': [0, 0, -5],
        'modelPosition': [0, 0, -5],
      },
      'light': {
        'color': [1, 1, 1],
        'direction': [0, -1, 0],
        'intensity': 1,
      },
    };
    expect(() => ProbeCaseSpec.fromJson(manifest), throwsFormatException);
  });
  test('rejects oversized manifest without parsing', () async {
    await File('${temporary.path}/active.json')
        .writeAsString(' ' * (maxProbeManifestBytes + 1));
    await expectLater(
      GraphicsCaseLoader(temporary).load(),
      throwsFormatException,
    );
  });
  test('rejects linked world even with correct content SHA', () async {
    final fixture = await CaseFixture.create(temporary);
    final path = '${fixture.generation.path}/before.vrlw';
    await File(path).rename('${temporary.path}/real.vrlw');
    await Link(path).create('${temporary.path}/real.vrlw');
    await expectLater(
      GraphicsCaseLoader(temporary).load(),
      throwsFormatException,
    );
  });
  test('rejects linked generation and linked active manifest', () async {
    final fixture = await CaseFixture.create(temporary);
    await fixture.generation.rename('${temporary.path}/real');
    await Link(fixture.generation.path).create('${temporary.path}/real');
    await expectLater(
      GraphicsCaseLoader(temporary).load(),
      throwsFormatException,
    );
    await File('${temporary.path}/active.json')
        .rename('${temporary.path}/other.json');
    await Link('${temporary.path}/active.json')
        .create('${temporary.path}/other.json');
    await expectLater(
      GraphicsCaseLoader(temporary).load(),
      throwsFormatException,
    );
  });
  test('correct outer digest cannot admit a malformed VRLW', () async {
    final fixture = await CaseFixture.create(temporary);
    final bytes = utf8.encode('VRLW0001broken');
    await File('${fixture.generation.path}/before.vrlw').writeAsBytes(bytes);
    fixture.manifest['before']['bytes'] = bytes.length;
    fixture.manifest['before']['sha256'] = digest(bytes);
    await fixture.saveManifest();
    await expectLater(
      GraphicsCaseLoader(temporary).load(),
      throwsFormatException,
    );
  });
}
