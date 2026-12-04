// 书 / 文章的推荐卡片：分享到圈子里的群聊或私聊，对方点开直接借阅；以及收藏 / 最近阅读里的书怎么重新打开
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/chat_controller.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../folio/article_page.dart';
import '../folio/articles.dart';
import '../folio/common.dart';
import '../ui/theme.dart';
import 'book.dart';
import 'book_cover.dart';
import 'book_page.dart';
import 'shelf_hub.dart';

/// 收藏 / 最近阅读里存的条目：书的元数据 + 书主名字和成员 ID（不含正文）
Map<String, dynamic> bookEntry(ShelfHub hub, BookMeta meta, {String? ownerName, String? ownerCid}) {
  final mine = hub.mine.any((m) => m.id == meta.id);
  return {
    ...meta.toJson(),
    'owner': mine ? '我' : (ownerName ?? ''),
    if ((mine ? hub.chat.cid : ownerCid) != null) 'ownerCid': mine ? hub.chat.cid : ownerCid,
  };
}

void _snack(BuildContext context, String msg) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(milliseconds: 1800)));

/// 打开一本书：本机有正文直接读；否则找当前圈子里在线的书主借阅
void openBookEntry(BuildContext context, ShelfHub hub, Prefs prefs, BookMeta meta, {String ownerName = '', String? ownerCid}) {
  if (hub.mine.any((m) => m.id == meta.id)) {
    openBook(context, hub: hub, prefs: prefs, meta: meta, ownerName: '我');
    return;
  }
  final revoked = hub.saved.any((s) => s.meta.id == meta.id && s.revoked);
  if (revoked) {
    _snack(context, '${ownerName.isEmpty ? '书主' : ownerName} 已下架这本书');
    return;
  }
  if (hub.hasLocal(meta.id)) {
    openBook(context, hub: hub, prefs: prefs, meta: meta, ownerName: ownerName);
    return;
  }
  Member? owner;
  for (final s in hub.peers) {
    if (s.books.any((b) => b.id == meta.id)) owner = s.member;
  }
  if (owner == null && ownerCid != null) {
    final m = hub.chat.members[ownerCid];
    if (m != null && m.online) owner = m;
  }
  if (owner == null) {
    _snack(context, '${ownerName.isEmpty ? '书主' : ownerName} 现在不在线，上线后才能借阅');
    return;
  }
  openBook(context, hub: hub, prefs: prefs, meta: meta, owner: owner);
}

/// 选择发给谁：群聊或在线的某个人
Future<void> shareBook(BuildContext context, ShelfHub hub, BookMeta meta, {String? ownerCid}) async {
  final chat = hub.chat;
  final mine = hub.mine.any((m) => m.id == meta.id);
  final owner = mine ? chat.cid : ownerCid;
  if (!chat.entered) {
    _snack(context, '先进入一个圈子');
    return;
  }
  if (owner == null) {
    _snack(context, '书主不在线，暂时不能推荐这本');
    return;
  }
  final conv = await _pickConv(context, chat, '把《${meta.title}》推荐给');
  if (conv == null || !context.mounted) return;
  final card = {'k': meta.isArticle ? 'article' : 'book', 'meta': meta.toJson(), 'owner': owner};
  final text = '${meta.isArticle ? '推荐文章' : '推荐一本书'}《${meta.title}》';
  if (chat.sendCard(conv, card, text)) {
    HapticFeedback.selectionClick();
    _snack(context, '已发送');
  }
}

/// 分享拾页自带的文章：对方本机就有正文，卡片里只带文章 ID
Future<void> shareFolioArticle(BuildContext context, Article a) async {
  final chat = ShelfHub.current?.chat;
  if (chat == null || !chat.entered) {
    _snack(context, '先进入一个圈子');
    return;
  }
  final conv = await _pickConv(context, chat, '把《${a.title}》推荐给');
  if (conv == null || !context.mounted) return;
  if (chat.sendCard(conv, {'k': 'folio', 'id': a.id}, '推荐文章《${a.title}》')) {
    HapticFeedback.selectionClick();
    _snack(context, '已发送');
  }
}

/// 选择发给谁：群聊或圈子里在线的某个人
Future<String?> _pickConv(BuildContext context, ChatController chat, String title) {
  final people = chat.onlineMembers.where((p) => p.hasCap('dm')).toList();
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final p = ctx.pal;
      Widget row(String conv, String title, String sub, Widget lead) => ListTile(
            leading: lead,
            title: Text(title, style: TextStyle(fontSize: 15, color: p.text)),
            subtitle: Text(sub, style: TextStyle(fontSize: 12, color: p.muted)),
            onTap: () => Navigator.pop(ctx, conv),
          );
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.6),
          child: ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.text)),
            ),
            row(group, '群聊', '圈子里所有人都能看到', CircleAvatar(backgroundColor: p.bubble, child: Icon(Icons.groups_rounded, color: p.text, size: 20))),
            for (final m in people)
              row(dmConv(m.cid), chat.labelOf(m).text, '私聊', CircleAvatar(backgroundColor: p.bubble, child: Text(m.name.characters.first.toUpperCase(), style: TextStyle(color: p.text)))),
            const SizedBox(height: 8),
          ]),
        ),
      );
    },
  );
}

/// 聊天里的推荐卡片
class BookCardView extends StatelessWidget {
  const BookCardView({super.key, required this.it, required this.chat});
  final ChatItem it;
  final ChatController chat;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final card = it.card!;
    if (card['k'] == 'folio') return _folioCard(context, p, card['id'] as String);
    final meta = BookMeta.sanitize(card['meta']);
    if (meta == null) return Text(it.text ?? '', style: TextStyle(fontSize: 15, color: p.text));
    final ownerCid = card['owner'] as String;
    final ownerMember = chat.members[ownerCid];
    final ownerName = ownerCid == chat.cid ? '我' : (ownerMember != null ? chat.labelOf(ownerMember).text : '');
    return GestureDetector(
      onTap: () {
        final hub = ShelfHub.current;
        if (hub == null) return;
        openBookEntry(context, hub, chat.prefs, meta, ownerName: ownerName, ownerCid: ownerCid);
      },
      child: Container(
        width: 250,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: p.panel, border: Border.all(color: p.line), borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 56,
            height: meta.isArticle ? 56 : 82,
            child: BookCover(title: meta.isArticle ? '' : meta.title, cover: meta.cover, radius: 8),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(meta.isArticle ? '推荐文章' : '推荐书籍', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: brand, letterSpacing: 0.3)),
              const SizedBox(height: 3),
              Text(meta.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: serifFamily, fontSize: 15, height: 1.3, fontWeight: FontWeight.w700, color: p.text)),
              const SizedBox(height: 4),
              Text(
                [if (ownerName.isNotEmpty) ownerName == '我' ? '我的书摊' : '$ownerName 的书摊', fmtWords(meta.words), if (!meta.isArticle && meta.chapters > 1) '${meta.chapters} 章'].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: p.muted),
              ),
              const SizedBox(height: 6),
              Text('点击阅读 ›', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _folioCard(BuildContext context, Palette p, String id) {
    final a = articleById(id);
    if (a == null) return Text(it.text ?? '', style: TextStyle(fontSize: 15, color: p.text));
    return GestureDetector(
      onTap: () => openArticle(context, a, chat.prefs),
      child: Container(
        width: 250,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: p.panel, border: Border.all(color: p.line), borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 64, height: 64, child: Cover(article: a, radius: 8)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('推荐文章', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: brand, letterSpacing: 0.3)),
              const SizedBox(height: 3),
              Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: serifFamily, fontSize: 15, height: 1.3, fontWeight: FontWeight.w700, color: p.text)),
              const SizedBox(height: 4),
              Text('${a.author} · ${a.minutes} 分钟', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.muted)),
              const SizedBox(height: 6),
              Text('点击阅读 ›', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text)),
            ]),
          ),
        ]),
      ),
    );
  }
}
