import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:reorderable_grid_view/reorderable_grid_view.dart'
    show ReorderableGridView;

import '../../core/celebrations/celebration_overlay.dart';
import '../../core/shortcuts/feature_shortcut_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../core/vault/vault_session.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/keep_alive_page.dart';
import '../registry.dart';
import 'home_order_provider.dart';
import 'settings_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _query = '';
  bool _editing = false;
  int _tabIndex = 0; // 0 = All, 1 = Pinned
  final _pageController = PageController(initialPage: 0);
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  FeatureShortcutController? _shortcuts;
  bool _openingPendingFeature = false;

  @override
  void dispose() {
    _shortcuts?.removeListener(_scheduleOpenPendingFeature);
    _pageController.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shortcuts = context.read<FeatureShortcutController>();
    if (_shortcuts == shortcuts) return;
    _shortcuts?.removeListener(_scheduleOpenPendingFeature);
    _shortcuts = shortcuts..addListener(_scheduleOpenPendingFeature);
    _scheduleOpenPendingFeature();
  }

  void _scheduleOpenPendingFeature() {
    if (_openingPendingFeature) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _openingPendingFeature) return;
      final shortcuts = context.read<FeatureShortcutController>();
      final featureId = shortcuts.pendingFeatureId;
      if (featureId == null) return;
      final feature = FeatureRegistry.byId[featureId];
      shortcuts.consumePendingFeature();
      if (feature == null) return;
      _openingPendingFeature = true;
      Future.delayed(const Duration(milliseconds: 650), () {
        _openingPendingFeature = false;
        if (!mounted || !context.read<VaultSession>().isUnlocked) return;
        _openFeature(context, feature);
      });
    });
  }

  void _goToPage(int page) {
    if (_tabIndex != page) {
      setState(() => _tabIndex = page);
    }
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = context.watch<HomeOrderProvider>();
    final scheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _editing) {
          setState(() => _editing = false);
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => FocusScope.of(context).unfocus(),
            child: Column(
              children: [
                // Distinct surface header creates crisp separation over canvas.
                Container(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(
                      bottom: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Column(
                    children: [
                      _header(context),
                      _searchBar(context),
                      const SizedBox(height: 10),
                      _sectionTabs(context, order.favoriteFeatures.length),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (i) => setState(() => _tabIndex = i),
                    children: [
                      KeepAlivePage(
                        child: _page(context, order, favorites: false),
                      ),
                      KeepAlivePage(
                        child: _page(context, order, favorites: true),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dateLabel = DateFormat('EEEE, d MMM').format(DateTime.now());
    final activeEvent = CelebrationScope.todayEventOf(context);
    final badgeColor = activeEvent?.accentColor ?? scheme.primary;
    final badgeIcon = activeEvent?.icon ?? Icons.apps_rounded;
    final badgeForeground = activeEvent != null
        ? (badgeColor.computeLuminance() > 0.183
              ? const Color(0xFF111110)
              : Colors.white)
        : scheme.onPrimary;
    final headerTitle = activeEvent?.title ?? 'CampusVault';
    final canReorder = _editing && _query.isEmpty && _tabIndex == 0;
    final subtitle = !_editing
        ? dateLabel
        : canReorder
        ? 'Drag tiles to reorder'
        : _tabIndex == 1
        ? 'Tap pin to unpin tools'
        : 'Clear search to reorder';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: badgeColor,
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            ),
            child: Icon(
              badgeIcon,
              size: 18,
              color: badgeForeground,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headerTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontSize: activeEvent != null ? 18 : 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: _editing
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: _editing ? 'Done' : 'Rearrange',
            onPressed: () => setState(() => _editing = !_editing),
            style: _editing
                ? IconButton.styleFrom(
                    backgroundColor: scheme.primaryContainer,
                    foregroundColor: scheme.primary,
                  )
                : IconButton.styleFrom(
                    foregroundColor: scheme.onSurfaceVariant,
                  ),
            icon: Icon(
              _editing ? Icons.check : Icons.tune_outlined,
              size: 21,
            ),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => showSettingsSheet(context),
            style: IconButton.styleFrom(
              foregroundColor: scheme.onSurfaceVariant,
            ),
            icon: const Icon(Icons.settings_outlined, size: 21),
          ),
        ],
      ),
    );
  }

  Widget _searchBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: TextField(
        controller: _searchController,
        focusNode: _searchFocus,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _searchFocus.unfocus(),
        onChanged: (v) => setState(() => _query = v),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 15),
        decoration: InputDecoration(
          hintText: 'Search tools or categories',
          fillColor: scheme.surfaceContainerLow,
          prefixIcon: Icon(
            Icons.search,
            size: 20,
            color: _query.isNotEmpty
                ? scheme.primary
                : scheme.onSurfaceVariant,
          ),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: Icon(
                    Icons.close,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () {
                    _searchController.clear();
                    _searchFocus.unfocus();
                    setState(() => _query = '');
                  },
                ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 11,
          ),
        ),
      ),
    );
  }

  Widget _sectionTabs(BuildContext context, int pinnedCount) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget tab({
      required String label,
      required int index,
      int? count,
    }) {
      final selected = _tabIndex == index;
      return InkWell(
        onTap: () => _goToPage(index),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? scheme.primary : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              if (count != null && count > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.primaryContainer
                        : scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '$count',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                      fontFeatures: AppTheme.tabular,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          tab(label: 'All', index: 0),
          const SizedBox(width: 20),
          tab(label: 'Pinned', index: 1, count: pinnedCount),
        ],
      ),
    );
  }

  Widget _page(
    BuildContext context,
    HomeOrderProvider order, {
    required bool favorites,
  }) {
    final base = favorites ? order.favoriteFeatures : order.visibleFeatures;
    final features = base.where((f) => f.matches(_query)).toList();
    final searching = _query.isNotEmpty;
    final canReorder = _editing && !searching && !favorites;

    if (features.isEmpty) {
      return EmptyState(
        icon: favorites && _query.isEmpty
            ? Icons.push_pin_outlined
            : Icons.search_off_outlined,
        title: favorites && _query.isEmpty
            ? 'No pinned tools'
            : 'No matching tools',
        subtitle: favorites && _query.isEmpty
            ? 'Pin frequently used tools for quick access.'
            : 'Try a different keyword.',
        action: favorites && _query.isEmpty
            ? FilledButton.tonalIcon(
                onPressed: () => _openAddFavouritePicker(context, order),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Pin a tool'),
              )
            : null,
      );
    }
    if (favorites) {
      return _favoritesList(context, features, order);
    }
    if (canReorder) {
      return _reorderGrid(context, features, order);
    }
    return _categorizedSections(context, features, order);
  }

  Widget _categorizedSections(
    BuildContext context,
    List<FeatureMeta> features,
    HomeOrderProvider order,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final width = MediaQuery.sizeOf(context).width;
    final cols = width > 900 ? 4 : (width > 600 ? 3 : 2);
    final groups = FeatureRegistry.groupByCategory(features);

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        for (var g = 0; g < groups.length; g++) ...[
          if (g > 0) const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.only(bottom: 10, left: 2, right: 2),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: groups[g].category.accentFor(isDark),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    groups[g].category.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: groups[g].category
                        .accentFor(isDark)
                        .withValues(alpha: isDark ? 0.18 : 0.11),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${groups[g].items.length}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: groups[g].category.accentFor(isDark),
                      fontFeatures: AppTheme.tabular,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < groups[g].items.length; i += cols) ...[
            if (i > 0) const SizedBox(height: 10),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var c = 0; c < cols; c++) ...[
                    if (c > 0) const SizedBox(width: 10),
                    Expanded(
                      child: i + c < groups[g].items.length
                          ? _FeatureTile(
                              key: ValueKey(groups[g].items[i + c].id),
                              feature: groups[g].items[i + c],
                              editing: _editing,
                              favorite: order.isFavorite(
                                groups[g].items[i + c].id,
                              ),
                              onHide: () => order.setHidden(
                                groups[g].items[i + c].id,
                                true,
                              ),
                              onToggleFavorite: () => order.toggleFavorite(
                                groups[g].items[i + c].id,
                              ),
                              onLongPress: _editing
                                  ? null
                                  : () => setState(() => _editing = true),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _favoritesList(
    BuildContext context,
    List<FeatureMeta> features,
    HomeOrderProvider order,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Container(
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
            border: Border.all(color: scheme.outlineVariant),
            boxShadow: AppTheme.cardShadow(isDark),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < features.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 62,
                    color: scheme.outlineVariant,
                  ),
                _FavoriteRow(
                  key: ValueKey(features[i].id),
                  feature: features[i],
                  editing: _editing,
                  onToggleFavorite: () => order.toggleFavorite(features[i].id),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _openAddFavouritePicker(context, order),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Pin another tool'),
          ),
        ),
      ],
    );
  }

  void _openAddFavouritePicker(BuildContext context, HomeOrderProvider order) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AddFavouriteSheet(order: order),
    );
  }

  Widget _reorderGrid(
    BuildContext context,
    List<FeatureMeta> features,
    HomeOrderProvider order,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final cols = width > 900 ? 4 : (width > 600 ? 3 : 2);
    final textExtra =
        (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0.0, 28.0);

    return ReorderableGridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        mainAxisExtent: 104.0 + textExtra,
      ),
      itemCount: features.length,
      onReorder: order.reorder,
      itemBuilder: (context, i) {
        final f = features[i];
        return _FeatureTile(
          key: ValueKey(f.id),
          feature: f,
          editing: true,
          favorite: order.isFavorite(f.id),
          onHide: () => order.setHidden(f.id, true),
          onToggleFavorite: () => order.toggleFavorite(f.id),
          onLongPress: null,
        );
      },
    );
  }
}

Future<void> _openFeature(BuildContext context, FeatureMeta feature) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      settings: RouteSettings(name: 'feature/${feature.id}'),
      builder: (_) => feature.builder(),
    ),
  );
}

Future<void> _requestFeatureShortcut(
  BuildContext context,
  FeatureMeta feature,
) async {
  final shortcuts = context.read<FeatureShortcutController>();
  final messenger = ScaffoldMessenger.of(context);
  final supported = await shortcuts.createPinnedShortcut(feature);
  if (!context.mounted) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        supported
            ? 'Add ${feature.title} from the system prompt'
            : 'Home screen shortcuts are not supported on this device',
      ),
    ),
  );
}

// ─── Shared flat rounded-square icon badge ───────────────────────────────────

class _ToolIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;

  const _ToolIconBadge({
    required this.icon,
    required this.color,
    this.size = 36,
    this.iconSize = 19,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: Colors.white, size: iconSize),
    );
  }
}

// ─── Feature Tile (grid) ─────────────────────────────────────────────────────

class _FeatureTile extends StatelessWidget {
  final FeatureMeta feature;
  final bool editing;
  final bool favorite;
  final VoidCallback onHide;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onLongPress;

  const _FeatureTile({
    super.key,
    required this.feature,
    required this.editing,
    required this.favorite,
    required this.onHide,
    required this.onToggleFavorite,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        boxShadow: AppTheme.cardShadow(isDark),
      ),
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          side: BorderSide(
            color: editing
                ? scheme.primary.withValues(alpha: 0.45)
                : scheme.outlineVariant,
            width: 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: editing ? null : () => _openFeature(context, feature),
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    _ToolIconBadge(
                      icon: feature.icon,
                      color: feature.color,
                      size: editing ? 30 : 36,
                      iconSize: editing ? 16 : 19,
                    ),
                    const Spacer(),
                    if (feature.badge != null && !editing) feature.badge!(),
                    if (editing) ...[
                      _EditIconButton(
                        icon: favorite
                            ? Icons.push_pin
                            : Icons.push_pin_outlined,
                        color: favorite
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        onTap: onToggleFavorite,
                      ),
                      _EditIconButton(
                        icon: Icons.add_to_home_screen_outlined,
                        color: scheme.onSurfaceVariant,
                        onTap: () => _requestFeatureShortcut(context, feature),
                      ),
                      _EditIconButton(
                        icon: Icons.visibility_off_outlined,
                        color: scheme.onSurfaceVariant,
                        onTap: onHide,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  feature.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditIconButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _EditIconButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Icon(icon, size: 17, color: color),
      ),
    );
  }
}

// ─── Pinned Row (list) ───────────────────────────────────────────────────────

class _FavoriteRow extends StatelessWidget {
  final FeatureMeta feature;
  final bool editing;
  final VoidCallback onToggleFavorite;

  const _FavoriteRow({
    super.key,
    required this.feature,
    required this.editing,
    required this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return InkWell(
      onTap: editing ? null : () => _openFeature(context, feature),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            _ToolIconBadge(
              icon: feature.icon,
              color: feature.color,
              size: 36,
              iconSize: 19,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    feature.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    '${feature.category.label} · ${feature.subtitle}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (!editing && feature.badge != null) feature.badge!(),
            const SizedBox(width: 6),
            editing
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Add shortcut',
                        iconSize: 19,
                        onPressed: () =>
                            _requestFeatureShortcut(context, feature),
                        icon: const Icon(Icons.add_to_home_screen_outlined),
                      ),
                      IconButton(
                        tooltip: 'Unpin',
                        iconSize: 19,
                        onPressed: onToggleFavorite,
                        icon: Icon(
                          Icons.push_pin,
                          color: feature.category.accentFor(isDark),
                        ),
                      ),
                    ],
                  )
                : Icon(
                    Icons.chevron_right,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
                    size: 19,
                  ),
          ],
        ),
      ),
    );
  }
}

// ─── Pin Tools Sheet ─────────────────────────────────────────────────────────

class _AddFavouriteSheet extends StatefulWidget {
  const _AddFavouriteSheet({required this.order});
  final HomeOrderProvider order;

  @override
  State<_AddFavouriteSheet> createState() => _AddFavouriteSheetState();
}

class _AddFavouriteSheetState extends State<_AddFavouriteSheet> {
  String _query = '';
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final order = context.watch<HomeOrderProvider>();

    final allFeatures = order.visibleFeatures
        .where((f) => f.matches(_query))
        .toList();

    final nonFavGroups = FeatureRegistry.groupByCategory(
      allFeatures.where((f) => !order.isFavorite(f.id)).toList(),
    );
    final favs = allFeatures.where((f) => order.isFavorite(f.id)).toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.40,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollCtrl) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Pin tools', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: 'Search tools',
                      fillColor: scheme.surfaceContainerLow,
                      prefixIcon: Icon(
                        Icons.search,
                        color: scheme.onSurfaceVariant,
                        size: 20,
                      ),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            ),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            if (nonFavGroups.isEmpty && favs.isEmpty)
              Expanded(
                child: Center(
                  child: Text(
                    'No matching tools',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    for (var g = 0; g < nonFavGroups.length; g++) ...[
                      if (g > 0) const SizedBox(height: 14),
                      _sectionLabel(
                        nonFavGroups[g].category.label,
                        theme,
                        dotColor: nonFavGroups[g].category.accentFor(isDark),
                      ),
                      const SizedBox(height: 6),
                      _groupCard(
                        scheme,
                        nonFavGroups[g].items,
                        order,
                        pinned: false,
                      ),
                    ],
                    if (favs.isNotEmpty) ...[
                      if (nonFavGroups.isNotEmpty) const SizedBox(height: 18),
                      _sectionLabel(
                        'Pinned',
                        theme,
                        dotColor: scheme.primary,
                      ),
                      const SizedBox(height: 6),
                      _groupCard(scheme, favs, order, pinned: true),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _groupCard(
    ColorScheme scheme,
    List<FeatureMeta> items,
    HomeOrderProvider order, {
    required bool pinned,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 60, color: scheme.outlineVariant),
            _FeaturePickerTile(
              feature: items[i],
              isFavourite: pinned,
              onTap: () => order.toggleFavorite(items[i].id),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionLabel(
    String label,
    ThemeData theme, {
    required Color dotColor,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: dotColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FeaturePickerTile extends StatelessWidget {
  const _FeaturePickerTile({
    required this.feature,
    required this.isFavourite,
    required this.onTap,
  });

  final FeatureMeta feature;
  final bool isFavourite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            _ToolIconBadge(
              icon: feature.icon,
              color: feature.color,
              size: 32,
              iconSize: 17,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    feature.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  Text(
                    feature.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isFavourite ? Icons.push_pin : Icons.push_pin_outlined,
              color: isFavourite
                  ? scheme.primary
                  : scheme.onSurfaceVariant.withValues(alpha: 0.65),
              size: 19,
            ),
          ],
        ),
      ),
    );
  }
}
