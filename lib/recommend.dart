import 'package:flutter/material.dart';

import 'l10n.dart';
import 'library.dart';
import 'main.dart';
import 'my_list.dart';
import 'recommender.dart';
import 'stars.dart';
import 'tmdb.dart';

class RecommendScreen extends StatefulWidget {
  const RecommendScreen({super.key});

  @override
  State<RecommendScreen> createState() => _RecommendScreenState();
}

class _RecommendScreenState extends State<RecommendScreen> {
  final Map<String, Future<Map<int, String>>> _genreCache = {};

  String _type = 'movie';
  final Set<int> _genres = {};
  final List<MediaItem> _similars = [];
  bool _taste = false; // false: por criterios; true: según mis gustos
  Person? _person;
  bool _asDirector = false;
  bool _onlyMine = false;
  bool _includePending = false;
  final Set<String> _themes = {}; // temas elegidos (nombre de la etiqueta en TMDB)
  final Map<String, int> _themeIds = {};
  RuntimeFilter _runtime = RuntimeFilter.any;

  bool _loading = false;
  String? _error;
  RecResult? _result;
  final Set<String> _dismissed = {};
  int _requestId = 0;

  Future<Map<int, String>> _genresFor(String type) =>
      _genreCache.putIfAbsent(type, () {
        final f = Tmdb.instance.genres(type);
        f.catchError((Object _) {
          _genreCache.remove(type);
          return <int, String>{};
        });
        return f;
      });

  RecQuery get _query => RecQuery(
        type: _type,
        genres: {..._genres},
        similars: [..._similars],
        keywords: {for (final t in _themes) if (_themeIds[t] != null) _themeIds[t]!},
        runtime: _runtime,
        person: _person,
        asDirector: _asDirector,
        onlyMine: _onlyMine,
      );

  void _setType(String t) {
    if (t == _type) return;
    setState(() {
      _type = t;
      _genres.clear(); // los géneros de películas y series son distintos
      _similars.clear();
      _result = null;
      _error = null;
    });
  }

  @override
  void initState() {
    super.initState();
    Library.instance.addListener(_onLibraryChanged);
  }

  @override
  void dispose() {
    Library.instance.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  bool get _canRun => _taste ? Library.instance.ratedCount >= minRatingsForTaste : !_query.isEmpty;

  /// Busca en TMDB el id de un tema al elegirlo.
  Future<void> _toggleTheme(RecTheme t, bool on) async {
    setState(() => on ? _themes.add(t.query) : _themes.remove(t.query));
    if (!on || _themeIds.containsKey(t.query)) return;
    try {
      final id = await Tmdb.instance.keywordId(t.query);
      if (!mounted) return;
      setState(() {
        if (id != null) {
          _themeIds[t.query] = id;
        } else {
          _themes.remove(t.query);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _themes.remove(t.query));
    }
  }

  Future<void> _run() async {
    // Espera a que estén localizados los temas elegidos.
    final missing = _themes.where((t) => !_themeIds.containsKey(t)).toList();
    for (final t in missing) {
      try {
        final id = await Tmdb.instance.keywordId(t);
        if (id != null) _themeIds[t] = id;
      } catch (_) {}
    }
    final q = _query;
    if (!_canRun) return;
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
      _dismissed.clear();
    });
    try {
      final lib = Library.instance;
      final r = _taste
          ? await recommendForMe(
              type: _type,
              onlyMine: _onlyMine,
              includePending: _includePending,
              runtime: _runtime,
              region: AppState.instance.home.value,
              myProviders: lib.myProviders,
            )
          : await recommend(
              q,
              isWatched: (m) => lib.shouldSkip(m, includePending: _includePending),
              region: AppState.instance.home.value,
              myProviders: lib.myProviders,
            );
      if (!mounted || id != _requestId) return;
      setState(() => _result = r);
    } on TmdbException catch (e) {
      if (mounted && id == _requestId) setState(() => _error = e.message);
    } finally {
      if (mounted && id == _requestId) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final hasProviders = Library.instance.myProviders.isNotEmpty;
    final isTv = _type == 'tv';

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Recomiéndame', 'Recommend me')),
        actions: const [HomeCountryButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Center(
            child: SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(tr('Por criterios', 'By criteria')), icon: const Icon(Icons.tune)),
                ButtonSegment(value: true, label: Text(tr('Según mis gustos', 'For me')), icon: const Icon(Icons.favorite_border)),
              ],
              selected: {_taste},
              onSelectionChanged: (s) => setState(() {
                _taste = s.first;
                _result = null;
                _error = null;
              }),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'movie', label: Text(tr('Película', 'Movie')), icon: Icon(Icons.movie_outlined)),
                ButtonSegment(value: 'tv', label: Text(tr('Serie', 'Series')), icon: Icon(Icons.tv)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => _setType(s.first),
            ),
          ),
          const SizedBox(height: 18),

          if (!_taste) ...[
          // --- Géneros
          _SectionTitle(tr('Géneros', 'Genres'), trailing: _genres.isEmpty ? null : tr('Uno o varios', 'One or more')),
          FutureBuilder<Map<int, String>>(
            future: _genresFor(_type),
            builder: (context, snap) {
              final g = snap.data;
              if (g == null) {
                return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
              }
              final entries = g.entries.toList()..sort((a, b) => sortKey(a.value).compareTo(sortKey(b.value)));
              return Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in entries)
                    FilterChip(
                      label: Text(e.value),
                      selected: _genres.contains(e.key),
                      onSelected: (v) => setState(() => v ? _genres.add(e.key) : _genres.remove(e.key)),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),

          // --- Temas (géneros más concretos)
          _SectionTitle(tr('Temas', 'Themes'), trailing: tr('Basta con uno', 'Any of them')),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in recThemes)
                FilterChip(
                  label: Text(t.label),
                  selected: _themes.contains(t.query),
                  onSelected: (v) => _toggleTheme(t, v),
                ),
            ],
          ),
          const SizedBox(height: 18),

          // --- Similar a
          _SectionTitle(
            isTv ? tr('Serie similar a', 'Series similar to') : tr('Película similar a', 'Movie similar to'),
            trailing: tr('Hasta 2', 'Up to 2'),
          ),
          for (final s in _similars)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: InputChip(
                  avatar: const Icon(Icons.movie_filter_outlined, size: 18),
                  label: Text('${s.title}${s.year.isEmpty ? '' : ' (${s.year})'}'),
                  onDeleted: () => setState(() => _similars.remove(s)),
                ),
              ),
            ),
          if (_similars.length < 2)
            SearchPicker<MediaItem>(
              key: ValueKey('similar-$_type-${_similars.length}'),
              hint: _similars.isNotEmpty
                  ? tr('Añade otra (opcional)', 'Add another (optional)')
                  : isTv
                      ? tr('Busca una serie', 'Search for a series')
                      : tr('Busca una película', 'Search for a movie'),
              search: (q) => Tmdb.instance.searchTitles(q, _type),
              title: (m) => m.title,
              subtitle: (m) => m.year.isEmpty ? '' : m.year,
              imagePath: (m) => m.posterPath,
              onPicked: (m) => setState(() {
                if (!_similars.any((x) => keyOf(x) == keyOf(m))) _similars.add(m);
              }),
            ),
          const SizedBox(height: 18),

          // --- Actor o director
          _SectionTitle(tr('Actor o director', 'Actor or director')),
          if (_person != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: InputChip(
                avatar: const Icon(Icons.person_outline, size: 18),
                label: Text(_person!.name),
                onDeleted: () => setState(() => _person = null),
              ),
            ),
            const SizedBox(height: 6),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(tr('Como actor/actriz', 'As actor'))),
                ButtonSegment(value: true, label: Text(isTv ? tr('Como director/creador', 'As director/creator') : tr('Como director/a', 'As director'))),
              ],
              selected: {_asDirector},
              onSelectionChanged: (s) => setState(() => _asDirector = s.first),
            ),
          ] else
            SearchPicker<Person>(
              hint: tr('Busca un actor, actriz o director', 'Search for an actor or director'),
              search: Tmdb.instance.searchPeople,
              title: (p) => p.name,
              subtitle: (p) => p.isDirector ? tr('Director/a', 'Director') : (p.department == 'Acting' ? tr('Actor/actriz', 'Actor') : p.department),
              imagePath: (p) => p.profilePath,
              onPicked: (p) => setState(() {
                _person = p;
                _asDirector = p.isDirector;
              }),
            ),
          ] else
            _TasteInfo(),
          const SizedBox(height: 12),

          // --- Duración (en los dos modos)
          const SizedBox(height: 6),
          _SectionTitle(isTv ? tr('Duración del episodio', 'Episode length') : tr('Duración', 'Length')),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in RuntimeFilter.values)
                ChoiceChip(
                  label: Text(f.label),
                  selected: _runtime == f,
                  onSelected: (_) => setState(() => _runtime = f),
                ),
            ],
          ),
          const SizedBox(height: 8),

          // --- Solo en mis plataformas
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _onlyMine && hasProviders,
            onChanged: hasProviders ? (v) => setState(() => _onlyMine = v) : null,
            title: Text(tr('Solo en mis plataformas', 'Only on my platforms')),
            subtitle: Text(
              hasProviders
                  ? tr('Lo que puedes ver ya en ${AppState.instance.countryName(AppState.instance.home.value)}', 'What you can watch now in ${AppState.instance.countryName(AppState.instance.home.value)}')
                  : tr('Primero marca tus plataformas en Mis pelis', 'First mark your platforms in My movies'),
              style: TextStyle(color: muted),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _includePending,
            onChanged: (v) => setState(() => _includePending = v),
            title: Text(tr('Incluir mis pendientes', 'Include my watchlist')),
            subtitle: Text(
              tr('Si está apagado, no te recomienda lo que ya tienes apuntado', 'When off, titles on your watchlist are not recommended'),
              style: TextStyle(color: muted),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: !_canRun || _loading ? null : _run,
            icon: Icon(_taste ? Icons.favorite : Icons.auto_awesome),
            label: Text(isTv ? tr('Recomiéndame una serie', 'Recommend me a series') : tr('Recomiéndame una película', 'Recommend me a movie')),
          ),
          if (!_taste && _query.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(tr('Elige al menos un género, un título o una persona.', 'Choose at least a genre, a title or a person.'),
                  textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
            ),
          const SizedBox(height: 20),
          if (_loading)
            Center(
              child: Column(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 10),
                  Text(
                    _taste
                        ? tr('Analizando tus gustos…', 'Analysing your taste…')
                        : tr('Buscando entre directores, actores y colaboradores…', 'Searching directors, actors and collaborators…'),
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          if (_error != null) MessageView(icon: Icons.error_outline, text: _error!),
          if (!_loading && _result != null) _buildResults(context),
        ],
      ),
    );
  }

  Widget _buildResults(BuildContext context) {
    final result = _result!;
    return ListenableBuilder(
      listenable: Library.instance,
      builder: (context, _) {
        final lib = Library.instance;
        final visible = result.items
            .where((r) =>
                !lib.shouldSkip(r.candidate.item, includePending: _includePending) &&
                !_dismissed.contains(keyOf(r.candidate.item)))
            .toList();
        if (visible.isEmpty) {
          return MessageView(
            icon: Icons.sentiment_neutral,
            text: tr('No he encontrado nada que no hayas visto con esos criterios. Prueba a quitar alguno.', 'I couldn’t find anything you haven’t watched with those criteria. Try removing one.'),
          );
        }
        return FutureBuilder<Map<int, String>>(
          future: _genresFor(_type),
          builder: (context, snap) {
            final names = snap.data ?? const <int, String>{};
            final top = visible.first;
            final summary = result.summary;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (summary != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(summary, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ),
                _TopPick(
                  rec: top,
                  genreNames: names,
                  requiredCount: result.requiredGenres.length,
                  person: _taste ? null : _person,
                  onNext: visible.length > 1
                      ? () => setState(() => _dismissed.add(keyOf(top.candidate.item)))
                      : null,
                ),
                if (visible.length > 1) ...[
                  const SizedBox(height: 16),
                  Text(tr('Otras opciones', 'Other options'), style: Theme.of(context).textTheme.titleMedium),
                  for (final r in visible.skip(1).take(4))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: SizedBox(
                        width: 44,
                        child: AspectRatio(
                          aspectRatio: 2 / 3,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Poster(path: r.candidate.item.posterPath, width: 92),
                          ),
                        ),
                      ),
                      title: Text(r.candidate.item.title),
                      subtitle: Text('${r.candidate.item.year} · ★ ${r.candidate.vote.toStringAsFixed(1)}'
                          '${lib.isPending(r.candidate.item) ? ' · en pendientes' : ''}'),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => DetailScreen(item: r.candidate.item)),
                      ),
                    ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(trailing!, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

String _compactVotes(int n) => n >= 1000 ? '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k' : '$n';

class _TopPick extends StatelessWidget {
  const _TopPick({
    required this.rec,
    required this.genreNames,
    required this.requiredCount,
    required this.person,
    required this.onNext,
  });

  final Recommendation rec;
  final Map<int, String> genreNames;
  final int requiredCount;
  final Person? person;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final c = rec.candidate;
    final item = c.item;
    final lib = Library.instance;
    final allGenres = c.genreIds.map((g) => genreNames[g]).whereType<String>().join(', ');

    final reasons = <String>[
      if (requiredCount > 0)
        rec.matchedGenres.length == requiredCount
            ? (requiredCount == 1 ? tr('Tiene el género que buscas', 'Has the genre you want') : tr('Tiene todos los géneros que buscas', 'Has all the genres you want'))
            : tr('Comparte ', 'Shares ') + '${rec.matchedGenres.map((g) => genreNames[g] ?? '').where((s) => s.isNotEmpty).join(', ')}'
      else if (rec.matchedGenres.isNotEmpty && rec.reasons.isEmpty)
        tr('Géneros en común: ', 'Shared genres: ') +
            rec.matchedGenres.map((g) => genreNames[g] ?? '').where((s) => s.isNotEmpty).join(', '),
      ...rec.reasons,
      if (person != null) tr('Con ${person!.name}', 'With ${person!.name}'),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Te recomiendo', 'I recommend'), style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 100,
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Poster(path: item.posterPath)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, style: theme.textTheme.titleLarge),
                      Text(
                        '${item.year.isEmpty ? '' : '${item.year} · '}★ ${c.vote.toStringAsFixed(1)} (${_compactVotes(c.votes)} ${tr('votos', 'votes')})',
                        style: TextStyle(color: muted),
                      ),
                      if (allGenres.isNotEmpty) Text(allGenres, style: TextStyle(color: muted, fontSize: 12)),
                      if (reasons.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(reasons.join(' · '), style: const TextStyle(color: Colors.greenAccent, fontSize: 13)),
                      ],
                      if (lib.isPending(item))
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(tr('🔖 Ya está en tus pendientes', '🔖 Already on your watchlist'), style: TextStyle(color: muted, fontSize: 12)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => DetailScreen(item: item)),
                  ),
                  icon: const Icon(Icons.public),
                  label: Text(tr('Dónde verla', 'Where to watch')),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    final adding = !lib.isPending(item);
                    lib.togglePending(item);
                    if (adding) {
                      _undoSnack(context, tr('«${item.title}» añadida a pendientes', '“${item.title}” added to your watchlist'),
                          () => lib.togglePending(item));
                    }
                  },
                  icon: Icon(lib.isPending(item) ? Icons.bookmark : Icons.bookmark_border),
                  label: Text(tr('Pendiente', 'Watchlist')),
                ),
                OutlinedButton.icon(
                  onPressed: () => lib.toggleWatched(item),
                  icon: const Icon(Icons.check_circle_outline),
                  label: Text(tr('Ya la vi', 'Already watched')),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    lib.toggleFavorite(item);
                    _undoSnack(context, tr('«${item.title}» añadida a favoritas', '“${item.title}” added to favourites'),
                        () => lib.toggleFavorite(item));
                  },
                  icon: const Icon(Icons.favorite_border),
                  label: Text(tr('Favorita', 'Favourite')),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    lib.toggleIgnored(item);
                    _undoSnack(context, tr('No te volveré a recomendar «${item.title}»', 'I won’t recommend “${item.title}” again'),
                        () => lib.toggleIgnored(item));
                  },
                  icon: const Icon(Icons.visibility_off_outlined),
                  label: Text(tr('No me interesa', 'Not interested')),
                ),
                if (onNext != null)
                  TextButton.icon(
                    onPressed: onNext,
                    icon: const Icon(Icons.skip_next),
                    label: Text(tr('Otra', 'Another')),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              tr('¿Ya la has visto? Puntúala:', 'Already watched it? Rate it:'),
              style: TextStyle(color: muted, fontSize: 12),
            ),
            StarRating(
              key: ValueKey('rate-${keyOf(item)}'),
              value: lib.ratingOf(item),
              allowDrag: false,
              onChanged: (v) {
                lib.rate(item, v);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  duration: const Duration(seconds: 2),
                  content: Text(tr('«${item.title}»: ${formatStars(v)} ★ guardado', '“${item.title}”: ${formatStars(v)} ★ saved')),
                ));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Campo de búsqueda que muestra hasta 5 resultados para elegir uno.
class SearchPicker<T> extends StatefulWidget {
  const SearchPicker({
    super.key,
    required this.hint,
    required this.search,
    required this.title,
    required this.subtitle,
    required this.imagePath,
    required this.onPicked,
  });

  final String hint;
  final Future<List<T>> Function(String query) search;
  final String Function(T) title;
  final String Function(T) subtitle;
  final String? Function(T) imagePath;
  final void Function(T) onPicked;

  @override
  State<SearchPicker<T>> createState() => _SearchPickerState<T>();
}

class _SearchPickerState<T> extends State<SearchPicker<T>> {
  final TextEditingController _controller = TextEditingController();
  List<T>? _results;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _controller.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.search(q);
      if (mounted) setState(() => _results = r.take(5).toList());
    } on TmdbException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _loading
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : IconButton(icon: const Icon(Icons.arrow_forward), onPressed: _search),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ),
        if (results != null && results.isEmpty)
          Padding(padding: EdgeInsets.only(top: 6), child: Text(tr('Sin resultados.', 'No results.'))),
        if (results != null)
          for (final r in results)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: SizedBox(
                width: 34,
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Poster(path: widget.imagePath(r), width: 92),
                  ),
                ),
              ),
              title: Text(widget.title(r)),
              subtitle: widget.subtitle(r).isEmpty ? null : Text(widget.subtitle(r)),
              onTap: () {
                widget.onPicked(r);
                setState(() {
                  _results = null;
                  _controller.clear();
                });
              },
            ),
      ],
    );
  }
}

/// Aviso del modo "Según mis gustos": cuántas notas llevas y dónde puntuar.
class _TasteInfo extends StatelessWidget {
  const _TasteInfo();

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final n = Library.instance.ratedCount;
    final ready = n >= minRatingsForTaste;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ready
                  ? tr('Basado en tus $n puntuaciones: directores, actores, géneros y colaboradores que te gustan (y los que no).',
                      'Based on your $n ratings: directors, actors, genres and collaborators you like (and those you don’t).')
                  : tr('Puntúa al menos $minRatingsForTaste películas o series que hayas visto (llevas $n). Cuantas más puntúes, mejor acertará.',
                      'Rate at least $minRatingsForTaste movies or series you’ve watched (you have $n). The more you rate, the better it gets.'),
            ),
            const SizedBox(height: 8),
            Text(
              tr('Para puntuar: abre una película y toca las estrellas.', 'To rate: open a title and tap the stars.'),
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const MyListScreen(initialTab: 1)),
              ),
              icon: const Icon(Icons.star_outline),
              label: Text(tr('Ver mis vistas', 'My watched')),
            ),
          ],
        ),
      ),
    );
  }
}

void _undoSnack(BuildContext context, String text, VoidCallback undo) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(seconds: 4),
      content: Text(text),
      action: SnackBarAction(label: tr('Deshacer', 'Undo'), onPressed: undo),
    ));
}
