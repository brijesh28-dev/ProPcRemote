import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class BreadcrumbBar extends StatelessWidget {
  final List<String> breadcrumbs;
  final Function(int) onTapBreadcrumb;
  final VoidCallback onBack;

  const BreadcrumbBar({
    super.key,
    required this.breadcrumbs,
    required this.onTapBreadcrumb,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          GestureDetector(
            onTap: onBack,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Icon(
                Icons.arrow_back_ios_new,
                color: p.textPrimary,
                size: 14,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: breadcrumbs.length,
              separatorBuilder: (_, _) =>
                  Icon(Icons.chevron_right_rounded, color: p.textDisabled, size: 18),
              itemBuilder: (context, index) {
                final isLast = index == breadcrumbs.length - 1;
                return GestureDetector(
                  onTap: () => onTapBreadcrumb(index),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      breadcrumbs[index],
                      style: TextStyle(
                        color: isLast ? p.primary : p.textSecondary,
                        fontSize: 13,
                        fontWeight:
                            isLast ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
