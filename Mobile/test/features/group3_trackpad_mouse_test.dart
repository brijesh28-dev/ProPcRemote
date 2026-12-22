import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/touchpad/components/integrated_trackpad.dart';

void main() {
  testWidgets('IntegratedTrackpad double-tap fires ONLY onDoubleTap (no duplicate onTap) and single-tap fires onTap', (tester) async {
    int taps = 0;
    int doubleTaps = 0;
    int twoFingerTaps = 0;
    final scrollDeltas = <double>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 400,
            child: IntegratedTrackpad(
              cursorX: 0.5,
              cursorY: 0.5,
              onPanUpdate: (_, _) {},
              onTwoFingerScroll: scrollDeltas.add,
              onTap: () => taps++,
              onTwoFingerTap: () => twoFingerTaps++,
              onDoubleTap: () => doubleTaps++,
              onLeftClick: () {},
              onMiddleClick: () {},
              onRightClick: () {},
              isDragLocked: false,
              onToggleDragLock: () {},
            ),
          ),
        ),
      ),
    );

    final center = tester.getCenter(find.byType(IntegratedTrackpad));

    // 1. Double-tap: should produce 1 doubleTap and 0 single taps
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(doubleTaps, 1);
    expect(taps, 0);

    // 2. Single tap: wait past double-tap window -> 1 single tap
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, 1);
    expect(doubleTaps, 1);

    // 3. Two-finger scroll: moving both fingers down by 20px should scroll ~20px total, not 40px
    scrollDeltas.clear();
    final g1 = await tester.startGesture(center.translate(-20, 0), pointer: 10);
    final g2 = await tester.startGesture(center.translate(20, 0), pointer: 11);
    await g1.moveBy(const Offset(0, 20));
    await g2.moveBy(const Offset(0, 20));
    await tester.pump();
    await g1.up();
    await g2.up();
    await tester.pump();

    final totalDy = scrollDeltas.fold<double>(0, (a, b) => a + b);
    expect(totalDy, closeTo(20.0, 1.0));
  });
}
