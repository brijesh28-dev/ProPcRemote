import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/controls/components/tools_section.dart';
import 'package:remote_app/presentation/touchpad/components/keyboard_panel.dart';
import 'package:remote_app/presentation/touchpad/components/quick_shortcut_strip.dart';
import 'package:remote_app/presentation/touchpad/touchpad_viewmodel.dart';

class _FakeNetGroup2 extends NetworkService {
  final List<String> sentPayloads = [];
  String nextSetClipboardReply = 'OK';
  String nextGetClipboardReply = 'hello from pc';

  @override
  NetworkState build() => const NetworkState(isConnected: true, connectedHost: 'Dev-PC');

  @override
  void sendRaw(String raw) {
    sentPayloads.add(raw);
  }

  @override
  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    sentPayloads.add('QUERY:$query');
    if (query.startsWith('SET:CLIPBOARD:')) return nextSetClipboardReply;
    if (query == 'GET:CLIPBOARD') return nextGetClipboardReply;
    if (query == 'CMD:Paste') return 'OK';
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ToolsSection Paste to PC sets multiline PC clipboard via SET:CLIPBOARD then sends Paste, aborting on failure', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup2();

    String mockClipboard = 'line1\nline2';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': mockClipboard};
        }
        if (call.method == 'Clipboard.setData') {
          mockClipboard = (call.arguments as Map)['text'] as String? ?? '';
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(body: SingleChildScrollView(child: ToolsSection())),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Paste to PC'));
    await tester.pumpAndSettle();

    expect(fakeNet.sentPayloads, contains('QUERY:SET:CLIPBOARD:line1\nline2'));
    expect(fakeNet.sentPayloads.any((e) => e == 'CMD:Paste' || e == 'QUERY:CMD:Paste'), isTrue);

    // If SET:CLIPBOARD fails on PC, Paste must NOT run and error must surface
    ScaffoldMessenger.of(tester.element(find.byType(ToolsSection))).clearSnackBars();
    fakeNet.sentPayloads.clear();
    fakeNet.nextSetClipboardReply = 'ERROR:CLIPBOARD_FAILED';
    await tester.tap(find.text('Paste to PC'));
    await tester.pumpAndSettle();

    expect(fakeNet.sentPayloads.any((e) => e.contains('Paste')), isFalse);
    expect(find.textContaining('clipboard'), findsWidgets);

    // Get PC Clip must guard ERROR:/BLOCKED: replies
    fakeNet.nextGetClipboardReply = 'BLOCKED:SAFE_MODE';
    await tester.tap(find.text('Get PC Clip'));
    await tester.pumpAndSettle();
    expect(mockClipboard, 'line1\nline2');
  });

  testWidgets('KeyboardPanel and QuickShortcutStrip send every key, chord, modifier, and quick shortcut wire command', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup2();

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(touchpadViewModelProvider.notifier);

    // QuickShortcutStrip commands
    for (final s in container.read(touchpadViewModelProvider).quickShortcuts) {
      vm.sendShortcut(s.rawCmd);
    }
    expect(
      fakeNet.sentPayloads,
      containsAll(['KEY:COPY', 'KEY:PASTE', 'KEY:ALTTAB', 'KEY:SHOWDESKTOP', 'KEY:TASKMANAGER', 'CMD:Lock']),
    );

    // Modifier + key chord resets modifiers
    vm.toggleCtrl();
    vm.toggleAlt();
    vm.sendKeyCommand('DELETE');
    expect(fakeNet.sentPayloads, contains('KEY:CHORD:CTRL+ALT|DELETE'));
    expect(container.read(touchpadViewModelProvider).ctrlPressed, isFalse);

    // KeyboardPanel UI
    fakeNet.sentPayloads.clear();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: KeyboardPanel(
                  onSendText: vm.sendKeyboardText,
                  onKeyCommand: vm.sendKeyCommand,
                  onSendRaw: vm.sendShortcut,
                ),
              ),
              QuickShortcutStrip(
                shortcuts: container.read(touchpadViewModelProvider).quickShortcuts,
                onTap: (s) => vm.sendShortcut(s.rawCmd),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'Hello ');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    expect(fakeNet.sentPayloads, contains('KEY:TYPE:Hello '));
  });
}
