import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../common/offline_banner.dart';
import 'controls_viewmodel.dart';
import 'components/controls_header.dart';
import 'components/controls_search_bar.dart';
import 'components/hub_components.dart';
import 'components/macro_deck_section.dart';
import 'categories/category_detail_screen.dart';

class SystemControlsScreen extends ConsumerWidget {
  const SystemControlsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(controlsViewModelProvider);
    final vm = ref.read(controlsViewModelProvider.notifier);

    final q = state.searchQuery.trim().toLowerCase();
    final filteredCategories = q.isEmpty
        ? state.categories
        : state.categories
            .where(
              (c) =>
                  c.name.toLowerCase().contains(q) ||
                  c.description.toLowerCase().contains(q),
            )
            .toList();

    final matchingCommands = q.isEmpty
        ? const <ControlCommand>[]
        : state.allCommands
            .where((cmd) => cmd.name.toLowerCase().contains(q))
            .toList();

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Column(
          children: [
            const OfflineConnectionBanner(),
            ControlsHeader(
              pcName: state.pcName,
              isConnected: state.isConnected,
              safeMode: state.safeMode,
            ),
            const SizedBox(height: 8),
            ControlsSearchBar(query: state.searchQuery, onChanged: vm.updateSearch),
            const SizedBox(height: 14),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (q.isEmpty) ...[
                      FavoritesStrip(
                        favorites: state.favoriteCommands,
                        onExecute: (cmd) =>
                            confirmAndExecuteCommand(context, ref, cmd),
                      ),
                      if (state.favoriteCommands.isNotEmpty)
                        const SizedBox(height: 20),
                      MacroDeckSection(
                        macros: state.customMacros,
                        onRunMacro: (macro) async {
                          final err = await vm.runCustomMacro(macro);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(err ?? 'Macro "${macro.label}" executed')),
                            );
                          }
                        },
                        onDeleteMacro: vm.deleteCustomMacro,
                        onAddMacro: () async {
                          final created = await showCreateMacroDialog(context);
                          if (created != null) vm.addCustomMacro(created);
                        },
                      ),
                      const SizedBox(height: 20),
                    ] else if (matchingCommands.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Text(
                          'MATCHING COMMANDS',
                          style: TextStyle(
                            color: p.textMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: matchingCommands.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final cmd = matchingCommands[idx];
                          return ListTile(
                            tileColor: p.surface,
                            shape: RoundedRectangleBorder(
                              side: BorderSide(color: p.border),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            leading: Icon(
                              cmd.icon,
                              color: cmd.isDangerous ? p.error : p.primary,
                              size: 20,
                            ),
                            title: Text(
                              cmd.name,
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            trailing: IconButton(
                              icon: Icon(
                                cmd.isFavorite
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded,
                                color: cmd.isFavorite
                                    ? Colors.amberAccent
                                    : p.textDisabled,
                              ),
                              onPressed: () => vm.toggleFavorite(cmd.id),
                            ),
                            onTap: () =>
                                confirmAndExecuteCommand(context, ref, cmd),
                          );
                        },
                      ),
                      const SizedBox(height: 20),
                    ],

                    if (filteredCategories.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Text(
                          'CONTROL HUB',
                          style: TextStyle(
                            color: p.textMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      CategoriesGrid(
                        categories: filteredCategories,
                        onCategoryTap: (cat) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  CategoryDetailScreen(category: cat),
                            ),
                          );
                        },
                      ),
                    ] else if (matchingCommands.isEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.all(32.0),
                        child: Center(
                          child: Text(
                            'No matching categories or commands.',
                            style: TextStyle(color: p.textMuted, fontSize: 13),
                          ),
                        ),
                      ),
                    ],

                    if (state.recentCommands.isNotEmpty && q.isEmpty) ...[
                      const SizedBox(height: 24),
                      RecentActivityList(recent: state.recentCommands),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
