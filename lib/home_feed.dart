import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n.dart';
import 'library.dart';
import 'my_list.dart';
import 'recommender.dart';
import 'tmdb.dart';

/// Una ficha de la portada: título + una línea de contexto (plataforma, motivo…).
class FeedItem {
  FeedItem(this.item, {this.caption, this.logoPath});
  final MediaItem item;
  final String? caption;
  final String? logoPath;
}

/// Estado de una sección: cargando, con datos o con error.
class FeedSection {
  bool loading = false;
  String? error;
  List<FeedItem> items = const [];

  /// Para "Acaba de llegar": true si aún no hay con qué comparar y se muestran estrenos.
  bool fallback = false;
}

/// Lógica de la portada. Todo se calcula en el móvil; sin servidor.
class HomeFeed extends ChangeNotifier {
  HomeFeed._();
  static final HomeFeed instance = HomeFeed._();

  final FeedSection arrivals = FeedSection();
  final FeedSection pendingAvailable = FeedSection();
  final FeedSection forYou = FeedSection();
  final FeedSection trending = FeedSection();

  String? _lastSignature;
  int? _forYouRatedCount;

  static String _today() => DateTime.now().toIso8601String().substring(0, 10);

  /// Recarga lo que haga falta. Con [force] también vuelve a mirar el catálogo
  /// aunque ya se haya mirado hoy.
  Future<void> load({required String region, bool force = false}) async {
    final lib = Library.instance;
    final providers = lib.myProviders.toList()..sort();
    final signature = '$region|${providers.join(',')}|${lib.pending.length}|${lib.ratedCount}';
    if (!force && signature == _lastSignature) return;
    _lastSignature = signature;
    await Future.wait([
      _run(arrivals, () => _loadArrivals(region, providers.toSet(), force: force)),
      _run(pendingAvailable, () => _loadPendingAvailable(region, providers.toSet())),
      _run(forYou, () => _loadForYou(region, force: force)),
      _run(trending, _loadTrending),
    ]);
  }

  Future<void> _run(FeedSection s, Future<void> Function() job) async {
    s.loading = true;
    s.error = null;
    notifyListeners();
    try {
      await job();
    } on TmdbException catch (e) {
      s.error = e.message;
    } catch (_) {
      s.error = tr('No se pudo cargar.', 'Could not load.');
    }
    s.loading = false;
    notifyListeners();
  }

  // --------------------------------------------------------------------- llegadas

  /// Compara lo más popular de cada plataforma hoy con todo lo visto antes en ella.
  /// Lo que nunca habíamos visto es lo que acaba de entrar. Se mira una vez al día.
  Future<void> _loadArrivals(String region, Set<int> providers, {required bool force}) async {
    if (providers.isEmpty) {
      arrivals.items = const [];
      arrivals.fallback = false;
      return;
    }
    final tmdb = Tmdb.instance;
    final prefs = await SharedPreferences.getInstance();
    final today = _today();
    final newKey = 'feed_new_$region';
    final lastKey = 'feed_last_$region';
    final provs = providers.take(6).toList();

    List<Map<String, dynamic>> found;
    try {
      found = (jsonDecode(prefs.getString(newKey) ?? '[]') as List).cast<Map<String, dynamic>>();
    } catch (_) {
      found = [];
    }

    final info = <int, Provider>{};
    try {
      for (final p in await tmdb.regionProviders(region)) {
        info[p.id] = p;
      }
    } catch (_) {}

    if (force || prefs.getString(lastKey) != today) {
      for (final pid in provs) {
        final current = <String, MediaItem>{};
        for (final type in const ['movie', 'tv']) {
          for (var page = 1; page <= 2; page++) {
            try {
              final cs = await tmdb.discover(type, {
                'sort_by': 'popularity.desc',
                'watch_region': region,
                'with_watch_providers': '$pid',
                'with_watch_monetization_types': 'flatrate|free|ads',
                'page': '$page',
              });
              for (final c in cs) {
                current[keyOf(c.item)] = c.item;
              }
            } catch (_) {}
          }
        }
        if (current.isEmpty) continue;
        final seenKey = 'feed_seen_${region}_$pid';
        final seenList = prefs.getStringList(seenKey);
        if (seenList != null) {
          final seen = seenList.toSet();
          for (final e in current.entries) {
            if (seen.contains(e.key)) continue;
            found.add({
              'k': e.key,
              'p': pid,
              'd': today,
              'i': SavedItem.fromMedia(e.value).toJson(),
            });
          }
        }
        // La primera vez solo se guarda la foto de referencia.
        final merged = [...?seenList, ...current.keys.where((k) => !(seenList?.contains(k) ?? false))];
        await prefs.setStringList(seenKey, merged.length > 3000 ? merged.sublist(merged.length - 3000) : merged);
      }
      await prefs.setString(lastKey, today);
    }

    // Últimas 3 semanas, sin repetir, solo de tus plataformas actuales.
    final limit = DateTime.now().subtract(const Duration(days: 21)).toIso8601String().substring(0, 10);
    final seenKeys = <String>{};
    found = found
        .where((f) => (f['d'] as String? ?? '').compareTo(limit) >= 0 && provs.contains(f['p']))
        .where((f) => seenKeys.add(f['k'] as String))
        .toList()
      ..sort((a, b) => (b['d'] as String).compareTo(a['d'] as String));
    await prefs.setString(newKey, jsonEncode(found));

    final lib = Library.instance;
    final items = <FeedItem>[];
    for (final f in found) {
      final m = SavedItem.fromJson(f['i'] as Map<String, dynamic>).toMediaItem();
      if (lib.isWatched(m) || lib.isIgnored(m)) continue;
      final p = info[f['p']];
      items.add(FeedItem(m, caption: _whenAndWhere(p?.name, f['d'] as String), logoPath: p?.logoPath));
    }

    if (items.isNotEmpty) {
      arrivals.items = items;
      arrivals.fallback = false;
      return;
    }
    // Aún no hay con qué comparar: estrenos recientes disponibles en tus plataformas.
    final recent = await tmdb.discover('movie', {
      'sort_by': 'primary_release_date.desc',
      'primary_release_date.lte': today,
      'vote_count.gte': '20',
      'watch_region': region,
      'with_watch_providers': provs.join('|'),
      'with_watch_monetization_types': 'flatrate|free|ads',
    });
    arrivals.items = [
      for (final c in recent)
        if (!lib.isWatched(c.item) && !lib.isIgnored(c.item))
          FeedItem(c.item, caption: c.item.year.isEmpty ? null : tr('Estreno ${c.item.year}', 'Released ${c.item.year}')),
    ];
    arrivals.fallback = true;
  }

  static String _whenAndWhere(String? provider, String date) {
    final days = DateTime.now().difference(DateTime.parse(date)).inDays;
    final when = days <= 0
        ? tr('hoy', 'today')
        : days == 1
            ? tr('ayer', 'yesterday')
            : tr('hace $days días', '$days days ago');
    return provider == null ? when : '$provider · $when';
  }

  // --------------------------------------------------------------- pendientes

  Future<void> _loadPendingAvailable(String region, Set<int> providers) async {
    final pending = Library.instance.pending.take(25).toList();
    final results = await Future.wait(pending.map((it) async {
      try {
        final a = await Tmdb.instance.availability(it.toMediaItem());
        final inc = includedIn(a, region);
        final yours = providers.isEmpty ? inc : inc.where((p) => providers.contains(p.id)).toList();
        if (yours.isEmpty) return null;
        return FeedItem(it.toMediaItem(), caption: yours.map((p) => p.name).join(', '), logoPath: yours.first.logoPath);
      } catch (_) {
        return null;
      }
    }));
    pendingAvailable.items = results.whereType<FeedItem>().toList();
  }

  // --------------------------------------------------------------- para ti

  Future<void> _loadForYou(String region, {required bool force}) async {
    final lib = Library.instance;
    if (lib.ratedCount < minRatingsForTaste) {
      forYou.items = const [];
      return;
    }
    // Es lo más costoso: solo se recalcula si cambian tus notas (o al refrescar).
    if (!force && _forYouRatedCount == lib.ratedCount && forYou.items.isNotEmpty) return;
    final r = await recommendForMe(
      type: 'movie',
      onlyMine: false,
      region: region,
      myProviders: lib.myProviders,
      limit: 8,
    );
    _forYouRatedCount = lib.ratedCount;
    forYou.items = [
      for (final rec in r.items)
        FeedItem(rec.candidate.item, caption: rec.reasons.isEmpty ? null : rec.reasons.first),
    ];
  }

  // --------------------------------------------------------------- tendencias

  Future<void> _loadTrending() async {
    final lib = Library.instance;
    final t = await Tmdb.instance.trending();
    trending.items = [
      for (final m in t)
        if (!lib.isIgnored(m)) FeedItem(m, caption: m.isTv ? tr('Serie', 'Series') : tr('Película', 'Movie')),
    ];
  }
}
