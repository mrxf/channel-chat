// 书摊阅读页：从挂载人那里拉取正文（带进度）后沉浸式阅读
//   - 默认只显示正文；点屏幕中间呼出顶栏（返回、书名）和底部面板（章节进度、目录、字号、翻页方式、收藏、推荐）
//   - 三种翻页方式：连续滚动（一章读完直接滚进下一章）/ 左右翻页 / 仿真翻书（掀起页角、沿折线翻过去）
//   - 阅读位置按「章节 + 章内比例」保存，换翻页方式、改字号都能回到原处

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../chat/models.dart';
import '../core/prefs.dart';
import '../folio/common.dart';
import '../ui/theme.dart';
import 'book.dart';
import 'book_cover.dart';
import 'page_curl.dart';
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

/// 分页后的一页：若干段文字（段落可能被切到下一页继续）
class _Seg {
  const _Seg(this.text, this.kind, this.level, {this.gap = 0});
  final String text;
  final BlockKind kind; // heading 用标题样式，其余用正文样式
  final int level;
  final double gap; // 段后间距
}

class _BookPageState extends State<BookPage> with TickerProviderStateMixin {
  List<Chapter>? _chapters;
  String? _error;
  int _ch = 0; // 当前章
  double _frac = 0; // 章内位置 0~1
  bool _ui = false; // 顶栏 / 底部面板是否显示
  String? _panel; // 底部面板展开的子项：font / mode

  BookMeta get meta => widget.meta;
  String get _mode => widget.prefs.readerMode;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _load();
  }

  @override
  void dispose() {
    _save();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scroll.dispose();
    _turn.dispose();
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
        _frac = widget.prefs.bookFrac(meta.id);
      });
      _openScrollAt(_ch, _frac);
      widget.prefs.addBookHistory(bookEntry(widget.hub, meta, ownerName: widget.ownerName, ownerCid: widget.owner?.cid));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _save() {
    if (_chapters == null) return;
    widget.prefs.setBookChapter(meta.id, _ch);
    widget.prefs.setBookFrac(meta.id, _frac);
  }

  /// 跳到某章某位置（目录、上一章 / 下一章、进度条）
  void _jump(int ch, [double frac = 0]) {
    final chs = _chapters;
    if (chs == null) return;
    ch = ch.clamp(0, chs.length - 1);
    HapticFeedback.selectionClick();
    setState(() {
      _ch = ch;
      _frac = frac;
      _pageIdx = null;
    });
    _save();
    if (_mode == 'scroll') _openScrollAt(ch, frac);
  }

  /* ================================================================
   *  正文样式（滚动和分页用同一套，分页测量才准确）
   * ================================================================ */
  TextStyle _body(Palette p) => TextStyle(fontFamily: serifFamily, fontSize: 17.5 * widget.prefs.readerScale, height: 1.95, letterSpacing: 0.3, color: p.text.withValues(alpha: 0.92));
  TextStyle _head(Palette p, int level) => TextStyle(fontFamily: serifFamily, fontSize: (level <= 0 ? 24 : (level <= 2 ? 21 : 18.5)) * widget.prefs.readerScale, height: 1.4, fontWeight: FontWeight.w800, color: p.text);

  /// 一章 → 段落列表（第一段是章标题；文章开头和文章名重复的一级标题不再显示）
  List<_Seg> _segs(int ch) {
    final c = _chapters![ch];
    final blocks = toBlocks(c.body, meta.fmt);
    if (meta.isArticle && blocks.isNotEmpty && blocks.first.kind == BlockKind.heading && blocks.first.text == meta.title) blocks.removeAt(0);
    return [
      _Seg(c.title, BlockKind.heading, 0, gap: 26),
      for (final b in blocks)
        switch (b.kind) {
          BlockKind.heading => _Seg(b.text, BlockKind.heading, b.level, gap: 14),
          BlockKind.rule => const _Seg('· · ·', BlockKind.rule, 0, gap: 18),
          BlockKind.quote => _Seg(b.text, BlockKind.quote, 0, gap: 18),
          BlockKind.item => _Seg('•  ${b.text}', BlockKind.item, 0, gap: 10),
          BlockKind.para => _Seg(meta.fmt == 'md' ? b.text : '　　${b.text}', BlockKind.para, 0, gap: 18),
        },
    ];
  }

  TextStyle _segStyle(Palette p, _Seg s) => switch (s.kind) {
        BlockKind.heading => _head(p, s.level),
        BlockKind.quote => _body(p).copyWith(color: p.muted, fontSize: 16 * widget.prefs.readerScale),
        BlockKind.rule => TextStyle(color: p.muted, letterSpacing: 6, fontSize: 15, height: 1.6),
        _ => _body(p),
      };

  Widget _segView(Palette p, _Seg s) {
    final t = Text(s.text, textAlign: s.kind == BlockKind.rule ? TextAlign.center : TextAlign.start, style: _segStyle(p, s));
    return Padding(
      padding: EdgeInsets.only(bottom: s.gap),
      child: s.kind == BlockKind.quote
          ? Container(
              padding: const EdgeInsets.only(left: 14),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: brand.withValues(alpha: 0.6), width: 3))),
              child: t,
            )
          : SizedBox(width: double.infinity, child: t),
    );
  }

  /* ================================================================
   *  连续滚动：从当前章开始，滚到底自动接上下一章；顶部可以回到上一章
   * ================================================================ */
  final _scroll = ScrollController();
  int _first = 0, _last = 0; // 已加载的章节范围
  final Map<int, GlobalKey> _chKeys = {}; // 每章一个 sliver：用它的滚动范围判断读到哪一章（标题滚出屏幕被回收也不影响）
  double _restoreFrac = -1;

  void _openScrollAt(int ch, double frac) {
    _first = _last = ch;
    _chKeys.clear();
    _restoreFrac = frac;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _restoreScroll();
  }

  /// 某章 sliver 在整个滚动内容里的起点和高度（懒加载列表的高度是估算的，会随滚动逐步变准）
  (double, double)? _chExtent(int ch) {
    final r = _chKeys[ch]?.currentContext?.findRenderObject();
    if (r is! RenderSliver || !r.attached || r.geometry == null) return null;
    return (r.constraints.precedingScrollExtent, r.geometry!.scrollExtent);
  }

  /// 恢复到章内比例：估算高度会在跳过去之后变化，所以连跳几帧直到稳定
  void _restoreScroll([int tries = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _restoreFrac < 0) return;
      if (!_scroll.hasClients) {
        if (tries > 20) {
          _restoreFrac = -1;
        } else {
          _restoreScroll(tries + 1); // 还没挂上：下一帧再试，不能就此卡住（否则滚动监听永远不工作）
        }
        return;
      }
      final pos = _scroll.position;
      final e = _chExtent(_first);
      final target = e == null ? 0.0 : e.$1 + _restoreFrac * e.$2 - pos.viewportDimension * 0.25;
      final to = target.clamp(0.0, pos.maxScrollExtent);
      final moved = (to - pos.pixels).abs() > 1;
      if (moved) _scroll.jumpTo(to);
      if (_restoreFrac == 0 || tries > 12 || (!moved && tries > 1)) {
        _restoreFrac = -1;
        _onScroll();
      } else {
        _restoreScroll(tries + 1);
      }
    });
  }

  /// 快到底就接上下一章。滚动时检查，每次布局后也检查（一章很短、根本滚不动时也能接上）
  void _maybeExtend() {
    final chs = _chapters;
    if (_mode != 'scroll' || chs == null || !_scroll.hasClients || _last >= chs.length - 1) return;
    if (_scroll.position.extentAfter < _scroll.position.viewportDimension * 1.5) setState(() => _last++);
  }

  void _onScroll() {
    if (_mode != 'scroll' || !_scroll.hasClients || _restoreFrac >= 0) return;
    if (_chapters == null) return;
    final pos = _scroll.position;
    _maybeExtend();
    // 当前章 = 起点已经滚过屏幕上方 1/4 处的最后一章
    final line = pos.pixels + pos.viewportDimension * 0.25;
    var cur = _first;
    for (var i = _first; i <= _last; i++) {
      final e = _chExtent(i);
      if (e != null && e.$1 <= line) cur = i;
    }
    final e = _chExtent(cur);
    if (e != null && e.$2 > 0) _frac = ((line - e.$1) / e.$2).clamp(0.0, 1.0);
    if (cur != _ch) {
      setState(() => _ch = cur);
      _save();
    } else {
      _saveThrottled();
    }
  }

  DateTime _lastSave = DateTime(0);
  void _saveThrottled() {
    if (DateTime.now().difference(_lastSave).inMilliseconds < 800) return;
    _lastSave = DateTime.now();
    _save();
  }

  Widget _scrollView(Palette p) {
    final chs = _chapters!;
    final pad = MediaQuery.paddingOf(context);
    final slivers = <Widget>[
      SliverToBoxAdapter(child: SizedBox(height: pad.top + 18)),
      if (_first > 0)
        SliverToBoxAdapter(
          child: Center(
            child: TextButton.icon(
              onPressed: () => _jump(_first - 1),
              icon: const Icon(Icons.keyboard_arrow_up_rounded),
              label: Text('上一章：${chs[_first - 1].title}', maxLines: 1, overflow: TextOverflow.ellipsis),
              style: TextButton.styleFrom(foregroundColor: p.muted),
            ),
          ),
        ),
    ];
    for (var ch = _first; ch <= _last; ch++) {
      final segs = _segs(ch);
      slivers.add(SliverPadding(
        key: _chKeys.putIfAbsent(ch, GlobalKey.new),
        padding: EdgeInsets.fromLTRB(24, ch == _first ? 8 : 40, 24, 0),
        sliver: SliverList.builder(
          itemCount: segs.length + (ch == 0 ? 1 : 0),
          itemBuilder: (_, i) {
            if (ch == 0 && i == 0) return _kicker(p);
            final s = segs[i - (ch == 0 ? 1 : 0)];
            return _segView(p, s);
          },
        ),
      ));
    }
    slivers.add(SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 30, 24, 60 + pad.bottom),
        child: Center(child: Text(_last == chs.length - 1 ? '— 完 —' : '继续上滑阅读下一章', style: TextStyle(fontSize: 13, color: p.muted, letterSpacing: 2))),
      ),
    ));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _restoreFrac < 0) _maybeExtend();
    });
    return CustomScrollView(controller: _scroll, physics: const BouncingScrollPhysics(), slivers: slivers);
  }

  Widget _kicker(Palette p) => Padding(
        padding: const EdgeInsets.only(bottom: 10, top: 8),
        child: Text(
          meta.isArticle ? '读者圈文章 · ${widget.ownerName ?? ''} · ${fmtWords(meta.words)}' : '${widget.ownerName ?? ''} 的书摊 · ${fmtWords(meta.words)}',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: brand, letterSpacing: 0.4),
        ),
      );

  /* ================================================================
   *  分页：按屏幕大小把一章切成页；左右翻页（平移）/ 仿真翻书（3D）
   * ================================================================ */
  final Map<int, List<List<_Seg>>> _pages = {};
  String _pageKey = '';
  int? _pageIdx; // 当前章里的第几页；null = 按 _frac 换算
  late final AnimationController _turn;
  int _dir = 0; // 1 向后翻，-1 向前翻
  double _grabY = -1; // 拖动开始时手指的高度（仿真翻书决定从哪个角掀起）；点击翻页时为 -1
  Size _pageSize = Size.zero;

  List<List<_Seg>> _paginate(Palette p, int ch, Size size) {
    final key = '${size.width.round()}x${size.height.round()}@${widget.prefs.readerScale}@${p.text.toARGB32()}';
    if (key != _pageKey) {
      _pages.clear();
      _pageKey = key;
    }
    return _pages.putIfAbsent(ch, () {
      final scaler = MediaQuery.textScalerOf(context);
      final w = size.width, h = size.height;
      final pages = <List<_Seg>>[];
      var cur = <_Seg>[];
      var used = 0.0;
      void flush() {
        // 页尾那段的段后间距不占本页空间
        if (cur.isNotEmpty) cur[cur.length - 1] = _Seg(cur.last.text, cur.last.kind, cur.last.level);
        if (cur.isNotEmpty) pages.add(cur);
        cur = [];
        used = 0;
      }

      for (final s in _segs(ch)) {
        var text = s.text;
        final style = _segStyle(p, s);
        final width = s.kind == BlockKind.quote ? w - 17 : w;
        while (text.isNotEmpty) {
          final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: scaler)..layout(maxWidth: width);
          if (used + tp.height <= h) {
            cur.add(_Seg(text, s.kind, s.level, gap: s.gap));
            used += tp.height + s.gap;
            break;
          }
          // 放不下：按行切，能放几行放几行，剩下的到下一页
          final lines = tp.computeLineMetrics();
          var fit = 0;
          var y = 0.0;
          while (fit < lines.length && used + y + lines[fit].height <= h) {
            y += lines[fit].height;
            fit++;
          }
          if (fit == 0) {
            if (cur.isNotEmpty) {
              flush();
              continue;
            }
            fit = 1; // 一行都放不下的极端情况：硬放一行，避免死循环
          }
          final end = tp.getLineBoundary(tp.getPositionForOffset(Offset(width - 1, y - lines[fit - 1].height / 2))).end;
          final cut = end <= 0 || end >= text.length ? text.length : end;
          cur.add(_Seg(text.substring(0, cut), s.kind, s.level));
          text = text.substring(cut);
          flush();
        }
      }
      flush();
      return pages.isEmpty ? [<_Seg>[]] : pages;
    });
  }

  int _curPage(List<List<_Seg>> pages) => (_pageIdx ?? (_frac * pages.length).floor()).clamp(0, pages.length - 1);

  /// 相对当前页的上一页 / 下一页（跨章）；没有了返回 null
  (int, int)? _neighbor(Palette p, int dir) {
    final chs = _chapters!;
    final pages = _paginate(p, _ch, _pageSize);
    final i = _curPage(pages) + dir;
    if (i >= 0 && i < pages.length) return (_ch, i);
    final ch = _ch + dir;
    if (ch < 0 || ch >= chs.length) return null;
    return (ch, dir > 0 ? 0 : _paginate(p, ch, _pageSize).length - 1);
  }

  void _setPage(int ch, int idx) {
    final pages = _paginate(context.pal, ch, _pageSize);
    final changed = ch != _ch;
    setState(() {
      _ch = ch;
      _pageIdx = idx;
      _frac = pages.length <= 1 ? 0 : idx / pages.length;
    });
    changed ? _save() : _saveThrottled(); // 换章立即保存
  }

  Future<void> _flip(int dir) async {
    if (_turn.isAnimating) return;
    final to = _neighbor(context.pal, dir);
    if (to == null) {
      HapticFeedback.lightImpact();
      return;
    }
    _grabY = -1;
    setState(() => _dir = dir);
    await _turn.forward(from: _turn.value);
    _setPage(to.$1, to.$2);
    setState(() => _dir = 0);
    _turn.value = 0;
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (_turn.isAnimating) return;
    if (_dir == 0) {
      final dir = d.delta.dx < 0 ? 1 : -1;
      if (_neighbor(context.pal, dir) == null) return;
      setState(() => _dir = dir);
    }
    _turn.value = (_turn.value + (-d.delta.dx * _dir) / _pageSize.width).clamp(0.0, 1.0);
  }

  Future<void> _dragEnd(DragEndDetails d) async {
    if (_dir == 0) return;
    final v = -(d.primaryVelocity ?? 0) * _dir;
    if (_turn.value > 0.3 || v > 400) {
      final dir = _dir;
      final to = _neighbor(context.pal, dir)!;
      await _turn.forward();
      _setPage(to.$1, to.$2);
    } else {
      await _turn.reverse();
    }
    setState(() => _dir = 0);
    _turn.value = 0;
  }

  Widget _pageView(Palette p, int ch, int idx, List<List<_Seg>> pages, EdgeInsets pad) {
    final chs = _chapters!;
    return ColoredBox(
      color: p.bg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, pad.top + 18, 24, pad.bottom + 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: _pageSize.width,
            height: _pageSize.height,
            // 测量和实际排版可能差一两个像素：裁掉而不是报溢出
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final s in pages[idx]) _segView(p, s)]),
            ),
          ),
          const Spacer(),
          Row(children: [
            Expanded(child: Text(chs[ch].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.muted))),
            Text('${idx + 1} / ${pages.length}', style: TextStyle(fontSize: 11, color: p.muted, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ]),
      ),
    );
  }

  Widget _paged(Palette p) {
    final pad = MediaQuery.paddingOf(context);
    return LayoutBuilder(builder: (context, box) {
      // 正文区域：去掉左右边距、上下安全区和页脚
      _pageSize = Size(box.maxWidth - 48, box.maxHeight - pad.top - 18 - pad.bottom - 10 - 24);
      final pages = _paginate(p, _ch, _pageSize);
      final idx = _curPage(pages);
      final here = _pageView(p, _ch, idx, pages, pad);
      final to = _dir == 0 ? null : _neighbor(p, _dir);
      final other = to == null ? null : _pageView(p, to.$1, to.$2, _paginate(p, to.$1, _pageSize), pad);
      final w = box.maxWidth;
      return AnimatedBuilder(
        animation: _turn,
        builder: (context, _) {
          final t = _turn.value;
          if (other == null) return here;
          // 向后翻：当前页在上层翻走 / 滑走，下一页在下面；向前翻：上一页从左边翻回 / 滑回来盖住当前页
          final top = _dir > 0 ? here : other;
          final under = _dir > 0 ? other : here;
          final progress = _dir > 0 ? t : 1 - t; // 上层页「离开」的程度
          if (_mode == 'flip') {
            // 往后翻：手指抓的那个角；往前翻（上一页翻回来）统一从下角
            final h = box.maxHeight;
            final grab = _dir > 0 && _grabY >= 0 ? _grabY : h * 0.85;
            final bottom = grab >= h * 0.4;
            final lift = _dir > 0 && _grabY >= 0 ? ((bottom ? h - grab : grab) / h).clamp(0.04, 0.4) : 0.12;
            return PageCurl(top: top, under: under, progress: progress, back: Color.lerp(p.bg, p.text, 0.04)!, fromBottom: bottom, lift: lift);
          }
          final Widget moving = Transform.translate(offset: Offset(-progress * w, 0), child: top);
          return Stack(children: [
            under,
            // 下面那页的阴影：翻得越多越亮
            Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: 0.12 * (1 - progress))))),
            DecoratedBox(
              decoration: BoxDecoration(boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18 * (1 - progress)), blurRadius: 18)]),
              child: moving,
            ),
          ]);
        },
      );
    });
  }

  /* ================================================================
   *  界面
   * ================================================================ */
  void _toggleUi() {
    HapticFeedback.selectionClick();
    setState(() {
      _ui = !_ui;
      _panel = null;
    });
    SystemChrome.setEnabledSystemUIMode(_ui ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);
  }

  void _tapUp(TapUpDetails d) {
    if (_ui) return _toggleUi();
    final w = MediaQuery.sizeOf(context).width;
    final x = d.localPosition.dx;
    if (_mode != 'scroll' && x < w * 0.3) {
      _flip(-1);
    } else if (_mode != 'scroll' && x > w * 0.7) {
      _flip(1);
    } else {
      _toggleUi();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final chs = _chapters;
    return Scaffold(
      backgroundColor: p.bg,
      body: chs == null
          ? SafeArea(child: Stack(children: [_loading(p), Positioned(left: 4, top: 4, child: BackButton(color: p.text))]))
          : ListenableBuilder(
              listenable: widget.prefs,
              builder: (context, _) => Stack(children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: _tapUp,
                    onHorizontalDragStart: _mode == 'scroll' ? null : (d) => _grabY = d.localPosition.dy,
                    onHorizontalDragUpdate: _mode == 'scroll' ? null : _dragUpdate,
                    onHorizontalDragEnd: _mode == 'scroll' ? null : _dragEnd,
                    child: _mode == 'scroll' ? _scrollView(p) : _paged(p),
                  ),
                ),
                _topBar(p, chs),
                _bottomBar(p, chs),
              ]),
            ),
    );
  }

  Widget _topBar(Palette p, List<Chapter> chs) {
    final top = MediaQuery.paddingOf(context).top;
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      left: 0,
      right: 0,
      top: _ui ? 0 : -(top + 70),
      child: Material(
        color: p.panel,
        elevation: 2,
        child: Padding(
          padding: EdgeInsets.fromLTRB(4, top + 2, 16, 6),
          child: Row(children: [
            BackButton(color: p.text),
            const SizedBox(width: 2),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(meta.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: serifFamily, fontSize: 17, fontWeight: FontWeight.w700, color: p.text)),
                if (!meta.isArticle)
                  Text(chs[_ch].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.muted)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _bottomBar(Palette p, List<Chapter> chs) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final fav = widget.prefs.isBookFav(meta.id);
    Widget tool(IconData icon, String label, VoidCallback onTap, {bool on = false}) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 22, color: on ? brand : p.text),
                const SizedBox(height: 4),
                Text(label, style: TextStyle(fontSize: 11.5, color: on ? brand : p.text)),
              ]),
            ),
          ),
        );
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      left: 0,
      right: 0,
      bottom: _ui ? 0 : -(bottom + 260),
      child: Material(
        color: p.panel,
        elevation: 8,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 10, 12, bottom + 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_panel == 'font') _fontRow(p),
            if (_panel == 'mode') _modeRow(p),
            if (chs.length > 1)
              Row(children: [
                TextButton(onPressed: _ch > 0 ? () => _jump(_ch - 1) : null, child: const Text('上一章')),
                Expanded(
                  child: Slider(
                    value: _ch.toDouble(),
                    max: (chs.length - 1).toDouble(),
                    divisions: chs.length - 1,
                    label: chs[_ch].title,
                    activeColor: brand,
                    onChanged: (v) => setState(() {
                      _ch = v.round();
                      _frac = 0;
                      _pageIdx = 0;
                    }),
                    onChangeEnd: (v) => _jump(v.round()),
                  ),
                ),
                TextButton(onPressed: _ch < chs.length - 1 ? () => _jump(_ch + 1) : null, child: const Text('下一章')),
              ]),
            Row(children: [
              if (chs.length > 1) tool(Icons.format_list_bulleted_rounded, '目录', _toc),
              tool(Icons.text_fields_rounded, '字号', () => setState(() => _panel = _panel == 'font' ? null : 'font'), on: _panel == 'font'),
              tool(Icons.auto_stories_outlined, '翻页', () => setState(() => _panel = _panel == 'mode' ? null : 'mode'), on: _panel == 'mode'),
              tool(fav ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, fav ? '已收藏' : '收藏', () {
                HapticFeedback.selectionClick();
                widget.prefs.toggleBookFav(bookEntry(widget.hub, meta, ownerName: widget.ownerName, ownerCid: widget.owner?.cid));
              }, on: fav),
              tool(Icons.ios_share_rounded, '推荐', () => shareBook(context, widget.hub, meta, ownerCid: widget.owner?.cid)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _fontRow(Palette p) {
    final v = widget.prefs.readerScale;
    void set(double x) {
      HapticFeedback.selectionClick();
      _pageIdx = null; // 换字号后按章内比例重新定位
      widget.prefs.setReaderScale(x);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        IconButton(onPressed: v > 0.86 ? () => set(v - 0.05) : null, icon: const Text('A-', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
        Expanded(child: Slider(value: v, min: 0.85, max: 1.3, divisions: 9, activeColor: brand, onChanged: set)),
        IconButton(onPressed: v < 1.29 ? () => set(v + 0.05) : null, icon: const Text('A+', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
      ]),
    );
  }

  Widget _modeRow(Palette p) {
    const modes = [('scroll', '连续滚动', Icons.swap_vert_rounded), ('slide', '左右翻页', Icons.swap_horiz_rounded), ('flip', '仿真翻书', Icons.menu_book_rounded)];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SegmentedButton<String>(
        segments: [for (final m in modes) ButtonSegment(value: m.$1, label: Text(m.$2), icon: Icon(m.$3, size: 18))],
        selected: {_mode},
        showSelectedIcon: false,
        onSelectionChanged: (s) {
          HapticFeedback.selectionClick();
          final m = s.first;
          setState(() => _pageIdx = null);
          widget.prefs.setReaderMode(m);
          if (m == 'scroll') _openScrollAt(_ch, _frac);
        },
      ),
    );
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
                    _jump(i);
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

}
