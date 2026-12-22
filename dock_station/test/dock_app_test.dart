import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_dock_station/dock_diagnostics.dart';
import 'package:vrlizate_dock_station/main.dart';
import 'package:vrlizate_tracking/vrlizate_tracking.dart';

class _TestVision implements VrDesktopVisionPlatform {
  final framesController = StreamController<VrDesktopVisionFrame>.broadcast(
    sync: true,
  );
  int requests = 0;
  int stops = 0;
  bool granted = false;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<Map<String, dynamic>?> readCapabilities() async => null;

  @override
  Future<bool> startCapture() async {
    requests++;
    return granted;
  }

  @override
  Future<void> stopCapture() async {
    stops++;
  }

  @override
  Stream<VrDesktopVisionFrame> get frames => framesController.stream;
}

class _Station extends VrDesktopBeaconStation {
  _Station({super.visionPlatform}) : super(enableMediaVault: false);

  void tick() => notifyListeners();

  int starts = 0;
  int disposals = 0;
  bool? requestedWebcam;

  @override
  Future<void> start({bool enableWebcam = false}) async {
    starts++;
    requestedWebcam = enableWebcam;
  }

  @override
  void dispose() {
    disposals++;
    super.dispose();
  }
}

Future<Directory> _noFiles() async =>
    throw const FileSystemException('Disabled in widget lifecycle test');

class _UdpTap {
  _UdpTap(this.socket) {
    _sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? dg;
      while ((dg = socket.receive()) != null) {
        _controller.add(Uint8List.fromList(dg!.data));
      }
    });
  }

  final RawDatagramSocket socket;
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();
  late final StreamSubscription<RawSocketEvent> _sub;

  Future<Uint8List> nextKind(int kind) => _controller.stream
      .firstWhere((d) => VrDesktopBeaconWire.hasMagic(d) && d[4] == kind)
      .timeout(const Duration(seconds: 2));

  Future<void> close() async {
    await _sub.cancel();
    await _controller.close();
    socket.close();
  }
}

void main() {
  test('local diagnostics separate hand sends from network presence', () async {
    final dir = await Directory.systemTemp.createTemp('dock-test-');
    final station = _Station();
    final diagnostics = DockDiagnostics(station, directory: () async => dir);
    addTearDown(() async {
      diagnostics.dispose();
      station.dispose();
      await dir.delete(recursive: true);
    });
    await diagnostics.start();
    final file = File('${dir.path}/diagnostics/status.json');
    final status = jsonDecode(await file.readAsString()) as Map;
    expect(status['handPacketsSent'], 0);
    expect(status.containsKey('lastHandCaptureToSendUs'), isTrue);
    expect(status['lastHandCaptureToSendUs'], isNull);
    expect(status['trackingValidated'], isFalse);
    expect(status.containsKey('pin'), isFalse);
  });

  testWidgets('owns one station and starts without sensing or simulation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final station = _Station();
    await tester.pumpWidget(
      VrlizateDockApp(station: station, diagnosticsDirectory: _noFiles),
    );
    await tester.pump();
    expect(station.starts, 1);
    expect(station.requestedWebcam, isFalse);
    expect(station.syntheticAssistEnabled, isFalse);
    expect(station.autonomousModeEnabled, isFalse);
    expect(station.castToDesktopEnabled, isFalse);
    expect(find.textContaining('Cámara apagada'), findsOneWidget);
    await tester.pumpWidget(
      VrlizateDockApp(station: station, diagnosticsDirectory: _noFiles),
    );
    expect(station.starts, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(station.disposals, 1);
  });

  testWidgets('camera is opt-in and can recover after a denied request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final vision = _TestVision();
    addTearDown(vision.framesController.close);
    final station = _Station(visionPlatform: vision);
    await tester.pumpWidget(
      VrlizateDockApp(station: station, diagnosticsDirectory: _noFiles),
    );
    await tester.pump();
    expect(vision.requests, 0);
    expect(vision.framesController.hasListener, isFalse);

    Future<void> tapAndRefresh(String label) async {
      await tester.tap(find.text(label));
      // Complete the asynchronous permission and stream subscription work,
      // then draw the resulting state without waiting on the dashboard timer.
      await tester.pump();
      // StreamSubscription.cancel can complete on the root isolate.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump();
    }

    await tapAndRefresh('Activar cámara');
    expect(vision.requests, 1);
    expect(vision.framesController.hasListener, isFalse);
    expect(find.textContaining('Revisa la cámara'), findsOneWidget);
    expect(station.syntheticAssistEnabled, isFalse);

    vision.granted = true;
    await tapAndRefresh('Activar cámara');
    expect(vision.requests, 2);
    expect(find.textContaining('sin cuadros recientes'), findsOneWidget);
    vision.framesController.add(const VrDesktopVisionFrame(timestampMicros: 1));
    station.tick();
    await tester.pump();
    expect(find.textContaining('Cámara en vivo'), findsOneWidget);
    expect(find.textContaining('Sin manos detectadas'), findsOneWidget);
    expect(station.nativeVisionFramesReceived, 1);
    vision.framesController.add(
      const VrDesktopVisionFrame(
        timestampMicros: 2,
        leftWrist: VrDesktopKeypoint2D(.6, .4),
      ),
    );
    station.tick();
    await tester.pump();
    expect(find.textContaining('Mano izquierda'), findsOneWidget);

    final stops = vision.stops;
    await tapAndRefresh('Apagar cámara');
    expect(vision.stops, greaterThan(stops));
    expect(vision.framesController.hasListener, isFalse);
    expect(find.textContaining('Cámara apagada'), findsOneWidget);
    expect(station.isNativeVisionLive, isFalse);
    expect(station.starts, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'relays 46B compact gamepad pointerPoseReady bit 0x08, negotiates e2eAck, '
    'and increments directive epoch on legacy Visor swap',
    () async {
      final station = VrDesktopBeaconStation(
        discoveryPort: 0,
        enableMediaVault: false,
      );
      await station.start(enableWebcam: false);
      final invite = station.pairingInvite!;
      final stationPort = station.boundPort!;
      final handshakeKey = VrDesktopBeaconWire.deriveHandshakeKey(
        invite.stationId,
        invite.pin,
      );

      final visorTap = _UdpTap(
        await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0),
      );
      final joyTap = _UdpTap(
        await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0),
      );
      final legacyVisorTap = _UdpTap(
        await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0),
      );
      addTearDown(() async {
        await visorTap.close();
        await joyTap.close();
        await legacyVisorTap.close();
        station.dispose();
      });

      // 1. Pair Visor v2 advertising E2E compactSeqAck ('cack': true).
      final visorAckFuture = visorTap.nextKind(
        VrDesktopBeaconWire.helloAckKind,
      );
      visorTap.socket.send(
        VrDesktopBeaconWire.encodeAuthenticatedJson(
          kind: VrDesktopBeaconWire.helloKind,
          key: handshakeKey,
          payload: const {
            'role': 'visor',
            'v': 2,
            'cack': true,
            'cn': 'visor-cack-001',
          },
        ),
        InternetAddress.loopbackIPv4,
        stationPort,
      );
      final visorAck = VrDesktopBeaconWire.decodeAuthenticatedJson(
        expectedKind: VrDesktopBeaconWire.helloAckKind,
        key: handshakeKey,
        datagram: await visorAckFuture,
      )!;
      final visorKey = VrDesktopBeaconWire.deriveSessionKey(
        stationId: invite.stationId,
        pin: invite.pin,
        clientNonce: 'visor-cack-001',
        serverNonce: visorAck['sn'] as String,
      );

      // 2. Pair Joystick v2 and capture negotiated e2eAck flag.
      final joyAckFuture = joyTap.nextKind(VrDesktopBeaconWire.helloAckKind);
      joyTap.socket.send(
        VrDesktopBeaconWire.encodeAuthenticatedJson(
          kind: VrDesktopBeaconWire.helloKind,
          key: handshakeKey,
          payload: const {'role': 'joystick', 'v': 2, 'cn': 'joy-nonce-000021'},
        ),
        InternetAddress.loopbackIPv4,
        stationPort,
      );
      final joyAck = VrDesktopBeaconWire.decodeAuthenticatedJson(
        expectedKind: VrDesktopBeaconWire.helloAckKind,
        key: handshakeKey,
        datagram: await joyAckFuture,
      )!;
      final joyKey = VrDesktopBeaconWire.deriveSessionKey(
        stationId: invite.stationId,
        pin: invite.pin,
        clientNonce: 'joy-nonce-000021',
        serverNonce: joyAck['sn'] as String,
      );

      // 3. Send 46-byte compact gamepad frame with pointerPoseReady (bit 0x08
      // at byte 42) wrapped in a 68-byte VRB1 relay PDU.
      final compact46 = Uint8List(46);
      final bd = ByteData.sublistView(compact46);
      compact46[0] = 0x56;
      compact46[1] = 0x04;
      bd.setUint32(2, 1, Endian.little);
      bd.setUint32(6, 1000, Endian.little);
      bd.setUint32(
        10,
        (3 << 30) | (511 << 20) | (511 << 10) | 511,
        Endian.little,
      );
      compact46[42] = 0x08;

      final pdu = Uint8List(68);
      pdu.setRange(0, 6, const [
        0x56,
        0x52,
        0x42,
        0x31,
        VrDesktopBeaconWire.joystickControllerFrameKind,
        VrDesktopBeaconWire.relayCompactGamepadFrameType,
      ]);
      pdu.setRange(6, 52, compact46);
      pdu.setRange(
        52,
        68,
        VrDesktopBeaconWire.computeTag(
          joyKey,
          Uint8List.sublistView(pdu, 0, 52),
        ),
      );

      final relayedFuture = visorTap.nextKind(
        VrDesktopBeaconWire.joystickControllerFrameKind,
      );
      joyTap.socket.send(pdu, InternetAddress.loopbackIPv4, stationPort);
      final relayed = await relayedFuture;
      expect(relayed.length, 68);
      expect(relayed[5], VrDesktopBeaconWire.relayCompactGamepadFrameType);
      expect(
        VrDesktopBeaconWire.verifyTagConstantTime(visorKey, relayed, 52),
        isTrue,
      );
      final relayedCompact46 = Uint8List.sublistView(relayed, 6, 52);
      expect(relayedCompact46[42] & 0x08, 0x08);

      // 4. Verify negotiated e2eAck and Visor -> Station -> Joystick seq ACK.
      expect(joyAck['e2eAck'], isTrue);
      final relayedSeqAckFuture = joyTap.nextKind(
        VrDesktopBeaconWire.compactSeqAckKind,
      );
      visorTap.socket.send(
        VrDesktopBeaconWire.encodeCompactSeqAck(key: visorKey, sequence: 1),
        InternetAddress.loopbackIPv4,
        stationPort,
      );
      final relayedSeqAck = await relayedSeqAckFuture;
      expect(
        VrDesktopBeaconWire.decodeCompactSeqAck(
          key: joyKey,
          datagram: relayedSeqAck,
        ),
        1,
      );

      // 5. Verify monotonic bridgeDirective epoch and e2eAck downgrade when a
      // legacy-v2 Visor (without 'cack') replaces the active Visor.
      final dirTrueFuture = joyTap.nextKind(
        VrDesktopBeaconWire.bridgeDirectiveKind,
      );
      visorTap.socket.send(
        VrDesktopBeaconWire.encodeAuthenticatedJson(
          kind: VrDesktopBeaconWire.helloKind,
          key: handshakeKey,
          payload: const {
            'role': 'visor',
            'v': 2,
            'cack': true,
            'cn': 'visor-cack-002',
          },
        ),
        InternetAddress.loopbackIPv4,
        stationPort,
      );
      final dirTrue = VrDesktopBeaconWire.decodeAuthenticatedJson(
        expectedKind: VrDesktopBeaconWire.bridgeDirectiveKind,
        key: joyKey,
        datagram: await dirTrueFuture,
      )!;
      expect(dirTrue['e2eAck'], isTrue);
      final epochTrue = dirTrue['ep'] as int;
      expect(epochTrue, greaterThanOrEqualTo(1));

      final dirFalseFuture = joyTap.nextKind(
        VrDesktopBeaconWire.bridgeDirectiveKind,
      );
      legacyVisorTap.socket.send(
        VrDesktopBeaconWire.encodeAuthenticatedJson(
          kind: VrDesktopBeaconWire.helloKind,
          key: handshakeKey,
          payload: const {'role': 'visor', 'v': 2, 'cn': 'visor-legacy-003'},
        ),
        InternetAddress.loopbackIPv4,
        stationPort,
      );
      final dirFalse = VrDesktopBeaconWire.decodeAuthenticatedJson(
        expectedKind: VrDesktopBeaconWire.bridgeDirectiveKind,
        key: joyKey,
        datagram: await dirFalseFuture,
      )!;
      expect(dirFalse['e2eAck'], isFalse);
      expect(dirFalse['ep'] as int, greaterThan(epochTrue));
    },
  );
}
