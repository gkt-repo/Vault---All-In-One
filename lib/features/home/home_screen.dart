import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:reorderable_grid_view/reorderable_grid_view.dart'
    show ReorderableGridView;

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

  @override
  Widget build(BuildContext context) {
    final order = context.watch<HomeOrderProvider>();
    final features = order.visibleFeatures
        .where((f) => f.matches(_query))
        .toList();
    final searching = _query.isNotEmpty;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _header(context),
            _searchBar(context),
            Expanded(
              child: features.isEmpty
                  ? const Center(child: Text('No features match your search'))
                  : _grid(context, features, order, searching),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('All In One',
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold)),
                Text(
                  _editing
                      ? 'Drag tiles to rearrange'
                      : '${FeatureRegistry.all.length} handy tools in one place',
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: _editing ? 'Done' : 'Rearrange',
            onPressed: () => setState(() => _editing = !_editing),
            icon: Icon(_editing ? Icons.check_rounded : Icons.tune_rounded),
            isSelected: _editing,
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => showSettingsSheet(context),
            icon: const Icon(Icons.settings_rounded),
          ),
        ],
      ),
    );
  }

  Widget _searchBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        onChanged: (v) => setState(() => _query = v),
        decoration: const InputDecoration(
          hintText: 'Search tools…',
          prefixIcon: Icon(Icons.search_rounded),
        ),
      ),
    );
  }

  Widget _grid(
    BuildContext context,
    List<FeatureMeta> features,
    HomeOrderProvider order,
    bool searching,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final cols = width > 900 ? 4 : (width > 600 ? 3 : 2);
    const padding = EdgeInsets.fromLTRB(16, 8, 16, 96);

    Widget tile(FeatureMeta f) => _FeatureTile(
          key: ValueKey(f.id),
          feature: f,
          editing: _editing,
          onHide: () => order.setHidden(f.id, true),
        );

    // While searching, reordering is disabled (indices wouldn't map).
    if (searching || !_editing) {
      return GridView.builder(
        padding: padding,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.05,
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
        childAspectRatio: 1.05,
      ),
      itemCount: features.length,
      onReorder: order.reorder,
      itemBuilder: (context, i) => tile(features[i]),
    );
  }
}

class _FeatureTile extends StatelessWidget {
  final FeatureMeta feature;
  final bool editing;
  final VoidCallback onHide;

  const _FeatureTile({
    super.key,
    required this.feature,
    required this.editing,
    required this.onHide,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: feature.color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: editing
            ? null
            : () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => feature.builder()),
                ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: feature.color.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(feature.icon, color: Colors.white, size: 24),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        feature.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        feature.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ],
              ),
              if (editing)
                Positioned(
                  top: -4,
                  right: -4,
                  child: Row(
                    children: [
                      InkWell(
                        onTap: onHide,
                        child: Icon(Icons.visibility_off_rounded,
                            size: 18, color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.drag_indicator_rounded,
                          size: 18, color: scheme.onSurfaceVariant),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
