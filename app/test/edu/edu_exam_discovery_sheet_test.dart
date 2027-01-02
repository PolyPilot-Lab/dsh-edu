import 'dart:async';

import 'package:dsh_app/desktop/platform.dart' show debugDesktop;
import 'package:dsh_app/edu/edu_exam_material_discovery.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/edu/edu_exam_discovery_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void _setViewport(WidgetTester tester, Size size, {double viewInsetBottom = 0}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  tester.view.viewInsets = viewInsetBottom > 0 ? FakeViewPadding(bottom: viewInsetBottom) : FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<Object?, Object?>?;
      final text = args?['text'] as String?;
      if (text != null) copied.add(text);
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

Widget _wrapStudio(Widget child, {Brightness brightness = Brightness.light, double textScale = 1.0}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: applyEduStudioTheme(testTheme(brightness)),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
    child: inner!,
  ),
  home: Scaffold(body: child),
);

List<EduExamDiscoveryCandidate> _sampleMixedCandidates() => const [
  EduExamDiscoveryCandidate(
    title: '百度文库 2024 高等数学期末卷',
    url: 'https://wenku.baidu.com/view/abc123.html',
  ),
  EduExamDiscoveryCandidate(
    title: '道客巴巴高数试题',
    url: 'https://www.doc88.com/p-999.html',
  ),
  EduExamDiscoveryCandidate(
    title: '清华大学 2024 高等数学期末真题 PDF',
    url: 'https://math.tsinghua.edu.cn/exams/calc_2024_final.pdf',
    responsePrefix: [0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x37], // %PDF-1.7
    snippet: '包含极限、分部积分与微分方程完整题目。',
    year: 2024,
  ),
  EduExamDiscoveryCandidate(
    title: '高等数学教学大纲与考核范围',
    url: 'https://math.pku.edu.cn/courses/calculus/syllabus.html',
    snippet: '官方课程教学大纲，标注各章学时与考核权重。',
  ),
  EduExamDiscoveryCandidate(
    title: '某个人博客整理的高数期末真题回忆版',
    url: 'https://notes.example.org/calc-2024-final.pdf',
    contentType: 'text/html',
    declaredRole: EduDiscoveredMaterialRole.examPdf,
    snippet: '网页版回忆题，仅作参考外链。',
  ),
];

void main() {
  setUpAll(loadTestFonts);

  group('EduExamDiscoverySheet Tab 1 (transparent queries & paywall filtering)', () {
    testWidgets('shows transparent preview queries BEFORE running search, filters paywalls, and labels roles honestly', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 920));
      final copied = _captureClipboard(tester);
      final receivedQueries = <List<EduExamDiscoveryQuery>>[];
      EduRankedExamCandidate? selected;

      await tester.pumpWidget(
        _wrapStudio(
          EduExamDiscoverySheet(
            initialSubject: '高等数学',
            initialInstitution: '清华大学',
            onRunSearch: (queries) async {
              receivedQueries.add(queries);
              return _sampleMixedCandidates();
            },
            onSelectCandidate: (ranked) => selected = ranked,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Upfront transparent queries are visible immediately while ZERO searches have run.
      expect(receivedQueries, isEmpty);
      expect(find.byKey(const ValueKey('edu-discovery-query-preview')), findsOneWidget);
      expect(find.textContaining('清华大学 高等数学 期末 试卷 真题 filetype:pdf'), findsOneWidget);
      expect(find.textContaining('清华大学 高等数学 教学大纲'), findsOneWidget);

      // Copy queries offline works without running search.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-copy-queries')));
      await tester.pumpAndSettle();
      expect(copied, hasLength(1));
      expect(copied.single, contains('filetype:pdf'));
      expect(receivedQueries, isEmpty);

      // Trigger search explicitly -> filters paywalls & renders honest role chips.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-run-search')));
      await tester.pumpAndSettle();

      expect(receivedQueries, hasLength(1));
      expect(receivedQueries.single, hasLength(3));
      expect(find.byKey(const ValueKey('edu-discovery-blocked-banner')), findsOneWidget);
      expect(find.text('已自动屏蔽 2 条付费文档站结果'), findsOneWidget);

      // Expand blocked paywall banner to verify transparency.
      await tester.tap(find.text('已自动屏蔽 2 条付费文档站结果'));
      await tester.pumpAndSettle();
      expect(find.textContaining('wenku.baidu.com'), findsOneWidget);
      expect(find.textContaining('doc88.com'), findsOneWidget);

      // Accepted hits show honest role chips (真题PDF可切题 / 考纲单页 / 网页仅外链).
      final listFinder = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('真题PDF可切题'), 200, scrollable: listFinder);
      expect(find.text('真题PDF可切题'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('考纲单页'), 200, scrollable: listFinder);
      expect(find.text('考纲单页'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('网页仅外链'), 200, scrollable: listFinder);
      expect(find.text('网页仅外链'), findsOneWidget);
      expect(find.text('仅打开外链'), findsOneWidget);

      // Scroll back to top result (official .edu.cn direct PDF) and select it.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('edu-discovery-select-0')),
        -200,
        scrollable: listFinder,
      );
      final firstSelectBtn = find.byKey(const ValueKey('edu-discovery-select-0'));
      await tester.ensureVisible(firstSelectBtn);
      await tester.tap(firstSelectBtn);
      await tester.pump();
      expect(selected, isNotNull);
      expect(selected!.role, EduDiscoveredMaterialRole.examPdf);
      expect(selected!.host, 'math.tsinghua.edu.cn');
    });

    testWidgets('discards stale in-flight search results after editing subject and handles search errors calmly', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 900));
      final firstCompleter = Completer<List<EduExamDiscoveryCandidate>>();
      var callCount = 0;

      await tester.pumpWidget(
        _wrapStudio(
          EduExamDiscoverySheet(
            initialSubject: '线性代数',
            onRunSearch: (queries) {
              callCount++;
              if (callCount == 1) return firstCompleter.future;
              return Future<List<EduExamDiscoveryCandidate>>.error(StateError('offline'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Start search #1, then change subject before it resolves -> invalidates search #1.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-run-search')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('edu-discovery-subject-input')), '操作系统');
      await tester.pumpAndSettle();

      firstCompleter.complete(_sampleMixedCandidates());
      await tester.pumpAndSettle();
      // Late result from stale subject MUST NOT render!
      expect(find.text('清华大学 2024 高等数学期末真题 PDF'), findsNothing);

      // Trigger search #2 which throws -> calm inline error banner, zero unhandled exception.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-run-search')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-discovery-error')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('preserves in-flight search on focus/selection changes and clears stale results on real subject edits', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 920));
      final firstCompleter = Completer<List<EduExamDiscoveryCandidate>>();
      var callCount = 0;

      await tester.pumpWidget(
        _wrapStudio(
          EduExamDiscoverySheet(
            initialSubject: '高等数学',
            initialCourseCode: 'MATH101',
            onRunSearch: (queries) {
              callCount++;
              if (callCount == 1) return firstCompleter.future;
              return Future<List<EduExamDiscoveryCandidate>>.error(StateError('network error'));
            },
            onSelectCandidate: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Launch search #1.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-run-search')));
      await tester.pump();

      // Focus subject input and move cursor/selection without modifying text -> MUST NOT cancel search #1.
      final subjectField = tester.widget<TextField>(find.byKey(const ValueKey('edu-discovery-subject-input')));
      await tester.tap(find.byKey(const ValueKey('edu-discovery-subject-input')));
      await tester.pump();
      subjectField.controller!.selection = const TextSelection.collapsed(offset: 1);
      await tester.pump();

      firstCompleter.complete(_sampleMixedCandidates());
      await tester.pumpAndSettle();
      expect(find.text('清华大学 2024 高等数学期末真题 PDF'), findsOneWidget);

      // Now edit subject text to a different subject -> clears stale candidates & stale initialCourseCode!
      await tester.enterText(find.byKey(const ValueKey('edu-discovery-subject-input')), '操作系统');
      await tester.pumpAndSettle();
      expect(find.text('清华大学 2024 高等数学期末真题 PDF'), findsNothing);
      expect(find.byKey(const ValueKey('edu-discovery-select-0')), findsNothing);
      expect(find.textContaining('MATH101'), findsNothing);

      // A failing retry must show error banner without resurrecting previous subject's candidates.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-run-search')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-discovery-error')), findsOneWidget);
      expect(find.text('清华大学 2024 高等数学期末真题 PDF'), findsNothing);
    });

    testWidgets('didUpdateWidget discards in-flight search when onRunSearch callback changes', (tester) async {
      _setViewport(tester, const Size(820, 920));
      final oldCompleter = Completer<List<EduExamDiscoveryCandidate>>();

      await tester.pumpWidget(
        _wrapStudio(
          EduExamDiscoverySheet(
            initialSubject: '高等数学',
            onRunSearch: (_) => oldCompleter.future,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-discovery-run-search')));
      await tester.pump();

      await tester.pumpWidget(
        _wrapStudio(
          EduExamDiscoverySheet(
            initialSubject: '高等数学',
            onRunSearch: (_) async => const [],
          ),
        ),
      );
      await tester.pump();

      oldCompleter.complete(_sampleMixedCandidates());
      await tester.pumpAndSettle();
      expect(find.text('清华大学 2024 高等数学期末真题 PDF'), findsNothing);
    });
  });

  group('EduExamDiscoverySheet Tab 2 (offline verified textbook catalog)', () {
    testWidgets('searches acronyms offline, separates licenses, renders/copies validated URLs, and fires onAddTextbookReference once', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 920));
      final copied = _captureClipboard(tester);
      final addedBooks = <EduVerifiedTextbook>[];

      await tester.pumpWidget(
        _wrapStudio(
          EduExamDiscoverySheet(
            initialTabIndex: 1,
            onAddTextbookReference: addedBooks.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Summary explicitly separates open-licensed works from copyrighted free-to-read works.
      expect(find.textContaining('开源许可'), findsOneWidget);
      expect(find.textContaining('版权保留免费公开'), findsOneWidget);

      // Search standalone acronym OS -> shows OSTEP with validated URL and copyright notice.
      await tester.enterText(find.byKey(const ValueKey('edu-discovery-catalog-input')), 'OS');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-discovery-book-ostep-operating-systems')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-discovery-book-openstax-calculus')), findsNothing);
      expect(find.byKey(const ValueKey('edu-discovery-book-url-ostep-operating-systems')), findsOneWidget);
      expect(find.text('https://pages.cs.wisc.edu/~remzi/OSTEP/'), findsOneWidget);

      // Copy textbook URL copies exact validated URL.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-copy-book-url-ostep-operating-systems')));
      await tester.pumpAndSettle();
      expect(copied, ['https://pages.cs.wisc.edu/~remzi/OSTEP/']);

      // Tap 加入当前科目参考 -> invokes callback and locks button to 已加入当前科目参考.
      final addBtn = find.byKey(const ValueKey('edu-discovery-add-book-ostep-operating-systems'));
      await tester.tap(addBtn);
      await tester.pumpAndSettle();
      expect(addedBooks, hasLength(1));
      expect(addedBooks.single.id, 'ostep-operating-systems');
      expect(find.text('已加入当前科目参考'), findsOneWidget);

      // Tapping again does not double-add.
      await tester.tap(addBtn);
      await tester.pump();
      expect(addedBooks, hasLength(1));

      // Clear search recovers full catalog.
      await tester.tap(find.byKey(const ValueKey('edu-discovery-catalog-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-discovery-book-openstax-calculus')), findsOneWidget);
    });

    testWidgets('hides add button when onAddTextbookReference is null, rolls back on throw, and blocks unsafe book.url', (
      tester,
    ) async {
      _setViewport(tester, const Size(820, 920));
      const customCatalog = <EduVerifiedTextbook>[
        EduVerifiedTextbook(
          id: 'safe-book',
          subject: '操作系统',
          title: 'Safe Book',
          authors: 'Author',
          publisherOrSchool: 'University (.edu)',
          licenseLabel: 'CC BY 开源教材',
          url: 'https://ocw.mit.edu/book',
          summary: 'Safe summary',
          isOpenLicensed: true,
        ),
        EduVerifiedTextbook(
          id: 'unsafe-ssrf-book',
          subject: '操作系统',
          title: 'Unsafe SSRF Book',
          authors: 'Attacker',
          publisherOrSchool: 'Local',
          licenseLabel: '版权保留 · 本地',
          url: 'http://127.0.0.1:8080/internal',
          summary: 'Should hide invalid URL',
          isOpenLicensed: false,
        ),
      ];

      // Null callback -> NO add button and NO fake '已加入当前科目参考' confirmation.
      await tester.pumpWidget(
        _wrapStudio(
          const EduExamDiscoverySheet(
            initialTabIndex: 1,
            catalog: customCatalog,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('edu-discovery-add-book-safe-book')), findsNothing);
      expect(find.text('加入当前科目参考'), findsNothing);
      expect(find.text('已加入当前科目参考'), findsNothing);
      // Safe URL is shown and copyable; unsafe SSRF URL is rejected and hidden.
      expect(find.byKey(const ValueKey('edu-discovery-book-url-safe-book')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-discovery-copy-book-url-safe-book')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-discovery-book-url-unsafe-ssrf-book')), findsNothing);
      expect(find.byKey(const ValueKey('edu-discovery-copy-book-url-unsafe-ssrf-book')), findsNothing);
      expect(find.byKey(const ValueKey('edu-discovery-book-url-invalid-unsafe-ssrf-book')), findsOneWidget);

      // Throwing callback -> MUST NOT mutate state to '已加入当前科目参考' and stays retryable.
      var shouldThrow = true;
      var attempts = 0;
      await tester.pumpWidget(
        _wrapStudio(
          EduExamDiscoverySheet(
            initialTabIndex: 1,
            catalog: [customCatalog[0]],
            onAddTextbookReference: (_) {
              attempts++;
              if (shouldThrow) throw StateError('disk full');
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-discovery-add-book-safe-book')));
      await tester.pump();
      expect(tester.takeException(), isA<StateError>());
      expect(attempts, 1);
      expect(find.text('已加入当前科目参考'), findsNothing);
      expect(find.text('加入当前科目参考'), findsOneWidget);

      // Retrying once callback succeeds marks it added.
      shouldThrow = false;
      await tester.tap(find.byKey(const ValueKey('edu-discovery-add-book-safe-book')));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('已加入当前科目参考'), findsOneWidget);
    });
  });

  group('showEduExamDiscoverySheet modal & responsive theme matrix', () {
    testWidgets('opens via showAppSheet and closes cleanly on mobile (_AppSheetRoute) and desktop (_DeskSheetRoute)', (
      tester,
    ) async {
      addTearDown(() => debugDesktop = null);
      for (final scenario in [(size: const Size(390, 844), desktop: false), (size: const Size(1100, 800), desktop: true)]) {
        debugDesktop = scenario.desktop;
        _setViewport(tester, scenario.size);
        await tester.pumpWidget(
          _wrapStudio(
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showEduExamDiscoverySheet(
                    context,
                    initialSubject: '概率论',
                    initialCandidates: _sampleMixedCandidates(),
                  ),
                  child: const Text('打开资料查找'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开资料查找'));
        await tester.pumpAndSettle();
        expect(find.byType(EduExamDiscoverySheet), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-discovery-close')));
        await tester.pumpAndSettle();
        expect(find.byType(EduExamDiscoverySheet), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('renders both tabs with zero overflow across 320px+1.3x+keyboard / 360px / 768px / 1280px in light & dark themes', (
      tester,
    ) async {
      final viewports = [
        (size: const Size(320, 568), textScale: 1.3, insetBottom: 260.0),
        (size: const Size(360, 640), textScale: 1.0, insetBottom: 0.0),
        (size: const Size(768, 1024), textScale: 1.0, insetBottom: 0.0),
        (size: const Size(1280, 800), textScale: 1.0, insetBottom: 0.0),
      ];
      for (final vp in viewports) {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          _setViewport(tester, vp.size, viewInsetBottom: vp.insetBottom);
          await tester.pumpWidget(
            _wrapStudio(
              EduExamDiscoverySheet(
                initialSubject: '高等数学',
                initialCandidates: _sampleMixedCandidates(),
                onRunSearch: (_) async => _sampleMixedCandidates(),
                onSelectCandidate: (_) {},
                onAddTextbookReference: (_) {},
              ),
              brightness: brightness,
              textScale: vp.textScale,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Tab 1 overflow on ${vp.size} / $brightness');

          // Scroll Tab 1 down to lay out blocked banner & candidate cards on narrow screens.
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -450));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Tab 1 scrolled overflow on ${vp.size} / $brightness');

          await tester.tap(find.byKey(const ValueKey('edu-discovery-tab-catalog')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Tab 2 overflow on ${vp.size} / $brightness');
        }
      }
    });
  });
}
