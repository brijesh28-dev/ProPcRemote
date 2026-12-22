import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/email_launcher_port.dart';

class RatingDialog extends StatefulWidget {
  const RatingDialog({super.key});

  static const String repoUrl = 'https://github.com/brijesh28-dev/ProPcRemote';
  static const String reportEmail = 'aebexa.masterlibrary@gmail.com';
  static const String feedbackHistoryKey = 'user_feedback_history';

  static Future<SharedPreferences> _resolvePrefs(BuildContext context) async {
    try {
      return ProviderScope.containerOf(context, listen: false)
          .read(sharedPreferencesProvider);
    } catch (_) {
      return SharedPreferences.getInstance();
    }
  }

  static EmailLauncherPort _resolveEmailLauncher(BuildContext context) {
    try {
      return ProviderScope.containerOf(context, listen: false)
          .read(emailLauncherProvider);
    } catch (_) {
      return MethodChannelEmailLauncher();
    }
  }

  static Future<void> _sendEmailWithFallback(
    BuildContext context, {
    required String subject,
    required String body,
    required ScaffoldMessengerState messenger,
    required EmailLauncherPort launcher,
  }) async {
    final launched = await launcher.sendEmail(
      to: reportEmail,
      subject: subject,
      body: body,
    );
    if (launched) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Opening email app to send report to $reportEmail'),
        ),
      );
      return;
    }
    messenger.showSnackBar(
      const SnackBar(
        content: Text('No email app found. Report copied for $reportEmail'),
      ),
    );
    await Clipboard.setData(
      ClipboardData(text: 'To: $reportEmail\nSubject: $subject\n\n$body'),
    ).catchError((_) {});
  }

  static Future<void> showReportIssueDialog(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final launcher = _resolveEmailLauncher(context);
    final prefs = await _resolvePrefs(context);
    if (!context.mounted) return;
    final submittedText = await showDialog<String>(
      context: context,
      builder: (_) => const _FeedbackDialog(
        title: 'Report Issue',
        hintText: 'Describe the issue or bug to email to $reportEmail...',
        submitLabel: 'Send Email',
      ),
    );
    if (submittedText == null || submittedText.isEmpty) return;

    final existing = prefs.getStringList(feedbackHistoryKey) ?? const <String>[];
    final stamp = DateTime.now().toIso8601String().substring(0, 16);
    await prefs.setStringList(
      feedbackHistoryKey,
      ['[$stamp] (Issue) $submittedText', ...existing].take(20).toList(growable: false),
    );

    if (!messenger.mounted) return;
    await _sendEmailWithFallback(
      messenger.context,
      subject: 'Pro PC Remote Issue Report',
      body: submittedText,
      messenger: messenger,
      launcher: launcher,
    );
  }

  static Future<void> showIfNeeded(BuildContext context) async {
    final prefs = await _resolvePrefs(context);
    final bool doNotAsk = prefs.getBool('do_not_ask_rating') ?? false;
    if (doNotAsk) return;

    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (_) => const RatingDialog(),
      );
    }
  }

  @override
  State<RatingDialog> createState() => _RatingDialogState();
}

class _RatingDialogState extends State<RatingDialog> {
  int _rating = 0;

  Future<void> _submit() async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final launcher = RatingDialog._resolveEmailLauncher(context);
    final prefs = await RatingDialog._resolvePrefs(context);
    await prefs.setBool('do_not_ask_rating', true);

    if (!mounted) return;
    final selectedRating = _rating;
    nav.pop();

    if (selectedRating >= 4) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Thank you! GitHub link copied to clipboard.'),
        ),
      );
      await Clipboard.setData(const ClipboardData(text: RatingDialog.repoUrl))
          .catchError((_) {});
    } else if (selectedRating > 0 && nav.context.mounted) {
      final submittedText = await showDialog<String>(
        context: nav.context,
        builder: (_) => const _FeedbackDialog(
          title: 'Send Feedback',
          hintText: 'Share what could work better...',
          submitLabel: 'Send Email Report',
        ),
      );
      if (submittedText != null && submittedText.isNotEmpty) {
        final existing =
            prefs.getStringList(RatingDialog.feedbackHistoryKey) ?? const <String>[];
        final stamp = DateTime.now().toIso8601String().substring(0, 16);
        final updated = [
          '[$stamp] ($selectedRating★) $submittedText',
          ...existing,
        ].take(20).toList(growable: false);
        await prefs.setStringList(RatingDialog.feedbackHistoryKey, updated);
        if (!messenger.mounted) return;
        await RatingDialog._sendEmailWithFallback(
          messenger.context,
          subject: 'Pro PC Remote Report ($selectedRating★)',
          body: submittedText,
          messenger: messenger,
          launcher: launcher,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Enjoying Pro PC Remote?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Tap a star to rate your experience.'),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(5, (index) {
              return IconButton(
                icon: Icon(
                  index < _rating ? Icons.star : Icons.star_border,
                  color: Colors.amber,
                  size: 36,
                ),
                onPressed: () => setState(() => _rating = index + 1),
              );
            }),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final nav = Navigator.of(context);
            final parentContext = nav.context;
            nav.pop();
            if (parentContext.mounted) {
              await RatingDialog.showReportIssueDialog(parentContext);
            }
          },
          child: const Text('Report Issue'),
        ),
        TextButton(
          onPressed: () async {
            final prefs = await RatingDialog._resolvePrefs(context);
            await prefs.setBool('do_not_ask_rating', true);
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('Never Ask Again'),
        ),
        ElevatedButton(
          onPressed: _rating > 0 ? _submit : null,
          child: const Text('Submit'),
        ),
      ],
    );
  }
}

class _FeedbackDialog extends StatefulWidget {
  final String title;
  final String hintText;
  final String submitLabel;

  const _FeedbackDialog({
    required this.title,
    required this.hintText,
    required this.submitLabel,
  });

  @override
  State<_FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends State<_FeedbackDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        decoration: InputDecoration(
          hintText: widget.hintText,
        ),
        maxLines: 3,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            final text = _controller.text.trim();
            if (text.isEmpty) return;
            Navigator.pop(context, text);
          },
          child: Text(widget.submitLabel),
        ),
      ],
    );
  }
}
