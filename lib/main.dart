import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'home.dart';
import 'l10n.dart';
import 'library.dart';
import 'notifications.dart';
import 'stars.dart';
import 'open_in.dart';
import 'tmdb.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  AppState.instance.init();
  Library.instance.load().then((_) => Notifier.instance.init());
  onOpenFromNotification = (item) => navigatorKey.currentState?.push(
        MaterialPageRoute<void>(builder: (_) => DetailScreen(item: item)),
      );
  runApp(const DondeVerApp());
}

// ---------------------------------------------------------------------------
// Estado compartido: país del usuario y nombres de países.
// ---------------------------------------------------------------------------

class AppState {
  AppState._();
  static final AppState instance = AppState._();

  final ValueNotifier<String> home = ValueNotifier<String>('ES');
  final ValueNotifier<Map<String, String>> regions = ValueNotifier<Map<String, String>>(fallbackRegions);

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      home.value = prefs.getString('home') ?? deviceCountry ?? 'ES';
    } catch (_) {}
    try {
      final r = await Tmdb.instance.regions();
      if (r.isNotEmpty) regions.value = r;
    } catch (_) {}
  }

  Future<void> setHome(String cc) async {
    home.value = cc;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('home', cc);
    } catch (_) {}
  }

  String countryName(String cc) => regions.value[cc] ?? cc;
}

const Map<String, String> fallbackRegions = {
  'ES': 'España', 'MX': 'México', 'AR': 'Argentina', 'CO': 'Colombia', 'CL': 'Chile',
  'PE': 'Perú', 'US': 'Estados Unidos', 'GB': 'Reino Unido', 'FR': 'Francia',
  'DE': 'Alemania', 'IT': 'Italia', 'PT': 'Portugal', 'AD': 'Andorra',
};

String flagOf(String cc) {
  if (cc.length != 2) return '🏳️';
  return String.fromCharCodes(cc.toUpperCase().codeUnits.map((c) => c + 127397));
}

/// Para ordenar alfabéticamente sin que las tildes manden al final.
String sortKey(String s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñç';
  const to = 'aaaaeeeeiiiioooouuuunc';
  final lower = s.toLowerCase();
  final b = StringBuffer();
  for (final ch in lower.split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

Future<void> openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  var ok = false;
  if (uri != null) {
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('No se pudo abrir el enlace.', 'Could not open the link.'))),
    );
  }
}

// ---------------------------------------------------------------------------
// App
// ---------------------------------------------------------------------------

class DondeVerApp extends StatelessWidget {
  const DondeVerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFFF5C518),
      brightness: Brightness.dark,
    );
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'Where to See',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0F1115),
      ),
      home: const HomeShell(),
    );
  }
}

// ---------------------------------------------------------------------------
// Pantalla de búsqueda
// ---------------------------------------------------------------------------

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  List<MediaItem>? _results;
  bool _loading = false;
  String? _error;
  int _searchId = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _controller.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    final id = ++_searchId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Tmdb.instance.search(q);
      if (!mounted || id != _searchId) return;
      setState(() => _results = r);
    } on TmdbException catch (e) {
      if (!mounted || id != _searchId) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted && id == _searchId) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Where to See'),
        actions: [
          const HomeCountryButton(),
          IconButton(
            tooltip: tr('Acerca de', 'About'),
            icon: const Icon(Icons.info_outline),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: tr('Película o serie (p. ej. El padrino)', 'Movie or series (e.g. The Godfather)'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: _search,
                ),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_error != null) return MessageView(icon: Icons.error_outline, text: _error!);
    final results = _results;
    if (results == null) {
      return MessageView(
        icon: Icons.movie_filter_outlined,
        text: tr('Busca una película o serie y te digo en qué plataformas y países está disponible.', 'Search for a movie or series and I’ll tell you on which platforms and in which countries it’s available.'),
      );
    }
    if (results.isEmpty && !_loading) {
      return MessageView(icon: Icons.search_off, text: tr('Sin resultados. Prueba con otro título.', 'No results. Try another title.'));
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 160,
        childAspectRatio: 0.52,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: results.length,
      itemBuilder: (context, i) => ResultCard(item: results[i]),
    );
  }
}

class ResultCard extends StatelessWidget {
  const ResultCard({super.key, required this.item});
  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => DetailScreen(item: item)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Poster(path: item.posterPath, width: 185),
                  ListenableBuilder(
                    listenable: Library.instance,
                    builder: (context, _) {
                      final lib = Library.instance;
                      final icon = lib.isWatched(item)
                          ? Icons.check_circle
                          : lib.isPending(item)
                              ? Icons.bookmark
                              : null;
                      if (icon == null) return const SizedBox.shrink();
                      return Align(
                        alignment: Alignment.topRight,
                        child: Container(
                          margin: const EdgeInsets.all(6),
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(color: Colors.black87, shape: BoxShape.circle),
                          child: Icon(icon, size: 20, color: const Color(0xFFF5C518)),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          Text(
            '${item.year.isEmpty ? '—' : item.year} · ${item.isTv ? tr('Serie', 'Series') : tr('Película', 'Movie')}',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class Poster extends StatelessWidget {
  const Poster({super.key, required this.path, this.width = 185});
  final String? path;
  final int width;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: const Color(0xFF2A2F3A),
      alignment: Alignment.center,
      child: const Icon(Icons.local_movies_outlined, color: Colors.white38),
    );
    final p = path;
    if (p == null) return placeholder;
    return Image.network(
      '${imgBase}w$width$p',
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => placeholder,
      loadingBuilder: (context, child, progress) => progress == null ? child : placeholder,
    );
  }
}

class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: color),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: TextStyle(color: color)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Selector de "mi país"
// ---------------------------------------------------------------------------

class HomeCountryButton extends StatelessWidget {
  const HomeCountryButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppState.instance.home,
      builder: (context, home, _) => TextButton(
        onPressed: () => showCountryPicker(context),
        child: Text(flagOf(home), style: const TextStyle(fontSize: 22)),
      ),
    );
  }
}

Future<void> showCountryPicker(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const FractionallySizedBox(heightFactor: 0.85, child: CountryPicker()),
  );
}

class CountryPicker extends StatefulWidget {
  const CountryPicker({super.key});

  @override
  State<CountryPicker> createState() => _CountryPickerState();
}

class _CountryPickerState extends State<CountryPicker> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final state = AppState.instance;
    final entries = state.regions.value.entries
        .where((e) => _filter.isEmpty || sortKey(e.value).contains(sortKey(_filter)))
        .toList()
      ..sort((a, b) => sortKey(a.value).compareTo(sortKey(b.value)));
    return Column(
      children: [
        Text(tr('Mi país', 'My country'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            autofocus: false,
            onChanged: (v) => setState(() => _filter = v.trim()),
            decoration: InputDecoration(
              hintText: tr('Buscar país', 'Search country'),
              prefixIcon: const Icon(Icons.search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: entries.length,
            itemBuilder: (context, i) {
              final e = entries[i];
              final selected = e.key == state.home.value;
              return ListTile(
                leading: Text(flagOf(e.key), style: const TextStyle(fontSize: 24)),
                title: Text(e.value),
                trailing: selected ? const Icon(Icons.check) : null,
                onTap: () {
                  state.setHome(e.key);
                  Navigator.of(context).pop();
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Detalle: dónde está disponible
// ---------------------------------------------------------------------------

class ProviderGroup {
  ProviderGroup(this.provider, this.countries);
  final Provider provider;
  final List<String> countries;
}

class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.item});
  final MediaItem item;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  Availability? _data;
  String? _error;
  String _category = 'flatrate';
  bool _byCountry = false;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final d = await Tmdb.instance.availability(widget.item);
      if (!mounted) return;
      // Abre la primera categoría que tenga datos.
      var first = 'flatrate';
      for (final (cat, _) in categories) {
        if (d.values.any((c) => c.byCategory.containsKey(cat))) {
          first = cat;
          break;
        }
      }
      setState(() {
        _data = d;
        _category = first;
      });
    } on TmdbException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  List<ProviderGroup> _groups(String cat) {
    final data = _data ?? {};
    final map = <int, ProviderGroup>{};
    data.forEach((cc, avail) {
      for (final p in avail.byCategory[cat] ?? const <Provider>[]) {
        map.putIfAbsent(p.id, () => ProviderGroup(p, [])).countries.add(cc);
      }
    });
    final state = AppState.instance;
    final groups = map.values.toList();
    for (final g in groups) {
      g.countries.sort((a, b) => sortKey(state.countryName(a)).compareTo(sortKey(state.countryName(b))));
    }
    groups.sort((a, b) {
      final c = b.countries.length.compareTo(a.countries.length);
      return c != 0 ? c : sortKey(a.provider.name).compareTo(sortKey(b.provider.name));
    });
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      appBar: AppBar(
        title: Text(item.title, overflow: TextOverflow.ellipsis),
        actions: [
          const HomeCountryButton(),
          IconButton(
            tooltip: _byCountry ? tr('Ver por plataforma', 'View by platform') : tr('Ver por país', 'View by country'),
            icon: Icon(_byCountry ? Icons.subscriptions_outlined : Icons.public),
            onPressed: () => setState(() => _byCountry = !_byCountry),
          ),
        ],
      ),
      body: ValueListenableBuilder<String>(
        valueListenable: AppState.instance.home,
        builder: (context, home, _) => ValueListenableBuilder<Map<String, String>>(
          valueListenable: AppState.instance.regions,
          builder: (context, _, __) => _buildBody(context, home),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, String home) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final item = widget.item;
    final state = AppState.instance;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Poster(path: item.posterPath, width: 185),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.title, style: theme.textTheme.titleLarge),
                if (item.originalTitle.isNotEmpty && item.originalTitle != item.title)
                  Text(item.originalTitle, style: TextStyle(color: muted)),
                Text(
                  '${item.year.isEmpty ? '' : '${item.year} · '}${item.isTv ? tr('Serie', 'Series') : tr('Película', 'Movie')}',
                  style: TextStyle(color: muted),
                ),
                const SizedBox(height: 10),
                ListenableBuilder(
                  listenable: Library.instance,
                  builder: (context, _) {
                    final lib = Library.instance;
                    final seen = lib.isWatched(item);
                    final pending = lib.isPending(item);
                    final rating = lib.ratingOf(item);
                    final buttons = Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        seen
                            ? FilledButton.icon(
                                onPressed: () => lib.toggleWatched(item),
                                icon: const Icon(Icons.check_circle),
                                label: Text(tr('Vista', 'Watched')),
                              )
                            : OutlinedButton.icon(
                                onPressed: () => lib.toggleWatched(item),
                                icon: const Icon(Icons.check_circle_outline),
                                label: Text(tr('Vista', 'Watched')),
                              ),
                        pending
                            ? FilledButton.icon(
                                onPressed: () => lib.togglePending(item),
                                icon: const Icon(Icons.bookmark),
                                label: Text(tr('Pendiente', 'Watchlist')),
                              )
                            : OutlinedButton.icon(
                                onPressed: () => lib.togglePending(item),
                                icon: const Icon(Icons.bookmark_border),
                                label: Text(tr('Pendiente', 'Watchlist')),
                              ),
                        lib.isFavorite(item)
                            ? FilledButton.icon(
                                onPressed: () => lib.toggleFavorite(item),
                                icon: const Icon(Icons.favorite),
                                label: Text(tr('Favorita', 'Favourite')),
                              )
                            : OutlinedButton.icon(
                                onPressed: () => lib.toggleFavorite(item),
                                icon: const Icon(Icons.favorite_border),
                                label: Text(tr('Favorita', 'Favourite')),
                              ),
                        if (!seen)
                          lib.isIgnored(item)
                              ? FilledButton.tonalIcon(
                                  onPressed: () => lib.toggleIgnored(item),
                                  icon: const Icon(Icons.visibility_off),
                                  label: Text(tr('Ignorada', 'Ignored')),
                                )
                              : TextButton.icon(
                                  onPressed: () => lib.toggleIgnored(item),
                                  icon: const Icon(Icons.visibility_off_outlined),
                                  label: Text(tr('No me interesa', 'Not interested')),
                                ),
                      ],
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        buttons,
                        const SizedBox(height: 10),
                        Text(
                          rating == null
                              ? tr('Tu nota (toca para puntuar)', 'Your rating (tap to rate)')
                              : tr('Tu nota: ${formatStars(rating)}', 'Your rating: ${formatStars(rating)}'),
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                        Row(
                          children: [
                            StarRating(value: rating, onChanged: (v) => lib.rate(item, v)),
                            if (rating != null)
                              IconButton(
                                tooltip: tr('Quitar nota', 'Clear rating'),
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () => lib.rate(item, null),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (_error != null) {
      return ListView(children: [
        header,
        MessageView(icon: Icons.error_outline, text: _error!),
        Center(child: FilledButton(onPressed: _load, child: Text(tr('Reintentar', 'Retry')))),
      ]);
    }
    final data = _data;
    if (data == null) {
      return ListView(children: [
        header,
        const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
      ]);
    }
    if (data.isEmpty) {
      return ListView(children: [
        header,
        MessageView(
          icon: Icons.tv_off_outlined,
          text: tr('No hay datos de disponibilidad para este título en ningún país.', 'No availability data for this title in any country.'),
        ),
      ]);
    }

    final counts = {for (final (cat, _) in categories) cat: _groups(cat).length};
    var groups = _groups(_category);
    final f = sortKey(_filter);
    if (f.isNotEmpty) groups = groups.where((g) => sortKey(g.provider.name).contains(f)).toList();

    final homeProviderList = data[home]?.byCategory[_category] ?? const <Provider>[];
    final homeProviders = homeProviderList.map((p) => p.name).toList();
    final openable = homeProviderList.where((p) => openTargetFor(p.name, item.title) != null).toList()
      ..sort((a, b) => (Library.instance.hasProvider(a.id) ? 0 : 1)
          .compareTo(Library.instance.hasProvider(b.id) ? 0 : 1));
    final catLabel = categories.firstWhere((c) => c.$1 == _category).$2.toLowerCase();

    final children = <Widget>[
      header,
      Synopsis(item: item),
      SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final (cat, label) in categories)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: Text('$label ${counts[cat]}'),
                  selected: _category == cat,
                  onSelected: (_) => setState(() => _category = cat),
                ),
              ),
          ],
        ),
      ),
      Card(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(TextSpan(children: [
                TextSpan(text: tr('${flagOf(home)}  En ${state.countryName(home)} ($catLabel): ', '${flagOf(home)}  In ${state.countryName(home)} ($catLabel): ')),
                TextSpan(
                  text: homeProviders.isEmpty ? tr('no disponible', 'not available') : homeProviders.join(', '),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ])),
              if (openable.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in openable)
                      FilledButton.tonalIcon(
                        onPressed: () => openInProvider(context, p.name, item.title),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(tr('Abrir en ${p.name}', 'Open in ${p.name}')),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: TextField(
          onChanged: (v) => setState(() => _filter = v.trim()),
          decoration: InputDecoration(
            isDense: true,
            hintText: tr('Filtrar plataforma (p. ej. Netflix)', 'Filter platform (e.g. Netflix)'),
            prefixIcon: const Icon(Icons.filter_list),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Text(tr('Datos de ${data.length} países', 'Data for ${data.length} countries'), style: TextStyle(color: muted, fontSize: 12)),
      ),
    ];

    if (groups.isEmpty) {
      children.add(Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text(tr('Nada que mostrar en esta categoría.', 'Nothing to show in this category.'))),
      ));
    } else if (!_byCountry) {
      for (final g in groups) {
        children.add(_ProviderTile(
          group: g,
          home: home,
          links: data,
          initiallyExpanded: groups.length == 1 || f.isNotEmpty,
        ));
      }
    } else {
      final allowed = groups.map((g) => g.provider.id).toSet();
      final rows = data.entries
          .map((e) => MapEntry(
                e.key,
                (e.value.byCategory[_category] ?? const <Provider>[])
                    .where((p) => allowed.contains(p.id))
                    .toList(),
              ))
          .where((e) => e.value.isNotEmpty)
          .toList()
        ..sort((a, b) {
          if (a.key == home) return -1;
          if (b.key == home) return 1;
          return sortKey(state.countryName(a.key)).compareTo(sortKey(state.countryName(b.key)));
        });
      for (final r in rows) {
        children.add(ListTile(
          leading: Text(flagOf(r.key), style: const TextStyle(fontSize: 26)),
          title: Text(state.countryName(r.key) + (r.key == home ? tr('  · tu país', '  · your country') : '')),
          subtitle: Text(r.value.map((p) => p.name).join(', ')),
          onTap: () => openLink(context, data[r.key]?.link ?? ''),
        ));
      }
    }

    children.add(Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Text(
        tr('Datos de disponibilidad: JustWatch (vía TMDB). Toca un país para abrir la ficha en JustWatch.', 'Availability data: JustWatch (via TMDB). Tap a country to open it on JustWatch.'),
        style: TextStyle(color: muted, fontSize: 12),
      ),
    ));

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(children: children),
    );
  }
}

class _ProviderTile extends StatelessWidget {
  const _ProviderTile({
    required this.group,
    required this.home,
    required this.links,
    required this.initiallyExpanded,
  });

  final ProviderGroup group;
  final String home;
  final Availability links;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = AppState.instance;
    final p = group.provider;
    final n = group.countries.length;
    final atHome = group.countries.contains(home);
    final logo = p.logoPath;
    return ExpansionTile(
      key: PageStorageKey<String>('prov-${p.id}-$initiallyExpanded'),
      initiallyExpanded: initiallyExpanded,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: logo == null
            ? const SizedBox(width: 40, height: 40, child: Icon(Icons.live_tv))
            : Image.network('${imgBase}w92$logo', width: 40, height: 40, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox(width: 40, height: 40, child: Icon(Icons.live_tv))),
      ),
      title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        '$n ${n == 1 ? tr('país', 'country') : tr('países', 'countries')}${atHome ? tr('  ·  ✓ en tu país', '  ·  ✓ in your country') : ''}',
        style: TextStyle(color: atHome ? Colors.greenAccent : theme.colorScheme.onSurfaceVariant),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      expandedAlignment: Alignment.centerLeft,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final cc in group.countries)
              ActionChip(
                avatar: Text(flagOf(cc)),
                label: Text(state.countryName(cc)),
                side: cc == home ? const BorderSide(color: Colors.greenAccent) : null,
                onPressed: () => openLink(context, links[cc]?.link ?? ''),
              ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Acerca de / créditos (exigidos por TMDB y JustWatch)
// ---------------------------------------------------------------------------

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Acerca de', 'About'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Where to See', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(tr('Busca una película o serie y descubre en qué plataformas de streaming '
              'y en qué países está disponible.',
              'Search for a movie or series and find out on which streaming platforms '
              'and in which countries it is available.')),
          const SizedBox(height: 24),
          Text(tr('Créditos', 'Credits'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(tr('Los datos de disponibilidad por plataforma y país proceden de JustWatch.', 'Availability data by platform and country comes from JustWatch.')),
          TextButton(
            onPressed: () => openLink(context, 'https://www.justwatch.com'),
            child: const Text('justwatch.com'),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Image.asset('assets/tmdb_logo.png', height: 36, semanticLabel: tr('Logotipo de TMDB', 'TMDB logo')),
          ),
          const SizedBox(height: 8),
          Text(tr('Títulos, pósters y logotipos proceden de The Movie Database (TMDB). '
              'Este producto usa la API de TMDB pero no está avalado ni certificado por TMDB.',
              'Titles, posters and logos come from The Movie Database (TMDB). '
              'This product uses the TMDB API but is not endorsed or certified by TMDB.')),
          TextButton(
            onPressed: () => openLink(context, 'https://www.themoviedb.org'),
            child: const Text('themoviedb.org'),
          ),
          const SizedBox(height: 16),
          const NotificationsToggle(),
          const SizedBox(height: 16),
          Text(tr('Privacidad', 'Privacy'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(tr('La app no tiene cuentas ni recoge datos personales. Lo que buscas se envía a TMDB '
              'para obtener resultados. Tu país, tus listas y tus plataformas se guardan solo en este teléfono.',
              'The app has no accounts and collects no personal data. Your searches are sent to TMDB '
              'to get results. Your country, lists and platforms are stored only on this phone.')),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sinopsis breve (4 líneas, "Leer más" para verla entera)
// ---------------------------------------------------------------------------

class Synopsis extends StatefulWidget {
  const Synopsis({super.key, required this.item, this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 8)});
  final MediaItem item;
  final EdgeInsets padding;

  @override
  State<Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<Synopsis> {
  late final Future<String> _text = Tmdb.instance.overview(widget.item);
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _text,
      builder: (context, snap) {
        final text = snap.data ?? '';
        if (text.isEmpty) return const SizedBox.shrink();
        final style = Theme.of(context).textTheme.bodyMedium;
        return Padding(
          padding: widget.padding,
          child: LayoutBuilder(builder: (context, constraints) {
            // ¿Cabe en 4 líneas? Si no, ofrecemos "Leer más".
            final painter = TextPainter(
              text: TextSpan(text: text, style: style),
              maxLines: 4,
              textDirection: TextDirection.ltr,
            )..layout(maxWidth: constraints.maxWidth);
            final overflows = painter.didExceedMaxLines;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: style,
                  maxLines: _expanded ? null : 4,
                  overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                ),
                if (overflows)
                  GestureDetector(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _expanded ? tr('Leer menos', 'Show less') : tr('Leer más', 'Read more'),
                        style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
            );
          }),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Interruptor de avisos (en "Acerca de")
// ---------------------------------------------------------------------------

class NotificationsToggle extends StatefulWidget {
  const NotificationsToggle({super.key});

  @override
  State<NotificationsToggle> createState() => _NotificationsToggleState();
}

class _NotificationsToggleState extends State<NotificationsToggle> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    Notifier.instance.isEnabled().then((v) {
      if (mounted) setState(() => _on = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: _on ?? true,
      onChanged: _on == null
          ? null
          : (v) {
              setState(() => _on = v);
              Notifier.instance.setEnabled(v);
            },
      title: Text(tr('Avisos de pendientes', 'Watchlist alerts')),
      subtitle: Text(tr('Te aviso cuando una de tus pendientes llegue a tus plataformas',
          'Get notified when a watchlist title arrives on your platforms')),
    );
  }
}
