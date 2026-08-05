import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:reorderable_grid_view/reorderable_grid_view.dart'
    show ReorderableGridView;

import '../../core/shortcuts/feature_shortcut_controller.dart';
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
  bool _favoritesOnly = false;
  final _pageController = PageController();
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
      _openFeature(context, feature);
      _openingPendingFeature = false;
    });
  }

  void _goToPage(int page) {
    setState(() => _favoritesOnly = page == 1);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = context.watch<HomeOrderProvider>();

    return Scaffold(
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Column(
            children: [
              _header(context),
              _searchBar(context),
              _filterTabs(context),
              Expanded(
                child: PageView(
                  controller: _pageController,
                  onPageChanged: (i) => setState(() => _favoritesOnly = i == 1),
                  children: [
                    _page(context, order, favorites: false),
                    _page(context, order, favorites: true),
                  ],
                ),
              ),
            ],
          ),
        ),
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
    // Reordering only makes sense over the full unfiltered list.
    final canReorder = _editing && !searching && !favorites;

    if (features.isEmpty) {
      return Center(
        child: Text(
          favorites && _query.isEmpty
              ? 'No favourites yet.\nTap the star on a tile to add one.'
              : 'No features match your search',
          textAlign: TextAlign.center,
        ),
      );
    }
    return favorites
        ? _favoritesList(context, features, order)
        : _grid(context, features, order, canReorder);
  }

  Widget _favoritesList(
    BuildContext context,
    List<FeatureMeta> features,
    HomeOrderProvider order,
  ) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      itemCount: features.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, i) => _FavoriteCard(
        key: ValueKey(features[i].id),
        feature: features[i],
        editing: _editing,
        onToggleFavorite: () => order.toggleFavorite(features[i].id),
      ),
    );
  }

  Widget _filterTabs(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget pill(
      String label,
      IconData icon,
      bool selected,
      VoidCallback onTap,
    ) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          gradient: selected
              ? LinearGradient(
                  colors: [
                    scheme.primary,
                    Color.lerp(scheme.primary, scheme.tertiary, 0.5)!,
                  ],
                )
              : null,
          color: selected ? null : scheme.surface,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(
            color: selected ? Colors.transparent : scheme.outlineVariant,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.35),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(30),
          child: InkWell(
            borderRadius: BorderRadius.circular(30),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: selected
                        ? scheme.onPrimary
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: selected
                          ? scheme.onPrimary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          pill(
            'All',
            Icons.grid_view_rounded,
            !_favoritesOnly,
            () => _goToPage(0),
          ),
          const SizedBox(width: 10),
          pill(
            'Favourite',
            Icons.star_rounded,
            _favoritesOnly,
            () => _goToPage(1),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget roundIcon({
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
      bool active = false,
    }) {
      return Tooltip(
        message: tooltip,
        child: Material(
          color: active ? scheme.primary : scheme.surface,
          shape: CircleBorder(
            side: BorderSide(
              color: active ? Colors.transparent : scheme.outlineVariant,
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(
                icon,
                size: 20,
                color: active ? scheme.onPrimary : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShaderMask(
                  shaderCallback: (bounds) => LinearGradient(
                    colors: [scheme.primary, scheme.tertiary],
                  ).createShader(bounds),
                  child: Text(
                    'Vault - All in one',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _editing
                      ? 'Drag tiles to rearrange'
                      : '${FeatureRegistry.all.length} handy tools in one place',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          roundIcon(
            icon: _editing ? Icons.check_rounded : Icons.tune_rounded,
            tooltip: _editing ? 'Done' : 'Rearrange',
            active: _editing,
            onTap: () => setState(() => _editing = !_editing),
          ),
          const SizedBox(width: 8),
          roundIcon(
            icon: Icons.settings_rounded,
            tooltip: 'Settings',
            onTap: () => showSettingsSheet(context),
          ),
        ],
      ),
    );
  }

  Widget _searchBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        controller: _searchController,
        focusNode: _searchFocus,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _searchFocus.unfocus(),
        onChanged: (v) => setState(() => _query = v),
        decoration: InputDecoration(
          hintText: 'Search tools…',
          prefixIcon: Icon(
            Icons.search_rounded,
            color: scheme.onSurfaceVariant,
          ),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () {
                    _searchController.clear();
                    _searchFocus.unfocus();
                    setState(() => _query = '');
                  },
                ),
        ),
      ),
    );
  }

  Widget _grid(
    BuildContext context,
    List<FeatureMeta> features,
    HomeOrderProvider order,
    bool canReorder,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final cols = width > 900 ? 4 : (width > 600 ? 3 : 2);
    const padding = EdgeInsets.fromLTRB(16, 8, 16, 96);

    Widget tile(FeatureMeta f) => _FeatureTile(
      key: ValueKey(f.id),
      feature: f,
      editing: _editing,
      favorite: order.isFavorite(f.id),
      onHide: () => order.setHidden(f.id, true),
      onToggleFavorite: () => order.toggleFavorite(f.id),
      onLongPress: _editing ? null : () => setState(() => _editing = true),
    );

    // Reordering only applies to the full, unfiltered, non-search list.
    if (!canReorder) {
      return GridView.builder(
        padding: padding,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 2.5,
        ),
        itemCount: features.length,
        itemBuilder: (context, i) => tile(features[i]),
      );
    }

    return ReorderableGridView.builder(
      padding: padding,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 2.5,
      ),
      itemCount: features.length,
      onReorder: order.reorder,
      itemBuilder: (context, i) => tile(features[i]),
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
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = feature.color;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: StadiumBorder(
          side: BorderSide(color: color.withValues(alpha: 0.20)),
        ),
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            color.withValues(alpha: isDark ? 0.20 : 0.14),
            color.withValues(alpha: isDark ? 0.08 : 0.05),
          ],
        ),
        shadows: [
          BoxShadow(
            color: color.withValues(alpha: isDark ? 0.10 : 0.12),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: editing ? null : () => _openFeature(context, feature),
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [color, Color.lerp(color, Colors.black, 0.18)!],
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.4),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Icon(feature.icon, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    feature.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      height: 1.1,
                    ),
                  ),
                ),
                if (feature.badge != null && !editing) feature.badge!(),
                if (editing) ...[
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onToggleFavorite,
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        favorite
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 18,
                        color: favorite
                            ? const Color(0xFFF5A623)
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => _requestFeatureShortcut(context, feature),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.add_to_home_screen_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onHide,
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.visibility_off_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-width, larger card used in the Favourites section — a roomier, more
/// prominent counterpart to the compact grid tiles.
class _FavoriteCard extends StatelessWidget {
  final FeatureMeta feature;
  final bool editing;
  final VoidCallback onToggleFavorite;

  const _FavoriteCard({
    super.key,
    required this.feature,
    required this.editing,
    required this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = feature.color;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(36),
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            color.withValues(alpha: isDark ? 0.22 : 0.16),
            color.withValues(alpha: isDark ? 0.08 : 0.05),
          ],
        ),
        border: Border.all(color: color.withValues(alpha: 0.22)),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: isDark ? 0.12 : 0.14),
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(36),
        child: InkWell(
          borderRadius: BorderRadius.circular(36),
          onTap: editing ? null : () => _openFeature(context, feature),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [color, Color.lerp(color, Colors.black, 0.18)!],
                    ),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.4),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(feature.icon, color: Colors.white, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        feature.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        feature.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (feature.badge != null) feature.badge!(),
                const SizedBox(width: 8),
                editing
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Add shortcut',
                            onPressed: () =>
                                _requestFeatureShortcut(context, feature),
                            icon: const Icon(Icons.add_to_home_screen_rounded),
                          ),
                          IconButton(
                            tooltip: 'Remove favourite',
                            onPressed: onToggleFavorite,
                            icon: const Icon(
                              Icons.star_rounded,
                              color: Color(0xFFF5A623),
                            ),
                          ),
                        ],
                      )
                    : Icon(
                        Icons.chevron_right_rounded,
                        color: scheme.onSurfaceVariant,
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
