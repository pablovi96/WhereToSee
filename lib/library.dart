import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tmdb.dart';

/// Película o serie guardada en una lista del usuario.
class SavedItem {
  SavedItem({
    required this.id,
    required this.mediaType,
    required this.title,
    required this.year,
    required this.posterPath,
    required this.addedAt,
  });

  final int id;
  final String mediaType;
  final String title;
  final String year;
  final String? posterPath;
  final DateTime addedAt;

  String get key => '$mediaType:$id';

  MediaItem toMediaItem() => MediaItem(
        id: id,
        mediaType: mediaType,
        title: title,
        originalTitle: '',
        year: year,
        posterPath: posterPath,
      );

  factory SavedItem.fromMedia(MediaItem m) => SavedItem(
        id: m.id,
        mediaType: m.mediaType,
        title: m.title,
        year: m.year,
        posterPath: m.posterPath,
        addedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': mediaType,
        'title': title,
        'year': year,
        'poster': posterPath,
        'added': addedAt.millisecondsSinceEpoch,
      };

  factory SavedItem.fromJson(Map<String, dynamic> j) => SavedItem(
        id: j['id'] as int,
        mediaType: j['type'] as String,
        title: (j['title'] ?? '') as String,
        year: (j['year'] ?? '') as String,
        posterPath: j['poster'] as String?,
        addedAt: DateTime.fromMillisecondsSinceEpoch((j['added'] ?? 0) as int),
      );
}

String keyOf(MediaItem m) => '${m.mediaType}:${m.id}';

/// Todo lo del usuario, guardado solo en el teléfono (sin cuentas ni servidor).
/// Android incluye estos datos en la copia de seguridad automática de Google.
class Library extends ChangeNotifier {
  Library._();
  static final Library instance = Library._();

  static const _kWatched = 'lib_watched';
  static const _kPending = 'lib_pending';
  static const _kProviders = 'lib_my_providers';
  static const _kRatings = 'lib_ratings';
  static const _kMeta = 'lib_meta';
  static const _kFavorites = 'lib_favorites';
  static const _kIgnored = 'lib_ignored';

  final Map<String, SavedItem> _watched = {};
  final Map<String, SavedItem> _pending = {};
  final Set<int> _myProviders = {};

  /// Nota del usuario (0,5 a 5 estrellas) por clave 'tipo:id'.
  final Map<String, double> _ratings = {};

  /// Créditos de las películas puntuadas (géneros, director, reparto…),
  /// guardados para no volver a pedirlos a TMDB.
  final Map<String, Map<String, dynamic>> _meta = {};

  /// Favoritas: vistas que te encantaron (pesan más que un 5).
  final Set<String> _favorites = {};

  /// "No me interesa": nunca se recomiendan.
  final Map<String, SavedItem> _ignored = {};

  /// Más recientes primero.
  List<SavedItem> get watched => _sorted(_watched);
  List<SavedItem> get pending => _sorted(_pending);
  Set<int> get myProviders => Set.unmodifiable(_myProviders);

  bool isWatched(MediaItem m) => _watched.containsKey(keyOf(m));
  bool isPending(MediaItem m) => _pending.containsKey(keyOf(m));
  bool hasProvider(int id) => _myProviders.contains(id);

  double? ratingOf(MediaItem m) => _ratings[keyOf(m)];
  double? ratingOfKey(String key) => _ratings[key];
  Map<String, double> get ratings => Map.unmodifiable(_ratings);
  int get ratedCount => ratedItems.length;

  bool isFavorite(MediaItem m) => _favorites.contains(keyOf(m));
  bool isFavoriteKey(String key) => _favorites.contains(key);
  bool isIgnored(MediaItem m) => _ignored.containsKey(keyOf(m));
  List<SavedItem> get ignored => _sorted(_ignored);

  /// Lo que no hay que recomendar: vistas, ignoradas y (salvo que se pida) pendientes.
  bool shouldSkip(MediaItem m, {bool includePending = false}) =>
      isWatched(m) || isIgnored(m) || (!includePending && isPending(m));

  /// Vistas con nota (las favoritas sin nota cuentan como 5).
  List<(SavedItem, double)> get ratedItems => [
        for (final it in _sorted(_watched))
          if (_ratings[it.key] != null || _favorites.contains(it.key))
            (it, _ratings[it.key] ?? 5.0),
      ];

  Map<String, dynamic>? metaOf(String key) => _meta[key];

  List<SavedItem> _sorted(Map<String, SavedItem> m) =>
      m.values.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _readList(prefs.getString(_kWatched), _watched);
      _readList(prefs.getString(_kPending), _pending);
      final p = prefs.getStringList(_kProviders) ?? const <String>[];
      _myProviders
        ..clear()
        ..addAll(p.map(int.tryParse).whereType<int>());
      _ratings.clear();
      _meta.clear();
      final rawRatings = prefs.getString(_kRatings);
      if (rawRatings != null) {
        try {
          (jsonDecode(rawRatings) as Map<String, dynamic>).forEach((k, v) {
            if (v is num) _ratings[k] = v.toDouble();
          });
        } catch (_) {}
      }
      _favorites
        ..clear()
        ..addAll(prefs.getStringList(_kFavorites) ?? const <String>[]);
      _readList(prefs.getString(_kIgnored), _ignored);
      final rawMeta = prefs.getString(_kMeta);
      if (rawMeta != null) {
        try {
          (jsonDecode(rawMeta) as Map<String, dynamic>).forEach((k, v) {
            if (v is Map<String, dynamic>) _meta[k] = v;
          });
        } catch (_) {}
      }
      notifyListeners();
    } catch (_) {}
  }

  void _readList(String? raw, Map<String, SavedItem> into) {
    into.clear();
    if (raw == null) return;
    try {
      for (final e in (jsonDecode(raw) as List).cast<Map<String, dynamic>>()) {
        final item = SavedItem.fromJson(e);
        into[item.key] = item;
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kWatched, jsonEncode(_watched.values.map((e) => e.toJson()).toList()));
      await prefs.setString(_kPending, jsonEncode(_pending.values.map((e) => e.toJson()).toList()));
      await prefs.setStringList(_kProviders, _myProviders.map((e) => '$e').toList());
      await prefs.setString(_kRatings, jsonEncode(_ratings));
      await prefs.setString(_kMeta, jsonEncode(_meta));
      await prefs.setStringList(_kFavorites, _favorites.toList());
      await prefs.setString(_kIgnored, jsonEncode(_ignored.values.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  /// Marcar como vista la quita de pendientes.
  Future<void> toggleWatched(MediaItem m) {
    final k = keyOf(m);
    if (_watched.remove(k) == null) {
      _watched[k] = SavedItem.fromMedia(m);
      _pending.remove(k);
    } else {
      _ratings.remove(k);
      _favorites.remove(k);
    }
    return _save();
  }

  /// Añadir a pendientes la quita de vistas.
  Future<void> togglePending(MediaItem m) {
    final k = keyOf(m);
    if (_pending.remove(k) == null) {
      _pending[k] = SavedItem.fromMedia(m);
      _watched.remove(k);
      _ratings.remove(k);
      _favorites.remove(k);
      _ignored.remove(k);
    }
    return _save();
  }

  Future<void> remove(SavedItem item) {
    _watched.remove(item.key);
    _pending.remove(item.key);
    _ratings.remove(item.key);
    _favorites.remove(item.key);
    _ignored.remove(item.key);
    return _save();
  }

  /// Favorita = vista + te encantó.
  Future<void> toggleFavorite(MediaItem m) {
    final k = keyOf(m);
    if (!_favorites.remove(k)) {
      _favorites.add(k);
      _watched.putIfAbsent(k, () => SavedItem.fromMedia(m));
      _pending.remove(k);
      _ignored.remove(k);
    }
    return _save();
  }

  /// "No me interesa": sale de pendientes y no se vuelve a recomendar.
  Future<void> toggleIgnored(MediaItem m) {
    final k = keyOf(m);
    if (_ignored.remove(k) == null) {
      _ignored[k] = SavedItem.fromMedia(m);
      _pending.remove(k);
    }
    return _save();
  }

  /// Puntuar marca la película como vista. [stars] null quita la nota.
  Future<void> rate(MediaItem m, double? stars) {
    final k = keyOf(m);
    if (stars == null) {
      _ratings.remove(k);
    } else {
      _ratings[k] = (stars * 2).round().clamp(1, 10) / 2;
      _watched.putIfAbsent(k, () => SavedItem.fromMedia(m));
      _pending.remove(k);
      _ignored.remove(k);
    }
    return _save();
  }

  /// Guarda los créditos de una película (para el recomendador según tus gustos).
  Future<void> putMeta(String key, Map<String, dynamic> meta) {
    _meta[key] = meta;
    return _save();
  }

  Future<void> setProvider(int id, bool mine) {
    if (mine) {
      _myProviders.add(id);
    } else {
      _myProviders.remove(id);
    }
    return _save();
  }
}
