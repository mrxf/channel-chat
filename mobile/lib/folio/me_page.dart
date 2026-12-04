// 我的：个人卡片、阅读数据、阅读偏好、隐私、读者圈账户
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../circle/circle_hub.dart';
import '../core/prefs.dart';
import '../core/version.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'common.dart';

class MePage extends StatelessWidget {
  const MePage({super.key, required this.hub, required this.prefs, required this.onSignOut, required this.onOpenInbox});
  final CircleHub hub;
  final Prefs prefs;
  final Future<void> Function(BuildContext) onSignOut;
  final VoidCallback onOpenInbox;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ListenableBuilder(
      listenable: Listenable.merge([prefs, hub]),
      builder: (context, _) {
        final acc = hub.account;
        final name = acc?.username ?? '读者';
        final live = hub.circles.where((c) => c.online).length;
        final minutes = prefs.history.length * 6;
        return ListView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(0, MediaQuery.paddingOf(context).top, 0, 120),
          children: [
            const LargeTitle(title: '我的'),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p.line, width: 1.5)),
                  child: Avatar(name: name, color: brand, size: 62),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: p.text)),
                    const SizedBox(height: 4),
                    Row(children: [
                      if (acc != null) ...[
                        StatusDot(color: live > 0 ? p.good : const Color(0xFFE0A030), size: 7),
                        const SizedBox(width: 6),
                        Text('ID ${acc.uid}', style: TextStyle(fontSize: 13, color: p.text, fontFamily: monoFamily, letterSpacing: 0.8)),
                        Text('  ·  ${hub.circles.length} 个圈子', style: TextStyle(fontSize: 13, color: p.muted)),
                      ] else
                        Text('未登录读者圈', style: TextStyle(fontSize: 13, color: p.muted)),
                    ]),
                  ]),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 18),
                decoration: BoxDecoration(color: p.panel, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.line)),
                child: Row(children: [
                  _stat(context, '${prefs.bookmarks.length}', '收藏'),
                  _vline(p),
                  _stat(context, '${prefs.history.length}', '读过'),
                  _vline(p),
                  _stat(context, '$minutes', '阅读分钟'),
                ]),
              ),
            ),
            _group(context, '阅读', [
              _Tile(
                icon: Icons.text_fields_rounded,
                title: '正文字号',
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  _miniBtn(context, Icons.remove_rounded, () => prefs.setReaderScale(prefs.readerScale - 0.05)),
                  SizedBox(width: 44, child: Text('${(prefs.readerScale * 100).round()}%', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: p.text))),
                  _miniBtn(context, Icons.add_rounded, () => prefs.setReaderScale(prefs.readerScale + 0.05)),
                ]),
              ),
              _Tile(
                icon: Icons.dark_mode_outlined,
                title: '外观',
                value: switch (prefs.themeMode) { ThemeMode.system => '跟随系统', ThemeMode.light => '日间', ThemeMode.dark => '夜间' },
                onTap: () => prefs.setThemeMode(ThemeMode.values[(prefs.themeMode.index + 1) % 3]),
              ),
            ]),
            _group(context, '隐私', [
              _Tile(
                icon: Icons.visibility_off_outlined,
                title: '离开时回到首页',
                subtitle: '切到后台或锁屏后，再次打开显示发现页',
                trailing: Switch(value: prefs.autoHide, onChanged: prefs.setAutoHide),
              ),
            ]),
            _group(context, '读者圈', [
              if (acc == null) _Tile(icon: Icons.login_rounded, title: '登录读者圈', onTap: onOpenInbox),
              if (acc != null) ...[
                _Tile(icon: Icons.dns_outlined, title: '服务器', value: acc.server),
                _Tile(icon: Icons.groups_2_outlined, title: '我的圈子', value: '${hub.circles.length} 个', onTap: onOpenInbox),
                _Tile(icon: Icons.logout_rounded, title: '退出登录', danger: true, onTap: () => onSignOut(context)),
              ],
            ]),
            _group(context, '关于', [
              _Tile(icon: Icons.info_outline_rounded, title: '关于拾页', value: 'v$appVersion', onTap: () => _about(context)),
            ]),
          ],
        );
      },
    );
  }

  void _about(BuildContext context) {
    HapticFeedback.selectionClick();
    showAboutDialog(
      context: context,
      applicationName: '拾页',
      applicationVersion: appVersion,
      applicationLegalese: '每天几篇好文章，慢慢读。',
    );
  }

  Widget _vline(Palette p) => Container(width: 1, height: 28, color: p.line);

  Widget _stat(BuildContext context, String n, String label) {
    final p = context.pal;
    return Expanded(
      child: Column(children: [
        Text(n, style: TextStyle(fontFamily: serifFamily, fontSize: 22, fontWeight: FontWeight.w700, color: p.text)),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: 12, color: p.muted)),
      ]),
    );
  }

  Widget _miniBtn(BuildContext context, IconData icon, VoidCallback onTap) => Pressable(
        haptic: true,
        onTap: onTap,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(color: context.pal.bubble, shape: BoxShape.circle),
          child: Icon(icon, size: 16, color: context.pal.text),
        ),
      );

  Widget _group(BuildContext context, String title, List<Widget> tiles) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.muted, letterSpacing: 0.5)),
        ),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: p.panel, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.line)),
          child: Column(children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) Divider(height: 0.6, thickness: 0.6, indent: 52, color: p.line),
              tiles[i],
            ],
          ]),
        ),
      ]),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.title, this.subtitle, this.value, this.trailing, this.onTap, this.danger = false});
  final IconData icon;
  final String title;
  final String? subtitle, value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final c = danger ? p.bad : p.text;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(children: [
          Icon(icon, size: 21, color: c),
          const SizedBox(width: 15),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: 15, color: c)),
              if (subtitle != null) ...[const SizedBox(height: 2), Text(subtitle!, style: TextStyle(fontSize: 12, color: p.muted))],
            ]),
          ),
          if (value != null) Text(value!, style: TextStyle(fontSize: 13.5, color: p.muted)),
          ?trailing,
          if (onTap != null && trailing == null) Icon(Icons.chevron_right_rounded, size: 20, color: p.muted),
        ]),
      ),
    );
  }
}
