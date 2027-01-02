// Academic Studio Exam Material Discovery & Verified Textbook Catalog sheet.
//
// Two-tab offline-first sheet:
// 1. 「找考纲与往年卷」: displays exact transparent search queries BEFORE running
//    any search callback, filters paywalled document mills with explicit blocked
//    count, and tags accepted hits honestly (真题PDF可切题 / 网页仅外链 / 考纲单页).
// 2. 「核实教材书单」: instant offline search across curated university open
//    textbooks with standalone acronym matching and 1-tap 「加入当前科目参考」.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../edu/edu_exam_material_discovery.dart';
import '../../feel/feel.dart';
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Optional search executor invoked ONLY when the learner confirms the previewed queries.
typedef EduExamDiscoverySearchCallback =
    Future<List<EduExamDiscoveryCandidate>> Function(List<EduExamDiscoveryQuery> queries);

/// Opens the Exam Material Discovery & Verified Textbook Catalog sheet.
Future<void> showEduExamDiscoverySheet(
  BuildContext context, {
  String initialSubject = '',
  String? initialInstitution,
  String? initialCourseCode,
  int initialTabIndex = 0,
  EduExamDiscoverySearchCallback? onRunSearch,
  List<EduExamDiscoveryCandidate> initialCandidates = const [],
  ValueChanged<EduRankedExamCandidate>? onSelectCandidate,
  ValueChanged<EduVerifiedTextbook>? onAddTextbookReference,
  List<EduVerifiedTextbook> catalog = kEduVerifiedTextbookCatalog,
}) => showAppSheet<void>(
  context,
  heightFactor: 0.90,
  isScrollControlled: true,
  builder: (sheetCtx) => EduExamDiscoverySheet(
    initialSubject: initialSubject,
    initialInstitution: initialInstitution,
    initialCourseCode: initialCourseCode,
    initialTabIndex: initialTabIndex,
    onRunSearch: onRunSearch,
    initialCandidates: initialCandidates,
    onSelectCandidate: onSelectCandidate,
    onAddTextbookReference: onAddTextbookReference,
    catalog: catalog,
  ),
);

/// Interactive 2-tab exam discovery & verified open-textbook catalog widget.
class EduExamDiscoverySheet extends StatefulWidget {
  const EduExamDiscoverySheet({
    super.key,
    this.initialSubject = '',
    this.initialInstitution,
    this.initialCourseCode,
    this.initialTabIndex = 0,
    this.onRunSearch,
    this.initialCandidates = const [],
    this.onSelectCandidate,
    this.onAddTextbookReference,
    this.catalog = kEduVerifiedTextbookCatalog,
    this.onClose,
  });

  final String initialSubject;
  final String? initialInstitution;
  final String? initialCourseCode;
  final int initialTabIndex;
  final EduExamDiscoverySearchCallback? onRunSearch;
  final List<EduExamDiscoveryCandidate> initialCandidates;
  final ValueChanged<EduRankedExamCandidate>? onSelectCandidate;
  final ValueChanged<EduVerifiedTextbook>? onAddTextbookReference;
  final List<EduVerifiedTextbook> catalog;
  final VoidCallback? onClose;

  @override
  State<EduExamDiscoverySheet> createState() => _EduExamDiscoverySheetState();
}

class _EduExamDiscoverySheetState extends State<EduExamDiscoverySheet> {
  static const List<String> _quickCatalogChips = <String>[
    '全部',
    '微积分',
    '线性代数',
    '概率统计',
    'OS',
    'DS',
    'AI',
    'ML',
    '计量经济学',
  ];

  late int _tabIndex;
  late final TextEditingController _subjectController;
  late final TextEditingController _institutionController;
  late final TextEditingController _catalogQueryController;
  late String _lastSubjectText;
  late String _lastInstitutionText;
  String? _activeCourseCode;

  int _searchGen = 0;
  int _copyGen = 0;
  int _bookCopyGen = 0;
  bool _searching = false;
  bool _hasSearched = false;
  String? _searchError;
  String? _copyFeedback;
  String? _copiedBookId;
  bool _showBlockedDetails = false;
  EduExamDiscoveryFilterResult? _filterResult;

  String? _cachedCatalogQuery;
  List<EduVerifiedTextbook>? _cachedCatalogSource;
  List<EduVerifiedTextbook> _cachedTextbooks = const <EduVerifiedTextbook>[];

  final Set<String> _addedTextbookIds = <String>{};

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTabIndex.clamp(0, 1);
    _subjectController = TextEditingController(text: widget.initialSubject);
    _institutionController = TextEditingController(text: widget.initialInstitution ?? '');
    _lastSubjectText = _subjectController.text;
    _lastInstitutionText = _institutionController.text;
    _activeCourseCode = widget.initialCourseCode;

    final initialCatalogQuery =
        widget.initialSubject.trim().isNotEmpty &&
            searchVerifiedTextbooks(widget.initialSubject, catalog: widget.catalog).isNotEmpty
        ? widget.initialSubject.trim()
        : '';
    _catalogQueryController = TextEditingController(text: initialCatalogQuery);

    if (widget.initialCandidates.isNotEmpty) {
      _hasSearched = true;
      _filterResult = filterAndRankExamCandidates(widget.initialCandidates);
    }

    _subjectController.addListener(_onSubjectInputChanged);
    _institutionController.addListener(_onSubjectInputChanged);
    _catalogQueryController.addListener(_onCatalogQueryChanged);
  }

  @override
  void didUpdateWidget(covariant EduExamDiscoverySheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onRunSearch != oldWidget.onRunSearch || widget.initialCourseCode != oldWidget.initialCourseCode) {
      _searchGen++;
      _copyGen++;
      _searching = false;
      _hasSearched = false;
      _filterResult = null;
      _searchError = null;
      _copyFeedback = null;
      _showBlockedDetails = false;
      _activeCourseCode = _subjectController.text == widget.initialSubject ? widget.initialCourseCode : null;
    }
    if (!identical(widget.catalog, oldWidget.catalog)) {
      _cachedCatalogSource = null;
    }
  }

  @override
  void dispose() {
    _subjectController.removeListener(_onSubjectInputChanged);
    _institutionController.removeListener(_onSubjectInputChanged);
    _catalogQueryController.removeListener(_onCatalogQueryChanged);
    _subjectController.dispose();
    _institutionController.dispose();
    _catalogQueryController.dispose();
    super.dispose();
  }

  void _onSubjectInputChanged() {
    final nextSubject = _subjectController.text;
    final nextInstitution = _institutionController.text;
    // Ignore focus, cursor/selection, and IME composing updates that do not alter text.
    if (nextSubject == _lastSubjectText && nextInstitution == _lastInstitutionText) {
      return;
    }
    final subjectChanged = nextSubject != _lastSubjectText;
    _lastSubjectText = nextSubject;
    _lastInstitutionText = nextInstitution;
    if (!mounted) return;
    setState(() {
      if (subjectChanged) {
        _activeCourseCode = nextSubject == widget.initialSubject ? widget.initialCourseCode : null;
      }
      _copyGen++;
      _copyFeedback = null;
      _searchGen++;
      _searching = false;
      _hasSearched = false;
      _filterResult = null;
      _searchError = null;
      _showBlockedDetails = false;
    });
  }

  void _onCatalogQueryChanged() {
    if (mounted) setState(() {});
  }

  List<EduVerifiedTextbook> _resolvedTextbooks() {
    final query = _catalogQueryController.text;
    if (_cachedCatalogQuery == query && identical(_cachedCatalogSource, widget.catalog)) {
      return _cachedTextbooks;
    }
    _cachedCatalogQuery = query;
    _cachedCatalogSource = widget.catalog;
    _cachedTextbooks = searchVerifiedTextbooks(query, catalog: widget.catalog);
    return _cachedTextbooks;
  }

  List<EduExamDiscoveryQuery> _currentQueries() => buildExamDiscoveryQueries(
    subject: _subjectController.text,
    institution: _institutionController.text,
    courseCode: _activeCourseCode,
  );

  Future<void> _runSearch(List<EduExamDiscoveryQuery> queries) async {
    final runner = widget.onRunSearch;
    if (runner == null || queries.isEmpty) return;
    Feel.tick();
    final gen = ++_searchGen;
    _copyGen++;
    setState(() {
      _searching = true;
      _searchError = null;
      _filterResult = null;
      _copyFeedback = null;
      _showBlockedDetails = false;
    });
    try {
      final raw = await runner(queries);
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _searching = false;
        _hasSearched = true;
        _filterResult = filterAndRankExamCandidates(raw);
      });
    } on Object {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _searching = false;
        _hasSearched = true;
        _filterResult = null;
        _searchError = '本次检索未能完成，可检查网络后重试，或直接复制上方检索词手动查找。';
      });
    }
  }

  Future<void> _copyQueries(List<EduExamDiscoveryQuery> queries) async {
    if (queries.isEmpty) return;
    Feel.tick();
    final gen = ++_copyGen;
    final payload = [for (final q in queries) '${q.label}: ${q.queryText}'].join('\n');
    try {
      await Clipboard.setData(ClipboardData(text: payload));
      if (!mounted || gen != _copyGen) return;
      setState(() => _copyFeedback = '已复制 ${queries.length} 条透明检索词');
    } on Object {
      if (!mounted || gen != _copyGen) return;
      setState(() => _copyFeedback = '剪贴板写入失败，请手动选中复制');
    }
  }

  Future<void> _copyTextbookUrl(EduVerifiedTextbook book, Uri validatedUri) async {
    Feel.tick();
    final gen = ++_bookCopyGen;
    try {
      await Clipboard.setData(ClipboardData(text: validatedUri.toString()));
      if (!mounted || gen != _bookCopyGen) return;
      setState(() => _copiedBookId = book.id);
    } on Object {
      if (!mounted || gen != _bookCopyGen) return;
      setState(() => _copiedBookId = null);
    }
  }

  void _addTextbook(EduVerifiedTextbook book) {
    final onAdd = widget.onAddTextbookReference;
    if (onAdd == null || _addedTextbookIds.contains(book.id)) return;
    Feel.tick();
    onAdd(book);
    if (!mounted) return;
    setState(() => _addedTextbookIds.add(book.id));
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final queries = _currentQueries();
    final textbooks = _resolvedTextbooks();
    final viewInsetBottom = MediaQuery.viewInsetsOf(context).bottom;

    return Material(
      color: palette.canvas,
      clipBehavior: Clip.antiAlias,
      child: AnimatedPadding(
        duration: AppMotion.reduced(context) ? Duration.zero : const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: viewInsetBottom),
        child: SafeArea(
          top: false,
          bottom: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 440;
              final padH = compact ? AppSpace.md : AppSpace.xl;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(context, palette, padH),
                  _buildTabBar(context, palette, padH, textbooks.length),
                  Divider(height: 1, thickness: 0.75, color: palette.hairline),
                  Expanded(
                    child: _tabIndex == 0
                        ? _buildDiscoveryTab(context, palette, padH, compact, queries)
                        : _buildCatalogTab(context, palette, padH, textbooks),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, EduStudioPalette palette, double padH) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(padH, AppSpace.md, padH - 4, AppSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            margin: const EdgeInsets.only(top: 1),
            decoration: BoxDecoration(color: palette.accentContainer, borderRadius: AppShape.radiusSm),
            child: Icon(AppIcons.webSearch, size: 18, color: palette.onAccentContainer),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '找考纲、往年卷与核实教材',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '检索词发出前透明可见 · 自动屏蔽付费文档站 · 教材书单完全离线可查',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary),
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('edu-discovery-close'),
            tooltip: '关闭资料查找',
            onPressed: () {
              Feel.tick();
              if (widget.onClose != null) {
                widget.onClose!();
              } else {
                Navigator.of(context).maybePop();
              }
            },
            icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar(BuildContext context, EduStudioPalette palette, double padH, int catalogCount) => Padding(
    padding: EdgeInsets.fromLTRB(padH, 0, padH, AppSpace.sm),
    child: Row(
      children: [
        Expanded(
          child: _TabPill(
            key: const ValueKey('edu-discovery-tab-search'),
            icon: AppIcons.search,
            label: '找考纲与往年卷',
            selected: _tabIndex == 0,
            palette: palette,
            onTap: () {
              if (_tabIndex == 0) return;
              Feel.tick();
              setState(() => _tabIndex = 0);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _TabPill(
            key: const ValueKey('edu-discovery-tab-catalog'),
            icon: AppIcons.skill,
            label: '核实教材书单 ($catalogCount)',
            selected: _tabIndex == 1,
            palette: palette,
            onTap: () {
              if (_tabIndex == 1) return;
              Feel.tick();
              setState(() => _tabIndex = 1);
            },
          ),
        ),
      ],
    ),
  );

  Widget _buildDiscoveryTab(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    bool compact,
    List<EduExamDiscoveryQuery> queries,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final filterResult = _filterResult;

    return ListView(
      padding: EdgeInsets.fromLTRB(padH, AppSpace.md, padH, AppSpace.xl),
      children: [
        _buildInputCard(context, palette, compact),
        const SizedBox(height: AppSpace.md),
        _buildQueryPreviewCard(context, palette, queries),
        if (_searchError != null) ...[
          const SizedBox(height: AppSpace.md),
          Container(
            key: const ValueKey('edu-discovery-error'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.teacherRedContainer,
              borderRadius: AppShape.radiusMd,
              border: Border.all(color: palette.teacherRed.withValues(alpha: 0.45)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(AppIcons.warning, size: 16, color: palette.teacherRed),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _searchError!,
                    style: textTheme.bodySmall?.copyWith(color: palette.onTeacherRedContainer, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (filterResult != null) ...[
          const SizedBox(height: AppSpace.md),
          if (filterResult.blockedPaywallCount > 0) ...[
            _buildBlockedPaywallBanner(context, palette, filterResult),
            const SizedBox(height: AppSpace.sm),
          ],
          if (filterResult.accepted.isEmpty)
            Container(
              key: const ValueKey('edu-discovery-empty-results'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.card,
                borderRadius: AppShape.radiusMd,
                border: Border.all(color: palette.hairline),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.noResults, size: 22, color: palette.inkTertiary),
                  const SizedBox(height: 8),
                  Text(
                    filterResult.blockedPaywallCount == 0 && filterResult.rejectedInvalidUrlCount > 0
                        ? '已拦截 ${filterResult.rejectedInvalidUrlCount} 条无效或非公开链接，暂无可用公开资料'
                        : '过滤付费文档站后暂无可用公开链接',
                    textAlign: TextAlign.center,
                    style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '建议加上学校或课程编号后重试，或切到「核实教材书单」查看离线参考资料。',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary),
                  ),
                ],
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '已筛出 ${filterResult.accepted.length} 条公开资料（官方高校域与直连 PDF 排在前面）',
                style: textTheme.labelMedium?.copyWith(color: palette.inkSecondary, fontWeight: FontWeight.w600),
              ),
            ),
            for (var i = 0; i < filterResult.accepted.length; i++) ...[
              _buildCandidateCard(context, palette, filterResult.accepted[i], i),
              if (i < filterResult.accepted.length - 1) const SizedBox(height: 10),
            ],
          ],
        ] else if (!_hasSearched && queries.isNotEmpty) ...[
          const SizedBox(height: AppSpace.md),
          Text(
            '未触发任何外部请求：确认上方检索词无误后再点击检索。',
            style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
          ),
        ],
      ],
    );
  }

  Widget _buildInputCard(BuildContext context, EduStudioPalette palette, bool compact) {
    final subjectField = TextField(
      key: const ValueKey('edu-discovery-subject-input'),
      controller: _subjectController,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: palette.surfaceLow,
        labelText: '科目 / 课程名',
        hintText: '如 高等数学、操作系统、Linear Algebra',
        prefixIcon: Icon(AppIcons.school, size: 16, color: palette.inkSecondary),
        suffixIcon: _subjectController.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清空科目',
                onPressed: _subjectController.clear,
                icon: Icon(AppIcons.clear, size: 15, color: palette.inkTertiary),
              ),
        border: OutlineInputBorder(
          borderRadius: AppShape.radiusSm,
          borderSide: BorderSide(color: palette.hairline),
        ),
      ),
    );

    final instField = TextField(
      key: const ValueKey('edu-discovery-institution-input'),
      controller: _institutionController,
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: palette.surfaceLow,
        labelText: '学校 / 院系（选填）',
        hintText: '如 清华大学、MIT 18.06',
        border: OutlineInputBorder(
          borderRadius: AppShape.radiusSm,
          borderSide: BorderSide(color: palette.hairline),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [subjectField, const SizedBox(height: 10), instField],
            )
          : Row(
              children: [
                Expanded(flex: 3, child: subjectField),
                const SizedBox(width: 10),
                Expanded(flex: 2, child: instField),
              ],
            ),
    );
  }

  Widget _buildQueryPreviewCard(
    BuildContext context,
    EduStudioPalette palette,
    List<EduExamDiscoveryQuery> queries,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      key: const ValueKey('edu-discovery-query-preview'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(AppIcons.verified, size: 15, color: palette.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '透明检索词预览（发出前可先核对）',
                  style: textTheme.labelLarge?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (queries.isEmpty)
            Text(
              '请先输入科目名称，系统会为你生成考纲与历年真题 PDF 的精确检索词。',
              style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary, height: 1.45),
            )
          else ...[
            for (var i = 0; i < queries.length; i++) ...[
              Container(
                key: ValueKey('edu-discovery-query-${queries[i].id}'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: palette.codeWellBg,
                  borderRadius: AppShape.radiusSm,
                  border: Border.all(color: palette.codeWellBorder, width: 0.75),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      queries[i].label,
                      style: textTheme.labelSmall?.copyWith(color: palette.accent, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      queries[i].queryText,
                      style: AppType.mono(size: 12, color: palette.ink, height: 1.38),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      queries[i].rationale,
                      style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                    ),
                  ],
                ),
              ),
              if (i < queries.length - 1) const SizedBox(height: 8),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.onRunSearch != null)
                  FilledButton.icon(
                    key: const ValueKey('edu-discovery-run-search'),
                    onPressed: _searching ? null : () => _runSearch(queries),
                    icon: Icon(_searching ? AppIcons.loading : AppIcons.search, size: 15),
                    label: Text(_searching ? '检索并过滤付费站中…' : '按以上检索词查找'),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('edu-discovery-copy-queries'),
                  onPressed: () => _copyQueries(queries),
                  icon: const Icon(AppIcons.copy, size: 14),
                  label: const Text('复制检索词'),
                ),
                if (_copyFeedback != null)
                  Text(
                    _copyFeedback!,
                    style: textTheme.labelSmall?.copyWith(color: palette.mastery, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBlockedPaywallBanner(
    BuildContext context,
    EduStudioPalette palette,
    EduExamDiscoveryFilterResult result,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Material(
      key: const ValueKey('edu-discovery-blocked-banner'),
      color: palette.amberContainer,
      shape: AppShape.outlined(palette.amber.withValues(alpha: 0.45), radius: AppShape.md),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () {
              Feel.tick();
              setState(() => _showBlockedDetails = !_showBlockedDetails);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Icon(AppIcons.blocked, size: 15, color: palette.onAmberContainer),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '已自动屏蔽 ${result.blockedPaywallCount} 条付费文档站结果',
                      style: textTheme.labelMedium?.copyWith(
                        color: palette.onAmberContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    _showBlockedDetails ? AppIcons.collapse : AppIcons.expand,
                    size: 15,
                    color: palette.onAmberContainer,
                  ),
                ],
              ),
            ),
          ),
          if (_showBlockedDetails)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in result.blocked)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        '• ${item.matchedPaywallDomain} — ${item.candidate.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(color: palette.onAmberContainer),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCandidateCard(
    BuildContext context,
    EduStudioPalette palette,
    EduRankedExamCandidate ranked,
    int index,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final (Color roleBg, Color roleFg, IconData roleIcon) = switch (ranked.role) {
      EduDiscoveredMaterialRole.examPdf => (palette.masteryContainer, palette.onMasteryContainer, AppIcons.pdf),
      EduDiscoveredMaterialRole.examWebpageLinkOnly => (
        palette.amberContainer,
        palette.onAmberContainer,
        AppIcons.openLink,
      ),
      EduDiscoveredMaterialRole.syllabusPage => (palette.accentContainer, palette.onAccentContainer, AppIcons.document),
      EduDiscoveredMaterialRole.openTextbook => (palette.accentContainer, palette.onAccentContainer, AppIcons.skill),
    };

    final actionLabel = switch (ranked.role) {
      EduDiscoveredMaterialRole.examPdf => '导入切题',
      EduDiscoveredMaterialRole.examWebpageLinkOnly => '仅打开外链',
      EduDiscoveredMaterialRole.syllabusPage || EduDiscoveredMaterialRole.openTextbook => '加入参考',
    };

    return Container(
      key: ValueKey('edu-discovery-result-$index'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(color: roleBg, borderRadius: AppShape.radiusXs),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(roleIcon, size: 12, color: roleFg),
                    const SizedBox(width: 4),
                    Text(
                      ranked.role.badgeLabel,
                      style: textTheme.labelSmall?.copyWith(color: roleFg, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              if (ranked.isOfficialSource)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                  decoration: BoxDecoration(color: palette.accentContainer, borderRadius: AppShape.radiusXs),
                  child: Text(
                    '官方/高校域',
                    style: textTheme.labelSmall?.copyWith(
                      color: palette.onAccentContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              Text(
                ranked.host,
                style: AppType.mono(size: 11, color: palette.inkTertiary),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            ranked.candidate.title,
            style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700, height: 1.32),
          ),
          if (ranked.candidate.snippet.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              ranked.candidate.snippet.trim(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.42),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                ranked.trustReason,
                style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
              ),
              if (widget.onSelectCandidate != null)
                OutlinedButton.icon(
                  key: ValueKey('edu-discovery-select-$index'),
                  onPressed: () {
                    Feel.tick();
                    widget.onSelectCandidate!(ranked);
                  },
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  icon: Icon(roleIcon, size: 13),
                  label: Text(actionLabel),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogTab(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    List<EduVerifiedTextbook> textbooks,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final openCount = textbooks.where((b) => b.isOpenLicensed).length;
    final copyrightedCount = textbooks.length - openCount;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(padH, AppSpace.md, padH, AppSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const ValueKey('edu-discovery-catalog-input'),
                  controller: _catalogQueryController,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: palette.card,
                    hintText: '离线搜索科目、课程号或缩写，如 18.06、OS、AI、ML、NLP、CV',
                    prefixIcon: Icon(AppIcons.search, size: 16, color: palette.inkSecondary),
                    suffixIcon: _catalogQueryController.text.isEmpty
                        ? null
                        : IconButton(
                            key: const ValueKey('edu-discovery-catalog-clear'),
                            tooltip: '清空搜索',
                            onPressed: _catalogQueryController.clear,
                            icon: Icon(AppIcons.clear, size: 15, color: palette.inkTertiary),
                          ),
                    border: OutlineInputBorder(
                      borderRadius: AppShape.radiusSm,
                      borderSide: BorderSide(color: palette.hairline),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _quickCatalogChips.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        _QuickChip(
                          label: _quickCatalogChips[i],
                          selected:
                              (_quickCatalogChips[i] == '全部' && _catalogQueryController.text.trim().isEmpty) ||
                              _catalogQueryController.text.trim().toLowerCase() == _quickCatalogChips[i].toLowerCase(),
                          palette: palette,
                          onTap: () {
                            Feel.tick();
                            final chip = _quickCatalogChips[i];
                            _catalogQueryController.text = chip == '全部' ? '' : chip;
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '共 ${textbooks.length} 本已核实参考书目（$openCount 本开源许可 · $copyrightedCount 本版权保留免费公开）· 100% 离线检索',
                  key: const ValueKey('edu-discovery-catalog-summary'),
                  style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                ),
              ],
            ),
          ),
        ),
        if (textbooks.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: padH, vertical: AppSpace.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.noResults, size: 24, color: palette.inkTertiary),
                    const SizedBox(height: 10),
                    Text(
                      '暂未匹配到对应教材',
                      style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '可尝试输入课程号（18.06 / 6.002）或学科缩写（OS / AI / ML / DS / NLP / CV），或清空关键词浏览全部书单。',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _catalogQueryController.clear,
                      icon: const Icon(AppIcons.refresh, size: 14),
                      label: const Text('显示全部核实教材'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padH, 4, padH, AppSpace.xl),
            sliver: SliverList.separated(
              itemCount: textbooks.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _buildTextbookCard(context, palette, textbooks[index]),
            ),
          ),
      ],
    );
  }

  Widget _buildTextbookCard(BuildContext context, EduStudioPalette palette, EduVerifiedTextbook book) {
    final textTheme = Theme.of(context).textTheme;
    final spineColor = eduSubjectSpineColorFor(book.subject, dark: palette.isDark);
    final added = _addedTextbookIds.contains(book.id);
    final validatedUri = validateVerifiedTextbookUrl(book.url);
    final copied = _copiedBookId == book.id;

    final licenseBg = book.isOpenLicensed ? palette.masteryContainer : palette.surfaceContainer;
    final licenseFg = book.isOpenLicensed ? palette.onMasteryContainer : palette.inkSecondary;

    return Container(
      key: ValueKey('edu-discovery-book-${book.id}'),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.85),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(left: 0, top: 0, bottom: 0, width: 4, child: ColoredBox(color: spineColor)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: spineColor.withValues(alpha: palette.isDark ? 0.22 : 0.12),
                        borderRadius: AppShape.radiusXs,
                      ),
                      child: Text(
                        book.subject,
                        style: textTheme.labelSmall?.copyWith(color: spineColor, fontWeight: FontWeight.w700),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: licenseBg, borderRadius: AppShape.radiusXs),
                      child: Text(
                        book.licenseLabel,
                        style: textTheme.labelSmall?.copyWith(color: licenseFg, fontWeight: FontWeight.w600),
                      ),
                    ),
                    for (final acronym in book.acronyms)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: palette.surfaceContainer,
                          borderRadius: AppShape.radiusXs,
                        ),
                        child: Text(
                          acronym,
                          style: AppType.mono(size: 10.5, weight: FontWeight.w700, color: palette.inkSecondary),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  book.title,
                  style: textTheme.titleSmall?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${book.authors} · ${book.publisherOrSchool}',
                  style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                ),
                const SizedBox(height: 5),
                Text(
                  book.summary,
                  style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.42),
                ),
                const SizedBox(height: 6),
                if (validatedUri != null)
                  Text(
                    validatedUri.toString(),
                    key: ValueKey('edu-discovery-book-url-${book.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.mono(size: 11, color: palette.inkTertiary),
                  )
                else
                  Text(
                    '链接未通过安全校验（已隐藏）',
                    key: ValueKey('edu-discovery-book-url-invalid-${book.id}'),
                    style: textTheme.labelSmall?.copyWith(color: palette.teacherRed),
                  ),
                const SizedBox(height: 9),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.onAddTextbookReference != null)
                      FilledButton.tonalIcon(
                        key: ValueKey('edu-discovery-add-book-${book.id}'),
                        onPressed: added ? null : () => _addTextbook(book),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        ),
                        icon: Icon(added ? AppIcons.done : AppIcons.add, size: 14),
                        label: Text(added ? '已加入当前科目参考' : '加入当前科目参考'),
                      ),
                    if (validatedUri != null)
                      OutlinedButton.icon(
                        key: ValueKey('edu-discovery-copy-book-url-${book.id}'),
                        onPressed: () => _copyTextbookUrl(book, validatedUri),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        ),
                        icon: Icon(copied ? AppIcons.done : AppIcons.copy, size: 13),
                        label: Text(copied ? '已复制链接' : '复制官方链接'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? palette.accentContainer : palette.surfaceLow;
    final fg = selected ? palette.onAccentContainer : palette.inkSecondary;
    final border = selected ? palette.accent.withValues(alpha: 0.55) : palette.hairline;

    return Material(
      color: bg,
      shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? palette.accentContainer : palette.surfaceLow;
    final fg = selected ? palette.onAccentContainer : palette.inkSecondary;
    final border = selected ? palette.accent.withValues(alpha: 0.5) : palette.hairline;

    return Material(
      color: bg,
      shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.75),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
