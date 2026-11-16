import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vrlizate_tracking/vrlizate_tracking.dart';

import 'faro_diagnostics.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VrlizateFaroApp());
}

/// Owns the supplied station, including its disposal when the app unmounts.
class VrlizateFaroApp extends StatefulWidget {
  const VrlizateFaroApp({
    super.key,
    this.station,
    this.diagnosticsDirectory = getApplicationSupportDirectory,
  });

  final VrDesktopBeaconStation? station;
  final Future<Directory> Function() diagnosticsDirectory;

  @override
  State<VrlizateFaroApp> createState() => _VrlizateFaroAppState();
}

class _VrlizateFaroAppState extends State<VrlizateFaroApp> {
  late final VrDesktopBeaconStation _station;
  late final FaroDiagnostics _diagnostics;

  @override
  void initState() {
    super.initState();
    _station =
        widget.station ??
        VrDesktopBeaconStation(
          stationName: 'VRlizate Faro Mac mini',
          enableMediaVault: false,
        );
    _station
      ..setSyntheticAssistEnabled(false)
      ..setMonitorFiducialEnabled(false)
      ..setAutonomousModeEnabled(false)
      ..setCastToDesktopEnabled(false);
    _diagnostics = FaroDiagnostics(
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
    title: 'VRlizate Faro',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: Column(
      children: [
        const Material(
          color: Color(0xFF1C293C),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.all(10),
              child: Text(
                'Faro de red · Visión nativa no incluida · '
                'Esta vista no valida distancias ni seguimiento físico.',
              ),
            ),
          ),
        ),
        Expanded(child: VrDesktopBeaconPage(station: _station)),
      ],
    ),
  );
}
