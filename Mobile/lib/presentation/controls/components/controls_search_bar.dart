import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class ControlsSearchBar extends StatefulWidget {
  final String query;
  final ValueChanged<String> onChanged;

  const ControlsSearchBar({
    super.key,
    required this.query,
    required this.onChanged,
  });

  @override
  State<ControlsSearchBar> createState() => _ControlsSearchBarState();
}

class _ControlsSearchBarState extends State<ControlsSearchBar> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.query);
  }

  @override
  void didUpdateWidget(covariant ControlsSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.border, width: 1),
        ),
        child: Row(
          children: [
            const SizedBox(width: 14),
            Icon(Icons.search_rounded, color: p.textMuted, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _controller,
                onChanged: widget.onChanged,
                style: TextStyle(color: p.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search controls & commands...',
                  hintStyle: TextStyle(color: p.textDisabled, fontSize: 14),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            if (widget.query.isNotEmpty)
              IconButton(
                icon: Icon(Icons.close_rounded, size: 18, color: p.textMuted),
                onPressed: () {
                  _controller.clear();
                  widget.onChanged('');
                },
              )
            else
              const SizedBox(width: 14),
          ],
        ),
      ),
    );
  }
}
