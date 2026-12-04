// 发现：日期 + 大标题、分类、精选轮播、文章流
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/prefs.dart';
import '../shelf/shelf_hub.dart';
import '../shelf/shelf_views.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'article_page.dart';
import 'articles.dart';
import 'common.dart';
import 'search_page.dart';

class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key, required this.prefs, required this.hub});
  final Prefs prefs;
  final ShelfHub hub;
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  int _cat = 0;
  int _seed = DateTime.now().day;

  List<Article> get _feed {
    final list = _cat == 0 ? [...articles] : articles.where((a) => a.category == categories[_cat]).toList();
    list.shuffle(math.Random(_seed));
    return list;
  }

  Future<void> _refresh() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (mounted) setState(() => _seed++);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final feed = _feed;
    final featured = ([...articles]..sort((a, b) => b.likes.compareTo(a.likes))).take(4).toList();
    return RefreshIndicator(
      color: brand,
      backgroundColor: p.panel,
      edgeOffset: MediaQuery.paddingOf(context).top,
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: LargeTitle(
                overline: todayLabel(),
                title: '拾页',
                actions: [
                  IconButton(
                    onPressed: () => Navigator.of(context).push(folioRoute(SearchPage(prefs: widget.prefs))),
                    icon: Icon(Icons.search_rounded, color: p.text, size: 26),
                  ),
                ],
              ),
            ),
          ),
          // 只有分类栏吸顶；toolbarHeight 0 + primary，吸顶时自动让出状态栏
          SliverAppBar(
            pinned: true,
            primary: true,
            toolbarHeight: 0,
            backgroundColor: p.bg,
            surfaceTintColor: Colors.transparent,
            automaticallyImplyLeading: false,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(44),
              child: UnderlineTabs(
                tabs: categories,
                index: _cat,
                onChanged: (i) {
                  HapticFeedback.selectionClick();
                  setState(() => _cat = i);
                },
              ),
            ),
          ),
          if (_cat == 0) SliverToBoxAdapter(child: _Featured(items: featured, prefs: widget.prefs)),
          if (_cat == 0) SliverToBoxAdapter(child: ShelfStrip(hub: widget.hub, prefs: widget.prefs)),
          if (_cat == 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 26, 22, 4),
                child: Text('为你推荐', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: p.text)),
              ),
            ),
          if (_cat == 0) SliverToBoxAdapter(child: PeerArticles(hub: widget.hub, prefs: widget.prefs)),
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 110),
            sliver: SliverList.builder(
              itemCount: feed.length,
              itemBuilder: (_, i) => _Staggered(
                key: ValueKey('${feed[i].id}-$_cat-$_seed'),
                index: i,
                child: ArticleRow(article: feed[i], prefs: widget.prefs, divider: i != feed.length - 1),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 列表项依次浮现
class _Staggered extends StatelessWidget {
  const _Staggered({super.key, required this.index, required this.child});
  final int index;
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 360 + math.min(index, 6) * 60),
        curve: Curves.easeOutCubic,
        child: child,
        builder: (_, v, c) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 16 * (1 - v)), child: c)),
      );
}

/* ---------------- 精选轮播 ---------------- */

class _Featured extends StatefulWidget {
  const _Featured({required this.items, required this.prefs});
  final List<Article> items;
  final Prefs prefs;
  @override
  State<_Featured> createState() => _FeaturedState();
}

class _FeaturedState extends State<_Featured> {
  final _pc = PageController(viewportFraction: 0.86);
  double _page = 0;

  @override
  void initState() {
    super.initState();
    _pc.addListener(() => setState(() => _page = _pc.page ?? 0));
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Column(children: [
      const SizedBox(height: 14),
      SizedBox(
        height: 380,
        child: PageView.builder(
          controller: _pc,
          itemCount: widget.items.length,
          itemBuilder: (_, i) {
            final a = widget.items[i];
            final d = (_page - i).clamp(-1.0, 1.0);
            return Transform.scale(
              scale: 1 - d.abs() * 0.05,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Pressable(
                  scale: 0.98,
                  onTap: () => openArticle(context, a, widget.prefs, heroTag: 'feat-${a.id}'),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 24, offset: const Offset(0, 10))],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Stack(fit: StackFit.expand, children: [
                        // 视差：封面比卡片略宽，随翻页反向位移
                        Transform.translate(
                          offset: Offset(d * 40, 0),
                          child: Transform.scale(scale: 1.15, child: Hero(tag: 'feat-${a.id}', child: Cover(article: a))),
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [0.35, 1],
                              colors: [Colors.transparent, Color(0xCC000000)],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 20,
                          top: 18,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(20)),
                            child: Text(a.column, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF1F2328))),
                          ),
                        ),
                        Positioned(
                          left: 20,
                          right: 20,
                          bottom: 20,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(a.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontFamily: serifFamily, fontSize: 23, height: 1.3, fontWeight: FontWeight.w700, color: Colors.white)),
                            const SizedBox(height: 8),
                            Text(a.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.82))),
                            const SizedBox(height: 12),
                            Text('${a.author} · ${a.minutes} 分钟阅读', style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.7))),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 14),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < widget.items.length; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: (_page.round() == i) ? 18 : 6,
            height: 6,
            decoration: BoxDecoration(color: _page.round() == i ? p.text : p.line, borderRadius: BorderRadius.circular(3)),
          ),
      ]),
    ]);
  }
}

/* ---------------- 列表项 ---------------- */

class ArticleRow extends StatelessWidget {
  const ArticleRow({super.key, required this.article, required this.prefs, this.divider = true});
  final Article article;
  final Prefs prefs;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final a = article;
    return InkWell(
      onTap: () => openArticle(context, a, prefs, heroTag: 'row-${a.id}'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.column, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: brand, letterSpacing: 0.3)),
                const SizedBox(height: 6),
                Text(a.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: serifFamily, fontSize: 17.5, height: 1.38, fontWeight: FontWeight.w700, color: p.text)),
                const SizedBox(height: 6),
                Text(a.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: p.muted)),
              ]),
            ),
            const SizedBox(width: 14),
            SizedBox(width: 96, height: 96, child: Hero(tag: 'row-${a.id}', child: Cover(article: a, radius: 14))),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Text('${a.author} · ${a.minutes} 分钟', style: TextStyle(fontSize: 12, color: p.muted)),
            const Spacer(),
            Icon(Icons.favorite_border_rounded, size: 14, color: p.muted),
            const SizedBox(width: 3),
            Text(fmtCount(a.likes), style: TextStyle(fontSize: 12, color: p.muted)),
            const SizedBox(width: 12),
            Icon(Icons.mode_comment_outlined, size: 13.5, color: p.muted),
            const SizedBox(width: 3),
            Text(fmtCount(a.comments), style: TextStyle(fontSize: 12, color: p.muted)),
          ]),
          const SizedBox(height: 18),
          if (divider) Divider(height: 0.6, thickness: 0.6, color: p.line),
        ]),
      ),
    );
  }
}
