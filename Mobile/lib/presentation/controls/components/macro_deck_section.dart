import 'package:flutter/material.dart';
import '../../../core/models/custom_macro.dart';
import '../../../core/theme/app_colors.dart';

class MacroDeckSection extends StatelessWidget {
  final List<CustomMacro> macros;
  final void Function(CustomMacro macro) onRunMacro;
  final void Function(String macroId) onDeleteMacro;
  final VoidCallback onAddMacro;

  const MacroDeckSection({
    super.key,
    required this.macros,
    required this.onRunMacro,
    required this.onDeleteMacro,
    required this.onAddMacro,
  });

  static IconData _resolveIcon(String name) {
    return switch (name) {
      'movie' => Icons.movie_outlined,
      'crop' => Icons.crop_free_rounded,
      'lock' => Icons.lock_outline,
      'tab' => Icons.tab_rounded,
      _ => Icons.bolt_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'CUSTOM MACROS',
                style: TextStyle(
                  color: p.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.0,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: onAddMacro,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New Macro', style: TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: const Size(0, 30),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final macro in macros)
                InputChip(
                  avatar: Icon(_resolveIcon(macro.iconName), size: 16, color: p.primary),
                  label: Text(
                    macro.label,
                    style: TextStyle(color: p.textPrimary, fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                  backgroundColor: p.surface,
                  side: BorderSide.none,
                  deleteIcon: Icon(Icons.close, size: 14, color: p.textMuted),
                  onPressed: () => onRunMacro(macro),
                  onDeleted: () => onDeleteMacro(macro.id),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<CustomMacro?> showCreateMacroDialog(BuildContext context) async {
  final nameCtrl = TextEditingController();
  final stepsCtrl = TextEditingController(text: 'KEY:CHORD:CTRL+SHIFT|T');
  final formKey = GlobalKey<FormState>();
  bool requireConfirm = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final p = ctx.palette;
      return StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: p.border),
          ),
          title: Text('New Custom Macro', style: TextStyle(color: p.textPrimary)),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameCtrl,
                  style: TextStyle(color: p.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Macro Name',
                    hintText: 'Reopen Closed Tab',
                    labelStyle: TextStyle(color: p.textSecondary),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: stepsCtrl,
                  style: TextStyle(color: p.textPrimary),
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Commands (one per line)',
                    hintText: 'KEY:CHORD:CTRL|C\nCMD:PlayPause',
                    labelStyle: TextStyle(color: p.textSecondary),
                  ),
                  validator: (v) {
                    final lines = (v ?? '')
                        .split('\n')
                        .map((l) => l.trim())
                        .where((l) => l.isNotEmpty)
                        .toList();
                    final bad = CustomMacro.validateAllSteps(lines);
                    if (bad != null) {
                      return 'Step ${bad.index + 1}: ${bad.error}';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Always confirm before running',
                    style: TextStyle(color: p.textSecondary, fontSize: 12),
                  ),
                  value: requireConfirm,
                  onChanged: (v) => setDialogState(() => requireConfirm = v ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  dense: true,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    },
  );

  try {
    if (ok != true) return null;
    final steps = stepsCtrl.text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);
    if (CustomMacro.validateAllSteps(steps) != null) return null;
    return CustomMacro(
      id: 'macro_${DateTime.now().millisecondsSinceEpoch}',
      label: nameCtrl.text.trim(),
      steps: steps,
      requiresConfirmation: requireConfirm,
    );
  } finally {
    nameCtrl.dispose();
    stepsCtrl.dispose();
  }
}
