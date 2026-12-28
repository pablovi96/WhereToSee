import 'dart:convert';

import 'package:http/http.dart' as http;

import 'l10n.dart';

/// Clave de TMDB inyectada al compilar: --dart-define=TMDB_KEY=...
/// Vale la "API Key" (v3, corta) o el "API Read Access Token" (v4, largo).
const String tmdbKey = String.fromEnvironment('TMDB_KEY');
const String imgBase = 'https://image.tmdb.org/t/p/';

/// Categorías de disponibilidad que devuelve TMDB/JustWatch, en orden.
List<(String, String)> get categories => [
      ('flatrate', tr('Suscripción', 'Subscription')),
      ('free', tr('Gratis', 'Free')),
      ('ads', tr('Con anuncios', 'With ads')),
      ('rent', tr('Alquiler', 'Rent')),
      ('buy', tr('Compra', 'Buy')),
    ];

class TmdbException implements Exception {
  TmdbException(this.message);
  final String message;
  @override
  String toString() => message;
}

class MediaItem {
  MediaItem({
    required this.id,
    required this.mediaType,
    required this.title,
    required this.originalTitle,
    required this.year,
    required this.posterPath,
  });

  final int id;
  final String mediaType; // 'movie' | 'tv'
  final String title;
  final String originalTitle;
  final String year;
  final String? posterPath;

  bool get isTv => mediaType == 'tv';

  factory MediaItem.fromJson(Map<String, dynamic> j) {
    final date = (j['release_date'] ?? j['first_air_date'] ?? '') as String;
    return MediaItem(
      id: j['id'] as int,
      mediaType: j['media_type'] as String,
      title: (j['title'] ?? j['name'] ?? '') as String,
      originalTitle: (j['original_title'] ?? j['original_name'] ?? '') as String,
      year: date.length >= 4 ? date.substring(0, 4) : '',
      posterPath: j['poster_path'] as String?,
    );
  }
}

class Provider {
  Provider({required this.id, required this.name, required this.logoPath});
  final int id;
  final String name;
  final String? logoPath;

  factory Provider.fromJson(Map<String, dynamic> j) => Provider(
        id: j['provider_id'] as int,
        name: (j['provider_name'] ?? '') as String,
        logoPath: j['logo_path'] as String?,
      );
}

class CountryAvailability {
  CountryAvailability({required this.link, required this.byCategory});
  final String link;
  final Map<String, List<Provider>> byCategory;
}

/// País (código ISO) -> disponibilidad en ese país.
typedef Availability = Map<String, CountryAvailability>;

class Tmdb {
  Tmdb._();
  static final Tmdb instance = Tmdb._();
  final http.Client _client = http.Client();

  Future<dynamic> _get(String path, [Map<String, String> query = const {}]) async {
    if (tmdbKey.isEmpty) {
      throw TmdbException(tr('Esta versión se compiló sin clave de TMDB.', 'This build has no TMDB key.'));
    }
    final isToken = tmdbKey.length > 40;
    final params = <String, String>{...query};
    if (!isToken) params['api_key'] = tmdbKey;
    final uri = Uri.https('api.themoviedb.org', '/3$path', params);
    final headers = <String, String>{'accept': 'application/json'};
    if (isToken) headers['Authorization'] = 'Bearer $tmdbKey';

    final http.Response r;
    try {
      r = await _client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw TmdbException(tr('No hay conexión. Revisa tu internet e inténtalo de nuevo.', 'No connection. Check your internet and try again.'));
    }
    if (r.statusCode == 401) throw TmdbException(tr('La clave de TMDB no es válida.', 'The TMDB key is not valid.'));
    if (r.statusCode == 429) throw TmdbException(tr('Demasiadas búsquedas seguidas. Espera un momento.', 'Too many searches in a row. Please wait a moment.'));
    if (r.statusCode != 200) throw TmdbException(tr('Error de TMDB (${r.statusCode}).', 'TMDB error (${r.statusCode}).'));
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<List<MediaItem>> search(String query) async {
    final data = await _get('/search/multi', {
      'query': query,
      'language': tmdbLanguage,
      'include_adult': 'false',
    }) as Map<String, dynamic>;
    final results = (data['results'] as List).cast<Map<String, dynamic>>();
    return results
        .where((r) => r['media_type'] == 'movie' || r['media_type'] == 'tv')
        .map(MediaItem.fromJson)
        .toList();
  }

  Future<Availability> availability(MediaItem item) async {
    final data = await _get('/${item.mediaType}/${item.id}/watch/providers') as Map<String, dynamic>;
    final results = (data['results'] as Map<String, dynamic>?) ?? {};
    final out = <String, CountryAvailability>{};
    results.forEach((cc, value) {
      final m = value as Map<String, dynamic>;
      final byCat = <String, List<Provider>>{};
      for (final (cat, _) in categories) {
        final list = m[cat];
        if (list is List && list.isNotEmpty) {
          byCat[cat] = list.cast<Map<String, dynamic>>().map(Provider.fromJson).toList();
        }
      }
      out[cc] = CountryAvailability(link: (m['link'] ?? '') as String, byCategory: byCat);
    });
    return out;
  }

  /// Plataformas que existen en [region] (películas y series), ordenadas por relevancia.
  Future<List<Provider>> regionProviders(String region) async {
    final byId = <int, Provider>{};
    final priority = <int, int>{};
    for (final type in const ['movie', 'tv']) {
      final data = await _get('/watch/providers/$type', {
        'watch_region': region,
        'language': tmdbLanguage,
      }) as Map<String, dynamic>;
      for (final r in (data['results'] as List).cast<Map<String, dynamic>>()) {
        final p = Provider.fromJson(r);
        byId[p.id] = p;
        final prios = r['display_priorities'];
        final prio = (prios is Map && prios[region] is int)
            ? prios[region] as int
            : (r['display_priority'] is int ? r['display_priority'] as int : 999);
        final current = priority[p.id];
        if (current == null || prio < current) priority[p.id] = prio;
      }
    }
    final list = byId.values.toList()
      ..sort((a, b) {
        final c = (priority[a.id] ?? 999).compareTo(priority[b.id] ?? 999);
        return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return list;
  }

  /// Código ISO -> nombre del país en español.
  Future<Map<String, String>> regions() async {
    final data = await _get('/watch/providers/regions', {'language': tmdbLanguage}) as Map<String, dynamic>;
    final results = (data['results'] as List).cast<Map<String, dynamic>>();
    return {
      for (final r in results)
        (r['iso_3166_1'] as String): ((r['native_name'] ?? r['english_name'] ?? r['iso_3166_1']) as String),
    };
  }
}

// ---------------------------------------------------------------------------
// Recomendador: personas, candidatos y consultas
// ---------------------------------------------------------------------------

class Person {
  Person({required this.id, required this.name, required this.department, required this.profilePath});
  final int id;
  final String name;
  final String department; // 'Acting', 'Directing', ...
  final String? profilePath;

  bool get isDirector => department == 'Directing';
}

/// Película o serie candidata, con lo necesario para puntuarla.
class Candidate {
  Candidate({required this.item, required this.genreIds, required this.vote, required this.votes});
  final MediaItem item;
  final List<int> genreIds;
  final double vote;
  final int votes;

  factory Candidate.fromJson(Map<String, dynamic> j, String type) => Candidate(
        item: MediaItem.fromJson({...j, 'media_type': type}),
        genreIds: ((j['genre_ids'] as List?) ?? const []).whereType<int>().toList(),
        vote: ((j['vote_average'] ?? 0) as num).toDouble(),
        votes: ((j['vote_count'] ?? 0) as num).toInt(),
      );
}

extension TmdbRecommender on Tmdb {
  /// id -> nombre del género, para 'movie' o 'tv'.
  Future<Map<int, String>> genres(String type) async {
    final data = await _get('/genre/$type/list', {'language': tmdbLanguage}) as Map<String, dynamic>;
    return {
      for (final g in (data['genres'] as List).cast<Map<String, dynamic>>())
        (g['id'] as int): ((g['name'] ?? '') as String),
    };
  }

  Future<List<MediaItem>> searchTitles(String query, String type) async {
    final data = await _get('/search/$type', {
      'query': query,
      'language': tmdbLanguage,
      'include_adult': 'false',
    }) as Map<String, dynamic>;
    return (data['results'] as List)
        .cast<Map<String, dynamic>>()
        .map((r) => MediaItem.fromJson({...r, 'media_type': type}))
        .toList();
  }

  Future<List<int>> genresOf(MediaItem m) async {
    final data = await _get('/${m.mediaType}/${m.id}', {'language': tmdbLanguage}) as Map<String, dynamic>;
    return ((data['genres'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .map((g) => g['id'] as int)
        .toList();
  }

  Future<List<Person>> searchPeople(String query) async {
    final data = await _get('/search/person', {
      'query': query,
      'language': tmdbLanguage,
      'include_adult': 'false',
    }) as Map<String, dynamic>;
    return (data['results'] as List)
        .cast<Map<String, dynamic>>()
        .map((r) => Person(
              id: r['id'] as int,
              name: (r['name'] ?? '') as String,
              department: (r['known_for_department'] ?? '') as String,
              profilePath: r['profile_path'] as String?,
            ))
        .toList();
  }

  /// Filmografía de [p]: como actor (reparto) o como director (y creador, en series).
  Future<List<Candidate>> personCredits(Person p, String type, {required bool asDirector}) async {
    final data = await _get('/person/${p.id}/${type}_credits', {'language': tmdbLanguage}) as Map<String, dynamic>;
    final List<Map<String, dynamic>> raw;
    if (asDirector) {
      raw = ((data['crew'] as List?) ?? const []).cast<Map<String, dynamic>>().where((c) {
        final job = (c['job'] ?? '') as String;
        final dept = (c['department'] ?? '') as String;
        return job == 'Director' || job == 'Creator' || (type == 'tv' && dept == 'Directing');
      }).toList();
    } else {
      raw = ((data['cast'] as List?) ?? const []).cast<Map<String, dynamic>>();
    }
    final seen = <int>{};
    final out = <Candidate>[];
    for (final r in raw) {
      if (r['adult'] == true) continue;
      if (!seen.add(r['id'] as int)) continue;
      out.add(Candidate.fromJson(r, type));
    }
    return out;
  }

  Future<List<Candidate>> discover(String type, Map<String, String> params) async {
    final data = await _get('/discover/$type', {
      'language': tmdbLanguage,
      'include_adult': 'false',
      ...params,
    }) as Map<String, dynamic>;
    return (data['results'] as List)
        .cast<Map<String, dynamic>>()
        .map((r) => Candidate.fromJson(r, type))
        .toList();
  }
}

// ---------------------------------------------------------------------------
// Créditos completos y red de colaboradores (recomendadores avanzados)
// ---------------------------------------------------------------------------

/// Lo que necesitamos de una película o serie para compararla con otras.
class MovieMeta {
  MovieMeta({
    required this.genres,
    required this.directors,
    required this.cast,
    required this.writers,
    required this.producers,
    required this.names,
    required this.vote,
    required this.votes,
    this.keywords = const [],
    this.keywordNames = const {},
    this.runtime,
  });

  /// Duración en minutos (en series, la de un episodio). null si TMDB no la tiene.
  final int? runtime;

  final List<int> genres;

  /// Etiquetas de TMDB sobre el argumento ("atraco", "venganza", "distopía"…).
  final List<int> keywords;
  final Map<int, String> keywordNames;
  final List<int> directors; // en series: creadores
  final List<int> cast; // reparto principal, en orden
  final List<int> writers;
  final List<int> producers;
  final Map<int, String> names;
  final double vote;
  final int votes;

  Map<String, dynamic> toJson() => {
        'g': genres,
        'd': directors,
        'c': cast,
        'w': writers,
        'p': producers,
        'n': {for (final e in names.entries) '${e.key}': e.value},
        'v': vote,
        'vc': votes,
        'k': keywords,
        'kn': {for (final e in keywordNames.entries) '${e.key}': e.value},
        if (runtime != null) 'rt': runtime,
      };

  factory MovieMeta.fromJson(Map<String, dynamic> j) {
    List<int> ints(Object? v) => ((v as List?) ?? const []).whereType<int>().toList();
    Map<int, String> names(Object? raw) {
      final out = <int, String>{};
      ((raw as Map?) ?? const {}).forEach((k, v) {
        final id = int.tryParse('$k');
        if (id != null && v is String) out[id] = v;
      });
      return out;
    }

    final n = names(j['n']);
    return MovieMeta(
      genres: ints(j['g']),
      directors: ints(j['d']),
      cast: ints(j['c']),
      writers: ints(j['w']),
      producers: ints(j['p']),
      names: n,
      vote: ((j['v'] ?? 0) as num).toDouble(),
      votes: ((j['vc'] ?? 0) as num).toInt(),
      keywords: ints(j['k']),
      keywordNames: names(j['kn']),
      runtime: j['rt'] is int ? j['rt'] as int : null,
    );
  }

  /// Las guardadas antes de añadir etiquetas no las tienen: hay que pedirlas de nuevo.
  static bool isCurrent(Map<String, dynamic> j) => j.containsKey('k');
}

/// Participación de una persona en una obra: director, producer, writer, cast.
class WorkCredit {
  WorkCredit(this.candidate, this.roles);
  final Candidate candidate;
  final Set<String> roles;
}

/// Colaborador habitual de un director.
class Collaborator {
  Collaborator({required this.id, required this.name, required this.strength, required this.role});
  final int id;
  final String name;

  /// 0..1: en qué proporción de las películas del director aparece.
  final double strength;

  /// 'director' (dirige o produce), 'writer' o 'cast'.
  final String role;
}

const _directorJobs = {'Director', 'Creator'};
const _producerJobs = {'Producer', 'Executive Producer'};
const _writerJobs = {'Screenplay', 'Writer', 'Story', 'Novel', 'Teleplay'};

final Map<String, Future<MovieMeta>> _metaCache = {};
final Map<String, Future<List<WorkCredit>>> _workCache = {};
final Map<String, Future<List<Collaborator>>> _collabCache = {};

Future<T> _cached<T>(Map<String, Future<T>> cache, String key, Future<T> Function() load) {
  return cache.putIfAbsent(key, () {
    final f = load();
    // Si falla, se olvida para poder reintentar (el error llega igualmente a quien espera).
    f.then<void>((_) {}, onError: (Object _) {
      cache.remove(key);
    });
    return f;
  });
}

extension TmdbCredits on Tmdb {
  Future<MovieMeta> meta(MediaItem m) => _cached(_metaCache, '${m.mediaType}:${m.id}', () async {
        final d = await _get('/${m.mediaType}/${m.id}', {
          'language': tmdbLanguage,
          'append_to_response': 'credits,keywords',
        }) as Map<String, dynamic>;
        final names = <int, String>{};
        final credits = (d['credits'] as Map<String, dynamic>?) ?? const {};
        final crew = ((credits['crew'] as List?) ?? const []).cast<Map<String, dynamic>>();
        final castRaw = ((credits['cast'] as List?) ?? const []).cast<Map<String, dynamic>>().toList()
          ..sort((a, b) => ((a['order'] ?? 999) as num).compareTo((b['order'] ?? 999) as num));

        List<int> pick(Iterable<Map<String, dynamic>> people, int max) {
          final out = <int>[];
          for (final p in people) {
            final id = p['id'];
            if (id is! int || out.contains(id)) continue;
            out.add(id);
            names[id] = (p['name'] ?? '') as String;
            if (out.length >= max) break;
          }
          return out;
        }

        final kwRaw = (d['keywords'] as Map<String, dynamic>?) ?? const {};
        final kwList = ((kwRaw['keywords'] ?? kwRaw['results']) as List? ?? const []).cast<Map<String, dynamic>>();
        final kwNames = <int, String>{
          for (final k in kwList)
            if (k['id'] is int) k['id'] as int: (k['name'] ?? '') as String,
        };
        final directors = m.isTv
            ? pick(((d['created_by'] as List?) ?? const []).cast<Map<String, dynamic>>(), 3)
            : pick(crew.where((c) => c['job'] == 'Director'), 3);
        return MovieMeta(
          genres: ((d['genres'] as List?) ?? const [])
              .cast<Map<String, dynamic>>()
              .map((g) => g['id'])
              .whereType<int>()
              .toList(),
          directors: directors,
          cast: pick(castRaw, 6),
          writers: pick(crew.where((c) => _writerJobs.contains(c['job'])), 4),
          producers: pick(crew.where((c) => _producerJobs.contains(c['job'])), 6),
          names: names,
          vote: ((d['vote_average'] ?? 0) as num).toDouble(),
          votes: ((d['vote_count'] ?? 0) as num).toInt(),
          keywords: kwNames.keys.toList(),
          keywordNames: kwNames,
          runtime: _runtimeOf(d),
        );
      });

  /// Todo lo que ha hecho una persona, con sus papeles en cada obra.
  Future<List<WorkCredit>> personWork(int personId, String type) =>
      _cached(_workCache, '$type:$personId', () async {
        final data = await _get('/person/$personId/${type}_credits', {'language': tmdbLanguage})
            as Map<String, dynamic>;
        final byId = <int, WorkCredit>{};
        void add(Map<String, dynamic> r, String role) {
          if (r['adult'] == true) return;
          final id = r['id'];
          if (id is! int) return;
          byId.putIfAbsent(id, () => WorkCredit(Candidate.fromJson(r, type), {})).roles.add(role);
        }

        for (final r in ((data['cast'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          add(r, 'cast');
        }
        for (final r in ((data['crew'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          final job = (r['job'] ?? '') as String;
          if (_directorJobs.contains(job)) {
            add(r, 'director');
          } else if (_producerJobs.contains(job)) {
            add(r, 'producer');
          } else if (_writerJobs.contains(job)) {
            add(r, 'writer');
          }
        }
        return byId.values.toList();
      });

  /// Personas que repiten con un director en varias de sus obras más conocidas.
  Future<List<Collaborator>> collaborators(int directorId, String type, {int films = 8}) =>
      _cached(_collabCache, '$type:$directorId', () async {
        final work = (await personWork(directorId, type))
            .where((w) => w.roles.contains('director'))
            .toList()
          ..sort((a, b) => b.candidate.votes.compareTo(a.candidate.votes));
        final top = work.take(films).toList();
        if (top.length < 2) return <Collaborator>[];
        final metas = await Future.wait(top.map((w) => meta(w.candidate.item).then<MovieMeta?>((m) => m).catchError((Object _) => null)));
        final count = <int, int>{};
        final role = <int, String>{};
        final names = <int, String>{};
        for (final m in metas.whereType<MovieMeta>()) {
          final seen = <int>{};
          void mark(Iterable<int> ids, String r) {
            for (final id in ids) {
              if (id == directorId || !seen.add(id)) continue;
              count[id] = (count[id] ?? 0) + 1;
              final prev = role[id];
              // Dirigir/producir pesa más que escribir, y escribir más que actuar.
              if (prev == null || (r == 'director') || (r == 'writer' && prev == 'cast')) role[id] = r;
              names[id] = m.names[id] ?? names[id] ?? '';
            }
          }

          mark(m.directors, 'director');
          mark(m.producers, 'director');
          mark(m.writers, 'writer');
          mark(m.cast.take(4), 'cast');
        }
        final out = [
          for (final e in count.entries)
            if (e.value >= 2)
              Collaborator(
                id: e.key,
                name: names[e.key] ?? '',
                strength: e.value / top.length,
                role: role[e.key] ?? 'cast',
              ),
        ]..sort((a, b) => b.strength.compareTo(a.strength));
        return out.take(6).toList();
      });

  /// Recomendaciones y "parecidas" de TMDB para un título.
  Future<List<Candidate>> related(MediaItem m) async {
    final out = <Candidate>[];
    for (final path in ['recommendations', 'similar']) {
      try {
        final data = await _get('/${m.mediaType}/${m.id}/$path', {'language': tmdbLanguage})
            as Map<String, dynamic>;
        out.addAll((data['results'] as List)
            .cast<Map<String, dynamic>>()
            .map((r) => Candidate.fromJson(r, m.mediaType)));
      } catch (_) {}
    }
    return out;
  }
}

extension TmdbTrending on Tmdb {
  /// Lo más visto de la semana (películas y series).
  Future<List<MediaItem>> trending() async {
    final data = await _get('/trending/all/week', {'language': tmdbLanguage}) as Map<String, dynamic>;
    return (data['results'] as List)
        .cast<Map<String, dynamic>>()
        .where((r) => r['media_type'] == 'movie' || r['media_type'] == 'tv')
        .where((r) => r['adult'] != true)
        .map(MediaItem.fromJson)
        .toList();
  }
}

final Map<String, Future<String>> _overviewCache = {};

extension TmdbOverview on Tmdb {
  /// Sinopsis breve. Si no la hay en español, se usa la inglesa.
  Future<String> overview(MediaItem m) => _cached(_overviewCache, '${m.mediaType}:${m.id}', () async {
        Future<String> fetch(String lang) async {
          final d = await _get('/${m.mediaType}/${m.id}', {'language': lang}) as Map<String, dynamic>;
          return ((d['overview'] ?? '') as String).trim();
        }

        var text = await fetch(tmdbLanguage);
        if (text.isEmpty && tmdbLanguage != 'en-US') text = await fetch('en-US');
        return text;
      });
}

/// Duración: en películas 'runtime'; en series, la de un episodio.
int? _runtimeOf(Map<String, dynamic> d) {
  final r = d['runtime'];
  if (r is int && r > 0) return r;
  final ep = d['episode_run_time'];
  if (ep is List && ep.isNotEmpty && ep.first is int && (ep.first as int) > 0) return ep.first as int;
  final last = d['last_episode_to_air'];
  if (last is Map && last['runtime'] is int && (last['runtime'] as int) > 0) return last['runtime'] as int;
  return null;
}

final Map<String, Future<int?>> _keywordIdCache = {};

extension TmdbKeywords on Tmdb {
  /// Id de una etiqueta de TMDB a partir de su nombre en inglés ("superhero", "time travel"…).
  Future<int?> keywordId(String name) => _cached(_keywordIdCache, name, () async {
        final d = await _get('/search/keyword', {'query': name}) as Map<String, dynamic>;
        final results = ((d['results'] as List?) ?? const []).cast<Map<String, dynamic>>();
        for (final r in results) {
          if ((r['name'] as String? ?? '').toLowerCase() == name.toLowerCase()) return r['id'] as int?;
        }
        return results.isEmpty ? null : results.first['id'] as int?;
      });
}
