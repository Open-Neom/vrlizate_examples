import 'dart:async';

import 'package:flutter/material.dart';
import 'package:vrlizate_joystick/vrlizate_joystick.dart';

void main() => runApp(const MaterialApp(home: PhonePointerProbe()));

/// An in-process authenticated-link stand-in, not a radio or tracking test.
class _LocalLink implements VrControllerLink {
  final _messages = StreamController<Object?>();
  late _LocalLink peer;
  bool _open = true;

  @override
  Stream<Object?> get messages => _messages.stream;
  @override
  bool get isOpen => _open && peer._open;
  @override
  void add(Object data) {
    if (isOpen) peer._messages.add(data);
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (!_open) return;
    _open = false;
    unawaited(_messages.close());
    unawaited(peer.close());
  }
}

class PhonePointerProbe extends StatefulWidget {
  const PhonePointerProbe({super.key});
  @override
  State<PhonePointerProbe> createState() => _PhonePointerProbeState();
}

class _PhonePointerProbeState extends State<PhonePointerProbe> {
  final _service = VrRemoteControllerService();
  late final _LocalLink _phone;
  late final Future<VrControllerLink> Function() _connector;
  late final Timer _timer;
  late final ValueNotifier<RemoteControllerState> _state;

  @override
  void initState() {
    super.initState();
    final host = _LocalLink();
    _phone = _LocalLink();
    host.peer = _phone;
    _phone.peer = host;
    _connector = () async => _phone;
    _service.attachControllerLink(host, sessionToken: _service.sessionToken);
    _state = ValueNotifier(_service.latestState);
    // Only the small diagnostic label repaints; sensor/control code is the SDK.
    _timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (mounted) _state.value = _service.latestState;
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _state.dispose();
    _service.dispose();
    unawaited(_phone.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        PhoneControllerPage(
          autoConnect: true,
          allowWifiConnection: false,
          connectionLabel: 'Prueba local de postura',
          linkConnector: _connector,
        ),
        Positioned(
          top: 6,
          left: 160,
          right: 160,
          child: IgnorePointer(
            child: ValueListenableBuilder<RemoteControllerState>(
              valueListenable: _state,
              builder: (context, state, _) => Material(
                color: const Color(0xE6111727),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text(
                    'Sensores reales · enlace local simulado\n'
                    'Postura: ${state.pointerPoseReady ? "VÁLIDA" : "NO VÁLIDA"} · '
                    'Puntero: ${VrPhonePointerPolicy.isPointing(state) ? "ACTIVO" : "OCULTO"}\n'
                    'Láser X ${state.laserX.toStringAsFixed(2)} · '
                    'Y ${state.laserY.toStringAsFixed(2)}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
