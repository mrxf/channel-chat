// 消息：未登录时引导登录；登录后是跨圈子的统一私信列表（私信优先），其次是各圈子的群聊
//
// 列表刻意不展示消息预览，只显示「n 条新消息」，避免旁人从列表看到内容
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/chat_controller.dart';
import '../chat/models.dart';
import '../circle/circle_hub.dart';
import '../circle/circle_pages.dart';
import '../core/prefs.dart';
import '../ui/login_page.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'articles.dart';
import 'common.dart';

class InboxPage extends StatefulWidget {
  const InboxPage({super.key, required this.hub, required this.prefs});
  final CircleHub hub;
  final Prefs prefs;
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _Dm {
  _Dm(this.c, this.m, this.name, this.color, this.unread);
  final Circle c;
  final Member m;
  final String name;
  final int color;
  final int unread;
}

class _InboxPageState extends State<InboxPage> {
  int _tab = 0;
  String? _filter; // 只看某个圈子（圈子号）
  CircleHub get hub => widget.hub;

  void _login() => Navigator.of(context).push(folioRoute(LoginPage(hub: hub, prefs: widget.prefs)));

  Future<void> _add({bool join = false}) async {
    final c = await showCircleSheet(context, hub, join: join);
    if (c != null && mounted) Navigator.of(context).push(folioRoute(CirclePage(hub: hub, prefs: widget.prefs, circle: c)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: !hub.signedIn
            ? _guest(context)
            : hub.circles.isEmpty
                ? _noCircle(context)
                : _list(context),
      ),
    );
  }

  Widget _empty(BuildContext context, {required Key key, required String title, required String body, required List<Widget> actions}) {
    final p = context.pal;
    return SafeArea(
      key: key,
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const LargeTitle(title: '消息'),
        Expanded(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(36, 0, 36, 110),
            // 撑满宽度再居中：外层 Column 是左对齐的，不撑满时整块会贴在左边
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.center, children: [
              Image.asset('assets/illustrations/empty-inbox.png', width: 220),
              const SizedBox(height: 20),
              Text(title, style: TextStyle(fontFamily: serifFamily, fontSize: 22, fontWeight: FontWeight.w700, color: p.text)),
              const SizedBox(height: 10),
              Text(body, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.6, color: p.muted)),
              const SizedBox(height: 26),
              ...actions,
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _guest(BuildContext context) => _empty(
        context,
        key: const ValueKey('guest'),
        title: '登录读者圈',
        body: '和志同道合的读者讨论文章、互发私信。\n登录后，消息会出现在这里。',
        actions: [
          if (hub.restoring)
            const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
          else
            SizedBox(width: 200, child: FilledButton(onPressed: _login, child: const Text('登录'))),
        ],
      );

  Widget _noCircle(BuildContext context) => _empty(
        context,
        key: const ValueKey('none'),
        title: '还没有圈子',
        body: '创建一个圈子，把圈子号发给朋友；\n或者输入别人给你的圈子号加入。',
        actions: [
          SizedBox(width: 200, child: FilledButton(onPressed: () => _add(), child: const Text('创建圈子'))),
          const SizedBox(height: 10),
          SizedBox(width: 200, child: OutlinedButton(onPressed: () => _add(join: true), child: const Text('加入圈子'))),
        ],
      );

  Widget _list(BuildContext context) {
    final p = context.pal;
    final shown = hub.circles.where((c) => _filter == null || c.code == _filter).toList();
    if (shown.isEmpty && _filter != null) _filter = null;
    final dms = <_Dm>[];
    for (final c in shown) {
      if (!c.online) continue;
      final labels = c.chat.labels();
      for (final m in c.chat.members.values) {
        if (!m.online && c.chat.convItems(dmConv(m.cid)).isEmpty) continue;
        final l = labels[m.cid];
        dms.add(_Dm(c, m, l?.text ?? m.name, l?.colorIndex ?? 0, c.chat.unreadIn(dmConv(m.cid))));
      }
    }
    dms.sort((a, b) {
      final u = b.unread.compareTo(a.unread);
      if (u != 0) return u;
      final o = (b.m.online ? 1 : 0) - (a.m.online ? 1 : 0);
      return o != 0 ? o : a.name.compareTo(b.name);
    });
    final onlineCircles = hub.circles.where((c) => c.online && c.chat.conn == ConnState.online).length;
    final multi = hub.circles.length > 1;
    return SafeArea(
      key: const ValueKey('list'),
      bottom: false,
      child: CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
        SliverToBoxAdapter(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            LargeTitle(
              overline: onlineCircles > 0 ? '$onlineCircles 个圈子在线' : '正在连接…',
              title: '消息',
              actions: [
                IconButton(tooltip: '创建 / 加入圈子', onPressed: () => _add(), icon: Icon(Icons.add_circle_outline_rounded, color: p.text)),
              ],
            ),
            UnderlineTabs(
              tabs: const ['私信', '通知'],
              index: _tab,
              badges: {0: hub.unreadTotal > 0},
              onChanged: (i) {
                HapticFeedback.selectionClick();
                setState(() => _tab = i);
              },
            ),
            if (_tab == 0 && multi)
              SizedBox(
                height: 46,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(18, 8, 18, 4), children: [
                  _chip(context, '全部', null, hub.unreadTotal),
                  for (final c in hub.circles) _chip(context, c.displayName, c.code, c.online ? c.chat.unreadTotal : 0),
                ]),
              ),
            const SizedBox(height: 4),
          ]),
        ),
        if (_tab == 0) ...[
          _section(context, '私信'),
          if (dms.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 2, 22, 6),
                child: Text('圈子里有人上线后，点他就能私聊', style: TextStyle(fontSize: 13.5, color: p.muted)),
              ),
            ),
          SliverList.builder(
            itemCount: dms.length,
            itemBuilder: (_, i) {
              final d = dms[i];
              final state = !d.m.online ? '离线' : (d.m.hasCap('dm') ? '在线' : '在线 · 版本较旧，暂不支持私信');
              return _ConvRow(
                leading: Avatar(name: d.name, color: memberColors[d.color], size: 50),
                title: d.name,
                subtitle: multi ? '${d.c.displayName} · $state' : state,
                unread: d.unread,
                online: d.m.online,
                onTap: () => openCircleConv(context, hub, widget.prefs, d.c, dmConv(d.m.cid)),
              );
            },
          ),
          _section(context, '圈子'),
          SliverList.builder(
            itemCount: shown.length,
            itemBuilder: (_, i) {
              final c = shown[i];
              final others = c.chat.onlineMembers.length;
              final sub = c.connecting
                  ? '正在连接…'
                  : !c.online
                      ? (c.error != null ? '连接失败 · 点击重试' : '未连接 · 点击重试')
                      : c.chat.conn != ConnState.online
                          ? '网络不稳定，正在重连…'
                          : others > 0
                              ? '${others + 1} 人在线 · 我是 ${c.nick}'
                              : '只有你在线 · 我是 ${c.nick}';
              return _ConvRow(
                leading: Container(
                  width: 50,
                  height: 50,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: p.text, borderRadius: BorderRadius.circular(16)),
                  child: Text(c.displayName.characters.first, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: p.bg)),
                ),
                title: c.displayName,
                subtitle: sub,
                unread: c.online ? c.chat.unreadIn(group) : 0,
                online: null,
                onTap: () => c.online ? openCircleConv(context, hub, widget.prefs, c, group) : hub.connect(c),
                onLongPress: () => Navigator.of(context).push(folioRoute(CirclePage(hub: hub, prefs: widget.prefs, circle: c))),
                trailing: IconButton(
                  tooltip: '圈子详情',
                  onPressed: () => Navigator.of(context).push(folioRoute(CirclePage(hub: hub, prefs: widget.prefs, circle: c))),
                  icon: Icon(Icons.more_horiz_rounded, color: p.muted),
                ),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ] else
          SliverList.builder(itemCount: _notices.length, itemBuilder: (_, i) => _NoticeRow(n: _notices[i], prefs: widget.prefs)),
      ]),
    );
  }

  Widget _section(BuildContext context, String t) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 6),
          child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: context.pal.muted, letterSpacing: 0.5)),
        ),
      );

  Widget _chip(BuildContext context, String label, String? code, int unread) {
    final p = context.pal;
    final sel = _filter == code;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Row(mainAxisSize: MainAxisSize.min, children: [
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 120), child: Text(label, overflow: TextOverflow.ellipsis)),
          if (unread > 0) ...[const SizedBox(width: 5), Container(width: 7, height: 7, decoration: const BoxDecoration(color: brand, shape: BoxShape.circle))],
        ]),
        selected: sel,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        labelStyle: TextStyle(fontSize: 13, color: sel ? p.bg : p.text),
        selectedColor: p.text,
        onSelected: (_) {
          HapticFeedback.selectionClick();
          setState(() => _filter = code);
        },
      ),
    );
  }
}

class _ConvRow extends StatelessWidget {
  const _ConvRow({required this.leading, required this.title, required this.subtitle, required this.unread, required this.online, required this.onTap, this.onLongPress, this.trailing});
  final Widget leading;
  final String title, subtitle;
  final int unread;
  final bool? online;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: EdgeInsets.fromLTRB(22, 11, trailing != null ? 8 : 22, 11),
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
          ?trailing,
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
