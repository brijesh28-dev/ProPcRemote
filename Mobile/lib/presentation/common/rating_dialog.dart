import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/providers/app_providers.dart';

class RatingDialog extends StatefulWidget {
  const RatingDialog({super.key});

  static const String repoUrl = 'https://github.com/brijesh28-dev/ProPcRemote';
  static const String feedbackHistoryKey = 'user_feedback_history';

  static Future<SharedPreferences> _resolvePrefs(BuildContext context) async {
    try {
      return ProviderScope.containerOf(context, listen: false)
          .read(sharedPreferencesProvider);
    } catch (_) {
      return SharedPreferences.getInstance();
    }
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
        builder: (_) => const _FeedbackDialog(),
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
        messenger.showSnackBar(
          const SnackBar(content: Text('Feedback saved locally. Thank you!')),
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
  const _FeedbackDialog();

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
      title: const Text('Send Feedback'),
      content: TextField(
        controller: _controller,
        decoration: const InputDecoration(
          hintText: 'Share what could work better...',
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
          child: const Text('Save Feedback'),
        ),
      ],
    );
  }
}
