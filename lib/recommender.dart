import 'dart:math' as math;

import 'l10n.dart';
import 'library.dart';
import 'my_list.dart';
import 'tmdb.dart';

/// Temas: etiquetas de TMDB que funcionan como géneros más concretos.
/// [query] es el nombre de la etiqueta en TMDB (en inglés); su id se busca al usarla.
class RecTheme {
  const RecTheme(this.es, this.en, this.query);
  final String es;
  final String en;
  final String query;
  String get label => tr(es, en);
}

const List<RecTheme> recThemes = [
  RecTheme('Superhéroes', 'Superheroes', 'superhero'),
  RecTheme('Basada en hechos reales', 'Based on a true story', 'based on true story'),
  RecTheme('Biográfica', 'Biopic', 'biography'),
  RecTheme('Viajes en el tiempo', 'Time travel', 'time travel'),
  RecTheme('Distopía', 'Dystopia', 'dystopia'),
  RecTheme('Postapocalíptica', 'Post-apocalyptic', 'post-apocalyptic future'),
  RecTheme('Espacio', 'Space', 'space'),
  RecTheme('Cyberpunk', 'Cyberpunk', 'cyberpunk'),
  RecTheme('Atracos', 'Heists', 'heist'),
  RecTheme('Mafia', 'Mafia', 'mafia'),
  RecTheme('Espías', 'Spies', 'spy'),
  RecTheme('Asesinos en serie', 'Serial killers', 'serial killer'),
  RecTheme('Venganza', 'Revenge', 'revenge'),
  RecTheme('Juicios', 'Courtroom', 'courtroom'),
  RecTheme('Thriller psicológico', 'Psychological thriller', 'psychological thriller'),
  RecTheme('Zombis', 'Zombies', 'zombie'),
  RecTheme('Vampiros', 'Vampires', 'vampire'),
  RecTheme('Supervivencia', 'Survival', 'survival'),
  RecTheme('Artes marciales', 'Martial arts', 'martial arts'),
  RecTheme('Deportes', 'Sports', 'sports'),
  RecTheme('Adolescencia', 'Coming of age', 'coming of age'),
  RecTheme('Road movie', 'Road movie', 'road trip'),
  RecTheme('Navidad', 'Christmas', 'christmas'),
  RecTheme('Anime', 'Anime', 'anime'),
];

/// Filtro de duración (en series, la de un episodio).
enum RuntimeFilter { any, upTo100, upTo120, upTo150, over150 }

extension RuntimeFilterX on RuntimeFilter {
  int? get max => switch (this) {
        RuntimeFilter.upTo100 => 100,
        RuntimeFilter.upTo120 => 120,
        RuntimeFilter.upTo150 => 150,
        _ => null,
      };
  int? get min => this == RuntimeFilter.over150 ? 151 : null;

  String get label => switch (this) {
        RuntimeFilter.any => tr('Cualquiera', 'Any'),
        RuntimeFilter.upTo100 => tr('≤ 100 min', '≤ 100 min'),
        RuntimeFilter.upTo120 => tr('≤ 120 min', '≤ 120 min'),
        RuntimeFilter.upTo150 => tr('≤ 150 min', '≤ 150 min'),
        RuntimeFilter.over150 => tr('Más de 150 min', 'Over 150 min'),
      };

  /// ¿Cumple la duración? Si el filtro está activo y no se sabe la duración, no.
  bool fits(int? minutes) {
    if (this == RuntimeFilter.any) return true;
    if (minutes == null || minutes <= 0) return false;
    final hi = max, lo = min;
    return (hi == null || minutes <= hi) && (lo == null || minutes >= lo);
  }

  /// Parámetros para las búsquedas de TMDB.
  Map<String, String> get params => {
        if (max != null) 'with_runtime.lte': '$max',
        if (min != null) 'with_runtime.gte': '$min',
      };
}

/// Lo que el usuario pide en "Por criterios". Todo se puede combinar.
class RecQuery {
  RecQuery({
    required this.type,
    this.genres = const {},
    this.similars = const [],
    this.person,
    this.asDirector = false,
    this.onlyMine = false,
    this.keywords = const {},
    this.runtime = RuntimeFilter.any,
  });

  final String type; // 'movie' | 'tv'
  final Set<int> genres;

  /// Ids de las etiquetas de los temas elegidos (basta con que tenga uno).
  final Set<int> keywords;
  final RuntimeFilter runtime;

  bool get hasMetaFilters => keywords.isNotEmpty || runtime != RuntimeFilter.any;
  final List<MediaItem> similars; // 0, 1 o 2 títulos de referencia
  final Person? person;
  final bool asDirector;
  final bool onlyMine;

  bool get isEmpty => genres.isEmpty && similars.isEmpty && person == null && keywords.isEmpty;
}

class Recommendation {
  Recommendation(this.candidate, this.matchedGenres, {this.reasons = const [], this.score = 0});
  final Candidate candidate;

  /// Géneros pedidos (o de las películas de referencia) que tiene.
  final List<int> matchedGenres;

  /// Motivos legibles: "Del mismo director: …", "Porque te gustó «…»".
  final List<String> reasons;
  final double score;
}

class RecResult {
  RecResult(this.items, this.requiredGenres, {this.summary});
  final List<Recommendation> items;
  final Set<int> requiredGenres;

  /// Resumen del perfil (solo en "Según mis gustos").
  final String? summary;
}

const int minRatingsForTaste = 5;

// ---------------------------------------------------------------------------
// Piezas comunes
// ---------------------------------------------------------------------------

/// Nota de TMDB ajustada por número de votos (media bayesiana), llevada a 0..1.
/// Un 8,5 con 20 votos vale menos que un 8,2 con 20.000.
double qualityScore(double vote, int votes, {double prior = 6.5, int m = 300}) {
  final adjusted = (votes * vote + m * prior) / (votes + m);
  return ((adjusted - 5) / 4).clamp(0.0, 1.0).toDouble();
}

/// Parecido de géneros (Jaccard): géneros en común / géneros en total.
double genreSimilarity(Iterable<int> a, Iterable<int> b) {
  final sa = a.toSet(), sb = b.toSet();
  if (sa.isEmpty || sb.isEmpty) return 0;
  return sa.intersection(sb).length / sa.union(sb).length;
}

/// Parecido de argumento: etiquetas de TMDB en común (coseno), llevado a 0..1.
/// Dos películas casi nunca comparten muchas etiquetas, así que 3 de 10 ya es mucho.
double plotSimilarity(Iterable<int> a, Iterable<int> b) {
  final sa = a.toSet(), sb = b.toSet();
  if (sa.isEmpty || sb.isEmpty) return 0;
  final cosine = sa.intersection(sb).length / math.sqrt(sa.length * sb.length);
  return (cosine * 2).clamp(0.0, 1.0).toDouble();
}

/// Orden: primero las que tienen más géneros de los pedidos (todos > alguno),
/// y a igualdad, la de mejor puntuación.
List<Recommendation> rankCandidates(
  Iterable<Candidate> candidates, {
  required Set<int> requiredGenres,
  required int minVotes,
  required bool Function(MediaItem) exclude,
}) {
  final list = candidates
      .where((c) => c.votes >= minVotes && !exclude(c.item))
      .map((c) => Recommendation(c, c.genreIds.where(requiredGenres.contains).toList()))
      .where((r) => requiredGenres.isEmpty || r.matchedGenres.isNotEmpty)
      .toList()
    ..sort((a, b) {
      final m = b.matchedGenres.length.compareTo(a.matchedGenres.length);
      return m != 0 ? m : b.candidate.vote.compareTo(a.candidate.vote);
    });
  return list;
}

Future<List<Recommendation>> _keepOnMyPlatforms(
  List<Recommendation> ranked, {
  required String region,
  required Set<int> myProviders,
  required int limit,
}) async {
  final kept = <Recommendation>[];
  var checked = 0;
  for (final r in ranked) {
    if (kept.length >= limit || checked >= 40) break;
    checked++;
    try {
      final a = await Tmdb.instance.availability(r.candidate.item);
      if (includedIn(a, region).any((p) => myProviders.contains(p.id))) kept.add(r);
    } catch (_) {}
  }
  return kept;
}

/// Se queda con las que cumplen temas y duración (mirando sus datos completos).
Future<List<Recommendation>> _filterByMeta(
  List<Recommendation> list, {
  required Set<int> keywords,
  required RuntimeFilter runtime,
  int check = 40,
}) async {
  if (keywords.isEmpty && runtime == RuntimeFilter.any) return list;
  final head = list.take(check).toList();
  final metas = await Future.wait(head.map((r) => _safe(Tmdb.instance.meta(r.candidate.item))));
  return [
    for (var i = 0; i < head.length; i++)
      if (metas[i] != null &&
          runtime.fits(metas[i]!.runtime) &&
          (keywords.isEmpty || metas[i]!.keywords.any(keywords.contains)))
        head[i],
  ];
}

Future<T?> _safe<T>(Future<T> f) async {
  try {
    return await f;
  } catch (_) {
    return null;
  }
}

// ---------------------------------------------------------------------------
// 1) Por criterios
// ---------------------------------------------------------------------------

Future<RecResult> recommend(
  RecQuery q, {
  required bool Function(MediaItem) isWatched,
  required String region,
  required Set<int> myProviders,
  int limit = 10,
}) async {
  if (q.similars.isNotEmpty) {
    return _recommendSimilar(q, isWatched: isWatched, region: region, myProviders: myProviders, limit: limit);
  }

  final tmdb = Tmdb.instance;
  final required = <int>{...q.genres};
  final onlyMine = q.onlyMine && myProviders.isNotEmpty;
  final byKey = <String, Candidate>{};
  void addAll(Iterable<Candidate> cs) {
    for (final c in cs) {
      byKey.putIfAbsent(keyOf(c.item), () => c);
    }
  }

  final person = q.person;
  List<Recommendation> ranked;

  if (person != null) {
    addAll(await tmdb.personCredits(person, q.type, asDirector: q.asDirector));
    ranked = rankCandidates(byKey.values, requiredGenres: required, minVotes: 30, exclude: isWatched);
    if (ranked.isEmpty) {
      ranked = rankCandidates(byKey.values, requiredGenres: required, minVotes: 1, exclude: isWatched);
    }
    ranked = await _filterByMeta(ranked, keywords: q.keywords, runtime: q.runtime);
    if (onlyMine) {
      ranked = await _keepOnMyPlatforms(ranked, region: region, myProviders: myProviders, limit: limit);
    }
  } else {
    // Con temas hay menos títulos: bajamos un poco el mínimo de votos.
    final minVotes = q.keywords.isNotEmpty ? (q.type == 'tv' ? 50 : 100) : (q.type == 'tv' ? 150 : 300);
    Map<String, String> params(String withGenres, int page) => {
          'sort_by': 'vote_average.desc',
          'vote_count.gte': '$minVotes',
          'page': '$page',
          if (withGenres.isNotEmpty) 'with_genres': withGenres,
          if (q.keywords.isNotEmpty) 'with_keywords': q.keywords.join('|'),
          ...q.runtime.params,
          if (onlyMine) 'watch_region': region,
          if (onlyMine) 'with_watch_providers': myProviders.join('|'),
          if (onlyMine) 'with_watch_monetization_types': 'flatrate|free|ads',
        };
    for (var page = 1; page <= 3; page++) {
      addAll(await tmdb.discover(q.type, params(required.join(','), page)));
    }
    if (required.length > 1) {
      for (var page = 1; page <= 3; page++) {
        addAll(await tmdb.discover(q.type, params(required.join('|'), page)));
      }
    }
    ranked = rankCandidates(byKey.values, requiredGenres: required, minVotes: minVotes, exclude: isWatched);
  }

  return RecResult(ranked.take(limit).toList(), required);
}

/// Cómo se ha llegado a una candidata desde las películas de referencia.
class _Links {
  double director = 0; // 1 = mismo director; 0,6 = lo produjo o lo escribió
  double writer = 0; // 1 = mismo guionista; 0,6 = el guionista la dirigió o produjo
  final Set<int> actors = {};
  double collab = 0; // fuerza del colaborador (0..1)
  bool tmdb = false;
  final Set<int> seeds = {};
  final List<String> reasons = [];

  void reason(String r) {
    if (!reasons.contains(r)) reasons.add(r);
  }
}

/// Película(s) similar(es): mismos géneros, mismo director (también como
/// productor o guionista), actores en común y colaboradores habituales del director.
Future<RecResult> _recommendSimilar(
  RecQuery q, {
  required bool Function(MediaItem) isWatched,
  required String region,
  required Set<int> myProviders,
  required int limit,
}) async {
  final tmdb = Tmdb.instance;
  final type = q.type;
  final seeds = q.similars.take(2).toList();
  final seedKeys = seeds.map(keyOf).toSet();
  final seedMetas = await Future.wait(seeds.map(tmdb.meta));
  final onlyMine = q.onlyMine && myProviders.isNotEmpty;

  final pool = <String, Candidate>{};
  final links = <String, _Links>{};
  void link(Candidate c, int seed, void Function(_Links l) f) {
    final k = keyOf(c.item);
    pool.putIfAbsent(k, () => c);
    final l = links.putIfAbsent(k, () => _Links());
    l.seeds.add(seed);
    f(l);
  }

  final jobs = <Future<void>>[];
  for (var i = 0; i < seeds.length; i++) {
    final seed = seeds[i];
    final m = seedMetas[i];

    // Las "parecidas" de TMDB.
    jobs.add(_safe(tmdb.related(seed)).then((cs) {
      for (final c in cs ?? const <Candidate>[]) {
        link(c, i, (l) => l.tmdb = true);
      }
    }));

    for (final d in m.directors.take(2)) {
      final dName = m.names[d] ?? '';
      // Obra del director: dirigida (1) o producida/escrita por él (0,6).
      jobs.add(_safe(tmdb.personWork(d, type)).then((work) {
        for (final w in work ?? const <WorkCredit>[]) {
          final v = w.roles.contains('director')
              ? 1.0
              : (w.roles.contains('producer') || w.roles.contains('writer'))
                  ? 0.6
                  : 0.0;
          if (v == 0) continue;
          link(w.candidate, i, (l) {
            l.director = math.max(l.director, v);
            l.reason(v == 1
                ? tr('Del mismo director: $dName', 'Same director: $dName')
                : tr('Producida o escrita por $dName', 'Produced or written by $dName'));
          });
        }
      }));

      // Colaboradores habituales del director y lo que han hecho.
      jobs.add(_safe(tmdb.collaborators(d, type)).then((collabs) async {
        final top = (collabs ?? const <Collaborator>[]).take(3).toList();
        final works = await Future.wait(top.map((c) => _safe(tmdb.personWork(c.id, type))));
        for (var k = 0; k < top.length; k++) {
          final col = top[k];
          for (final w in works[k] ?? const <WorkCredit>[]) {
            final fits = col.role == 'cast'
                ? w.roles.contains('cast')
                : w.roles.any((r) => r != 'cast');
            if (!fits) continue;
            link(w.candidate, i, (l) {
              l.collab = math.max(l.collab, col.strength);
              l.reason(tr('${col.name}, habitual de $dName', '${col.name}, a regular of $dName'));
            });
          }
        }
      }));
    }

    // Guionistas: lo que han escrito (1) o dirigido/producido (0,6).
    for (final w in m.writers.take(2)) {
      final wName = m.names[w] ?? '';
      jobs.add(_safe(tmdb.personWork(w, type)).then((work) {
        for (final x in work ?? const <WorkCredit>[]) {
          final v = x.roles.contains('writer')
              ? 1.0
              : (x.roles.contains('director') || x.roles.contains('producer'))
                  ? 0.6
                  : 0.0;
          if (v == 0) continue;
          link(x.candidate, i, (l) {
            l.writer = math.max(l.writer, v);
            l.reason(v == 1
                ? tr('Mismo guionista: $wName', 'Same screenwriter: $wName')
                : tr('Dirigida o producida por $wName (guionista)', 'Directed or produced by $wName (screenwriter)'));
          });
        }
      }));
    }

    // Actores principales.
    for (final a in m.cast.take(3)) {
      final aName = m.names[a] ?? '';
      jobs.add(_safe(tmdb.personWork(a, type)).then((work) {
        for (final w in work ?? const <WorkCredit>[]) {
          if (!w.roles.contains('cast')) continue;
          link(w.candidate, i, (l) {
            l.actors.add(a);
            l.reason(tr('Con $aName', 'With $aName'));
          });
        }
      }));
    }

    // Lo mejor valorado de sus géneros.
    if (m.genres.isNotEmpty) {
      for (var page = 1; page <= 2; page++) {
        jobs.add(_safe(tmdb.discover(type, {
          'sort_by': 'vote_average.desc',
          'vote_count.gte': type == 'tv' ? '150' : '300',
          'with_genres': m.genres.join('|'),
          'page': '$page',
          if (q.keywords.isNotEmpty) 'with_keywords': q.keywords.join('|'),
          ...q.runtime.params,
          if (onlyMine) 'watch_region': region,
          if (onlyMine) 'with_watch_providers': myProviders.join('|'),
          if (onlyMine) 'with_watch_monetization_types': 'flatrate|free|ads',
        })).then((cs) {
          for (final c in cs ?? const <Candidate>[]) {
            link(c, i, (_) {});
          }
        }));
      }
    }
  }
  await Future.wait(jobs);

  // Si además se ha elegido una persona, solo su obra.
  Set<String>? personKeys;
  final person = q.person;
  if (person != null) {
    final work = await tmdb.personWork(person.id, type);
    personKeys = work
        .where((w) => q.asDirector ? w.roles.any((r) => r != 'cast') : w.roles.contains('cast'))
        .map((w) => keyOf(w.candidate.item))
        .toSet();
  }

  final seedGenreSets = seedMetas.map((m) => m.genres.toSet()).toList();
  final allSeedGenres = seedGenreSets.expand((s) => s).toSet();
  final seedDirectors = seedMetas.expand((m) => m.directors).toSet();
  final seedCast = seedMetas.expand((m) => m.cast).toSet();
  final seedWriters = seedMetas.expand((m) => m.writers).toSet();
  double avgOverSeeds(double Function(int i) f) {
    var sum = 0.0;
    for (var i = 0; i < seedMetas.length; i++) {
      sum += f(i);
    }
    return sum / seedMetas.length;
  }

  // Criba rápida con lo que ya sabemos de cada candidata (sin argumento todavía).
  final rough = <(String, Candidate, double)>[];
  pool.forEach((k, c) {
    if (seedKeys.contains(k) || isWatched(c.item) || c.votes < 50) return;
    if (personKeys != null && !personKeys.contains(k)) return;
    if (q.genres.isNotEmpty && !c.genreIds.any(q.genres.contains)) return;
    final l = links[k]!;
    final genre = avgOverSeeds((i) => genreSimilarity(c.genreIds, seedGenreSets[i]));
    final score = 0.30 * genre +
        0.25 * l.director +
        0.20 * l.writer +
        0.05 * math.min(1.0, l.actors.length / 2) +
        0.15 * l.collab +
        0.15 * qualityScore(c.vote, c.votes) +
        (l.tmdb ? 0.10 : 0); // las "parecidas" de TMDB suelen compartir argumento
    rough.add((k, c, score));
  });
  rough.sort((a, b) => b.$3.compareTo(a.$3));

  // Análisis completo de las 30 mejores: argumento (etiquetas), director, actores reales.
  // Con temas o duración hay que descartar más, así que analizamos más candidatas.
  final shortlist = rough.take(q.hasMetaFilters ? 60 : 30).toList();
  final metas = await Future.wait(shortlist.map((e) => _safe(tmdb.meta(e.$2.item))));
  final scored = <Recommendation>[];
  for (var j = 0; j < shortlist.length; j++) {
    final (k, c, roughScore) = shortlist[j];
    final l = links[k]!;
    final m = metas[j];
    if (q.hasMetaFilters &&
        (m == null || !q.runtime.fits(m.runtime) || (q.keywords.isNotEmpty && !m.keywords.any(q.keywords.contains)))) {
      continue;
    }
    double score;
    final reasons = <String>[];
    if (m == null) {
      score = roughScore * 0.9; // sin datos completos, algo de castigo
    } else {
      final genre = avgOverSeeds((i) => genreSimilarity(m.genres, seedGenreSets[i]));
      final plot = avgOverSeeds((i) => plotSimilarity(m.keywords, seedMetas[i].keywords));
      final dir = m.directors.any(seedDirectors.contains)
          ? 1.0
          : [...m.producers, ...m.writers].any(seedDirectors.contains)
              ? 0.6
              : l.director;
      final writer = m.writers.any(seedWriters.contains)
          ? 1.0
          : [...m.directors, ...m.producers].any(seedWriters.contains)
              ? 0.6
              : l.writer;
      final sharedCast = m.cast.where(seedCast.contains).length;
      final cast = math.min(1.0, math.max(sharedCast, l.actors.length) / 2);
      score = 0.25 * genre +
          0.20 * plot +
          0.20 * dir +
          0.20 * writer +
          0.05 * cast +
          0.15 * l.collab +
          0.15 * qualityScore(m.vote, m.votes);

      // Temas en común (las etiquetas compartidas con la película de referencia).
      final seedKw = seedMetas.expand((x) => x.keywords).toSet();
      final shared = m.keywords.where(seedKw.contains).map((id) => m.keywordNames[id]).whereType<String>().toList();
      if (plot >= 0.25 && shared.isNotEmpty) {
        reasons.add(tr('Temas en común: ${shared.take(3).join(', ')}', 'Shared themes: ${shared.take(3).join(', ')}'));
      }
    }
    // Con dos películas de referencia, premia las que conectan con las dos.
    if (seeds.length == 2 && l.seeds.length == 2) score *= 1.2;
    for (final r in l.reasons) {
      if (reasons.length >= 3) break;
      if (!reasons.contains(r)) reasons.add(r);
    }
    scored.add(Recommendation(
      c,
      (m?.genres ?? c.genreIds).where((g) => allSeedGenres.contains(g) || q.genres.contains(g)).toList(),
      reasons: reasons,
      score: score,
    ));
  }
  scored.sort((a, b) => b.score.compareTo(a.score));

  var ranked = scored;
  if (onlyMine) {
    ranked = await _keepOnMyPlatforms(ranked, region: region, myProviders: myProviders, limit: limit);
  }
  return RecResult(ranked.take(limit).toList(), q.genres);
}

// ---------------------------------------------------------------------------
// 2) Según mis gustos
// ---------------------------------------------------------------------------

/// Afinidad del usuario con géneros, directores, actores y equipo (guion/producción),
/// de −1 (no le gusta) a 1 (le encanta).
class TasteProfile {
  TasteProfile({
    required this.genres,
    required this.directors,
    required this.cast,
    required this.crew,
    required this.names,
    this.writers = const {},
    this.keywords = const {},
    this.keywordNames = const {},
  });

  final Map<int, double> genres;

  /// Afinidad con guionistas.
  final Map<int, double> writers;

  /// Afinidad con temas del argumento (etiquetas de TMDB).
  final Map<int, double> keywords;
  final Map<int, String> keywordNames;
  final Map<int, double> directors;
  final Map<int, double> cast;
  final Map<int, double> crew;
  final Map<int, String> names;

  List<int> top(Map<int, double> m, int n, {double min = 0.15}) {
    final e = m.entries.where((x) => x.value >= min).toList()..sort((a, b) => b.value.compareTo(a.value));
    return e.take(n).map((x) => x.key).toList();
  }

  /// Media de afinidad de los elementos conocidos (0 si ninguno lo es).
  static double avgKnown(Map<int, double> m, Iterable<int> ids) {
    var sum = 0.0, n = 0;
    for (final id in ids) {
      final v = m[id];
      if (v != null) {
        sum += v;
        n++;
      }
    }
    return n == 0 ? 0 : sum / n;
  }
}

/// Peso de una nota: cuánto se aparta de tu media (lo relativo) y del 3 (lo absoluto).
/// Un 5 cuando sueles poner 3,5 pesa mucho; un 2 resta.
double ratingWeight(double rating, double mean) =>
    0.7 * (rating - mean) / 2 + 0.3 * (rating - 3) / 2;

/// Peso extra de una favorita: siempre clara y positiva, y un 50 % más que su nota.
const double favoriteBoost = 1.5;

/// Construye el perfil. El suavizado (k) evita que una sola película
/// convierta a su director en tu favorito absoluto.
/// [favorites] marca, en el mismo orden que [rated], cuáles son favoritas.
TasteProfile buildProfile(List<(MovieMeta, double)> rated, {double k = 1.5, List<bool>? favorites}) {
  final mean = rated.isEmpty ? 3.0 : rated.map((r) => r.$2).reduce((a, b) => a + b) / rated.length;
  final sums = List.generate(6, (_) => <int, double>{});
  final counts = List.generate(6, (_) => <int, int>{});
  final names = <int, String>{};
  final kwNames = <int, String>{};

  void acc(int kind, Iterable<int> ids, double w) {
    for (final id in ids.toSet()) {
      sums[kind][id] = (sums[kind][id] ?? 0) + w;
      counts[kind][id] = (counts[kind][id] ?? 0) + 1;
    }
  }

  for (var i = 0; i < rated.length; i++) {
    final (m, r) = rated[i];
    final fav = favorites != null && i < favorites.length && favorites[i];
    final w = fav ? math.max(ratingWeight(r, mean), 0.5) * favoriteBoost : ratingWeight(r, mean);
    acc(0, m.genres, w);
    acc(1, m.directors, w);
    acc(2, m.cast.take(4), w);
    acc(3, m.producers, w);
    acc(4, m.keywords, w);
    acc(5, m.writers, w);
    names.addAll(m.names);
    kwNames.addAll(m.keywordNames);
  }

  Map<int, double> finish(int kind) {
    final raw = {for (final e in sums[kind].entries) e.key: e.value / (counts[kind][e.key]! + k)};
    final maxAbs = raw.values.fold<double>(0, (a, b) => math.max(a, b.abs()));
    if (maxAbs == 0) return raw;
    return raw.map((key, v) => MapEntry(key, v / maxAbs));
  }

  return TasteProfile(
    genres: finish(0),
    directors: finish(1),
    cast: finish(2),
    crew: finish(3),
    names: names,
    keywords: finish(4),
    keywordNames: kwNames,
    writers: finish(5),
  );
}

/// Nota final de una candidata con sus créditos completos.
double tasteScore(TasteProfile p, MovieMeta m, {double collabBoost = 0}) {
  final dir = TasteProfile.avgKnown(p.directors, m.directors);
  final genre = TasteProfile.avgKnown(p.genres, m.genres);
  final castVals = m.cast.take(4).map((id) => p.cast[id]).whereType<double>();
  final cast = castVals.isEmpty ? 0.0 : (castVals.reduce((a, b) => a + b) / 2).clamp(-1.0, 1.0);
  final crew = math.max(TasteProfile.avgKnown(p.crew, m.producers), collabBoost);
  final writer = TasteProfile.avgKnown(p.writers, m.writers);
  // Temas: media de los que conoces, rebajada si conoces pocos (para que uno solo no mande).
  final knownKw = m.keywords.where(p.keywords.containsKey).length;
  final plot = TasteProfile.avgKnown(p.keywords, m.keywords) * (knownKw / (knownKw + 2));
  return 0.25 * genre +
      0.20 * plot +
      0.20 * dir +
      0.20 * writer +
      0.05 * cast +
      0.15 * crew +
      0.15 * qualityScore(m.vote, m.votes);
}

Future<RecResult> recommendForMe({
  required String type,
  required bool onlyMine,
  bool includePending = false,
  RuntimeFilter runtime = RuntimeFilter.any,
  required String region,
  required Set<int> myProviders,
  int limit = 10,
}) async {
  final tmdb = Tmdb.instance;
  final lib = Library.instance;
  final ratedItems = lib.ratedItems;
  if (ratedItems.length < minRatingsForTaste) {
    throw TmdbException(tr(
      'Puntúa al menos $minRatingsForTaste películas o series para usar este recomendador.',
      'Rate at least $minRatingsForTaste movies or series to use this recommender.',
    ));
  }

  // 1) Créditos de lo que has puntuado (guardados en el móvil tras la primera vez).
  final rated = <(SavedItem, MovieMeta, double)>[];
  await Future.wait(ratedItems.map((e) async {
    final (item, r) = e;
    final cached = lib.metaOf(item.key);
    MovieMeta? m;
    if (cached != null && MovieMeta.isCurrent(cached)) {
      m = MovieMeta.fromJson(cached);
    } else {
      m = await _safe(tmdb.meta(item.toMediaItem()));
      if (m != null) await lib.putMeta(item.key, m.toJson());
    }
    if (m != null) rated.add((item, m, r));
  }));
  final profile = buildProfile(
    [for (final (_, m, r) in rated) (m, r)],
    favorites: [for (final (item, _, _) in rated) lib.isFavoriteKey(item.key)],
  );

  // 2) Candidatas.
  final pool = <String, Candidate>{};
  final collabBoost = <String, double>{};
  void add(Iterable<Candidate> cs) {
    for (final c in cs) {
      pool.putIfAbsent(keyOf(c.item), () => c);
    }
  }

  final onlyMineOk = onlyMine && myProviders.isNotEmpty;
  final topDirectors = profile.top(profile.directors, 3);
  final topActors = profile.top(profile.cast, 3);
  final topWriters = profile.top(profile.writers, 2);
  final topGenres = profile.top(profile.genres, 3);
  final favourites = rated.where((r) => r.$1.mediaType == type && r.$3 >= 4).toList()
    ..sort((a, b) => b.$3.compareTo(a.$3));

  final jobs = <Future<void>>[
    for (final d in topDirectors)
      _safe(tmdb.personWork(d, type)).then((w) => add((w ?? const <WorkCredit>[])
          .where((x) => x.roles.any((r) => r != 'cast'))
          .map((x) => x.candidate))),
    for (final w in topWriters)
      _safe(tmdb.personWork(w, type)).then((x) => add((x ?? const <WorkCredit>[])
          .where((c) => c.roles.contains('writer') || c.roles.contains('director'))
          .map((c) => c.candidate))),
    for (final a in topActors)
      _safe(tmdb.personWork(a, type)).then((w) =>
          add((w ?? const <WorkCredit>[]).where((x) => x.roles.contains('cast')).map((x) => x.candidate))),
    for (final f in favourites.take(3)) _safe(tmdb.related(f.$1.toMediaItem())).then((cs) => add(cs ?? const [])),
    if (topGenres.isNotEmpty)
      for (var page = 1; page <= 2; page++)
        _safe(tmdb.discover(type, {
          'sort_by': 'vote_average.desc',
          'vote_count.gte': type == 'tv' ? '150' : '300',
          'with_genres': topGenres.join('|'),
          'page': '$page',
          ...runtime.params,
          if (onlyMineOk) 'watch_region': region,
          if (onlyMineOk) 'with_watch_providers': myProviders.join('|'),
          if (onlyMineOk) 'with_watch_monetization_types': 'flatrate|free|ads',
        })).then((cs) => add(cs ?? const [])),
    // Colaboradores habituales de tu director favorito.
    if (topDirectors.isNotEmpty)
      _safe(tmdb.collaborators(topDirectors.first, type)).then((cols) async {
        for (final col in (cols ?? const <Collaborator>[]).take(3)) {
          final w = await _safe(tmdb.personWork(col.id, type));
          for (final x in w ?? const <WorkCredit>[]) {
            final fits = col.role == 'cast' ? x.roles.contains('cast') : x.roles.any((r) => r != 'cast');
            if (!fits) continue;
            final k = keyOf(x.candidate.item);
            pool.putIfAbsent(k, () => x.candidate);
            collabBoost[k] = math.max(collabBoost[k] ?? 0, col.strength * profile.directors[topDirectors.first]!);
          }
        }
      }),
  ];
  await Future.wait(jobs);

  // 3) Primera criba rápida (solo con géneros y nota), luego análisis completo de las 30 mejores.
  final ratedKeys = ratedItems.map((e) => e.$1.key).toSet();
  final candidates = pool.entries
      .where((e) =>
          !ratedKeys.contains(e.key) && !lib.shouldSkip(e.value.item, includePending: includePending) && e.value.votes >= 50)
      .map((e) => e.value)
      .toList()
    ..sort((a, b) {
      double rough(Candidate c) =>
          0.5 * TasteProfile.avgKnown(profile.genres, c.genreIds) +
          0.3 * qualityScore(c.vote, c.votes) +
          0.2 * (collabBoost[keyOf(c.item)] ?? 0);
      return rough(b).compareTo(rough(a));
    });

  final shortlist = candidates.take(runtime == RuntimeFilter.any ? 30 : 60).toList();
  final metas = await Future.wait(shortlist.map((c) => _safe(tmdb.meta(c.item))));
  final scored = <(Recommendation, int?)>[];
  for (var i = 0; i < shortlist.length; i++) {
    final m = metas[i];
    if (m == null || !runtime.fits(m.runtime)) continue;
    final c = shortlist[i];
    final s = tasteScore(profile, m, collabBoost: collabBoost[keyOf(c.item)] ?? 0);
    scored.add((
      Recommendation(
        c,
        c.genreIds.where((g) => (profile.genres[g] ?? 0) > 0.15).toList(),
        reasons: _tasteReasons(profile, m, rated, lib.isFavoriteKey),
        score: s,
      ),
      m.directors.isEmpty ? null : m.directors.first,
    ));
  }
  scored.sort((a, b) => b.$1.score.compareTo(a.$1.score));

  // 4) Variedad: como mucho 2 del mismo director.
  final perDirector = <int, int>{};
  var ranked = <Recommendation>[];
  for (final (r, d) in scored) {
    if (d != null) {
      final n = perDirector[d] ?? 0;
      if (n >= 2) continue;
      perDirector[d] = n + 1;
    }
    ranked.add(r);
  }
  if (onlyMineOk) {
    ranked = await _keepOnMyPlatforms(ranked, region: region, myProviders: myProviders, limit: limit);
  }

  final favNames = [
    ...topDirectors.take(2).map((d) => profile.names[d]),
    ...topActors.take(2).map((a) => profile.names[a]),
  ].whereType<String>().where((s) => s.isNotEmpty).toList();
  return RecResult(
    ranked.take(limit).toList(),
    const {},
    summary: favNames.isEmpty ? null : tr('Tus favoritos: ${favNames.join(', ')}', 'Your favourites: ${favNames.join(', ')}'),
  );
}

/// "Porque te gustó «X»" (mismo director), "Con A, como en «X»" (actor), o géneros.
List<String> _tasteReasons(
  TasteProfile p,
  MovieMeta m,
  List<(SavedItem, MovieMeta, double)> rated,
  bool Function(String key) isFavorite,
) {
  // Primero las favoritas, luego por nota.
  double rank((SavedItem, MovieMeta, double) r) => r.$3 + (isFavorite(r.$1.key) ? 1 : 0);
  final liked = rated.where((r) => r.$3 >= 3.5 || isFavorite(r.$1.key)).toList()
    ..sort((a, b) => rank(b).compareTo(rank(a)));
  for (final (item, rm, _) in liked) {
    final d = m.directors.where(rm.directors.contains);
    if (d.isNotEmpty) {
      final fav = isFavorite(item.key);
      final who = m.names[d.first] ?? '';
      return [
        fav
            ? tr('Porque te encantó «${item.title}» ($who)', 'Because you loved “${item.title}” ($who)')
            : tr('Porque te gustó «${item.title}» ($who)', 'Because you liked “${item.title}” ($who)'),
      ];
    }
  }
  for (final (item, rm, _) in liked) {
    final w = m.writers.where(rm.writers.contains);
    if (w.isNotEmpty) {
      final who = m.names[w.first] ?? '';
      return [tr('Del guionista de «${item.title}» ($who)', 'From the writer of “${item.title}” ($who)')];
    }
  }
  for (final (item, rm, _) in liked) {
    final a = m.cast.take(4).where(rm.cast.take(4).contains);
    if (a.isNotEmpty) {
      return [tr('Con ${m.names[a.first] ?? ''}, como en «${item.title}»', 'With ${m.names[a.first] ?? ''}, as in “${item.title}”')];
    }
  }
  final themes = m.keywords
      .where((id) => (p.keywords[id] ?? 0) > 0.3)
      .map((id) => m.keywordNames[id] ?? p.keywordNames[id])
      .whereType<String>()
      .take(3)
      .toList();
  if (themes.isNotEmpty) {
    return [tr('Temas que te gustan: ${themes.join(', ')}', 'Themes you like: ${themes.join(', ')}')];
  }
  final g = m.genres.where((id) => (p.genres[id] ?? 0) > 0.3);
  return g.isEmpty ? const [] : [tr('Encaja con tus géneros favoritos', 'Matches your favourite genres')];
}
