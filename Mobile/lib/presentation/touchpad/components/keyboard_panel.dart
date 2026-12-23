import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_colors.dart';

class KeyboardPanel extends StatefulWidget {
  final Function(String) onSendText;
  final Future<String?> Function(String)? onSendTextConfirmed;
  final Function(String) onKeyCommand;
  final Function(String) onSendRaw;
  final VoidCallback? onLockRequested;
  final bool hapticFeedback;

  const KeyboardPanel({
    super.key,
    required this.onSendText,
    this.onSendTextConfirmed,
    required this.onKeyCommand,
    required this.onSendRaw,
    this.onLockRequested,
    this.hapticFeedback = true,
  });

  @override
  State<KeyboardPanel> createState() => _KeyboardPanelState();
}

class _KeyboardPanelState extends State<KeyboardPanel> {
  final TextEditingController _textController = TextEditingController();
  bool _showFnKeys = false;
  bool _sendingText = false;

  Future<void> _submitText() async {
    final text = _textController.text;
    if (text.isEmpty || _sendingText) return;
    if (widget.hapticFeedback) HapticFeedback.lightImpact();
    final confirmedFn = widget.onSendTextConfirmed;
    if (confirmedFn == null) {
      widget.onSendText(text);
      _textController.clear();
      return;
    }
    setState(() => _sendingText = true);
    try {
      final err = await confirmedFn(text);
      if (!mounted) return;
      if (err == null) {
        _textController.clear();
      } else {
        // M14: keep draft text intact and display an actionable error.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err)),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingText = false);
    }
  }

  Future<void> _pasteFromPhone() async {
    final data = await Clipboard.getData('text/plain');
    final clip = data?.text;
    if (clip != null && clip.isNotEmpty) {
      if (widget.hapticFeedback) HapticFeedback.lightImpact();
      widget.onSendText(clip);
    }
  }

  void _sendKey(String keyName) {
    if (widget.hapticFeedback) HapticFeedback.selectionClick();
    widget.onKeyCommand(keyName);
  }

  void _sendCombo(String rawCmd) {
    if (widget.hapticFeedback) HapticFeedback.lightImpact();
    widget.onSendRaw(rawCmd);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: p.borderStrong, width: 1),
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Text Input Box
              Container(
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        style: TextStyle(color: p.textPrimary, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'Type text, then tap Send...',
                          hintStyle: TextStyle(
                            color: p.textDisabled,
                            fontSize: 13,
                          ),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                        onSubmitted: (_) => _submitText(),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.content_paste_go_rounded,
                        color: p.textSecondary,
                        size: 18,
                      ),
                      tooltip: 'Paste phone clipboard to PC',
                      onPressed: _pasteFromPhone,
                    ),
                    IconButton(
                      icon: Icon(Icons.send_rounded, color: p.primary, size: 20),
                      tooltip: 'Send Text',
                      onPressed: _submitText,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Toggle Function Keys + Common Combos
              Row(
                children: [
                  _buildSmallPill(
                    context,
                    label: _showFnKeys ? 'Hide F1-F12' : 'Show F1-F12',
                    active: _showFnKeys,
                    onTap: () => setState(() => _showFnKeys = !_showFnKeys),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildSmallPill(
                            context,
                            label: 'Alt+Tab',
                            onTap: () => _sendCombo('KEY:CHORD:ALT|TAB'),
                          ),
                          const SizedBox(width: 6),
                          _buildSmallPill(
                            context,
                            label: 'Win+L',
                            onTap: () {
                              if (widget.onLockRequested != null) {
                                widget.onLockRequested!();
                              } else {
                                _sendCombo('CMD:Lock');
                              }
                            },
                          ),
                          const SizedBox(width: 6),
                          _buildSmallPill(
                            context,
                            label: 'Ctrl+Shift+T',
                            onTap: () => _sendCombo('KEY:CHORD:CTRL+SHIFT|T'),
                          ),
                          const SizedBox(width: 6),
                          _buildSmallPill(
                            context,
                            label: 'Alt+F4',
                            onTap: () => _sendCombo('KEY:CHORD:ALT|F4'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (_showFnKeys) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (int i = 1; i <= 12; i++)
                      _buildKeyCap(
                        context,
                        label: 'F$i',
                        onTap: () => _sendKey('F$i'),
                        width: 48,
                        height: 34,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),

              // System Control Keys Row
              Row(
                children: [
                  Expanded(
                    child: _buildKeyCap(
                      context,
                      label: 'Esc',
                      onTap: () => _sendKey('ESC'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _buildKeyCap(
                      context,
                      label: 'Tab',
                      onTap: () => _sendKey('TAB'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _buildKeyCap(
                      context,
                      label: 'Bksp',
                      icon: Icons.backspace_outlined,
                      onTap: () => _sendKey('BACKSPACE'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _buildKeyCap(
                      context,
                      label: 'Enter',
                      icon: Icons.keyboard_return_rounded,
                      onTap: () => _sendKey('ENTER'),
                      isHighlight: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Navigation & Arrow Cluster
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildKeyCap(
                    context,
                    label: 'PgUp',
                    onTap: () => _sendKey('PGUP'),
                    width: 56,
                  ),
                  _buildKeyCap(
                    context,
                    label: 'PgDn',
                    onTap: () => _sendKey('PGDN'),
                    width: 56,
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildKeyCap(
                        context,
                        icon: Icons.keyboard_arrow_left_rounded,
                        onTap: () => _sendKey('LEFT'),
                        width: 46,
                      ),
                      const SizedBox(width: 6),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildKeyCap(
                            context,
                            icon: Icons.keyboard_arrow_up_rounded,
                            onTap: () => _sendKey('UP'),
                            width: 46,
                            height: 32,
                          ),
                          const SizedBox(height: 4),
                          _buildKeyCap(
                            context,
                            icon: Icons.keyboard_arrow_down_rounded,
                            onTap: () => _sendKey('DOWN'),
                            width: 46,
                            height: 32,
                          ),
                        ],
                      ),
                      const SizedBox(width: 6),
                      _buildKeyCap(
                        context,
                        icon: Icons.keyboard_arrow_right_rounded,
                        onTap: () => _sendKey('RIGHT'),
                        width: 46,
                      ),
                    ],
                  ),
                  _buildKeyCap(
                    context,
                    label: 'Del',
                    onTap: () => _sendKey('DELETE'),
                    width: 56,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Spacebar + Space shortcuts
              Row(
                children: [
                  _buildKeyCap(
                    context,
                    label: 'Home',
                    onTap: () => _sendKey('HOME'),
                    width: 64,
                    height: 38,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildKeyCap(
                      context,
                      label: 'Space',
                      onTap: () => _sendKey('SPACE'),
                      height: 38,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildKeyCap(
                    context,
                    label: 'End',
                    onTap: () => _sendKey('END'),
                    width: 64,
                    height: 38,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSmallPill(
    BuildContext context, {
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final p = context.palette;
    return Material(
      color: active ? p.primaryTint : p.surfaceInset,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? p.primary : p.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? p.primary : p.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeyCap(
    BuildContext context, {
    String? label,
    IconData? icon,
    required VoidCallback onTap,
    double? width,
    double height = 40,
    bool isHighlight = false,
  }) {
    final p = context.palette;
    return Material(
      color: isHighlight ? p.primaryTint : p.surfaceInset,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          width: width,
          height: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isHighlight ? p.primary.withValues(alpha: 0.45) : p.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null)
                Icon(
                  icon,
                  size: 16,
                  color: isHighlight ? p.primary : p.textPrimary,
                ),
              if (icon != null && label != null) const SizedBox(width: 4),
              if (label != null)
                Text(
                  label,
                  style: TextStyle(
                    color: isHighlight ? p.primary : p.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
