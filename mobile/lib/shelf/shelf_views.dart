// 书摊在发现页 / 书架里的展示：发现页的「读者圈书摊」横滑区、书架的「我的书摊」「其他人」两栏
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'book.dart';
import 'book_cover.dart';
import 'book_page.dart';
import 'shelf_hub.dart';
import 'shelf_share.dart';

/// 封面卡片：封面 + 书名 + 副标题
class BookTile extends StatelessWidget {
  const BookTile({super.key, required this.meta, required this.sub, this.byline, this.onTap, this.onLongPress, this.dim = false, this.badge});
  final BookMeta meta;
  final String sub;
  final String? byline;
  final VoidCallback? onTap, onLongPress;
  final bool dim;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Pressable(
      scale: 0.97,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 14, offset: const Offset(0, 6))],
                ),
                child: BookCover(title: meta.title, cover: meta.cover, byline: byline, dim: dim),
              ),
            ),
            if (badge != null)
              Positioned(
                right: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(10)),
                  child: Text(badge!, style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600)),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 9),
        Text(meta.title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontFamily: serifFamily, fontSize: 14, fontWeight: FontWeight.w700, color: dim ? p.muted : p.text)),
        const SizedBox(height: 3),
        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.muted)),
      ]),
    );
  }
}

/* ================================================================
 *  发现页：读者圈书摊（只在登录读者圈且有人挂书时出现）
 * ================================================================ */

class ShelfStrip extends StatelessWidget {
  const ShelfStrip({super.key, required this.hub, required this.prefs});
  final ShelfHub hub;
  final Prefs prefs;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final p = context.pal;
        final shelves = hub.peers.where((s) => s.books.any((b) => !b.isArticle)).toList();
        if (shelves.isEmpty) return const SizedBox.shrink();
        final items = [for (final s in shelves) for (final b in s.books) if (!b.isArticle) (s: s, b: b)];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('读者圈书摊', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: p.text)),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text('${shelves.length} 人在摆 · ${items.length} 本', style: TextStyle(fontSize: 12, color: p.muted)),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 2, 22, 0),
            child: Text('书在他们手机上，在线时才能借阅', style: TextStyle(fontSize: 12, color: p.muted.withValues(alpha: 0.8))),
          ),
          SizedBox(
            height: 232,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 4),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) {
                final it = items[i];
                return SizedBox(
                  width: 116,
                  child: BookTile(
                    meta: it.b,
                    byline: it.s.member.name,
                    sub: '${it.s.member.name} · ${fmtWords(it.b.words)}',
                    badge: hub.hasLocal(it.b.id) ? '已借' : null,
                    onTap: () => openBook(context, hub: hub, prefs: prefs, meta: it.b, owner: it.s.member),
                  ),
                );
              },
            ),
          ),
        ]);
      },
    );
  }
}

/* ================================================================
 *  发现页：读者圈文章（插在「为你推荐」最前面，样式和内置文章一致）
 * ================================================================ */

class PeerArticles extends StatelessWidget {
  const PeerArticles({super.key, required this.hub, required this.prefs});
  final ShelfHub hub;
  final Prefs prefs;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final p = context.pal;
        final items = [for (final s in hub.peers) for (final b in s.books) if (b.isArticle) (s: s, b: b)];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(children: [
          for (final it in items)
            InkWell(
              onTap: () => openBook(context, hub: hub, prefs: prefs, meta: it.b, owner: it.s.member),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
                child: Column(children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('读者圈 · ${it.s.member.name}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: brand, letterSpacing: 0.3)),
                        const SizedBox(height: 6),
                        Text(it.b.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontFamily: serifFamily, fontSize: 17.5, height: 1.38, fontWeight: FontWeight.w700, color: p.text)),
                        const SizedBox(height: 6),
                        Text(it.b.intro, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: p.muted)),
                      ]),
                    ),
                    const SizedBox(width: 14),
                    SizedBox(width: 72, height: 96, child: BookCover(title: '', cover: it.b.cover, radius: 12)),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Text('${it.s.member.name} · ${fmtWords(it.b.words)}', style: TextStyle(fontSize: 12, color: p.muted)),
                    const Spacer(),
                    if (hub.hasLocal(it.b.id)) Text('已读过', style: TextStyle(fontSize: 12, color: p.muted)),
                  ]),
                  const SizedBox(height: 18),
                  Divider(height: 0.6, thickness: 0.6, color: p.line),
                ]),
              ),
            ),
        ]);
      },
    );
  }
}

/* ================================================================
 *  书架：我的书摊
 * ================================================================ */

const _grid = SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 20, crossAxisSpacing: 14, childAspectRatio: 0.52);

List<Widget> myStallSlivers(BuildContext context, ShelfHub hub, Prefs prefs, bool entered) {
  final p = context.pal;
  Future<void> mount({bool article = false}) async {
    final msg = await hub.mountFromPicker(article: article);
    if (msg != null && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(milliseconds: 1800)));
    }
  }

  return [
    SliverToBoxAdapter(
      child: Container(
        margin: const EdgeInsets.fromLTRB(18, 14, 18, 4),
        padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
        decoration: BoxDecoration(color: p.panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.line)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('把本地小说、文章摆上书摊', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: p.text)),
              const SizedBox(height: 4),
              Text(
                entered
                    ? '支持 txt / md，只存在你手机上；你在线时同房间的人能看到。文章限 3 万字，会出现在发现页的文章流里'
                    : '支持 txt / md。登录读者圈后，同房间的人才能看到',
                style: TextStyle(fontSize: 12.5, height: 1.45, color: p.muted),
              ),
              const SizedBox(height: 12),
              Row(children: [
                FilledButton(
                  onPressed: mount,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    backgroundColor: p.text,
                    foregroundColor: p.bg,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  ),
                  child: const Text('挂书籍'),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: () => mount(article: true),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    foregroundColor: p.text,
                    side: BorderSide(color: p.line),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  ),
                  child: const Text('发文章'),
                ),
              ]),
            ]),
          ),
        ]),
      ),
    ),
    if (hub.mine.isNotEmpty)
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 120),
        sliver: SliverGrid.builder(
          gridDelegate: _grid,
          itemCount: hub.mine.length,
          itemBuilder: (context, i) {
            final b = hub.mine[i];
            return BookTile(
              meta: b,
              sub: b.isArticle ? '文章 · ${fmtWords(b.words)}' : '${fmtWords(b.words)} · ${b.chapters} 章',
              byline: '我的书摊',
              badge: b.isArticle ? '文章' : null,
              onTap: () => openBook(context, hub: hub, prefs: prefs, meta: b, ownerName: '我'),
              onLongPress: () => _editSheet(context, hub, b),
            );
          },
        ),
      )
    else
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(40, 50, 40, 120),
          child: Column(children: [
            Icon(Icons.auto_stories_outlined, size: 44, color: p.muted.withValues(alpha: 0.5)),
            const SizedBox(height: 12),
            Text('书摊还空着', style: TextStyle(fontFamily: serifFamily, fontSize: 18, fontWeight: FontWeight.w700, color: p.text)),
            const SizedBox(height: 6),
            Text('长按书可以改书名、换封面或下架（下架会收回别人借走的副本）', style: TextStyle(fontSize: 12.5, color: p.muted)),
          ]),
        ),
      ),
  ];
}

Future<void> _editSheet(BuildContext context, ShelfHub hub, BookMeta b) async {
  HapticFeedback.mediumImpact();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _EditSheet(hub: hub, book: b),
  );
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.hub, required this.book});
  final ShelfHub hub;
  final BookMeta book;
  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final _title = TextEditingController(text: widget.book.title);
  late int _cover = widget.book.cover;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('编辑书摊上的书', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text)),
            const SizedBox(height: 14),
            TextField(
              controller: _title,
              maxLength: maxTitle,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: '书名（只改显示名，原文件不动）'),
            ),
            const SizedBox(height: 6),
            Text('封面', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.muted)),
            const SizedBox(height: 10),
            SizedBox(
              height: 128,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: coverCount,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (_, i) => GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _cover = i);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 84,
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: i == _cover ? brand : Colors.transparent, width: 2),
                    ),
                    child: BookCover(title: _title.text.trim().isEmpty ? widget.book.title : _title.text, cover: i, radius: 8),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(children: [
              TextButton.icon(
                onPressed: () async {
                  await widget.hub.unmount(widget.book.id);
                  if (context.mounted) Navigator.pop(context);
                },
                style: TextButton.styleFrom(foregroundColor: p.bad),
                icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
                label: const Text('下架并收回'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () async {
                  await widget.hub.edit(widget.book.id, title: _title.text, cover: _cover);
                  if (context.mounted) Navigator.pop(context);
                },
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  backgroundColor: p.text,
                  foregroundColor: p.bg,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                ),
                child: const Text('保存'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

/* ================================================================
 *  书架：其他人
 * ================================================================ */

List<Widget> othersSlivers(BuildContext context, ShelfHub hub, Prefs prefs, bool entered) {
  final p = context.pal;
  final shelves = hub.peers;
  final online = {for (final s in shelves) for (final b in s.books) b.id};
  final offlineSaved = hub.saved.where((s) => !online.contains(s.meta.id)).toList();

  Widget header(String title, String sub) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text))),
          const SizedBox(width: 8),
          Padding(padding: const EdgeInsets.only(bottom: 1.5), child: Text(sub, style: TextStyle(fontSize: 12, color: p.muted))),
        ]),
      );

  final out = <Widget>[];
  if (shelves.isEmpty && offlineSaved.isEmpty) {
    out.add(SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(40, 20, 40, 120),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.storefront_outlined, size: 46, color: p.muted.withValues(alpha: 0.5)),
          const SizedBox(height: 14),
          Text(entered ? '现在没人在摆书摊' : '登录读者圈后才能看到', style: TextStyle(fontFamily: serifFamily, fontSize: 19, fontWeight: FontWeight.w700, color: p.text)),
          const SizedBox(height: 8),
          Text(entered ? '同圈子的人挂上小说并在线时，会出现在这里' : '书摊只对同一个圈子的人可见', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: p.muted)),
        ]),
      ),
    ));
    return out;
  }
  for (final s in shelves) {
    out.add(SliverToBoxAdapter(child: header('${s.member.name} 的书摊', '在线 · ${s.books.length} 本')));
    out.add(SliverPadding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
      sliver: SliverGrid.builder(
        gridDelegate: _grid,
        itemCount: s.books.length,
        itemBuilder: (context, i) {
          final b = s.books[i];
          return BookTile(
            meta: b,
            byline: s.member.name,
            sub: b.isArticle ? '文章 · ${fmtWords(b.words)}' : '${fmtWords(b.words)} · ${b.chapters} 章',
            badge: hub.hasLocal(b.id) ? '已借' : (b.isArticle ? '文章' : null),
            onTap: () => openBook(context, hub: hub, prefs: prefs, meta: b, owner: s.member),
            onLongPress: () => _peerBookMenu(context, hub, prefs, b, s.member),
          );
        },
      ),
    ));
  }
  if (offlineSaved.isNotEmpty) {
    out.add(SliverToBoxAdapter(child: header('借过的书', '离线可读 · 书主下架后会被收回 · 长按删除，不再借阅')));
    out.add(SliverPadding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
      sliver: SliverGrid.builder(
        gridDelegate: _grid,
        itemCount: offlineSaved.length,
        itemBuilder: (context, i) {
          final sv = offlineSaved[i];
          return BookTile(
            meta: sv.meta,
            byline: sv.owner,
            dim: sv.revoked,
            badge: sv.revoked ? '已收回' : null,
            sub: sv.revoked ? '${sv.owner} 已下架删除' : '${sv.owner} · ${fmtWords(sv.meta.words)}',
            onTap: sv.revoked
                ? () => ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(content: Text('${sv.owner} 已下架这本书，本机正文已删除'), duration: const Duration(milliseconds: 1800)))
                : () => openBook(context, hub: hub, prefs: prefs, meta: sv.meta, ownerName: sv.owner),
            onLongPress: () async {
              HapticFeedback.mediumImpact();
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text('删除《${sv.meta.title}》？'),
                  content: const Text('删除本机保存的副本，不再借阅。书主再上线时可以重新借。'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
                    TextButton(onPressed: () => Navigator.pop(ctx, true), style: TextButton.styleFrom(foregroundColor: ctx.pal.bad), child: const Text('删除')),
                  ],
                ),
              );
              if (ok == true) hub.removeSaved(sv.meta.id);
            },
          );
        },
      ),
    ));
  }
  out.add(const SliverToBoxAdapter(child: SizedBox(height: 120)));
  return out;
}

/// 圈子书籍里别人的书：长按推荐给别人；已借的可以删除本机副本、不再借阅
Future<void> _peerBookMenu(BuildContext context, ShelfHub hub, Prefs prefs, BookMeta b, Member owner) async {
  HapticFeedback.mediumImpact();
  final borrowed = hub.saved.any((s) => s.meta.id == b.id);
  final fav = prefs.isBookFav(b.id);
  final act = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.ios_share_rounded), title: const Text('推荐给圈子里的人'), onTap: () => Navigator.pop(ctx, 'share')),
        ListTile(leading: Icon(fav ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined), title: Text(fav ? '取消收藏' : '收藏'), onTap: () => Navigator.pop(ctx, 'fav')),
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
      shareBook(context, hub, b, ownerCid: owner.cid);
    case 'fav':
      prefs.toggleBookFav(bookEntry(hub, b, ownerName: owner.name, ownerCid: owner.cid));
    case 'delete':
      await hub.removeSaved(b.id);
  }
}
