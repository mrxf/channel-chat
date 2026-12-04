// 消息：未加入时引导登录「读者圈」；加入后是私信列表 + 互动通知
//
// 私信列表刻意不展示消息预览，只显示「n 条新消息」，避免旁人从列表看到内容
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/chat_controller.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/chat_page.dart';
import '../ui/login_page.dart';
import '../ui/settings_page.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'articles.dart';
import 'auto_login.dart';
import 'common.dart';

class InboxPage extends StatefulWidget {
  const InboxPage({super.key, required this.chat, required this.prefs, required this.auto, required this.onLeave});
  final ChatController chat;
  final Prefs prefs;
  final AutoLogin auto;
  final Future<void> Function(BuildContext) onLeave;
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  int _tab = 0;
  ChatController get chat => widget.chat;

  void _openConv(String conv) {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(folioRoute(ChatPage(chat: chat, prefs: widget.prefs, conv: conv, onLeave: widget.onLeave)));
  }

  void _login() => Navigator.of(context).push(folioRoute(LoginPage(chat: chat, prefs: widget.prefs)));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([chat, widget.auto]),
      builder: (context, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: chat.entered ? _list(context) : _guest(context),
      ),
    );
  }

  Widget _guest(BuildContext context) {
    final p = context.pal;
    return SafeArea(
      key: const ValueKey('guest'),
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const LargeTitle(title: '消息'),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(36, 0, 36, 110),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Image.asset('assets/illustrations/empty-inbox.png', width: 240),
              const SizedBox(height: 20),
              Text('加入读者圈', style: TextStyle(fontFamily: serifFamily, fontSize: 22, fontWeight: FontWeight.w700, color: p.text)),
              const SizedBox(height: 10),
              Text('和志同道合的读者讨论文章、互发私信。\n登录后，消息与互动通知会出现在这里。',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.6, color: p.muted)),
              const SizedBox(height: 26),
              if (widget.auto.busy)
                Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.muted)),
                  const SizedBox(width: 10),
                  Text('正在连接读者圈…', style: TextStyle(fontSize: 14, color: p.muted)),
                ])
              else ...[
                if (widget.auto.state == AutoLoginState.failed) ...[
                  Text('自动登录失败：${widget.auto.error ?? ''}', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: p.bad)),
                  const SizedBox(height: 14),
                  SizedBox(width: 200, child: FilledButton(onPressed: widget.auto.tryJoin, child: const Text('重新连接'))),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _login, style: TextButton.styleFrom(foregroundColor: p.muted), child: const Text('修改登录信息')),
                ] else
                  SizedBox(width: 200, child: FilledButton(onPressed: _login, child: const Text('登录 / 加入'))),
              ],
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _list(BuildContext context) {
    final p = context.pal;
    final labels = chat.labels();
    final dms = chat.members.values.where((m) => m.online || chat.convItems(dmConv(m.cid)).isNotEmpty).toList()
      ..sort((a, b) {
        final u = chat.unreadIn(dmConv(b.cid)).compareTo(chat.unreadIn(dmConv(a.cid)));
        if (u != 0) return u;
        final o = (b.online ? 1 : 0) - (a.online ? 1 : 0);
        return o != 0 ? o : a.seq.compareTo(b.seq);
      });
    final others = chat.onlineMembers.length;
    final online = chat.conn == ConnState.online;
    return SafeArea(
      key: const ValueKey('list'),
      bottom: false,
      child: CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
        SliverToBoxAdapter(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            LargeTitle(
              overline: online ? (chat.serverName.isNotEmpty ? chat.serverName : '读者圈') : '正在连接…',
              title: '消息',
              actions: [
                IconButton(
                  tooltip: '圈子设置',
                  onPressed: () => Navigator.of(context).push(folioRoute(SettingsPage(chat: chat, prefs: widget.prefs, onLeave: () => widget.onLeave(context)))),
                  icon: Icon(Icons.tune_rounded, color: p.text),
                ),
              ],
            ),
            UnderlineTabs(
              tabs: const ['私信', '通知'],
              index: _tab,
              badges: {0: chat.unreadTotal > 0},
              onChanged: (i) {
                HapticFeedback.selectionClick();
                setState(() => _tab = i);
              },
            ),
            const SizedBox(height: 6),
          ]),
        ),
        if (_tab == 0) ...[
          SliverToBoxAdapter(
            child: _ConvRow(
              leading: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(color: p.text, borderRadius: BorderRadius.circular(16)),
                child: Icon(Icons.auto_stories_rounded, size: 24, color: p.bg),
              ),
              title: '读者圈 · 公共讨论',
              subtitle: others > 0 ? '${others + 1} 位读者在线' : '等待其他读者加入',
              unread: chat.unreadIn(group),
              online: null,
              onTap: () => _openConv(group),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 6),
              child: Text('私信', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.muted, letterSpacing: 0.5)),
            ),
          ),
          if (dms.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 6, 22, 0),
                child: Text('其他读者上线后会出现在这里', style: TextStyle(fontSize: 13.5, color: p.muted)),
              ),
            ),
          SliverList.builder(
            itemCount: dms.length,
            itemBuilder: (_, i) {
              final m = dms[i];
              final l = labels[m.cid];
              final name = l?.text ?? m.name;
              return _ConvRow(
                leading: Avatar(name: name, color: memberColors[l?.colorIndex ?? 0], size: 50),
                title: name,
                subtitle: !m.online ? '离线' : (m.hasCap('dm') ? '在线' : '在线 · 版本较旧，暂不支持私信'),
                unread: chat.unreadIn(dmConv(m.cid)),
                online: m.online,
                onTap: () => _openConv(dmConv(m.cid)),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ] else
          SliverList.builder(itemCount: _notices.length, itemBuilder: (_, i) => _NoticeRow(n: _notices[i], prefs: widget.prefs)),
      ]),
    );
  }
}

class _ConvRow extends StatelessWidget {
  const _ConvRow({required this.leading, required this.title, required this.subtitle, required this.unread, required this.online, required this.onTap});
  final Widget leading;
  final String title, subtitle;
  final int unread;
  final bool? online;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
        child: Row(children: [
          Stack(clipBehavior: Clip.none, children: [
            leading,
            if (online != null)
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: 13,
                  height: 13,
                  decoration: BoxDecoration(color: online! ? p.good : p.line, shape: BoxShape.circle, border: Border.all(color: p.bg, width: 2.5)),
                ),
              ),
          ]),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text), overflow: TextOverflow.ellipsis),
              const SizedBox(height: 3),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  unread > 0 ? '$unread 条新消息' : subtitle,
                  key: ValueKey('$unread$subtitle'),
                  style: TextStyle(fontSize: 13, color: unread > 0 ? p.text.withValues(alpha: 0.75) : p.muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
          ),
          AnimatedScale(
            scale: unread > 0 ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutBack,
            child: Container(
              constraints: const BoxConstraints(minWidth: 20),
              height: 20,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: brand, borderRadius: BorderRadius.circular(10)),
              child: Text(unread > 99 ? '99+' : '$unread', style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      ),
    );
  }
}

/* ---------------- 互动通知（本地示例） ---------------- */

class _Notice {
  const _Notice(this.who, this.action, this.articleId, this.when, this.icon);
  final String who, action, articleId, when;
  final IconData icon;
}

const _notices = [
  _Notice('苏木', '赞了你收藏的文章', 'a02', '刚刚', Icons.favorite_rounded),
  _Notice('陈默', '发布了新文章', 'a10', '12 分钟前', Icons.edit_note_rounded),
  _Notice('林一舟', '回复了你在文章下的评论', 'a01', '1 小时前', Icons.mode_comment_rounded),
  _Notice('拾页编辑部', '本周精选已更新，共 12 篇', 'a03', '今天 08:00', Icons.auto_awesome_rounded),
  _Notice('周衡', '发布了新文章', 'a04', '昨天', Icons.edit_note_rounded),
  _Notice('何溪', '关注了你', 'a05', '2 天前', Icons.person_add_alt_1_rounded),
];

class _NoticeRow extends StatelessWidget {
  const _NoticeRow({required this.n, required this.prefs});
  final _Notice n;
  final Prefs prefs;
  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final a = articleById(n.articleId)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Stack(clipBehavior: Clip.none, children: [
          Avatar(name: n.who, color: memberColors[n.who.hashCode % memberColors.length], size: 44),
          Positioned(
            right: -3,
            bottom: -3,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: brand, shape: BoxShape.circle, border: Border.all(color: p.bg, width: 2)),
              child: Icon(n.icon, size: 10, color: Colors.white),
            ),
          ),
        ]),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(
              TextSpan(children: [
                TextSpan(text: n.who, style: TextStyle(fontWeight: FontWeight.w700, color: p.text)),
                TextSpan(text: ' ${n.action}'),
              ]),
              style: TextStyle(fontSize: 14.5, height: 1.4, color: p.text.withValues(alpha: 0.8)),
            ),
            const SizedBox(height: 4),
            Text('《${a.title}》', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: p.muted)),
            const SizedBox(height: 4),
            Text(n.when, style: TextStyle(fontSize: 11.5, color: p.muted.withValues(alpha: 0.8))),
          ]),
        ),
        const SizedBox(width: 10),
        SizedBox(width: 52, height: 52, child: Cover(article: a, radius: 10)),
      ]),
    );
  }
}
