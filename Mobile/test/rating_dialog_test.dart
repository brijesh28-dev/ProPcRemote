import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/services/email_launcher_port.dart';
import 'package:remote_app/presentation/common/rating_dialog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<(SharedPreferences, FakeEmailLauncherPort)> pumpRatingDialog(
    WidgetTester tester, {
    bool emailSuccess = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeEmail = FakeEmailLauncherPort(nextResult: emailSuccess);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          emailLauncherProvider.overrideWithValue(fakeEmail),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => const RatingDialog(),
                ),
                child: const Text('Show Dialog'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show Dialog'));
    await tester.pumpAndSettle();
    return (prefs, fakeEmail);
  }

  testWidgets('RatingDialog persists typed feedback and launches email report when rating < 4', (WidgetTester tester) async {
    final (prefs, fakeEmail) = await pumpRatingDialog(tester);

    expect(find.text('Enjoying Pro PC Remote?'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.star_border).at(2));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(find.text('Send Feedback'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Multi-display needs DDC support');
    await tester.tap(find.text('Send Email Report'));
    await tester.pumpAndSettle();

    final saved = prefs.getStringList('user_feedback_history') ?? [];
    expect(saved.length, 1);
    expect(saved.first, contains('Multi-display needs DDC support'));
    expect(fakeEmail.sent, hasLength(1));
    expect(fakeEmail.sent.first.to, 'aebexa.masterlibrary@gmail.com');
    expect(fakeEmail.sent.first.body, contains('Multi-display needs DDC support'));
  });

  testWidgets('RatingDialog copies email fallback when no email client is available', (WidgetTester tester) async {
    final (_, fakeEmail) = await pumpRatingDialog(tester, emailSuccess: false);

    await tester.tap(find.text('Report Issue'));
    await tester.pumpAndSettle();

    expect(find.text('Report Issue'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'File transfer paused');
    await tester.tap(find.text('Send Email'));
    await tester.pumpAndSettle();

    expect(fakeEmail.sent, hasLength(1));
    expect(fakeEmail.sent.first.to, 'aebexa.masterlibrary@gmail.com');
    expect(find.textContaining('aebexa.masterlibrary@gmail.com'), findsOneWidget);
  });

  testWidgets('RatingDialog copies GitHub repo link for >= 4 stars', (WidgetTester tester) async {
    final (prefs, _) = await pumpRatingDialog(tester);

    await tester.tap(find.byIcon(Icons.star_border).last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(find.textContaining('GitHub link copied'), findsOneWidget);
    expect(prefs.getBool('do_not_ask_rating'), isTrue);
  });
}
