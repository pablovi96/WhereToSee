import 'package:flutter_test/flutter_test.dart';
import 'package:wheretosee/recommender.dart';
import 'package:wheretosee/tmdb.dart';

Candidate _c(int id, List<int> genres, double vote, {int votes = 1000}) => Candidate(
      item: MediaItem(id: id, mediaType: 'movie', title: 'P$id', originalTitle: '', year: '', posterPath: null),
      genreIds: genres,
      vote: vote,
      votes: votes,
    );

void main() {
  tasteTests();
  const drama = 18, crime = 80, comedy = 35;

  test('primero las que tienen todos los géneros, luego por puntuación', () {
    final r = rankCandidates(
      [
        _c(1, [drama], 9.0),
        _c(2, [drama, crime], 8.0),
        _c(3, [crime, drama], 8.5),
        _c(4, [comedy], 9.9),
      ],
      requiredGenres: {drama, crime},
      minVotes: 300,
      exclude: (_) => false,
    );
    expect(r.map((x) => x.candidate.item.id), [3, 2, 1]); // la 4 no comparte ninguno
  });

  test('descarta las vistas y las de pocos votos', () {
    final r = rankCandidates(
      [_c(1, [drama], 9.5), _c(2, [drama], 9.9, votes: 3), _c(3, [drama], 7.0)],
      requiredGenres: {drama},
      minVotes: 300,
      exclude: (m) => m.id == 1,
    );
    expect(r.map((x) => x.candidate.item.id), [3]);
  });

  test('sin géneros pedidos (solo persona) ordena por puntuación', () {
    final r = rankCandidates(
      [_c(1, [comedy], 6.0), _c(2, [drama], 8.0)],
      requiredGenres: {},
      minVotes: 30,
      exclude: (_) => false,
    );
    expect(r.map((x) => x.candidate.item.id), [2, 1]);
  });
}

MovieMeta _meta({
  List<int> genres = const [],
  List<int> directors = const [],
  List<int> cast = const [],
  double vote = 7.5,
  int votes = 5000,
  List<int> keywords = const [],
  List<int> writers = const [],
}) =>
    MovieMeta(
      keywords: keywords,
      genres: genres,
      directors: directors,
      cast: cast,
      writers: writers,
      producers: const [],
      names: const {},
      vote: vote,
      votes: votes,
    );

void tasteTests() {
  const drama = 18, thriller = 53, comedy = 35;
  const villeneuve = 137427, nolan = 525, bay = 865;

  test('géneros: parecido de Jaccard', () {
    expect(genreSimilarity([drama, thriller], [drama, thriller]), 1.0);
    expect(genreSimilarity([drama], [drama, thriller]), 0.5);
    expect(genreSimilarity([comedy], [drama]), 0.0);
  });

  test('la nota ajustada castiga los pocos votos', () {
    expect(qualityScore(8.5, 20), lessThan(qualityScore(8.2, 20000)));
  });

  test('perfil: le gusta Villeneuve y no Michael Bay', () {
    final p = buildProfile([
      (_meta(genres: [drama, thriller], directors: [villeneuve]), 5.0),
      (_meta(genres: [thriller], directors: [villeneuve]), 4.5),
      (_meta(genres: [drama], directors: [nolan]), 4.0),
      (_meta(genres: [comedy], directors: [bay]), 1.5),
      (_meta(genres: [comedy], directors: [bay]), 2.0),
    ]);
    expect(p.directors[villeneuve]!, greaterThan(0.5));
    expect(p.directors[bay]!, lessThan(0));
    expect(p.genres[thriller]!, greaterThan(p.genres[comedy]!));

    final likes = tasteScore(p, _meta(genres: [thriller], directors: [villeneuve]));
    final dislikes = tasteScore(p, _meta(genres: [comedy], directors: [bay]));
    expect(likes, greaterThan(dislikes));
  });

  test('suavizado: una sola película no pesa como varias', () {
    final p = buildProfile([
      (_meta(directors: [nolan]), 5.0),
      (_meta(directors: [villeneuve]), 5.0),
      (_meta(directors: [villeneuve]), 5.0),
      (_meta(directors: [villeneuve]), 5.0),
      (_meta(directors: [bay]), 2.0),
    ]);
    expect(p.directors[villeneuve]!, greaterThan(p.directors[nolan]!));
  });

  test('una favorita pesa más que un 5 normal', () {
    final rated = [
      (_meta(directors: [nolan]), 5.0),
      (_meta(directors: [villeneuve]), 5.0),
      (_meta(directors: [bay]), 2.0),
      (_meta(directors: [bay]), 2.5),
      (_meta(directors: [bay]), 3.0),
    ];
    final p = buildProfile(rated, favorites: [false, true, false, false, false]);
    expect(p.directors[villeneuve]!, greaterThan(p.directors[nolan]!));
  });

  test('argumento: etiquetas en común', () {
    const heist = 10051, revenge = 9748, timeTravel = 4379, space = 3801;
    expect(plotSimilarity([heist, revenge], [heist, revenge]), 1.0);
    expect(plotSimilarity([heist, revenge, space], [heist, timeTravel]), greaterThan(0));
    expect(plotSimilarity([space], [heist]), 0.0);
  });

  test('aprende los temas que te gustan', () {
    const heist = 10051, romance = 9840;
    final p = buildProfile([
      (_meta(keywords: [heist]), 5.0),
      (_meta(keywords: [heist]), 4.5),
      (_meta(keywords: [heist]), 5.0),
      (_meta(keywords: [romance]), 1.5),
      (_meta(keywords: [romance]), 2.0),
    ]);
    final heistFilm = tasteScore(p, _meta(keywords: [heist]));
    final romanceFilm = tasteScore(p, _meta(keywords: [romance]));
    expect(heistFilm, greaterThan(romanceFilm));
  });

  test('guionistas: los que te gustan cuentan como el director', () {
    const sorkin = 2117, hack = 999;
    final p = buildProfile([
      (_meta(writers: [sorkin]), 5.0),
      (_meta(writers: [sorkin]), 4.5),
      (_meta(writers: [sorkin]), 5.0),
      (_meta(writers: [hack]), 1.5),
      (_meta(writers: [hack]), 2.0),
    ]);
    expect(p.writers[sorkin]!, greaterThan(0.5));
    expect(tasteScore(p, _meta(writers: [sorkin])), greaterThan(tasteScore(p, _meta(writers: [hack]))));
  });

  test('filtro de duración', () {
    expect(RuntimeFilter.any.fits(null), isTrue);
    expect(RuntimeFilter.upTo100.fits(95), isTrue);
    expect(RuntimeFilter.upTo100.fits(101), isFalse);
    expect(RuntimeFilter.upTo150.fits(150), isTrue);
    expect(RuntimeFilter.over150.fits(150), isFalse);
    expect(RuntimeFilter.over150.fits(175), isTrue);
    expect(RuntimeFilter.upTo120.fits(null), isFalse); // sin duración conocida no pasa
    expect(RuntimeFilter.upTo120.params, {'with_runtime.lte': '120'});
    expect(RuntimeFilter.over150.params, {'with_runtime.gte': '151'});
  });

  test('peso de la nota: por encima de tu media suma, por debajo resta', () {
    expect(ratingWeight(5, 3.5), greaterThan(0));
    expect(ratingWeight(2, 3.5), lessThan(0));
  });
}
