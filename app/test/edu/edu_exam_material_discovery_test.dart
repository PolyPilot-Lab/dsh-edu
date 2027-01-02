import 'dart:convert';

import 'package:dsh_app/edu/edu_exam_material_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

const _pdfPrefix = [0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x37]; // %PDF-1.7

void main() {
  group('buildExamDiscoveryQueries', () {
    test('rejects empty, whitespace-only, and control-character-only subjects cleanly', () {
      expect(buildExamDiscoveryQueries(subject: ''), isEmpty);
      expect(buildExamDiscoveryQueries(subject: '   \t\n  '), isEmpty);
      expect(buildExamDiscoveryQueries(subject: '\x00\x1F'), isEmpty);
    });

    test('generates transparent previewable CJK queries with institution, code, and year', () {
      final queries = buildExamDiscoveryQueries(
        subject: '高等数学',
        institution: '清华大学',
        courseCode: 'MATH101',
        yearHint: '2024',
      );
      expect(queries, hasLength(3));
      expect(queries[0].kind, EduDiscoveryQueryKind.pastPaperPdf);
      expect(queries[0].queryText, contains('清华大学 MATH101 高等数学 2024'));
      expect(queries[0].queryText, contains('filetype:pdf'));
      expect(queries[1].kind, EduDiscoveryQueryKind.syllabusOutline);
      expect(queries[1].queryText, contains('教学大纲'));
      expect(queries[2].kind, EduDiscoveryQueryKind.openLectureNotes);
      expect(queries[2].queryText, contains('filetype:pdf'));
    });

    test('generates transparent English queries for Latin subjects', () {
      final queries = buildExamDiscoveryQueries(subject: 'Linear Algebra', institution: 'MIT', courseCode: '18.06');
      expect(queries, hasLength(3));
      expect(queries[0].queryText, contains('MIT 18.06 Linear Algebra final exam past paper filetype:pdf'));
      expect(queries[1].queryText, contains('syllabus'));
    });
  });

  group('filterAndRankExamCandidates', () {
    test('a non-PDF response overrides the .pdf path and declared exam role', () {
      for (final type in ['text/html', ' Text/HTML; charset=utf-8', 'application/json']) {
        final hit = filterAndRankExamCandidates([
          EduExamDiscoveryCandidate(
            title: 'Final exam',
            url: 'https://example.edu/final.PDF',
            contentType: type,
            responsePrefix: _pdfPrefix,
            declaredRole: EduDiscoveredMaterialRole.examPdf,
          ),
        ]).accepted.single;
        expect(hit.isDirectPdfUrl, isFalse, reason: type);
        expect(hit.role, EduDiscoveredMaterialRole.examWebpageLinkOnly);
        expect(hit.role.canSplitExam, isFalse);
        expect(hit.trustReason, contains('不可直接切题'));
      }
    });

    test('a filename or MIME hint alone does not authorize splitting', () {
      final hits = filterAndRankExamCandidates(const [
        EduExamDiscoveryCandidate(title: 'Final exam', url: 'https://example.edu/final.pdf'),
        EduExamDiscoveryCandidate(
          title: 'Final exam',
          url: 'https://example.edu/download',
          contentType: 'application/pdf',
          declaredRole: EduDiscoveredMaterialRole.examPdf,
        ),
      ]).accepted;
      expect(hits, hasLength(2));
      for (final hit in hits) {
        expect(hit.isDirectPdfUrl, isFalse);
        expect(hit.role.canSplitExam, isFalse);
        expect(hit.trustReason, contains('不可直接切题'));
      }
    });

    test('checks the supplied response prefix and distinguishes exam papers from other PDFs', () {
      final hits = filterAndRankExamCandidates([
        EduExamDiscoveryCandidate(
          title: 'Final exam',
          url: 'https://example.edu/login.pdf',
          contentType: 'application/pdf',
          responsePrefix: utf8.encode('<html>Login required</html>'),
        ),
        const EduExamDiscoveryCandidate(
          title: 'Final exam',
          url: 'https://example.edu/download',
          contentType: ' Application/PDF; version=1.7',
          responsePrefix: _pdfPrefix,
        ),
        const EduExamDiscoveryCandidate(
          title: 'Lecture notes',
          url: 'https://example.edu/notes.pdf',
          responsePrefix: _pdfPrefix,
        ),
      ]).accepted;
      expect(hits.map((hit) => hit.role), [
        EduDiscoveredMaterialRole.examPdf,
        EduDiscoveredMaterialRole.openTextbook,
        EduDiscoveredMaterialRole.examWebpageLinkOnly,
      ]);
      expect(hits.first.candidate.url, endsWith('/download'));
      expect(hits.last.isDirectPdfUrl, isFalse);
    });

    test('blocks known paywall document mills via exact host/subdomain match without substring false positives', () {
      final candidates = <EduExamDiscoveryCandidate>[
        const EduExamDiscoveryCandidate(title: '百度文库真题', url: 'https://wenku.baidu.com/view/123.html'),
        const EduExamDiscoveryCandidate(title: '移动文库子域', url: 'https://m.wenku.baidu.com/view/456.html'),
        const EduExamDiscoveryCandidate(title: 'FQDN尾点绕过', url: 'https://wenku.baidu.com./view/789.html'),
        const EduExamDiscoveryCandidate(title: '道客巴巴', url: 'https://www.doc88.com/p-123.html'),
        const EduExamDiscoveryCandidate(title: '豆丁网', url: 'https://www.docin.com/p-123.html'),
        const EduExamDiscoveryCandidate(title: '原创力文档', url: 'https://max.book118.com/html/2024/1.shtm'),
        const EduExamDiscoveryCandidate(title: 'StuDocu', url: 'https://www.studocu.com/en/document/123'),
        const EduExamDiscoveryCandidate(title: 'Chegg', url: 'https://www.chegg.com/homework-help/q1'),
        const EduExamDiscoveryCandidate(title: 'CourseHero', url: 'https://www.coursehero.com/file/123/'),
        const EduExamDiscoveryCandidate(title: 'Scribd', url: 'https://www.scribd.com/document/123'),
        const EduExamDiscoveryCandidate(title: '人人文库', url: 'https://www.renrendoc.com/paper/123.html'),
        const EduExamDiscoveryCandidate(title: '智库文档付费', url: 'https://doc.mbalib.com/view/123.html'),
        const EduExamDiscoveryCandidate(title: '智库主站文档路径', url: 'https://www.mbalib.com/doc/123.html'),
        // Lookalike / non-paywall academic domains that MUST NOT be falsely blocked:
        const EduExamDiscoveryCandidate(
          title: '非付费同子串域名真题',
          url: 'https://notdoc88.edu.cn/exams/calc_2024_final.pdf',
          year: 2024,
        ),
        const EduExamDiscoveryCandidate(
          title: '路径含doc88字样的官方PDF',
          url: 'https://math.tsinghua.edu.cn/files/doc88-past-paper.pdf',
          year: 2024,
        ),
        const EduExamDiscoveryCandidate(
          title: '智库百科公开概念页',
          url: 'https://wiki.mbalib.com/wiki/贝叶斯公式',
        ),
        // Invalid/dangerous non-HTTP schemes MUST be rejected:
        const EduExamDiscoveryCandidate(title: 'XSS URL', url: 'javascript:alert(1)'),
        const EduExamDiscoveryCandidate(title: 'Local file', url: 'file:///etc/passwd'),
        const EduExamDiscoveryCandidate(title: 'Broken URL', url: 'not a url'),
      ];

      final result = filterAndRankExamCandidates(candidates);
      expect(result.blockedPaywallCount, 13);
      expect(result.rejectedInvalidUrlCount, 3);
      expect(result.accepted, hasLength(3));
      expect(
        result.accepted.map((r) => r.host),
        containsAll(['notdoc88.edu.cn', 'math.tsinghua.edu.cn', 'wiki.mbalib.com']),
      );
      // Official .edu.cn sources rank above the non-academic wiki page.
      expect(result.accepted.last.host, 'wiki.mbalib.com');
    });

    test('boosts official .edu/.ac/.gov direct PDFs and enforces honest non-PDF webpage roles', () {
      final candidates = <EduExamDiscoveryCandidate>[
        const EduExamDiscoveryCandidate(
          title: '2024 期末真题在线预览页（伪装PDF参数）',
          url: 'https://blog.example.org/exam-view?file=2024.pdf',
          declaredRole: EduDiscoveredMaterialRole.examPdf, // MUST be downgraded!
        ),
        const EduExamDiscoveryCandidate(
          title: '概率论与数理统计 2024 教学大纲与考核要求',
          url: 'https://stat.pku.edu.cn/course/syllabus.html',
        ),
        const EduExamDiscoveryCandidate(
          title: 'MIT 18.06 Final Exam Past Paper',
          url: 'https://ocw.mit.edu/courses/18-06/final_exam_2023.pdf',
          responsePrefix: _pdfPrefix,
          year: 2023,
        ),
        // Duplicate of MIT URL with uppercase host and trailing FQDN dot -> deduplicated.
        const EduExamDiscoveryCandidate(
          title: 'MIT 18.06 Final Exam Duplicate',
          url: 'https://OCW.MIT.EDU./courses/18-06/final_exam_2023.pdf',
        ),
        const EduExamDiscoveryCandidate(
          title: 'Oxford Prelims Linear Algebra Exam',
          url: 'https://courses.maths.ox.ac.uk/papers/la_2024.pdf',
          responsePrefix: _pdfPrefix,
          year: 2024,
        ),
        const EduExamDiscoveryCandidate(
          title: '开源教材 OpenStax Calculus',
          url: 'https://openstax.org/books/calculus-volume-1/pages/1-introduction',
        ),
      ];

      final result = filterAndRankExamCandidates(candidates);
      expect(result.blockedPaywallCount, 0);
      expect(result.accepted, hasLength(5));

      // Top 2 are official .edu / .ac.uk direct exam PDFs.
      expect(result.accepted[0].role, EduDiscoveredMaterialRole.examPdf);
      expect(result.accepted[0].role.canSplitExam, isTrue);
      expect(result.accepted[0].isOfficialSource, isTrue);
      expect(result.accepted[0].isDirectPdfUrl, isTrue);
      expect(result.accepted[1].role, EduDiscoveredMaterialRole.examPdf);

      // Syllabus page classified honestly.
      final syllabus = result.accepted.firstWhere((r) => r.host == 'stat.pku.edu.cn');
      expect(syllabus.role, EduDiscoveredMaterialRole.syllabusPage);
      expect(syllabus.role.canSplitExam, isFalse);

      // OpenStax textbook classified honestly.
      final textbook = result.accepted.firstWhere((r) => r.host == 'openstax.org');
      expect(textbook.role, EduDiscoveredMaterialRole.openTextbook);
      expect(textbook.isOfficialSource, isTrue);

      // HTML exam page with ?file=2024.pdf AND declaredRole=examPdf MUST stay examWebpageLinkOnly!
      final htmlExam = result.accepted.firstWhere((r) => r.host == 'blog.example.org');
      expect(htmlExam.isDirectPdfUrl, isFalse);
      expect(htmlExam.role, EduDiscoveredMaterialRole.examWebpageLinkOnly);
      expect(htmlExam.role.canSplitExam, isFalse);
    });
  });

  group('isValidPdfMagicBytes & inspectPdfMagicBytes', () {
    test('accepts genuine %PDF- headers with optional UTF-8 BOM or leading ASCII whitespace', () {
      expect(isValidPdfMagicBytes(utf8.encode('%PDF-1.7\n%binary')), isTrue);
      expect(inspectPdfMagicBytes(utf8.encode('%PDF-1.7\n')).version, '1.7');
      expect(isValidPdfMagicBytes([0xEF, 0xBB, 0xBF, ...utf8.encode('%PDF-1.4\r\n')]), isTrue);
      expect(isValidPdfMagicBytes(utf8.encode('  \t\r\n%PDF-2.0\n')), isTrue);
      expect(isValidPdfMagicBytes(utf8.encode('%PDF-')), isTrue);
    });

    test('strictly rejects HTML login/404 pages, embedded %PDF- strings, JSON, PNG, and short inputs', () {
      expect(isValidPdfMagicBytes(const []), isFalse);
      expect(isValidPdfMagicBytes(utf8.encode('%PDF')), isFalse);
      expect(isValidPdfMagicBytes(utf8.encode('<!DOCTYPE html><html><body>Login required</body></html>')), isFalse);
      expect(isValidPdfMagicBytes(utf8.encode('<html><body>Error: expected %PDF-1.7</body></html>')), isFalse);
      expect(isValidPdfMagicBytes(utf8.encode('{"error":"404 not found"}')), isFalse);
      expect(isValidPdfMagicBytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), isFalse);
      expect(isValidPdfMagicBytes([0x00, ...utf8.encode('%PDF-1.7')]), isFalse);
      final diag = inspectPdfMagicBytes(utf8.encode('<html>404</html>'));
      expect(diag.isValid, isFalse);
      expect(diag.rejectionReason, isNotNull);
    });
  });

  group('searchVerifiedTextbooks & standalone acronym matching', () {
    test('returns full curated catalog on blank query spanning STEM, CS/AI, and Economics', () {
      final all = searchVerifiedTextbooks('');
      expect(all.length, greaterThanOrEqualTo(15));
      final subjects = all.map((b) => b.subject).join(' ');
      for (final expected in ['微积分', '线性代数', '概率论', '大学物理', '电路', '信号', '数据结构', '操作系统', '网络', '机器学习', '计量经济学']) {
        expect(subjects, contains(expected));
      }
    });

    test('matches standalone uppercase acronyms AI, ML, OS, DS, NLP, CV including adjacent to CJK/punctuation without substring false positives', () {
      final osBooks = searchVerifiedTextbooks('OS');
      expect(osBooks.map((b) => b.id), ['ostep-operating-systems']);

      final osAdjacentCjk = searchVerifiedTextbooks('操作系统OS期末');
      expect(osAdjacentCjk.first.id, 'ostep-operating-systems');

      final aiBooks = searchVerifiedTextbooks('AI');
      expect(aiBooks.map((b) => b.id), containsAll(['mml-book', 'stanford-cs229-notes', 'jurafsky-slp-nlp', 'szeliski-computer-vision']));
      expect(aiBooks.map((b) => b.id), isNot(contains('openstax-calculus')));
      expect(aiBooks.map((b) => b.id), isNot(contains('beezer-linear-algebra')));

      final mlAdjacent = searchVerifiedTextbooks('AI/ML期末复习');
      expect(mlAdjacent.map((b) => b.id), containsAll(['mml-book', 'stanford-cs229-notes']));

      final dsBooks = searchVerifiedTextbooks('数据结构(DS)');
      expect(dsBooks.first.id, 'open-data-structures');

      final nlpBooks = searchVerifiedTextbooks('NLP-2025导论');
      expect(nlpBooks.first.id, 'jurafsky-slp-nlp');

      final cvBooks = searchVerifiedTextbooks('CV计算机视觉');
      expect(cvBooks.first.id, 'szeliski-computer-vision');

      // Anti-regression: unrelated English words containing 'os', 'ai', 'ds', 'ml' MUST NOT match acronyms!
      expect(searchVerifiedTextbooks('cost'), isEmpty);
      expect(searchVerifiedTextbooks('methods'), isEmpty);
      expect(searchVerifiedTextbooks('html'), isEmpty);
      final explainCalc = searchVerifiedTextbooks('explain calculus');
      expect(explainCalc, isNotEmpty);
      expect(explainCalc.map((b) => b.id), isNot(contains('mml-book')));
    });

    test('matches Chinese subject names and compound review phrases cleanly', () {
      expect(searchVerifiedTextbooks('线性代数').map((b) => b.id), containsAll(['beezer-linear-algebra', 'mit-1806-linear-algebra']));
      expect(searchVerifiedTextbooks('计量经济学').first.id, 'econometrics-with-r');
      expect(searchVerifiedTextbooks('高数微积分复习').first.id, anyOf('openstax-calculus', 'pauls-calculus-notes'));
    });
  });
}
