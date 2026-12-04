// 圈子：创建 / 加入弹层、圈子详情页（圈子号、本圈昵称、成员、退出）
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/models.dart';
import '../core/prefs.dart';
import '../folio/common.dart';
import '../ui/chat_page.dart';
import '../ui/settings_page.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'circle_hub.dart';
import 'identity.dart';

/// 打开某个圈子里的会话（群聊或私信）
void openCircleConv(BuildContext context, CircleHub hub, Prefs prefs, Circle c, String conv) {
  HapticFeedback.selectionClick();
  hub.focus = c.chat;
  c.chat.switchConv(conv);
  Navigator.of(context).push(folioRoute(ChatPage(chat: c.chat, prefs: prefs, conv: conv, onLeave: (ctx) => confirmLeaveCircle(ctx, hub, c))));
}

Future<void> confirmLeaveCircle(BuildContext context, CircleHub hub, Circle c) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('退出「${c.displayName}」？'),
      content: const Text('这个圈子里的所有消息会立即清除。之后可以凭圈子号重新加入，你在圈子里的身份不变。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), style: TextButton.styleFrom(foregroundColor: ctx.pal.bad), child: const Text('退出')),
      ],
    ),
  );
  if (ok != true) return;
  if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  await hub.leave(c);
}

/// 创建 / 加入圈子的底部弹层；返回加入成功的圈子
Future<Circle?> showCircleSheet(BuildContext context, CircleHub hub, {bool join = false}) => showModalBottomSheet<Circle>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CircleSheet(hub: hub, join: join),
    );

class _CircleSheet extends StatefulWidget {
  const _CircleSheet({required this.hub, required this.join});
  final CircleHub hub;
  final bool join;
  @override
  State<_CircleSheet> createState() => _CircleSheetState();
}

class _CircleSheetState extends State<_CircleSheet> {
  late bool _join = widget.join;
  final _a = TextEditingController(); // 加入：圈子号；创建：圈子名
  late final _nick = TextEditingController(text: widget.hub.account?.username ?? '');
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_join) _pasteHint();
  }

  /// 剪贴板里正好是圈子号：自动填上
  Future<void> _pasteHint() async {
    final d = await Clipboard.getData('text/plain');
    final t = d?.text?.trim() ?? '';
    if (_a.text.isEmpty && isCircleCode(normalizeCircleCode(t)) && mounted) setState(() => _a.text = normalizeCircleCode(t));
  }

  @override
  void dispose() {
    _a.dispose();
    _nick.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    final a = _a.text.trim(), nick = _nick.text.trim();
    if (_join && a.length < 4) return setState(() => _error = '请输入圈子号');
    if (!_join && a.isEmpty) return setState(() => _error = '给圈子起个名字');
    if (nick.isEmpty) return setState(() => _error = '填写你在这个圈子里的昵称');
    setState(() => (_busy = true, _error = null));
    try {
      final c = _join ? await widget.hub.join(code: a, nick: nick) : await widget.hub.create(name: a, nick: nick);
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.pop(context, c);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Padding(
      padding: EdgeInsets.fromLTRB(22, 8, 22, 22 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<bool>(
          segments: const [ButtonSegment(value: false, label: Text('创建圈子')), ButtonSegment(value: true, label: Text('加入圈子'))],
          selected: {_join},
          showSelectedIcon: false,
          onSelectionChanged: _busy
              ? null
              : (v) {
                  _a.clear();
                  setState(() => (_join = v.first, _error = null));
                  if (_join) _pasteHint();
                },
        ),
        const SizedBox(height: 20),
        Text(_join ? '圈子号' : '圈子名', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.text)),
        const SizedBox(height: 8),
        TextField(
          controller: _a,
          enabled: !_busy,
          autofocus: true,
          maxLength: _join ? 64 : 24,
          autocorrect: false,
          textCapitalization: _join ? TextCapitalization.characters : TextCapitalization.none,
          style: _join ? const TextStyle(fontFamily: monoFamily, fontSize: 16, letterSpacing: 1) : null,
          decoration: InputDecoration(hintText: _join ? 'XXXX-XXXX-XXXX-XXXX' : '例如：周末读书会', counterText: ''),
        ),
        const SizedBox(height: 14),
        Text('我在这个圈子的昵称', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.text)),
        const SizedBox(height: 8),
        TextField(
          controller: _nick,
          enabled: !_busy,
          maxLength: 24,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => _go(),
          decoration: const InputDecoration(hintText: '每个圈子可以不同', counterText: ''),
        ),
        const SizedBox(height: 10),
        Text(
          _join ? '圈子号由圈主提供。旧版本的会话口令也可以直接填在这里。' : '创建后会生成圈子号，发给想邀请的人即可。服务器不保存圈子名，它只在圈内成员之间加密同步。',
          style: TextStyle(fontSize: 12.5, height: 1.5, color: p.muted),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: p.bad, fontSize: 13.5)),
        ],
        const SizedBox(height: 18),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: _busy
              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: p.muted))
              : Text(_join ? '加入' : '创建'),
        ),
      ]),
    );
  }
}

/// 圈子详情
class CirclePage extends StatelessWidget {
  const CirclePage({super.key, required this.hub, required this.prefs, required this.circle});
  final CircleHub hub;
  final Prefs prefs;
  final Circle circle;

  Future<void> _edit(BuildContext context, {required String title, required String initial, required int max, required Future<void> Function(String) save}) async {
    final ctl = TextEditingController(text: initial);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctl, autofocus: true, maxLength: max, onSubmitted: (s) => Navigator.pop(ctx, s)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('保存')),
        ],
      ),
    );
    ctl.dispose();
    if (v != null && v.trim().isNotEmpty) await save(v);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = circle;
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final chat = c.chat;
        final labels = chat.labels();
        final peers = chat.members.values.toList()..sort((a, b) => (b.online ? 1 : 0) - (a.online ? 1 : 0));
        return Scaffold(
          appBar: AppBar(title: Text(c.displayName)),
          body: ListView(padding: const EdgeInsets.fromLTRB(0, 4, 0, 40), children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: p.panel, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.line)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('圈子号', style: TextStyle(fontSize: 12.5, color: p.muted, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  SelectableText(c.code, style: TextStyle(fontFamily: monoFamily, fontSize: 20, letterSpacing: 1.2, color: p.text, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  Row(children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: c.code));
                        HapticFeedback.lightImpact();
                        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('圈子号已复制，发给想邀请的人')));
                      },
                      icon: const Icon(Icons.copy_rounded, size: 17),
                      label: const Text('复制'),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text('拿到圈子号的人都能加入，请只发给信任的人', style: TextStyle(fontSize: 12, color: p.muted, height: 1.4))),
                  ]),
                ]),
              ),
            ),
            _tile(context, Icons.drive_file_rename_outline_rounded, '圈子名', c.name.isEmpty ? '未命名' : c.name,
                () => _edit(context, title: '圈子名', initial: c.name, max: 24, save: (v) => hub.rename(c, v))),
            _tile(context, Icons.badge_outlined, '我在本圈的昵称', c.nick, () => _edit(context, title: '本圈昵称', initial: c.nick, max: 24, save: (v) => hub.setNick(c, v))),
            _tile(context, Icons.tag_rounded, '我在本圈的编号', chat.cid.isEmpty ? '—' : '#${shortTag(chat.cid)}', null),
            _tile(context, Icons.tune_rounded, '圈子与通知设置', null,
                () => Navigator.of(context).push(folioRoute(SettingsPage(chat: chat, prefs: prefs, onLeave: () => confirmLeaveCircle(context, hub, c))))),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
              child: Text('成员 · ${chat.online} 人在线', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.muted)),
            ),
            if (peers.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 22), child: Text('还没有其他人，把圈子号发给朋友吧', style: TextStyle(color: p.muted, fontSize: 13.5))),
            for (final m in peers)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 22),
                leading: Avatar(name: labels[m.cid]?.text ?? m.name, color: memberColors[labels[m.cid]?.colorIndex ?? 0], size: 40),
                title: Text(labels[m.cid]?.text ?? m.name),
                subtitle: Text('#${shortTag(m.cid)} · ${m.online ? '在线' : '离线'}', style: TextStyle(color: p.muted, fontSize: 12.5)),
                trailing: Icon(Icons.chat_bubble_outline_rounded, color: p.muted, size: 20),
                onTap: () => openCircleConv(context, hub, prefs, c, dmConv(m.cid)),
              ),
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: p.bad, minimumSize: const Size.fromHeight(46)),
                onPressed: () => confirmLeaveCircle(context, hub, c),
                child: const Text('退出这个圈子'),
              ),
            ),
          ]),
        );
      },
    );
  }

  Widget _tile(BuildContext context, IconData icon, String title, String? value, VoidCallback? onTap) {
    final p = context.pal;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 22),
      leading: Icon(icon, color: p.text),
      title: Text(title),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (value != null) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: Text(value, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted))),
        if (onTap != null) Icon(Icons.chevron_right_rounded, color: p.muted),
      ]),
      onTap: onTap,
    );
  }
}
