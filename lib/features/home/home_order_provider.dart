import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/db/app_database.dart';
import '../../core/vault/vault_session.dart';
import '../registry.dart';

/// Persists the user's preferred order of feature tiles (and any hidden tiles),
/// **per space**.
///
/// The layout lives in the active space's own encrypted database (the
/// `space_pref` table), not in global shared_preferences — so each space
/// remembers its own arrangement and the number of spaces is never leaked to
/// plaintext prefs. It reloads whenever the unlocked space changes (via
/// [VaultSession]) and falls back to the default order while locked.
///
/// New features added to the registry later are appended automatically; ids no
/// longer in the registry are ignored — so a saved layout never breaks when the
/// feature set changes.
class HomeOrderProvider extends ChangeNotifier {
  static const _kOrder = 'home.order';
  static const _kHidden = 'home.hidden';
  static const _kFavorites = 'home.favorites';

  final VaultSession _session;
  List<String> _order = List.of(FeatureRegistry.defaultOrder);
  Set<String> _hidden = {};
  Set<String> _favorites = {};

  HomeOrderProvider(this._session) {
    _session.addListener(_onSessionChanged);
    // Load the current space's layout if one is already open.
    if (_session.isUnlocked) _reload();
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (_session.isUnlocked) {
      _reload();
    } else {
      // Locked: revert to defaults so a previous space's layout isn't shown.
      _order = List.of(FeatureRegistry.defaultOrder);
      _hidden = {};
      _favorites = {};
      notifyListeners();
    }
  }

  Future<void> _reload() async {
    final db = AppDatabase.instance;
    final savedOrder = _decodeList(await db.getPref(_kOrder));
    _hidden = _decodeList(await db.getPref(_kHidden)).toSet();
    _favorites = _decodeList(await db.getPref(_kFavorites)).toSet();

    // Keep saved ids that still exist, in saved order...
    final valid = savedOrder.where(FeatureRegistry.byId.containsKey).toList();
    // ...then append any registry features not yet in the saved order.
    for (final id in FeatureRegistry.defaultOrder) {
      if (!valid.contains(id)) valid.add(id);
    }
    _order = valid;
    notifyListeners();
  }

  static List<String> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List).cast<String>();
    } catch (_) {
      return [];
    }
  }

  /// Visible tiles, in user order.
  List<FeatureMeta> get visibleFeatures => [
        for (final id in _order)
          if (!_hidden.contains(id)) FeatureRegistry.byId[id]!,
      ];

  List<FeatureMeta> get hiddenFeatures => [
        for (final id in _order)
          if (_hidden.contains(id)) FeatureRegistry.byId[id]!,
      ];

  /// Visible favorite tiles, in user order.
  List<FeatureMeta> get favoriteFeatures => [
        for (final id in _order)
          if (!_hidden.contains(id) && _favorites.contains(id))
            FeatureRegistry.byId[id]!,
      ];

  bool isHidden(String id) => _hidden.contains(id);

  bool isFavorite(String id) => _favorites.contains(id);

  Future<void> toggleFavorite(String id) async {
    if (_favorites.contains(id)) {
      _favorites.remove(id);
    } else {
      _favorites.add(id);
    }
    await AppDatabase.instance
        .setPref(_kFavorites, jsonEncode(_favorites.toList()));
    notifyListeners();
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    // Work against the visible list, then splice back into the full order.
    // reorderable_grid_view passes newIndex as the target slot directly (no
    // ReorderableListView-style +1 offset), so remove-then-insert as-is.
    final visible = visibleFeatures.map((f) => f.id).toList();
    final moved = visible.removeAt(oldIndex);
    visible.insert(newIndex, moved);

    // Rebuild full order: visible ids in new order, hidden ids keep their spots
    // relative to each other at the end.
    final hiddenIds = _order.where(_hidden.contains).toList();
    _order = [...visible, ...hiddenIds];
    await AppDatabase.instance.setPref(_kOrder, jsonEncode(_order));
    notifyListeners();
  }

  Future<void> setHidden(String id, bool hidden) async {
    if (hidden) {
      _hidden.add(id);
    } else {
      _hidden.remove(id);
    }
    await AppDatabase.instance.setPref(_kHidden, jsonEncode(_hidden.toList()));
    notifyListeners();
  }

  Future<void> resetOrder() async {
    _order = List.of(FeatureRegistry.defaultOrder);
    _hidden = {};
    _favorites = {};
    await AppDatabase.instance.setPref(_kOrder, jsonEncode(_order));
    await AppDatabase.instance.setPref(_kHidden, jsonEncode(<String>[]));
    await AppDatabase.instance.setPref(_kFavorites, jsonEncode(<String>[]));
    notifyListeners();
  }
}
