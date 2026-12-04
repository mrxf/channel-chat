// 书架：圈子书籍（同圈子的人在挂的书 + 借过的书）/ 我的书摊 / 收藏 / 最近阅读（书籍 + 文章）
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/prefs.dart';
import '../shelf/book.dart';
import '../shelf/shelf_hub.dart';
import '../shelf/shelf_share.dart';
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
        // 0 圈子书籍 · 1 我的书摊 · 2 收藏 · 3 最近阅读
        final ids = _tab == 2 ? widget.prefs.bookmarks : widget.prefs.history;
        final list = ids.map(articleById).whereType<Article>().toList();
        final books = _tab == 2 ? widget.prefs.bookFavs : widget.prefs.bookHistory;
        final others = widget.hub.peerBookCount;
        return CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                LargeTitle(overline: '${widget.prefs.bookmarks.length} 篇收藏 · ${widget.prefs.history.length} 篇读过', title: '书架'),
                UnderlineTabs(
                  tabs: [others > 0 ? '圈子书籍 $others' : '圈子书籍', '我的书摊', '收藏', '最近阅读'],
                  badges: {0: others > 0},
                  index: _tab,
                  onChanged: (i) {
                    HapticFeedback.selectionClick();
                    setState(() => _tab = i);
                  },
                ),
              ]),
            ),
          ),
          if (_tab == 1)
            ...myStallSlivers(context, widget.hub, widget.prefs, widget.hub.chat.entered)
          else if (_tab == 0)
            ...othersSlivers(context, widget.hub, widget.prefs, widget.hub.chat.entered)
          else if (list.isEmpty && books.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(40, 20, 40, 120),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Opacity(opacity: 0.9, child: Image.asset('assets/illustrations/empty-offline.png', width: 220)),
                  const SizedBox(height: 18),
                  Text(_tab == 2 ? '书架还是空的' : '还没有阅读记录', style: TextStyle(fontFamily: serifFamily, fontSize: 20, fontWeight: FontWeight.w700, color: p.text)),
                  const SizedBox(height: 8),
                  Text(_tab == 2 ? '读到喜欢的文章或书，点右上角的书签收藏' : '去发现页挑一篇读读吧', style: TextStyle(fontSize: 13.5, color: p.muted)),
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
          else ...[
            if (books.isNotEmpty) ...[
              _header(p, '书籍', '${books.length} 本 · 长按管理'),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 20, crossAxisSpacing: 14, childAspectRatio: 0.52),
                  itemCount: books.length,
                  itemBuilder: (context, i) => _bookTile(context, books[i]),
                ),
              ),
            ],
            if (list.isNotEmpty && books.isNotEmpty) _header(p, '文章', '${list.length} 篇'),
            if (list.isNotEmpty) SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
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
            const SliverToBoxAdapter(child: SizedBox(height: 120)),
          ],
        ]);
      },
    );
  }

  Widget _header(Palette p, String title, String sub) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text)),
            const SizedBox(width: 8),
            Padding(padding: const EdgeInsets.only(bottom: 1.5), child: Text(sub, style: TextStyle(fontSize: 12, color: p.muted))),
          ]),
        ),
      );

  /// 收藏 / 最近阅读里的书：点开借阅或直接读；长按 = 推荐 / 移出列表 / 删除本机副本
  Widget _bookTile(BuildContext context, Map<String, dynamic> e) {
    final meta = BookMeta.sanitize(e);
    if (meta == null) return const SizedBox.shrink();
    final hub = widget.hub;
    final owner = e['owner'] is String ? e['owner'] as String : '';
    final ownerCid = e['ownerCid'] is String ? e['ownerCid'] as String : null;
    final revoked = hub.saved.any((s) => s.meta.id == meta.id && s.revoked);
    final local = hub.hasLocal(meta.id);
    final key = _tab == 2 ? 'bookFavs' : 'bookHistory';
    return BookTile(
      meta: meta,
      byline: owner,
      dim: revoked,
      badge: revoked ? '已收回' : (local && owner != '我' ? '已借' : (meta.isArticle ? '文章' : null)),
      sub: owner.isEmpty ? fmtWords(meta.words) : '$owner · ${fmtWords(meta.words)}',
      onTap: () => openBookEntry(context, hub, widget.prefs, meta, ownerName: owner, ownerCid: ownerCid),
      onLongPress: () async {
        HapticFeedback.mediumImpact();
        final borrowed = hub.saved.any((s) => s.meta.id == meta.id);
        final act = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (ctx) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(leading: const Icon(Icons.ios_share_rounded), title: const Text('推荐给圈子里的人'), onTap: () => Navigator.pop(ctx, 'share')),
              ListTile(leading: const Icon(Icons.playlist_remove_rounded), title: Text(_tab == 2 ? '取消收藏' : '从最近阅读中移除'), onTap: () => Navigator.pop(ctx, 'remove')),
              if (borrowed)
                ListTile(
                  leading: Icon(Icons.delete_outline_rounded, color: ctx.pal.bad),
                  title: Text('删除本机副本，不再借阅', style: TextStyle(color: ctx.pal.bad)),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
              const SizedBox(height: 8),
            ]),
          ),
        );
        if (!context.mounted) return;
        switch (act) {
          case 'share':
            shareBook(context, hub, meta, ownerCid: ownerCid);
          case 'remove':
            widget.prefs.removeBookEntry(key, meta.id);
          case 'delete':
            await hub.removeSaved(meta.id);
        }
      },
    );
  }
}
