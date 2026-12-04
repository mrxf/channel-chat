// 搜索：热门标签 + 标题 / 作者 / 专栏实时过滤
import 'package:flutter/material.dart';

import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'articles.dart';
import 'discover_page.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.prefs});
  final Prefs prefs;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _q = TextEditingController();
  static const _hot = ['城市散步', '手冲咖啡', '设计', '芯片', '星空', '黑胶', '建筑', '植物'];

  @override
  void initState() {
    super.initState();
    _q.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final q = _q.text.trim();
    final res = q.isEmpty
        ? const <Article>[]
        : articles.where((a) => '${a.title}${a.summary}${a.author}${a.column}${a.body.join()}'.contains(q)).toList();
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _q,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(fontSize: 15.5, color: p.text),
                  decoration: InputDecoration(
                    hintText: '搜索文章、作者、专栏',
                    prefixIcon: Icon(Icons.search_rounded, color: p.muted),
                    fillColor: p.bubble,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(foregroundColor: p.text),
                child: const Text('取消', style: TextStyle(fontSize: 15)),
              ),
            ]),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: q.isEmpty
                  ? ListView(key: const ValueKey('hot'), padding: const EdgeInsets.fromLTRB(22, 18, 22, 0), children: [
                      Text('热门搜索', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text)),
                      const SizedBox(height: 14),
                      Wrap(spacing: 10, runSpacing: 10, children: [
                        for (final (i, h) in _hot.indexed)
                          Pressable(
                            onTap: () => _q.text = h,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(color: p.panel, border: Border.all(color: p.line), borderRadius: BorderRadius.circular(20)),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                if (i < 3) ...[Text('${i + 1}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: brand)), const SizedBox(width: 6)],
                                Text(h, style: TextStyle(fontSize: 13.5, color: p.text)),
                              ]),
                            ),
                          ),
                      ]),
                    ])
                  : res.isEmpty
                      ? Center(key: const ValueKey('none'), child: Text('没有找到相关文章', style: TextStyle(color: p.muted)))
                      : ListView.builder(
                          key: ValueKey('r$q'),
                          itemCount: res.length,
                          itemBuilder: (_, i) => ArticleRow(article: res[i], prefs: widget.prefs, divider: i != res.length - 1),
                        ),
            ),
          ),
        ]),
      ),
    );
  }
}
