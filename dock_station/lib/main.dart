import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vrlizate_tracking/vrlizate_tracking.dart';

import 'dock_diagnostics.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VrlizateDockApp());
}

/// Owns the supplied station, including its disposal when the app unmounts.
class VrlizateDockApp extends StatefulWidget {
  const VrlizateDockApp({
    super.key,
    this.station,
    this.diagnosticsDirectory = getApplicationSupportDirectory,
  });

  final VrDesktopBeaconStation? station;
  final Future<Directory> Function() diagnosticsDirectory;

  @override
  State<VrlizateDockApp> createState() => _VrlizateDockAppState();
}

class _VrlizateDockAppState extends State<VrlizateDockApp> {
  late final VrDesktopBeaconStation _station;
  late final DockDiagnostics _diagnostics;

  @override
  void initState() {
    super.initState();
    _station =
        widget.station ??
        VrDesktopBeaconStation(
          stationName: 'Dock Station Mac mini',
          enableMediaVault: false,
        );
    _station
      ..setSyntheticAssistEnabled(false)
      ..setMonitorFiducialEnabled(false)
      ..setAutonomousModeEnabled(false)
      ..setCastToDesktopEnabled(false);
    _diagnostics = DockDiagnostics(
      _station,
      directory: widget.diagnosticsDirectory,
    );
    unawaited(_diagnostics.start());
  }

  @override
  void dispose() {
    _diagnostics.dispose();
    _station.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Dock Station',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: Column(
      children: [
        _CameraBar(_station),
        Expanded(child: VrDesktopBeaconPage(station: _station)),
      ],
    ),
  );
}

/// The same opt-in as the SDK's webcam switch, visible before pairing.
class _CameraBar extends StatefulWidget {
  const _CameraBar(this.station);

  final VrDesktopBeaconStation station;

  @override
  State<_CameraBar> createState() => _CameraBarState();
}

class _CameraBarState extends State<_CameraBar> {
  bool _pending = false;
  bool _failed = false;

  Future<void> _toggle(bool enable) async {
    setState(() {
      _pending = true;
      _failed = false;
    });
    final started = await widget.station.setWebcamEnabled(enable);
    if (!mounted) return;
    setState(() {
      _pending = false;
      _failed = enable && !started;
    });
  }

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFF1C293C),
    child: SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: widget.station,
        builder: (context, _) {
          final station = widget.station;
          final active = station.webcamNativeActive;
          final frame = station.isNativeVisionLive
              ? station.latestNativeVisionFrame
              : null;
          final handStatus = switch ((
            frame?.hasLeftHand,
            frame?.hasRightHand,
          )) {
            (true, true) => 'Ambas manos',
            (true, _) => 'Mano izquierda',
            (_, true) => 'Mano derecha',
            _ => 'Sin manos detectadas',
          };
          final status = switch ((active, frame != null)) {
            (true, true) => 'Cámara en vivo · $handStatus',
            (true, false) => 'Cámara sin cuadros recientes',
            _ when _pending => 'Cambiando modo de cámara…',
            _ when _failed =>
              'Dock de red · Revisa la cámara y su permiso en macOS',
            _ => 'Dock de red · Cámara apagada',
          };
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$status\nLas distancias son estimaciones hasta calibrar las cámaras.',
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: _pending ? null : () => _toggle(!active),
                  icon: Icon(active ? Icons.videocam_off : Icons.videocam),
                  label: Text(active ? 'Apagar cámara' : 'Activar cámara'),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
