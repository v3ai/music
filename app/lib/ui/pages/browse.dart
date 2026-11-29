import 'package:material_ui/material_ui.dart';

import '../../core/app.dart';
import '../../models.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets.dart';

/// "Browse all": a colored tile for each mood and genre.
class BrowseGrid extends StatefulWidget {
  const BrowseGrid({super.key, required this.pad});
  final double pad;
  @override
  State<BrowseGrid> createState() => _BrowseGridState();
}

class _BrowseGridState extends State<BrowseGrid> {
  late Future<List<Category>> _all = App.ytm.categories();

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Category>>(
        future: _all,
        builder: (c, s) {
          if (s.hasError) return ErrorMessage(onRetry: () => setState(() => _all = App.ytm.categories()));
          if (!s.hasData) return const Padding(padding: EdgeInsets.only(top: 40), child: Loading());
          final all = s.data!;
          return Padding(
            padding: EdgeInsets.fromLTRB(widget.pad, 8, widget.pad, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Browse all', style: titleM)),
              LayoutBuilder(builder: (c, box) {
                final cols = (box.maxWidth / 190).floor().clamp(2, 6);
                const gap = 12.0;
                final w = (box.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(spacing: gap, runSpacing: gap, children: [for (final k in all) SizedBox(width: w, height: w * .56, child: _Tile(k))]);
              }),
            ]),
          );
        },
      );
}

/// YouTube's colors, deep enough that white text reads on all of them.
Color tileColor(int argb) {
  final hsl = HSLColor.fromColor(Color(argb | 0xFF000000));
  return hsl.withLightness(hsl.lightness.clamp(.22, .4)).withSaturation(hsl.saturation.clamp(0, .75)).toColor();
}

class _Tile extends StatelessWidget {
  const _Tile(this.c);
  final Category c;
  @override
  Widget build(BuildContext context) {
    final bg = tileColor(c.color);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Nav.category(c),
        child: Stack(children: [
          // a tilted block of lighter color in the corner, where Spotify puts a cover
          Positioned(
            right: -14,
            bottom: -10,
            child: Transform.rotate(
              angle: .42,
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: Color.lerp(bg, Colors.white, .22), borderRadius: BorderRadius.circular(6), boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 8, offset: Offset(-2, 2))]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: -.2)),
          ),
        ]),
      ),
    );
  }
}

/// A mood or genre's playlists, in shelves, under a band of its color.
class CategoryPage extends StatefulWidget {
  const CategoryPage({super.key, required this.category});
  final Category category;
  @override
  State<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<CategoryPage> {
  late Future<List<Shelf>> _shelves = App.ytm.category(widget.category.params);

  @override
  Widget build(BuildContext context) {
    final c = Color.lerp(tileColor(widget.category.color), Colors.black, .2)!;
    final wide = isWide(context);
    final pad = wide ? 24.0 : 16.0;
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c, C.bg])),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad - 8, 8, pad, 28),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (Navigator.of(context).canPop()) IconBtn(Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(height: 28),
                Padding(padding: const EdgeInsets.only(left: 8), child: Text(widget.category.title, style: titleXL.copyWith(fontSize: wide ? 48 : 34))),
              ]),
            ),
          ),
        ),
      ),
      FutureBuilder<List<Shelf>>(
        future: _shelves,
        builder: (c, s) {
          if (s.hasError) return SliverToBoxAdapter(child: ErrorMessage(onRetry: () => setState(() => _shelves = App.ytm.category(widget.category.params))));
          if (!s.hasData) return const SliverToBoxAdapter(child: Loading());
          final shelves = s.data!;
          return SliverList.builder(itemCount: shelves.length, itemBuilder: (_, i) => ShelfRow(title: shelves[i].title, items: shelves[i].items));
        },
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ]);
  }
}
