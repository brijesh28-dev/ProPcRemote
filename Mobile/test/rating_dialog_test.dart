import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/presentation/common/rating_dialog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpRatingDialog(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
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
    ));
    await tester.tap(find.text('Show Dialog'));
    await tester.pumpAndSettle();
  }

  testWidgets('RatingDialog shows correctly and responds to rating', (WidgetTester tester) async {
    await pumpRatingDialog(tester);

    expect(find.text('Enjoying Pro PC Remote?'), findsOneWidget);
    
    // Tap on the 3rd star
    await tester.tap(find.byIcon(Icons.star_border).at(2));
    await tester.pumpAndSettle();

    // Click submit
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    // Should show feedback form for 3 stars
    expect(find.text('We\'re sorry to hear that'), findsOneWidget);
  });

  testWidgets('RatingDialog redirects for 5 stars', (WidgetTester tester) async {
    await pumpRatingDialog(tester);

    // Tap on the 5th star
    await tester.tap(find.byIcon(Icons.star_border).last);
    await tester.pumpAndSettle();

    // Click submit
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    // Should show snackbar for redirect
    expect(find.text('Redirecting to App Store...'), findsOneWidget);
  });
}
