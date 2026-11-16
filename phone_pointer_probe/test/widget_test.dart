import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_pointer_probe/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('starts hidden without real posture and disposes local links', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(840, 390));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('dev.fluttercommunity.plus/sensors/method');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: PhonePointerProbe()));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('enlace local simulado'), findsOneWidget);
    expect(
      find.textContaining('Postura: NO VÁLIDA · Puntero: OCULTO'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });
}
