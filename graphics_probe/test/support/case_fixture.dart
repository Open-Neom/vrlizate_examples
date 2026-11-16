import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:vrlizate_apps/vrlizate_apps.dart';
import 'package:vrlizate_world/vrlizate_world.dart';

/// Original, tiny indexed mesh: two triangles near, one far. No bundled assets.
Uint8List fixtureGlb({bool lod = false}) {
  final binary = Uint8List(60);
  final data = ByteData.sublistView(binary);
  const points = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0];
  for (var i = 0; i < points.length; i++) {
    data.setFloat32(i * 4, points[i], Endian.little);
  }
  const indices = [0, 1, 2, 0, 2, 3];
  for (var i = 0; i < indices.length; i++) {
    data.setUint16(48 + i * 2, indices[i], Endian.little);
  }
  final document = <String, dynamic>{
    'asset': {'version': '2.0'},
    'buffers': [
      {'byteLength': binary.length},
    ],
    'bufferViews': [
      {'buffer': 0, 'byteOffset': 0, 'byteLength': 48},
      {'buffer': 0, 'byteOffset': 48, 'byteLength': 12},
    ],
    'accessors': [
      {'bufferView': 0, 'componentType': 5126, 'count': 4, 'type': 'VEC3'},
      {'bufferView': 1, 'componentType': 5123, 'count': 6, 'type': 'SCALAR'},
      {'bufferView': 1, 'componentType': 5123, 'count': 3, 'type': 'SCALAR'},
    ],
    'materials': [
      {
        'pbrMetallicRoughness': {
          'baseColorFactor': [0.3, 0.7, 0.4, 1],
        },
      },
    ],
    'meshes': [
      for (var i = 0; i < (lod ? 2 : 1); i++)
        {
          'primitives': [
            {
              'attributes': {'POSITION': 0},
              'indices': i + 1,
              'material': 0,
            },
          ],
        },
    ],
    'nodes': lod
        ? [
            {
              'name': 'lod0',
              'children': [2],
            },
            {
              'name': 'lod1',
              'children': [3],
            },
            {'mesh': 0},
            {'mesh': 1},
          ]
        : [
            {'mesh': 0},
          ],
    'scenes': [
      {
        'nodes': lod ? [0, 1] : [0],
      },
    ],
    'scene': 0,
  };
  final metadata = utf8.encode(jsonEncode(document));
  final padded = (metadata.length + 3) & ~3;
  final result = Uint8List(28 + padded + binary.length);
  final header = ByteData.sublistView(result);
  header
    ..setUint32(0, 0x46546c67, Endian.little)
    ..setUint32(4, 2, Endian.little)
    ..setUint32(8, result.length, Endian.little)
    ..setUint32(12, padded, Endian.little)
    ..setUint32(16, 0x4e4f534a, Endian.little);
  result.fillRange(20, 20 + padded, 32);
  result.setRange(20, 20 + metadata.length, metadata);
  header
    ..setUint32(20 + padded, binary.length, Endian.little)
    ..setUint32(24 + padded, 0x004e4942, Endian.little);
  result.setRange(28 + padded, result.length, binary);
  return result;
}

Uint8List fixtureWorld(Uint8List glb, {bool lod = false, double far = 18}) =>
    VrlwBundleCodec.encode(<String, dynamic>{
      'schemaVersion': 1,
      'id': 'test.graphics',
      'title': 'Original graphics fixture',
      'revision': '1.0.0',
      'license': 'CC0-1.0',
      'gridId': 'test-graphics',
      'cellSizeMeters': 12,
      'origin': {'type': 'local'},
      'prototypes': ['test.sample'],
      'regions': [
        {
          'x': 0,
          'z': 0,
          'entities': [
            {
              'id': 'sample',
              'prototypeId': 'test.sample',
              'x': 1,
              'y': 0,
              'z': 1,
            },
          ],
        },
      ],
      'resources': [
        {'id': 'model.sample', 'type': 'model.glb', 'data': base64Encode(glb)},
      ],
      'prototypeBindings': [
        {
          'prototypeId': 'test.sample',
          'model': 'model.sample',
          if (lod)
            'lods': [
              {'node': 'lod0', 'minDistanceMeters': 0},
              {'node': 'lod1', 'minDistanceMeters': far},
            ],
        },
      ],
    });

String digest(List<int> bytes) =>
    VrPackageIntegrityVerifier.computeSha256Hex(bytes);

class CaseFixture {
  CaseFixture(this.root, this.manifest);
  final Directory root;
  final Map<String, dynamic> manifest;
  Directory get generation => Directory('${root.path}/${manifest['caseId']}');
  Future<void> saveManifest() =>
      File('${root.path}/active.json').writeAsString(jsonEncode(manifest));

  static Future<CaseFixture> create(
    Directory root, {
    bool lod = false,
    double afterFar = 18,
  }) async {
    final glb = fixtureGlb(lod: lod);
    final before = fixtureWorld(glb, lod: lod);
    final after = fixtureWorld(glb, lod: lod, far: afterFar);
    Map<String, dynamic> entry(String name, Uint8List data) => {
      'file': name,
      'bytes': data.length,
      'sha256': digest(data),
      'modelSha256': digest(glb),
    };
    final result = CaseFixture(root, {
      'formatVersion': 1,
      'caseId': 'fixture-001',
      'modelId': 'model.sample',
      'before': entry('before.vrlw', before),
      'after': entry('after.vrlw', after),
      'camera': {
        'eye': [0, 1.4, 0],
        'secondEye': [3, 1.5, -.5],
        'target': [0, 1, -5],
        'modelPosition': [0, 0, -5],
      },
      'light': {
        'color': [1, .9, .8],
        'direction': [-.4, -1, -.3],
        'intensity': 1.35,
      },
    });
    await result.generation.create(recursive: true);
    await File('${result.generation.path}/before.vrlw').writeAsBytes(before);
    await File('${result.generation.path}/after.vrlw').writeAsBytes(after);
    await result.saveManifest();
    return result;
  }
}
