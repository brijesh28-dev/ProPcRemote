import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/controls/components/applications_section.dart';
import 'package:remote_app/presentation/controls/controls_viewmodel.dart';

class _FakeNetGroup4 extends NetworkService {
  final List<String> sentPayloads = [];
  String appsJson =
      '[{"pid":101,"name":"notepad","title":"Untitled - Notepad","memoryMb":20.5,"responding":true}]';
  String nextKillReply = 'BLOCKED:SAFE_MODE';
  String nextCloseReply = 'OK';
  String nextLaunchReply = 'OK';

  @override
  NetworkState build() => const NetworkState(isConnected: true, connectedHost: 'Dev-PC');

  @override
  void sendRaw(String raw) {
    sentPayloads.add(raw);
  }

  @override
  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    sentPayloads.add('QUERY:$query');
    if (query == 'GET:APPS') return appsJson;
    if (query == 'GET:PROCESSES') return appsJson;
    if (query == 'GET:DISPLAYS') return '[]';
    if (query.startsWith('APP:KILL:')) return nextKillReply;
    if (query.startsWith('APP:CLOSE:')) return nextCloseReply;
    if (query.startsWith('APP:LAUNCH:')) return nextLaunchReply;
    if (query.startsWith('APP:FOCUS:')) return 'OK';
    if (query.startsWith('APP:MINIMIZE:')) return 'OK';
    if (query.startsWith('APP:MAXIMIZE:')) return 'OK';
    return 'OK';
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ApplicationsSection uses correlated queries for Launch/Focus/Minimize/Maximize/Close/Kill and enforces biometrics even without confirm dialog', (tester) async {
    SharedPreferences.setMockInitialValues({
      'set_confirmDangerous': false,
      'set_biometric': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup4();
    final fakeBio = FakeBiometricAuthPort(supported: true, nextResult: false);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(fakeBio),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: SingleChildScrollView(child: ApplicationsSection(showAllProcesses: false)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Quick launch Calc uses correlated APP:LAUNCH:calc
    await tester.tap(find.text('Calc'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, contains('QUERY:APP:LAUNCH:calc'));

    // Per-window Minimize & Maximize & Focus buttons exist and send correlated queries
    await tester.tap(find.byTooltip('Minimize window'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, contains('QUERY:APP:MINIMIZE:101'));

    await tester.tap(find.byTooltip('Maximize / restore window'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, contains('QUERY:APP:MAXIMIZE:101'));

    await tester.tap(find.byTooltip('Focus window'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, contains('QUERY:APP:FOCUS:101'));

    // Force kill with confirmDangerous=false and biometricEnabled=true MUST still gate on biometrics
    await tester.tap(find.byTooltip('Force kill'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads.any((p) => p.contains('APP:KILL:')), isFalse);

    // Biometric succeeds -> sends QUERY:APP:KILL:101 and surfaces Safe Mode block snackbar
    fakeBio.nextResult = true;
    await tester.tap(find.byTooltip('Force kill'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, contains('QUERY:APP:KILL:101'));
    expect(find.textContaining('Safe Mode'), findsOneWidget);

    // Windows category includes Minimize Window and Maximize / Restore commands
    final element = tester.element(find.byType(ApplicationsSection));
    final cmds = ProviderScope.containerOf(element).read(controlsViewModelProvider).allCommands;
    expect(cmds.any((c) => c.id == 'cmd_win_minimize'), isTrue);
    expect(cmds.any((c) => c.id == 'cmd_win_maximize'), isTrue);
  });
}
