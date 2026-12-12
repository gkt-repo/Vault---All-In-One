import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:reorderable_grid_view/reorderable_grid_view.dart'
    show ReorderableGridView;

import '../../core/shortcuts/feature_shortcut_controller.dart';
import '../../core/vault/vault_session.dart';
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
  // Default to the Favourites tab (page 1) so it is the landing page.
  final ValueNotifier<bool> _favoritesOnly = ValueNotifier(true);
  final _pageController = PageController(initialPage: 1);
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
    _favoritesOnly.dispose();
    _isScrolled.dispose();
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
    _favoritesOnly.value = page == 1;
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  final ValueNotifier<bool> _isScrolled = ValueNotifier(false);

  @override
  Widget build(BuildContext context) {
    final order = context.watch<HomeOrderProvider>();

    return Scaffold(
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (scrollInfo) {
                  if (scrollInfo.metrics.axis == Axis.vertical) {
                    final isScrolled = scrollInfo.metrics.pixels > 0;
                    if (_isScrolled.value != isScrolled) {
                      _isScrolled.value = isScrolled;
                    }
                  }
                  return false;
                },
                child: PageView(
                  controller: _pageController,
                  onPageChanged: (i) => _favoritesOnly.value = i == 1,
                  children: [
                    KeepAlivePage(child: _page(context, order, favorites: false)),
                    KeepAlivePage(child: _page(context, order, favorites: true)),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _isScrolled,
                  builder: (context, isScrolled, _) {
                    return Container(
                      constraints: const BoxConstraints(minHeight: 132),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface.withValues(
                          alpha: 0.75,
                        ),
                        boxShadow: isScrolled
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.2),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                )
                              ]
                            : null,
                      ),
                      child: ClipRect(
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _header(context),
                              _searchBar(context),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Positioned(
                bottom: 24,
                left: 0,
                right: 0,
                child: _filterTabs(context),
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
      final emptyState = _EmptyState(
        message: favorites && _query.isEmpty
            ? 'No favourites yet'
            : 'No tools match your search',
        hint: favorites && _query.isEmpty
            ? 'Tap the star on any tile to pin it here'
            : 'Try a different keyword',
        icon: favorites && _query.isEmpty
            ? Icons.star_outline_rounded
            : Icons.search_off_rounded,
      );
      
      if (favorites && _query.isEmpty) {
        return Column(
          children: [
            Expanded(child: emptyState),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
              child: _AddFavouriteButton(
                onTap: () => _openAddFavouritePicker(context, order),
              ),
            ),
          ],
        );
      }
      
      return emptyState;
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
    // +1 for the "Add" card at the bottom
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 132 + 8, 16, 96),
      itemCount: features.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        if (i == features.length) {
          // "+ Add to Favourites" card
          return _AddFavouriteButton(
            onTap: () => _openAddFavouritePicker(context, order),
          );
        }
        return _FavoriteCard(
          key: ValueKey(features[i].id),
          feature: features[i],
          editing: _editing,
          onToggleFavorite: () => order.toggleFavorite(features[i].id),
        );
      },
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

  Widget _filterTabs(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Center(
      child: Container(
        width: 100,
        height: 38,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.3), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Container(
              color: scheme.surface.withValues(alpha: 0.75),
              child: ValueListenableBuilder<bool>(
                valueListenable: _favoritesOnly,
                builder: (context, favoritesOnly, _) {
                  return Stack(
                    children: [
                      // Sliding background
                      AnimatedAlign(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        alignment: favoritesOnly ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          width: 44, // (100 - 6) / 2 approx
                          margin: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                scheme.primary,
                                Color.lerp(scheme.primary, scheme.tertiary, 0.45)!,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: scheme.primary.withValues(alpha: 0.32),
                                blurRadius: 8,
                                spreadRadius: -1,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Foreground icons
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _goToPage(0),
                              child: Center(
                                child: Icon(
                                  Icons.grid_view_rounded,
                                  size: 18,
                                  color: !favoritesOnly ? scheme.onPrimary : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _goToPage(1),
                              child: Center(
                                child: Icon(
                                  Icons.star_rounded,
                                  size: 18,
                                  color: favoritesOnly ? scheme.onPrimary : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    Widget roundIcon({
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
      bool active = false,
    }) {
      return Tooltip(
        message: tooltip,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: active ? scheme.primary : scheme.surface,
            shape: BoxShape.circle,
            border: Border.all(
              color: active ? Colors.transparent : scheme.outlineVariant,
              width: 1.0,
            ),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.30),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.25 : 0.06,
                      ),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(11),
                child: Icon(
                  icon,
                  size: 20,
                  color: active ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShaderMask(
                  shaderCallback: (bounds) => LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      scheme.primary,
                      Color.lerp(scheme.primary, scheme.tertiary, 0.5)!,
                    ],
                  ).createShader(bounds),
                  child: Text(
                    'CampusVault',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.8,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _editing
                      ? 'Drag tiles to rearrange'
                      : '${FeatureRegistry.all.length} tools · All in one place',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                    letterSpacing: 0.1,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.4)
                  : scheme.primary.withValues(alpha: 0.06),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: TextField(
          controller: _searchController,
          focusNode: _searchFocus,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _searchFocus.unfocus(),
          onChanged: (v) => setState(() => _query = v),
          style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w400),
          decoration: InputDecoration(
            hintText: 'Search tools…',
            hintStyle: GoogleFonts.inter(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
              fontSize: 15,
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              color: _query.isNotEmpty
                  ? scheme.primary
                  : scheme.onSurfaceVariant.withValues(alpha: 0.55),
              size: 21,
            ),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                    onPressed: () {
                      _searchController.clear();
                      _searchFocus.unfocus();
                      setState(() => _query = '');
                    },
                  ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide(
                color: scheme.outlineVariant,
                width: 1.0,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide(color: scheme.primary, width: 1.6),
            ),
            fillColor: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : scheme.surface,
            filled: true,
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
    const padding = EdgeInsets.fromLTRB(16, 132 + 8, 16, 96);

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
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 3.2,
        ),
        itemCount: features.length,
        itemBuilder: (context, i) => tile(features[i]),
      );
    }

    return ReorderableGridView.builder(
      padding: padding,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 3.2,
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
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = feature.color;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.22 : 0.16),
          width: 1.0,
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: isDark ? 0.22 : 0.13),
            color.withValues(alpha: isDark ? 0.07 : 0.04),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: isDark ? 0.12 : 0.10),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
          if (!isDark)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: editing ? null : () => _openFeature(context, feature),
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
            child: Row(
              children: [
                // Icon badge — circle shape
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.lerp(color, Colors.white, 0.15)!,
                        color,
                        Color.lerp(color, Colors.black, 0.20)!,
                      ],
                      stops: const [0.0, 0.5, 1.0],
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.45),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Icon(feature.icon, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    feature.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      height: 1.15,
                      letterSpacing: -0.1,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                if (feature.badge != null && !editing) feature.badge!(),
                if (editing) ...[
                  _EditIconButton(
                    icon: favorite
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    color: favorite
                        ? const Color(0xFFF5A623)
                        : scheme.onSurfaceVariant,
                    onTap: onToggleFavorite,
                  ),
                  _EditIconButton(
                    icon: Icons.add_to_home_screen_rounded,
                    color: scheme.onSurfaceVariant,
                    onTap: () => _requestFeatureShortcut(context, feature),
                  ),
                  _EditIconButton(
                    icon: Icons.visibility_off_rounded,
                    color: scheme.onSurfaceVariant,
                    onTap: onHide,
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
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Icon(icon, size: 17, color: color),
      ),
    );
  }
}

// ─── Favourite Card (list) ────────────────────────────────────────────────────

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
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: isDark ? 0.20 : 0.13),
            color.withValues(alpha: isDark ? 0.06 : 0.03),
          ],
        ),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.22 : 0.14),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: isDark ? 0.14 : 0.12),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
          if (!isDark)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: editing ? null : () => _openFeature(context, feature),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                // Icon badge
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.lerp(color, Colors.white, 0.18)!,
                        color,
                        Color.lerp(color, Colors.black, 0.20)!,
                      ],
                      stops: const [0.0, 0.5, 1.0],
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.42),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(feature.icon, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        feature.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5,
                          letterSpacing: -0.3,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        feature.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!editing && feature.badge != null) feature.badge!(),
                const SizedBox(width: 8),
                editing
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Add shortcut',
                            iconSize: 20,
                            onPressed: () =>
                                _requestFeatureShortcut(context, feature),
                            icon: const Icon(Icons.add_to_home_screen_rounded),
                          ),
                          IconButton(
                            tooltip: 'Remove favourite',
                            iconSize: 20,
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
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                        size: 22,
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Add Favourite button ─────────────────────────────────────────────────────

/// An outlined card shown at the bottom of the Favourites list.
class _AddFavouriteButton extends StatelessWidget {
  const _AddFavouriteButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: scheme.primary.withValues(alpha: isDark ? 0.30 : 0.25),
              width: 1.5,
            ),
            color: scheme.primary.withValues(alpha: isDark ? 0.05 : 0.03),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary.withValues(alpha: 0.12),
                ),
                child: Icon(
                  Icons.add_rounded,
                  size: 18,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Add to Favourites',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w600,
                  fontSize: 14.5,
                  color: scheme.primary,
                  letterSpacing: -0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Empty State ──────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  final String message;
  final String hint;
  final IconData icon;
  const _EmptyState({
    required this.message,
    required this.hint,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 36,
                color: scheme.primary.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: scheme.onSurface,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Add Favourite Sheet ──────────────────────────────────────────────────────

/// Bottom sheet that lets the user browse and pick features to add to
/// favourites. Tapping a feature immediately toggles its favourite state;
/// the sheet stays open so multiple features can be added in one flow.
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
    final order = context.watch<HomeOrderProvider>();

    // All visible features, filtered by search, not already favourite.
    final allFeatures = order.visibleFeatures
        .where((f) => f.matches(_query))
        .toList();

    final nonFavs = allFeatures.where((f) => !order.isFavorite(f.id)).toList();
    final favs = allFeatures.where((f) => order.isFavorite(f.id)).toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.70,
      minChildSize: 0.40,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollCtrl) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Add to Favourites',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    style: GoogleFonts.inter(fontSize: 15),
                    decoration: InputDecoration(
                      hintText: 'Search features…',
                      hintStyle: GoogleFonts.inter(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                        size: 21,
                      ),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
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
            if (nonFavs.isEmpty && favs.isEmpty)
              Expanded(
                child: Center(
                  child: Text(
                    'No matching features',
                    style: GoogleFonts.inter(
                      color: scheme.onSurfaceVariant,
                      fontSize: 15,
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: [
                    if (nonFavs.isNotEmpty) ...[
                      _sectionLabel('Add to favourites', scheme),
                      const SizedBox(height: 8),
                      for (final f in nonFavs)
                        _FeaturePickerTile(
                          feature: f,
                          isFavourite: false,
                          onTap: () => order.toggleFavorite(f.id),
                        ),
                    ],
                    if (favs.isNotEmpty) ...[
                      if (nonFavs.isNotEmpty) const SizedBox(height: 16),
                      _sectionLabel('Already in favourites', scheme),
                      const SizedBox(height: 8),
                      for (final f in favs)
                        _FeaturePickerTile(
                          feature: f,
                          isFavourite: true,
                          onTap: () => order.toggleFavorite(f.id),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _sectionLabel(String label, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 2),
      child: Text(
        label.toUpperCase(),
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

// ─── Feature Picker Tile ──────────────────────────────────────────────────────

/// A single row in the feature picker sheet.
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
    final scheme = Theme.of(context).colorScheme;
    final color = feature.color;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(color, Colors.white, 0.15)!,
                      color,
                      Color.lerp(color, Colors.black, 0.18)!,
                    ],
                    stops: const [0.0, 0.5, 1.0],
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.30),
                      blurRadius: 6,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Icon(feature.icon, color: Colors.white, size: 19),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      feature.title,
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        letterSpacing: -0.1,
                      ),
                    ),
                    Text(
                      feature.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: isFavourite
                    ? const Icon(
                        Icons.star_rounded,
                        key: ValueKey('fav'),
                        color: Color(0xFFF5A623),
                        size: 22,
                      )
                    : Icon(
                        Icons.star_border_rounded,
                        key: const ValueKey('unfav'),
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                        size: 22,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
