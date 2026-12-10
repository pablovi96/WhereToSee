import 'package:flutter/material.dart';

import 'home_feed.dart';
import 'l10n.dart';
import 'library.dart';
import 'main.dart';
import 'my_list.dart';
import 'recommend.dart';
import 'recommender.dart';
import 'tmdb.dart';

/// Estructura principal: Inicio · Buscar · Recomiéndame · Mis pelis.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          HomeFeedPage(onSearch: () => setState(() => _tab = 1)),
          const SearchScreen(),
          const RecommendScreen(),
          const MyListScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home), label: tr('Inicio', 'Home')),
          NavigationDestination(icon: const Icon(Icons.search), label: tr('Buscar', 'Search')),
          NavigationDestination(
            icon: const Icon(Icons.auto_awesome_outlined),
            selectedIcon: const Icon(Icons.auto_awesome),
            label: tr('Recomiéndame', 'For you'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.bookmarks_outlined),
            selectedIcon: const Icon(Icons.bookmarks),
            label: tr('Mis pelis', 'My movies'),
          ),
        ],
      ),
    );
  }
}

class HomeFeedPage extends StatefulWidget {
  const HomeFeedPage({super.key, required this.onSearch});
  final VoidCallback onSearch;

  @override
  State<HomeFeedPage> createState() => _HomeFeedPageState();
}

class _HomeFeedPageState extends State<HomeFeedPage> {
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    AppState.instance.home.addListener(_schedule);
    Library.instance.addListener(_schedule);
    _schedule();
  }

  @override
  void dispose() {
    AppState.instance.home.removeListener(_schedule);
    Library.instance.removeListener(_schedule);
    super.dispose();
  }

  /// Agrupa cambios seguidos (p. ej. marcar varias plataformas) en una sola recarga.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    Future<void>.delayed(const Duration(milliseconds: 800), () {
      _scheduled = false;
      if (mounted) HomeFeed.instance.load(region: AppState.instance.home.value);
    });
  }

  Future<void> _refresh() => HomeFeed.instance.load(region: AppState.instance.home.value, force: true);

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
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
      body: ListenableBuilder(
        listenable: Listenable.merge([HomeFeed.instance, Library.instance]),
        builder: (context, _) {
          final feed = HomeFeed.instance;
          final lib = Library.instance;
          final hasProviders = lib.myProviders.isNotEmpty;
          final missing = minRatingsForTaste - lib.ratedCount;
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                // Acceso rápido al buscador.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: widget.onSearch,
                    child: InputDecorator(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(tr('Busca una película o serie', 'Search a movie or series'), style: TextStyle(color: muted)),
                    ),
                  ),
                ),

                // 1) Acaba de llegar.
                _SectionHeader(
                  tr('Acaba de llegar a tus plataformas', 'Just arrived on your platforms'),
                  subtitle: !hasProviders
                      ? null
                      : feed.arrivals.fallback
                          ? tr('Aún estoy conociendo tu catálogo: de momento, estrenos recientes. Desde mañana verás lo que vaya entrando.',
                              'Still learning your catalogue: recent releases for now. From tomorrow you’ll see what arrives.')
                          : null,
                ),
                if (!hasProviders)
                  _PromptCard(
                    text: tr('Elige las plataformas que tienes y aquí verás lo que va entrando en ellas.',
                        'Choose the platforms you have and you’ll see what arrives on them here.'),
                    button: tr('Elegir mis plataformas', 'Choose my platforms'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const MyPlatformsScreen()),
                    ),
                  )
                else
                  _Carousel(section: feed.arrivals, empty: tr('Nada nuevo por ahora.', 'Nothing new for now.')),

                // 2) Pendientes ya disponibles.
                if (feed.pendingAvailable.items.isNotEmpty || feed.pendingAvailable.loading) ...[
                  _SectionHeader(
                    tr('Tus pendientes ya disponibles', 'Your watchlist, available now'),
                    subtitle: hasProviders ? null : tr('En cualquier plataforma de tu país', 'On any platform in your country'),
                  ),
                  _Carousel(section: feed.pendingAvailable),
                ],

                // 3) Para ti.
                _SectionHeader(tr('Para ti', 'For you')),
                if (missing > 0)
                  _PromptCard(
                    text: tr(
                      'Puntúa $missing ${missing == 1 ? 'película más' : 'películas más'} y aquí te recomendaré según tus gustos.',
                      'Rate $missing more ${missing == 1 ? 'title' : 'titles'} and you’ll get picks based on your taste here.',
                    ),
                  )
                else
                  _Carousel(section: feed.forYou),

                // 4) Tendencias.
                _SectionHeader(tr('Tendencias de la semana', 'Trending this week')),
                _Carousel(section: feed.trending),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, {this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (subtitle != null) Text(subtitle!, style: TextStyle(color: muted, fontSize: 12)),
        ],
      ),
    );
  }
}

class _PromptCard extends StatelessWidget {
  const _PromptCard({required this.text, this.button, this.onPressed});
  final String text;
  final String? button;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text),
            if (button != null) ...[
              const SizedBox(height: 10),
              FilledButton.tonal(onPressed: onPressed, child: Text(button!)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Carousel extends StatelessWidget {
  const _Carousel({required this.section, this.empty});
  final FeedSection section;
  final String? empty;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    if (section.items.isEmpty) {
      if (section.loading) {
        return SizedBox(
          height: 230,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: 4,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, __) => Container(
              width: 120,
              height: 180,
              decoration: BoxDecoration(color: const Color(0xFF20242D), borderRadius: BorderRadius.circular(10)),
            ),
          ),
        );
      }
      final msg = section.error ?? empty;
      if (msg == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(msg, style: TextStyle(color: muted)),
      );
    }
    return SizedBox(
      height: 250,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: section.items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, i) => _PosterTile(entry: section.items[i]),
      ),
    );
  }
}

class _PosterTile extends StatelessWidget {
  const _PosterTile({required this.entry});
  final FeedItem entry;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final logo = entry.logoPath;
    return SizedBox(
      width: 120,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => DetailScreen(item: entry.item)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 180,
              width: 120,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Poster(path: entry.item.posterPath, width: 185),
                    if (logo != null)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.network('${imgBase}w92$logo', width: 26, height: 26,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(entry.item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            if (entry.caption != null)
              Text(entry.caption!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
