// 书架：收藏 / 最近阅读（两列封面网格）+ 我的书摊 / 其他人（读者圈书摊）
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

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.prefs, required this.hub, required this.onExplore});
  final Prefs prefs;
  final ShelfHub hub;
  final VoidCallback onExplore;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.prefs, widget.hub]),
      builder: (context, _) {
        final ids = _tab == 0 ? widget.prefs.bookmarks : widget.prefs.history;
        final list = ids.map(articleById).whereType<Article>().toList();
        final others = widget.hub.peerBookCount;
        return CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                LargeTitle(overline: '${widget.prefs.bookmarks.length} 篇收藏 · ${widget.prefs.history.length} 篇读过', title: '书架'),
                UnderlineTabs(
                  tabs: ['收藏', '最近阅读', '我的书摊', others > 0 ? '其他人 $others' : '其他人'],
                  badges: {3: others > 0},
                  index: _tab,
                  onChanged: (i) {
                    HapticFeedback.selectionClick();
                    setState(() => _tab = i);
                  },
                ),
              ]),
            ),
          ),
          if (_tab == 2)
            ...myStallSlivers(context, widget.hub, widget.prefs, widget.hub.chat.entered)
          else if (_tab == 3)
            ...othersSlivers(context, widget.hub, widget.prefs, widget.hub.chat.entered)
          else if (list.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(40, 20, 40, 120),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Opacity(opacity: 0.9, child: Image.asset('assets/illustrations/empty-offline.png', width: 220)),
                  const SizedBox(height: 18),
                  Text(_tab == 0 ? '书架还是空的' : '还没有阅读记录', style: TextStyle(fontFamily: serifFamily, fontSize: 20, fontWeight: FontWeight.w700, color: p.text)),
                  const SizedBox(height: 8),
                  Text(_tab == 0 ? '读到喜欢的文章，点右上角的书签收藏' : '去发现页挑一篇读读吧', style: TextStyle(fontSize: 13.5, color: p.muted)),
                  const SizedBox(height: 22),
                  OutlinedButton(
                    onPressed: widget.onExplore,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.text,
                      side: BorderSide(color: p.line),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                    ),
                    child: const Text('去发现'),
                  ),
                ]),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 120),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 22, crossAxisSpacing: 14, childAspectRatio: 0.66),
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final a = list[i];
                  return Pressable(
                    scale: 0.97,
                    onTap: () => openArticle(context, a, widget.prefs, heroTag: 'lib-$_tab-${a.id}'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 16, offset: const Offset(0, 6))],
                          ),
                          child: Hero(tag: 'lib-$_tab-${a.id}', child: Cover(article: a, radius: 16)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontFamily: serifFamily, fontSize: 14.5, height: 1.35, fontWeight: FontWeight.w700, color: p.text)),
                      const SizedBox(height: 4),
                      Text('${a.author} · ${a.minutes} 分钟', style: TextStyle(fontSize: 11.5, color: p.muted)),
                    ]),
                  );
                },
              ),
            ),
        ]);
      },
    );
  }
}
