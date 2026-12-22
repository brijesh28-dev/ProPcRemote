import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

/// A borderless tonal surface grouping stacked list items with hairline dividers.
class GroupedSurface extends StatelessWidget {
  final List<Widget> children;
  final double borderRadius;
  final double dividerIndent;
  final double dividerEndIndent;
  final EdgeInsetsGeometry margin;

  const GroupedSurface({
    super.key,
    required this.children,
    this.borderRadius = 16,
    this.dividerIndent = 56,
    this.dividerEndIndent = 16,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final p = context.palette;

    return Padding(
      padding: margin,
      child: Material(
        color: p.surface,
        borderRadius: BorderRadius.circular(borderRadius),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: dividerIndent,
                  endIndent: dividerEndIndent,
                  color: p.border,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}
