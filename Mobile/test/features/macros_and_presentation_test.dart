import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/models/custom_macro.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/controls/controls_viewmodel.dart';
import 'package:remote_app/presentation/touchpad/components/presentation_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeMacroNetworkService extends NetworkService {
  final List<String> sentQueries = [];
  String? nextResponse = 'OK';

  @override
  NetworkState build() => const NetworkState(isConnected: true, connectedHost: 'TestPC');

  @override
  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    sentQueries.add(query);
    return nextResponse;
  }
}

void main() {
  test('CustomMacro validates steps and persists via ControlsViewModel', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeMacroNetworkService();

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );
    addTearDown(container.dispose);

    expect(CustomMacro.isValidStep('KEY:CHORD:CTRL|T'), isTrue);
    expect(CustomMacro.isValidStep('KEY:TYPE:a\nb'), isFalse);
    expect(CustomMacro.isValidStep('UNKNOWN:FOO'), isFalse);

    final vm = container.read(controlsViewModelProvider.notifier);
    const custom = CustomMacro(
      id: 'm_test',
      label: 'Test Combo',
      steps: ['SET:VOLUME:50', 'CMD:PlayPause'],
    );
    vm.addCustomMacro(custom);

    final state = container.read(controlsViewModelProvider);
    expect(state.customMacros.any((m) => m.id == 'm_test'), isTrue);

    final err = await vm.runCustomMacro(custom);
    expect(err, isNull);
    expect(fakeNet.sentQueries, containsAllInOrder(['SET:VOLUME:50', 'CMD:PlayPause']));

    fakeNet.nextResponse = 'BLOCKED:SAFE_MODE';
    final blockedErr = await vm.runCustomMacro(custom);
    expect(blockedErr, contains('Safe Mode'));
  });

  testWidgets('PresentationPanel emits slide and blackout commands', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: PresentationPanel(
            onSendRaw: sent.add,
            onPointerMove: (_, _) {},
            elapsedSeconds: 0,
            isRunning: false,
            onToggleTimer: () {},
            onResetTimer: () {},
            hapticFeedback: false,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Next Slide'));
    await tester.tap(find.text('Previous'));
    await tester.tap(find.text('Blackout (B)'));
    await tester.tap(find.text('Start (F5)'));
    await tester.tap(find.text('End (Esc)'));

    expect(sent, [
      'KEY:ARROWRIGHT',
      'KEY:ARROWLEFT',
      'KEY:PRESS:B',
      'KEY:PRESS:F5',
      'KEY:ESCAPE',
    ]);
  });
}
