import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vrlizate_apps/vrlizate_apps.dart';

const maxProbeWorldBytes = 32 * 1024 * 1024;
const maxProbeManifestBytes = 8 * 1024;
final probeCaseIdPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,47}$');
final probeModelIdPattern = RegExp(r'^model\.[a-z][a-z0-9_-]{0,47}$');
final _shaPattern = RegExp(r'^[0-9a-f]{64}$');

Map<String, dynamic> _object(dynamic value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.length != keys.length ||
      !value.keys.toSet().containsAll(keys)) {
    throw const FormatException('Unexpected graphics case fields.');
  }
  return value;
}

String _digest(dynamic value) {
  if (value is! String || !_shaPattern.hasMatch(value)) {
    throw const FormatException('Expected a lowercase SHA-256.');
  }
  return value;
}

List<double> _vector(dynamic value, {bool color = false}) {
  if (value is! List || value.length != 3) {
    throw const FormatException('Expected a three-component vector.');
  }
  return List.unmodifiable(
    value.map((v) {
      if (v is! num ||
          !v.isFinite ||
          (color ? v < 0 || v > 1 : v.abs() > 1024)) {
        throw const FormatException('Vector is outside QA bounds.');
      }
      return v.toDouble();
    }),
  );
}

double _distanceSquared(List<double> a, List<double> b) => List.generate(
  3,
  (i) => (a[i] - b[i]) * (a[i] - b[i]),
).fold(0.0, (a, b) => a + b);

void _validateCameraRay(List<double> eye, List<double> target) {
  final dx = target[0] - eye[0], dz = target[2] - eye[2];
  final pitch = math.atan2(
    (target[1] - eye[1]).abs(),
    math.sqrt(dx * dx + dz * dz),
  );
  if (_distanceSquared(eye, target) < 1e-8 || pitch > 1.45) {
    throw const FormatException(
      'Camera direction exceeds the fixed QA rig pitch.',
    );
  }
}

final class ProbeFileSpec {
  ProbeFileSpec.fromJson(dynamic value, String expectedName) {
    final j = _object(value, {'file', 'bytes', 'sha256', 'modelSha256'});
    if (j['file'] != expectedName ||
        j['bytes'] is! int ||
        j['bytes'] <= 0 ||
        j['bytes'] > maxProbeWorldBytes) {
      throw const FormatException('Invalid bounded world file.');
    }
    name = expectedName;
    bytes = j['bytes'] as int;
    sha256 = _digest(j['sha256']);
    modelSha256 = _digest(j['modelSha256']);
  }
  late final String name, sha256, modelSha256;
  late final int bytes;
}

final class ProbeCaseSpec {
  ProbeCaseSpec.fromJson(dynamic value) {
    final j = _object(value, {
      'formatVersion',
      'caseId',
      'modelId',
      'before',
      'after',
      'camera',
      'light',
    });
    if (j['formatVersion'] is! int ||
        j['formatVersion'] != 1 ||
        j['caseId'] is! String ||
        !probeCaseIdPattern.hasMatch(j['caseId']) ||
        j['modelId'] is! String ||
        !probeModelIdPattern.hasMatch(j['modelId'])) {
      throw const FormatException('Invalid graphics case identity.');
    }
    caseId = j['caseId'] as String;
    modelId = j['modelId'] as String;
    before = ProbeFileSpec.fromJson(j['before'], 'before.vrlw');
    after = ProbeFileSpec.fromJson(j['after'], 'after.vrlw');
    final camera = _object(j['camera'], {
      'eye',
      'secondEye',
      'target',
      'modelPosition',
    });
    eye = _vector(camera['eye']);
    secondEye = _vector(camera['secondEye']);
    target = _vector(camera['target']);
    modelPosition = _vector(camera['modelPosition']);
    _validateCameraRay(eye, target);
    _validateCameraRay(secondEye, target);
    final light = _object(j['light'], {'color', 'direction', 'intensity'});
    lightColor = _vector(light['color'], color: true);
    lightDirection = _vector(light['direction']);
    final intensity = light['intensity'];
    if (_distanceSquared(lightDirection, [0, 0, 0]) < 1e-8 ||
        intensity is! num ||
        !intensity.isFinite ||
        intensity < 0 ||
        intensity > 8) {
      throw const FormatException('Invalid QA light.');
    }
    lightIntensity = intensity.toDouble();
  }
  late final String caseId, modelId;
  late final ProbeFileSpec before, after;
  late final List<double> eye, secondEye, target, modelPosition;
  late final List<double> lightColor, lightDirection;
  late final double lightIntensity;
}

final class ProbeBand {
  const ProbeBand(this.node, this.minDistanceMeters);
  final String? node;
  final double minDistanceMeters;
  String get label =>
      node == null ? 'Único (sin LOD)' : '$node ≥ $minDistanceMeters m';
  @override
  bool operator ==(Object other) =>
      other is ProbeBand &&
      node == other.node &&
      minDistanceMeters == other.minDistanceMeters;
  @override
  int get hashCode => Object.hash(node, minDistanceMeters);
}

final class ProbeModel {
  const ProbeModel(
    this.glb,
    this.bands,
    this.worldId,
    this.prototypeId,
    this.hysteresis,
  );
  final Uint8List glb;
  final List<ProbeBand> bands;
  final String worldId, prototypeId;
  final double hysteresis;
}

final class LoadedProbeCase {
  const LoadedProbeCase(this.spec, this.before, this.after);
  final ProbeCaseSpec spec;
  final ProbeModel before, after;
  List<ProbeBand> get bands => before.bands;
}

/// Local developer data only. SDK admission runs before any renderer is called.
final class GraphicsCaseLoader {
  const GraphicsCaseLoader(this.root);
  final Directory root;

  Future<LoadedProbeCase> load() async {
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException(
        'Stage a case in the private qa_models directory first.',
      );
    }
    final raw = await _readBounded(
      File('${root.path}/active.json'),
      maxProbeManifestBytes,
    );
    final spec = ProbeCaseSpec.fromJson(jsonDecode(utf8.decode(raw)));
    final directory = Directory('${root.path}/${spec.caseId}');
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('Case generation must be a real directory.');
    }
    final before = await _model(spec, spec.before, directory);
    final after = await _model(spec, spec.after, directory);
    if (before.worldId != after.worldId ||
        before.prototypeId != after.prototypeId ||
        before.hysteresis != after.hysteresis ||
        before.bands.length != after.bands.length ||
        List.generate(
          before.bands.length,
          (i) => before.bands[i] != after.bands[i],
        ).any((different) => different)) {
      throw const FormatException('Before/after world or LOD profiles differ.');
    }
    return LoadedProbeCase(spec, before, after);
  }

  Future<ProbeModel> _model(
    ProbeCaseSpec spec,
    ProbeFileSpec file,
    Directory dir,
  ) async {
    final bytes = await _readBounded(
      File('${dir.path}/${file.name}'),
      maxProbeWorldBytes,
    );
    if (bytes.length != file.bytes ||
        VrPackageIntegrityVerifier.computeSha256Hex(bytes) != file.sha256) {
      throw const FormatException('World length or SHA-256 mismatch.');
    }
    if (!VrlzWorldBundle.hasRawVrlwMagic(bytes)) {
      throw const FormatException('Expected a raw VRLW world.');
    }
    final bundle = VrlzPackage.decode(bytes).worldBundle;
    if (bundle == null) throw const FormatException('Expected a data world.');
    final prepared = await bundle.openWorld(bundle.manifest.entrypoint);
    try {
      final matches = prepared.reader.index.prototypeBindings
          .where((binding) => binding.model == spec.modelId)
          .toList();
      if (matches.length != 1) {
        throw const FormatException(
          'Model requires one unambiguous prototype binding.',
        );
      }
      final binding = matches.single;
      final glb = prepared.resources[spec.modelId];
      if (glb == null ||
          VrPackageIntegrityVerifier.computeSha256Hex(glb) !=
              file.modelSha256) {
        throw const FormatException('Model SHA-256 mismatch.');
      }
      final bands = binding.lods.isEmpty
          ? const [ProbeBand(null, 0)]
          : binding.lods
                .map((level) => ProbeBand(level.node, level.minDistanceMeters))
                .toList();
      return ProbeModel(
        Uint8List.fromList(glb),
        List.unmodifiable(bands),
        prepared.reader.index.id,
        binding.prototypeId,
        binding.lodHysteresisMeters,
      );
    } finally {
      await prepared.reader.close();
    }
  }
}

Future<Uint8List> _readBounded(File file, int maximum) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      await file.length() > maximum) {
    throw const FormatException('Missing, linked or oversized QA file.');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(0, maximum + 1)) {
    bytes.add(chunk);
    if (bytes.length > maximum) {
      throw const FormatException('QA file grew beyond its limit.');
    }
  }
  return bytes.takeBytes();
}
