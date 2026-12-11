import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'bootstrap.dart';
import 'core/theme/app_theme.dart';
import 'presentation/main_screen.dart';
import 'presentation/settings/settings_viewmodel.dart';

Future<void> main() async {
  await bootstrap();
}

class ProPcRemoteApp extends ConsumerWidget {
  const ProPcRemoteApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (themeMode, reduceMotion) = ref.watch(
      settingsViewModelProvider.select((s) => (s.themeMode, s.reduceMotion)),
    );
    final systemDisableAnims = MediaQuery.disableAnimationsOf(context);
    final effectiveReduceMotion = reduceMotion || systemDisableAnims;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Pro PC Remote',
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      themeAnimationDuration:
          effectiveReduceMotion ? Duration.zero : const Duration(milliseconds: 200),
      home: const MainScreen(),
    );
  }
}
