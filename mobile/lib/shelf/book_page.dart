// 书摊阅读页：从挂载人那里拉取正文（带进度），之后分章阅读、目录跳转、记住读到第几章
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chat/models.dart';
import '../core/prefs.dart';
import '../folio/common.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'book.dart';
import 'book_cover.dart';
import 'shelf_hub.dart';
import 'shelf_share.dart';

void openBook(BuildContext context, {required ShelfHub hub, required Prefs prefs, required BookMeta meta, Member? owner, String? ownerName}) {
  HapticFeedback.lightImpact();
  Navigator.of(context).push(folioRoute(BookPage(hub: hub, prefs: prefs, meta: meta, owner: owner, ownerName: ownerName ?? owner?.name)));
}

class BookPage extends StatefulWidget {
  const BookPage({super.key, required this.hub, required this.prefs, required this.meta, this.owner, this.ownerName});
  final ShelfHub hub;
  final Prefs prefs;
  final BookMeta meta;
  final Member? owner;
  final String? ownerName;
  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  List<Chapter>? _chapters;
  String? _error;
  int _ch = 0;
  final _scroll = ScrollController();
  final _progress = ValueNotifier<double>(0);

  BookMeta get meta => widget.meta;
  double _restoreTo = 0; // 进入时要恢复到的章内位置（像素）
  DateTime _lastSave = DateTime(0);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final pos = _scroll.position;
      _progress.value = pos.maxScrollExtent <= 0 ? 1 : (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
      if (_restoreTo <= 0 && DateTime.now().difference(_lastSave).inMilliseconds > 800) _saveOffset();
    });
    _load();
  }

  void _saveOffset() {
    if (!_scroll.hasClients || _chapters == null) return;
    _lastSave = DateTime.now();
    widget.prefs.setBookOffset(meta.id, _scroll.offset);
  }

  /// 列表是懒加载的，最大滚动距离会随渲染逐步变大：分几帧逐步跳到上次的位置
  void _restore([int tries = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _restoreTo <= 0) return;
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(_restoreTo.clamp(0.0, max));
      if (max >= _restoreTo || tries > 20) {
        _restoreTo = 0;
      } else {
        _restore(tries + 1);
      }
    });
  }

  @override
  void dispose() {
    _saveOffset();
    _scroll.dispose();
    _progress.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      String text;
      final local = await widget.hub.localText(meta.id);
      if (local != null) {
        text = local;
      } else {
        final owner = widget.owner;
        if (owner == null) throw widget.hub.saved.any((s) => s.meta.id == meta.id && s.revoked) ? '对方已下架并收回这本书' : '挂载人已离线，暂时无法阅读';
        text = await widget.hub.fetch(owner, meta);
      }
      final chs = chaptersFor(meta, text);
      if (!mounted) return;
      setState(() {
        _chapters = chs;
        _ch = widget.prefs.bookChapter(meta.id).clamp(0, chs.length - 1);
      });
      _restoreTo = widget.prefs.bookOffset(meta.id);
      _restore();
      widget.prefs.addBookHistory(bookEntry(widget.hub, meta, ownerName: widget.ownerName, ownerCid: widget.owner?.cid));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _go(int i) {
    final chs = _chapters;
    if (chs == null || i < 0 || i >= chs.length) return;
    HapticFeedback.selectionClick();
    setState(() => _ch = i);
    widget.prefs.setBookChapter(meta.id, i);
    widget.prefs.setBookOffset(meta.id, 0);
    _restoreTo = 0;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _toc() {
    final chs = _chapters;
    if (chs == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final p = ctx.pal;
        return SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.7,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 10),
              child: Text('目录 · 共 ${chs.length} 章', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text)),
            ),
            Expanded(
              child: ListView.builder(
                controller: ScrollController(initialScrollOffset: (_ch - 3).clamp(0, chs.length) * 48.0),
                itemCount: chs.length,
                itemExtent: 48,
                itemBuilder: (_, i) => InkWell(
                  onTap: () {
                    Navigator.pop(ctx);
                    _go(i);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Row(children: [
                      if (i == _ch) Container(width: 4, height: 16, margin: const EdgeInsets.only(right: 10), decoration: BoxDecoration(color: brand, borderRadius: BorderRadius.circular(2))),
                      Expanded(
                        child: Text(chs[i].title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, fontWeight: i == _ch ? FontWeight.w700 : FontWeight.w400, color: i == _ch ? brand : p.text)),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final chs = _chapters;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.bg,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(meta.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: serifFamily, fontSize: 16.5, fontWeight: FontWeight.w700, color: p.text)),
          if (chs != null && !meta.isArticle)
            Text(chs[_ch].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.muted)),
        ]),
        actions: [
          ListenableBuilder(
            listenable: widget.prefs,
            builder: (context, _) {
              final fav = widget.prefs.isBookFav(meta.id);
              return IconButton(
                tooltip: fav ? '取消收藏' : '收藏',
                onPressed: () {
                  HapticFeedback.selectionClick();
                  widget.prefs.toggleBookFav(bookEntry(widget.hub, meta, ownerName: widget.ownerName, ownerCid: widget.owner?.cid));
                },
                icon: Icon(fav ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, color: fav ? brand : p.text),
              );
            },
          ),
          IconButton(
            tooltip: '推荐给圈子里的人',
            onPressed: () => shareBook(context, widget.hub, meta, ownerCid: widget.owner?.cid),
            icon: Icon(Icons.ios_share_rounded, color: p.text),
          ),
          if (chs != null && chs.length > 1) IconButton(onPressed: _toc, icon: Icon(Icons.format_list_bulleted_rounded, color: p.text)),
          IconButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              final v = widget.prefs.readerScale;
              widget.prefs.setReaderScale(v >= 1.25 ? 0.85 : v + 0.1);
            },
            icon: Icon(Icons.text_fields_rounded, color: p.text),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2.5),
          child: ValueListenableBuilder(
            valueListenable: _progress,
            builder: (_, v, _) => Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: chs == null ? 0 : v, child: Container(height: 2.5, color: brand))),
          ),
        ),
      ),
      body: chs == null ? _loading(p) : _reader(p, chs),
    );
  }

  Widget _loading(Palette p) {
    return ListenableBuilder(
      listenable: widget.hub,
      builder: (context, _) {
        final t = widget.hub.transferOf(meta.id);
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 48),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 150,
                height: 220,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.16), blurRadius: 24, offset: const Offset(0, 10))],
                  ),
                  child: BookCover(title: meta.title, cover: meta.cover, byline: widget.ownerName),
                ),
              ),
              const SizedBox(height: 28),
              if (_error != null) ...[
                Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: p.muted)),
                const SizedBox(height: 16),
                if (widget.owner?.online == true)
                  OutlinedButton(
                    onPressed: _load,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.text,
                      side: BorderSide(color: p.line),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
                    ),
                    child: const Text('重试'),
                  ),
              ] else ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(value: t == null || t.parts.isEmpty ? null : t.progress, minHeight: 3, color: brand, backgroundColor: p.line),
                ),
                const SizedBox(height: 12),
                Text(
                  t == null || t.parts.isEmpty ? '正在向 ${widget.ownerName ?? '对方'} 借阅…' : '正在接收 ${(t.progress * 100).round()}%',
                  style: TextStyle(fontSize: 13, color: p.muted),
                ),
                const SizedBox(height: 6),
                Text('${fmtWords(meta.words)} · 端到端加密传输', style: TextStyle(fontSize: 11.5, color: p.muted.withValues(alpha: 0.7))),
              ],
            ]),
          ),
        );
      },
    );
  }

  Widget _reader(Palette p, List<Chapter> chs) {
    final c = chs[_ch];
    return ListenableBuilder(
      listenable: widget.prefs,
      builder: (context, _) {
        final s = widget.prefs.readerScale;
        final blocks = toBlocks(c.body, meta.fmt);
        // 文章开头的一级标题和文章名相同时不重复显示
        if (meta.isArticle && blocks.isNotEmpty && blocks.first.kind == BlockKind.heading && blocks.first.text == meta.title) blocks.removeAt(0);
        final body = TextStyle(fontFamily: serifFamily, fontSize: 17.5 * s, height: 1.95, letterSpacing: 0.3, color: p.text.withValues(alpha: 0.92));
        return ListView.builder(
          key: ValueKey(_ch),
          controller: _scroll,
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(24, 18, 24, 40 + MediaQuery.paddingOf(context).bottom),
          itemCount: blocks.length + 2,
          itemBuilder: (_, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 26, top: 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (_ch == 0) ...[
                    Text(meta.isArticle ? '读者圈文章 · ${widget.ownerName ?? ''} · ${fmtWords(meta.words)}' : '${widget.ownerName ?? ''} 的书摊 · ${fmtWords(meta.words)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand, letterSpacing: 0.4)),
                    const SizedBox(height: 10),
                  ],
                  Text(c.title, style: TextStyle(fontFamily: serifFamily, fontSize: 24 * s, height: 1.35, fontWeight: FontWeight.w800, color: p.text)),
                ]),
              );
            }
            if (i == blocks.length + 1) return _pager(p, chs);
            final b = blocks[i - 1];
            return switch (b.kind) {
              BlockKind.heading => Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 14),
                  child: Text(b.text, style: TextStyle(fontFamily: serifFamily, fontSize: (b.level <= 2 ? 21 : 18.5) * s, height: 1.45, fontWeight: FontWeight.w800, color: p.text)),
                ),
              BlockKind.rule => Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: Center(child: Text('· · ·', style: TextStyle(color: p.muted, letterSpacing: 6)))),
              BlockKind.quote => Container(
                  margin: const EdgeInsets.only(bottom: 18),
                  padding: const EdgeInsets.fromLTRB(14, 2, 0, 2),
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: brand.withValues(alpha: 0.6), width: 3))),
                  child: Text(b.text, style: body.copyWith(color: p.muted, fontSize: 16 * s)),
                ),
              BlockKind.item => Padding(
                  padding: const EdgeInsets.only(bottom: 10, left: 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('•  ', style: body.copyWith(color: brand)),
                    Expanded(child: Text(b.text, style: body)),
                  ]),
                ),
              BlockKind.para => Padding(padding: const EdgeInsets.only(bottom: 18), child: Text(meta.fmt == 'md' ? b.text : '　　${b.text}', style: body)),
            };
          },
        );
      },
    );
  }

  Widget _pager(Palette p, List<Chapter> chs) {
    Widget btn(String label, int to, {bool primary = false}) {
      final ok = to >= 0 && to < chs.length;
      return Expanded(
        child: Pressable(
          onTap: ok ? () => _go(to) : null,
          child: Opacity(
            opacity: ok ? 1 : 0.35,
            child: Container(
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: primary ? p.text : p.panel,
                border: Border.all(color: primary ? p.text : p.line),
                borderRadius: BorderRadius.circular(23),
              ),
              child: Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: primary ? p.bg : p.text)),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(children: [
        if (_ch == chs.length - 1) ...[
          Text('— 完 —', style: TextStyle(fontSize: 13, color: p.muted, letterSpacing: 4)),
          const SizedBox(height: 22),
        ],
        if (chs.length > 1) Row(children: [
          btn('上一章', _ch - 1),
          const SizedBox(width: 12),
          if (chs.length > 1) ...[
            Pressable(
              onTap: _toc,
              child: Text('${_ch + 1} / ${chs.length}', style: TextStyle(fontSize: 13, color: p.muted, fontFeatures: const [FontFeature.tabularFigures()])),
            ),
            const SizedBox(width: 12),
          ],
          btn('下一章', _ch + 1, primary: true),
        ]),
      ]),
    );
  }
}
