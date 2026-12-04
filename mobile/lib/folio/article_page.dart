// 文章阅读页：大图头图 + 衬线正文 + 阅读进度 + 字号调节 + 收藏 / 点赞
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../shelf/shelf_share.dart';
import 'articles.dart';
import 'common.dart';

void openArticle(BuildContext context, Article a, Prefs prefs, {String? heroTag}) {
  prefs.addHistory(a.id);
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArticlePage(article: a, prefs: prefs, heroTag: heroTag)));
}

class ArticlePage extends StatefulWidget {
  const ArticlePage({super.key, required this.article, required this.prefs, this.heroTag});
  final Article article;
  final Prefs prefs;
  final String? heroTag;
  @override
  State<ArticlePage> createState() => _ArticlePageState();
}

class _ArticlePageState extends State<ArticlePage> {
  final _scroll = ScrollController();
  final _progress = ValueNotifier<double>(0);
  final _collapsed = ValueNotifier<bool>(false);
  bool _liked = false;
  bool _following = false;

  Article get a => widget.article;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final pos = _scroll.position;
      _progress.value = pos.maxScrollExtent <= 0 ? 0 : (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
      _collapsed.value = pos.pixels > 250;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _progress.dispose();
    _collapsed.dispose();
    super.dispose();
  }

  void _fontSheet() {
    final prefs = widget.prefs;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: prefs,
        builder: (ctx, _) {
          final p = ctx.pal;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('阅读设置', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text)),
                const SizedBox(height: 18),
                Row(children: [
                  Text('A', style: TextStyle(fontFamily: serifFamily, fontSize: 14, color: p.muted)),
                  Expanded(
                    child: Slider(
                      value: prefs.readerScale,
                      min: 0.85,
                      max: 1.3,
                      divisions: 9,
                      activeColor: p.text,
                      inactiveColor: p.line,
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        prefs.setReaderScale(v);
                      },
                    ),
                  ),
                  Text('A', style: TextStyle(fontFamily: serifFamily, fontSize: 24, color: p.text)),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  for (final m in ThemeMode.values)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Pressable(
                          onTap: () => prefs.setThemeMode(m),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: prefs.themeMode == m ? p.text : p.bubble,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              switch (m) { ThemeMode.system => '跟随系统', ThemeMode.light => '日间', ThemeMode.dark => '夜间' },
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: prefs.themeMode == m ? p.bg : p.text),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]),
              ]),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final top = MediaQuery.paddingOf(context).top;
    final related = articles.where((x) => x.id != a.id && (x.category == a.category || x.column == a.column)).take(3).toList();
    return Scaffold(
      body: Stack(children: [
        CustomScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverAppBar(
              pinned: true,
              stretch: true,
              expandedHeight: 340,
              backgroundColor: p.bg,
              leading: _CircleBtn(icon: Icons.arrow_back_rounded, collapsed: _collapsed, onTap: () => Navigator.of(context).maybePop()),
              title: ValueListenableBuilder(
                valueListenable: _collapsed,
                builder: (_, c, _) => AnimatedOpacity(
                  opacity: c ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Text(a.title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text), overflow: TextOverflow.ellipsis),
                ),
              ),
              actions: [
                _CircleBtn(icon: Icons.text_fields_rounded, collapsed: _collapsed, onTap: _fontSheet),
                ListenableBuilder(
                  listenable: widget.prefs,
                  builder: (_, _) {
                    final on = widget.prefs.isBookmarked(a.id);
                    return _CircleBtn(
                      icon: on ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                      collapsed: _collapsed,
                      tint: on ? brand : null,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        widget.prefs.toggleBookmark(a.id);
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(SnackBar(content: Text(on ? '已从书架移除' : '已加入书架'), duration: const Duration(milliseconds: 1200)));
                      },
                    );
                  },
                ),
                _CircleBtn(icon: Icons.ios_share_rounded, collapsed: _collapsed, onTap: () => shareFolioArticle(context, a)),
                const SizedBox(width: 8),
              ],
              flexibleSpace: FlexibleSpaceBar(
                stretchModes: const [StretchMode.zoomBackground],
                background: Stack(fit: StackFit.expand, children: [
                  widget.heroTag != null ? Hero(tag: widget.heroTag!, child: Cover(article: a)) : Cover(article: a),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black.withValues(alpha: 0.28), Colors.transparent, p.bg.withValues(alpha: 0.0), p.bg],
                        stops: const [0, 0.3, 0.75, 1],
                      ),
                    ),
                  ),
                ]),
              ),
            ),
            SliverToBoxAdapter(
              child: ListenableBuilder(
                listenable: widget.prefs,
                builder: (_, _) {
                  final s = widget.prefs.readerScale;
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${a.column} · ${a.category}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: brand, letterSpacing: 0.4)),
                      const SizedBox(height: 10),
                      Text(a.title, style: TextStyle(fontFamily: serifFamily, fontSize: 27 * s, height: 1.32, fontWeight: FontWeight.w800, color: p.text)),
                      const SizedBox(height: 20),
                      Row(children: [
                        Avatar(name: a.author, color: memberColors[a.author.hashCode % memberColors.length], size: 38),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(a.author, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.text)),
                            const SizedBox(height: 2),
                            Text('${a.minutes} 分钟阅读 · ${fmtCount(a.likes)} 人喜欢', style: TextStyle(fontSize: 12, color: p.muted)),
                          ]),
                        ),
                        Pressable(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            setState(() => _following = !_following);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                            decoration: BoxDecoration(
                              color: _following ? Colors.transparent : p.text,
                              border: Border.all(color: _following ? p.line : p.text),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(_following ? '已关注' : '关注', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _following ? p.muted : p.bg)),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
                        decoration: const BoxDecoration(border: Border(left: BorderSide(color: brand, width: 3))),
                        child: Text(a.summary, style: TextStyle(fontFamily: serifFamily, fontSize: 16 * s, height: 1.7, color: p.muted, fontStyle: FontStyle.italic)),
                      ),
                      const SizedBox(height: 22),
                      for (final para in a.body)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 20),
                          child: Text(para, style: TextStyle(fontFamily: serifFamily, fontSize: 17.5 * s, height: 1.95, letterSpacing: 0.3, color: p.text.withValues(alpha: 0.92))),
                        ),
                      const SizedBox(height: 8),
                      Center(child: Text('— 完 —', style: TextStyle(fontSize: 13, color: p.muted, letterSpacing: 4))),
                      const SizedBox(height: 28),
                      Center(
                        child: Pressable(
                          onTap: () {
                            HapticFeedback.mediumImpact();
                            setState(() => _liked = !_liked);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 260),
                            curve: Curves.easeOutBack,
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                            decoration: BoxDecoration(
                              color: _liked ? brand.withValues(alpha: 0.1) : p.panel,
                              border: Border.all(color: _liked ? brand.withValues(alpha: 0.4) : p.line),
                              borderRadius: BorderRadius.circular(30),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 260),
                                transitionBuilder: (c, an) => ScaleTransition(scale: an, child: c),
                                child: Icon(_liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                    key: ValueKey(_liked), size: 20, color: _liked ? brand : p.text),
                              ),
                              const SizedBox(width: 8),
                              Text(fmtCount(a.likes + (_liked ? 1 : 0)), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _liked ? brand : p.text)),
                            ]),
                          ),
                        ),
                      ),
                      const SizedBox(height: 40),
                      if (related.isNotEmpty) ...[
                        Text('继续阅读', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.text)),
                        const SizedBox(height: 14),
                        for (final r in related)
                          Pressable(
                            scale: 0.98,
                            onTap: () => Navigator.of(context).pushReplacement(
                              MaterialPageRoute<void>(builder: (_) => ArticlePage(article: r, prefs: widget.prefs)),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Row(children: [
                                SizedBox(width: 72, height: 54, child: Cover(article: r, radius: 10)),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontFamily: serifFamily, fontSize: 15, height: 1.35, fontWeight: FontWeight.w700, color: p.text)),
                                    const SizedBox(height: 4),
                                    Text('${r.author} · ${r.minutes} 分钟', style: TextStyle(fontSize: 12, color: p.muted)),
                                  ]),
                                ),
                              ]),
                            ),
                          ),
                      ],
                      SizedBox(height: 40 + MediaQuery.paddingOf(context).bottom),
                    ]),
                  );
                },
              ),
            ),
          ],
        ),
        // 阅读进度
        Positioned(
          top: top,
          left: 0,
          right: 0,
          child: ValueListenableBuilder(
            valueListenable: _progress,
            builder: (_, v, _) => Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(widthFactor: v, child: Container(height: 2.5, color: brand)),
            ),
          ),
        ),
      ]),
    );
  }
}

/// 头图上的半透明圆形按钮，折叠后变为普通图标
class _CircleBtn extends StatelessWidget {
  const _CircleBtn({required this.icon, required this.collapsed, required this.onTap, this.tint});
  final IconData icon;
  final ValueNotifier<bool> collapsed;
  final VoidCallback onTap;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ValueListenableBuilder(
      valueListenable: collapsed,
      builder: (_, c, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Pressable(
          onTap: onTap,
          scale: 0.88,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: c ? Colors.transparent : Colors.black.withValues(alpha: 0.28), shape: BoxShape.circle),
            child: Icon(icon, size: 21, color: tint ?? (c ? p.text : Colors.white)),
          ),
        ),
      ),
    );
  }
}
