import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class RatingDialog extends StatefulWidget {
  const RatingDialog({super.key});

  static Future<void> showIfNeeded(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final bool doNotAsk = prefs.getBool('do_not_ask_rating') ?? false;
    
    if (doNotAsk) return;

    if (context.mounted) {
      showDialog(context: context, builder: (_) => const RatingDialog());
    }
  }

  @override
  State<RatingDialog> createState() => _RatingDialogState();
}

class _RatingDialogState extends State<RatingDialog> {
  int _rating = 0;

  void _submit() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('do_not_ask_rating', true);

    if (!mounted) return;
    Navigator.pop(context);

    if (_rating >= 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Redirecting to App Store...')),
      );
    } else if (_rating > 0) {
      _showFeedbackForm();
    }
  }

  void _showFeedbackForm() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('We\'re sorry to hear that'),
        content: const TextField(
          decoration: InputDecoration(hintText: 'What went wrong?'),
          maxLines: 3,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Feedback submitted. Thank you!')),
              );
            },
            child: const Text('Submit'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Enjoying Pro PC Remote?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Tap a star to rate it.'),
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
            final prefs = await SharedPreferences.getInstance();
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
