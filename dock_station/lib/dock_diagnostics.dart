import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:vrlizate_tracking/vrlizate_tracking.dart';

/// Local transport snapshots; pairing secrets never enter status or stdout.
class DockDiagnostics {
  DockDiagnostics(this.station, {required this.directory});

  final VrDesktopBeaconStation station;
  final Future<Directory> Function() directory;
  Timer? _timer;
  Directory? _destination;
  bool _closed = false;
  bool _writing = false;
  String? _lastInvites;

  Future<void> start() async {
    try {
      final support = await directory();
      if (_closed) return;
      _destination = await Directory(
        '${support.path}/diagnostics',
      ).create(recursive: true);
      if (_closed) return;
      await _write();
      if (_closed) return;
      _timer = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => unawaited(_write()),
      );
    } catch (error) {
      debugPrint('Dock Station diagnostics unavailable: ${error.runtimeType}');
    }
  }

  void dispose() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _write() async {
    final destination = _destination;
    if (_closed || _writing || destination == null) return;
    _writing = true;
    try {
      // Capture station state before the first await so disposal cannot cause
      // later reads from a station whose lifetime has ended.
      final invite = station.pairingInvite;
      final frame = station.isNativeVisionLive
          ? station.latestNativeVisionFrame
          : null;
      final status = jsonEncode({
        'utc': DateTime.now().toUtc().toIso8601String(),
        'kind': station.isNativeVisionLive
            ? 'network-with-native-vision'
            : 'network-transport-only',
        'nativeVisionLive': frame != null,
        'leftHandVisible': frame?.hasLeftHand ?? false,
        'rightHandVisible': frame?.hasRightHand ?? false,
        'visionOffloaded':
            station.latestDirective?.offloadJoystickVisionToDesktop ?? false,
        'running': station.isRunning,
        'visorConnected': station.isVisorConnected,
        'joystickConnected': station.isDirectJoystickConnected,
        'packetsSent': station.packetsSent,
        'feedbackReceived': station.feedbackReceived,
        'joystickFramesCoordinated': station.joystickFramesCoordinated,
        'nativeVisionFrames': station.nativeVisionFramesReceived,
        'handPacketsSent': station.handPacketsSent,
        'lastHandCaptureToSendUs': station.lastHandCaptureToSendUs,
        'webcamEnabled': station.webcamEnabled,
        'webcamNativeActive': station.webcamNativeActive,
        'syntheticAssistEnabled': station.syntheticAssistEnabled,
        'autonomousModeEnabled': station.autonomousModeEnabled,
        'trackingValidated': false,
      });
      final invites = jsonEncode({
        'available': invite != null,
        if (invite != null) ...{
          'visor': invite.toUri().toString(),
          'joystick': invite.toJoystickUri().toString(),
        },
      });
      await _replace(destination, 'status.json', status);
      if (!_closed && invites != _lastInvites) {
        await _replace(destination, 'invites.json', invites);
        _lastInvites = invites;
      }
    } catch (error) {
      debugPrint('Dock Station snapshot unavailable: ${error.runtimeType}');
    } finally {
      _writing = false;
    }
  }

  Future<void> _replace(Directory root, String name, String data) async {
    final temporary = File('${root.path}/$name.tmp');
    await temporary.writeAsString(data, flush: true);
    await temporary.rename('${root.path}/$name');
  }
}
