// Offline-first exam material discovery query builder, paywall domain filter,
// official-source ranker, strict PDF magic-byte verifier, and curated open
// university textbook catalog for DSH-EDU.
//
// Kept pure Dart with ZERO `lib/ui/` imports to obey
// `test/arch/import_direction_test.dart`.

/// Category of transparent search query shown to the learner before execution.
enum EduDiscoveryQueryKind {
  pastPaperPdf('历年真题 PDF'),
  syllabusOutline('考纲 / 教学大纲'),
  openLectureNotes('高校公开讲义');

  const EduDiscoveryQueryKind(this.label);

  final String label;
}

/// Previewable search query surfaced upfront before any network search runs.
final class EduExamDiscoveryQuery {
  const EduExamDiscoveryQuery({
    required this.id,
    required this.kind,
    required this.label,
    required this.queryText,
    required this.rationale,
  });

  final String id;
  final EduDiscoveryQueryKind kind;
  final String label;
  final String queryText;
  final String rationale;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduExamDiscoveryQuery &&
          id == other.id &&
          kind == other.kind &&
          label == other.label &&
          queryText == other.queryText &&
          rationale == other.rationale;

  @override
  int get hashCode => Object.hash(id, kind, label, queryText, rationale);

  @override
  String toString() => 'EduExamDiscoveryQuery($id: $queryText)';
}

/// Honest classification of a discovered exam resource.
///
/// HTML exam webpages are explicitly separated as [examWebpageLinkOnly] so they
/// never pretend to be splittable PDF exam papers.
enum EduDiscoveredMaterialRole {
  examPdf('真题PDF可切题', canSplitExam: true),
  examWebpageLinkOnly('网页仅外链', canSplitExam: false),
  syllabusPage('考纲单页', canSplitExam: false),
  openTextbook('开源教材', canSplitExam: false);

  const EduDiscoveredMaterialRole(this.badgeLabel, {required this.canSplitExam});

  final String badgeLabel;
  final bool canSplitExam;
}

/// Raw search candidate fed into [filterAndRankExamCandidates].
final class EduExamDiscoveryCandidate {
  const EduExamDiscoveryCandidate({
    required this.title,
    required this.url,
    this.snippet = '',
    this.contentType,
    this.responsePrefix,
    this.declaredRole,
    this.year,
  });

  final String title;
  final String url;
  final String snippet;
  final String? contentType;

  /// Leading bytes of this resource supplied by the caller, never fetched here.
  /// A matching header does not validate the full document or its provenance.
  final List<int>? responsePrefix;
  final EduDiscoveredMaterialRole? declaredRole;
  final int? year;
}

/// Accepted, ranked candidate with transparent provenance metadata.
final class EduRankedExamCandidate {
  const EduRankedExamCandidate({
    required this.candidate,
    required this.host,
    required this.role,
    required this.isOfficialSource,
    required this.isDirectPdfUrl,
    required this.score,
    required this.trustReason,
  });

  final EduExamDiscoveryCandidate candidate;
  final String host;
  final EduDiscoveredMaterialRole role;
  final bool isOfficialSource;
  final bool isDirectPdfUrl;
  final int score;
  final String trustReason;
}

/// Candidate rejected due to matching a known paywalled document mill domain.
final class EduBlockedExamCandidate {
  const EduBlockedExamCandidate({
    required this.candidate,
    required this.host,
    required this.matchedPaywallDomain,
    required this.reason,
  });

  final EduExamDiscoveryCandidate candidate;
  final String host;
  final String matchedPaywallDomain;
  final String reason;
}

/// Structured output of [filterAndRankExamCandidates].
final class EduExamDiscoveryFilterResult {
  const EduExamDiscoveryFilterResult({
    required this.accepted,
    required this.blocked,
    this.rejectedInvalidUrlCount = 0,
  });

  final List<EduRankedExamCandidate> accepted;
  final List<EduBlockedExamCandidate> blocked;
  final int rejectedInvalidUrlCount;

  int get blockedPaywallCount => blocked.length;
}

/// Diagnostic result of [inspectPdfMagicBytes].
final class EduPdfMagicCheckResult {
  const EduPdfMagicCheckResult({
    required this.isValid,
    this.version,
    this.rejectionReason,
  });

  final bool isValid;
  final String? version;
  final String? rejectionReason;
}

/// One verified open university textbook or canonical open course guide.
final class EduVerifiedTextbook {
  const EduVerifiedTextbook({
    required this.id,
    required this.subject,
    required this.title,
    required this.authors,
    required this.publisherOrSchool,
    required this.licenseLabel,
    required this.url,
    required this.summary,
    this.aliases = const [],
    this.acronyms = const [],
    this.topics = const [],
  });

  final String id;
  final String subject;
  final String title;
  final String authors;
  final String publisherOrSchool;
  final String licenseLabel;
  final String url;
  final String summary;
  final List<String> aliases;

  /// Standalone uppercase acronyms (e.g. `OS`, `AI`, `ML`, `DS`, `NLP`, `CV`)
  /// matched as whole tokens so they never collide with unrelated substrings.
  final List<String> acronyms;
  final List<String> topics;
}

/// Known paywalled document mills and homework paywall sites blocked via exact
/// host or subdomain matching (never loose substring matching).
const List<String> kEduPaywalledExamDomains = <String>[
  'wenku.baidu.com',
  'doc88.com',
  'docin.com',
  'book118.com',
  'studocu.com',
  'chegg.com',
  'coursehero.com',
  'scribd.com',
  'renrendoc.com',
  'doc.mbalib.com',
  'taodocs.com',
  'wendangwang.com',
  'doczj.com',
  'wenku.so.com',
  'ishare.iask.sina.com.cn',
  'zxxk.com',
  'xkw.com',
  'bartleby.com',
  'numerade.com',
];

/// Trusted open academic/courseware portals boosted alongside `.edu`/`.ac.*`/`.gov`.
const List<String> kEduOfficialOpenAcademicDomains = <String>[
  'openstax.org',
  'libretexts.org',
  'arxiv.org',
  'icourse163.org',
  'xuetangx.com',
  'opendatastructures.org',
  'systemsapproach.org',
  'econometrics-with-r.org',
  'szeliski.org',
  'mml-book.github.io',
];

final RegExp _kControlCharsRe = RegExp(r'[\x00-\x1F\x7F]+');
final RegExp _kCjkRe = RegExp(r'[\u4E00-\u9FFF]');
final RegExp _kEduCountryTldRe = RegExp(r'\.edu\.[a-z]{2}$');
final RegExp _kAcCountryTldRe = RegExp(r'\.ac\.[a-z]{2}$');
final RegExp _kGovCountryTldRe = RegExp(r'\.gov\.[a-z]{2}$');
final RegExp _kAsciiTokenRe = RegExp(r'[A-Za-z][A-Za-z0-9+#]*');
final RegExp _kSyllabusCueRe = RegExp(
  r'(教学大纲|考试大纲|考纲|考核要求|课程简介|syllabus|course\s+outline|curriculum|course\s+info)',
  caseSensitive: false,
);
final RegExp _kExamPaperCueRe = RegExp(
  r'(真题|试卷|期末试题|期中试题|往年卷|模拟卷|past\s+paper|final\s+exam|midterm|exam\s+paper|practice\s+exam)',
  caseSensitive: false,
);
final RegExp _kTextbookCueRe = RegExp(
  r'(开源教材|教材|openstax|libretexts|textbook|open\s+book|讲义合集|lecture\s+notes)',
  caseSensitive: false,
);

/// Builds transparent, previewable syllabus and past-paper search queries for
/// [subject] before any network request is executed.
///
/// Returns an empty list when [subject] is blank.
List<EduExamDiscoveryQuery> buildExamDiscoveryQueries({
  required String subject,
  String? institution,
  String? courseCode,
  String? yearHint,
}) {
  final cleanSubject = _cleanQueryField(subject);
  if (cleanSubject.isEmpty) return const <EduExamDiscoveryQuery>[];

  final cleanInst = _cleanQueryField(institution ?? '');
  final cleanCode = _cleanQueryField(courseCode ?? '');
  final cleanYear = _cleanQueryField(yearHint ?? '');
  final scopeParts = <String>[
    if (cleanInst.isNotEmpty) cleanInst,
    if (cleanCode.isNotEmpty) cleanCode,
    cleanSubject,
  ];
  final scope = scopeParts.join(' ');
  final hasCjk = _kCjkRe.hasMatch(scope);

  if (hasCjk) {
    final yearSuffix = cleanYear.isNotEmpty ? ' $cleanYear' : '';
    return List<EduExamDiscoveryQuery>.unmodifiable([
      EduExamDiscoveryQuery(
        id: 'past_paper_pdf',
        kind: EduDiscoveryQueryKind.pastPaperPdf,
        label: '历年期末真题 PDF',
        queryText: '$scope$yearSuffix 期末 试卷 真题 filetype:pdf',
        rationale: '优先检索可直接切题的 PDF 往年卷，后续自动屏蔽付费文档站。',
      ),
      EduExamDiscoveryQuery(
        id: 'syllabus_outline',
        kind: EduDiscoveryQueryKind.syllabusOutline,
        label: '官方教学大纲与考纲',
        queryText: '$scope 教学大纲 考试大纲 期末复习',
        rationale: '核对考核范围与章节权重，仅作单页考纲参考。',
      ),
      EduExamDiscoveryQuery(
        id: 'open_lecture_notes',
        kind: EduDiscoveryQueryKind.openLectureNotes,
        label: '高校公开讲义与习题课 PDF',
        queryText: '$scope 讲义 习题课 期末复习 filetype:pdf',
        rationale: '补充高校公开课件与典型例题，便于对照推导。',
      ),
    ]);
  }

  final yearSuffix = cleanYear.isNotEmpty ? ' $cleanYear' : '';
  return List<EduExamDiscoveryQuery>.unmodifiable([
    EduExamDiscoveryQuery(
      id: 'past_paper_pdf',
      kind: EduDiscoveryQueryKind.pastPaperPdf,
      label: 'Past Final Exam PDFs',
      queryText: '$scope$yearSuffix final exam past paper filetype:pdf',
      rationale: 'Targets direct PDF past papers eligible for offline question splitting.',
    ),
    EduExamDiscoveryQuery(
      id: 'syllabus_outline',
      kind: EduDiscoveryQueryKind.syllabusOutline,
      label: 'Official Course Syllabus',
      queryText: '$scope syllabus course outline final exam topics',
      rationale: 'Locates official course topic coverage and exam policies.',
    ),
    EduExamDiscoveryQuery(
      id: 'open_lecture_notes',
      kind: EduDiscoveryQueryKind.openLectureNotes,
      label: 'University Lecture Notes PDF',
      queryText: '$scope lecture notes practice exam filetype:pdf',
      rationale: 'Finds open university lecture notes and worked practice sets.',
    ),
  ]);
}

/// Normalizes [rawHost] to lowercase without trailing FQDN dots.
String normalizeDiscoveryHost(String rawHost) => rawHost.trim().toLowerCase().replaceAll(RegExp(r'\.+$'), '');

/// Exact host or subdomain match (`host == domain || host.endsWith('.$domain')`).
bool matchesExactDomainOrSubdomain(String normalizedHost, String domain) {
  if (normalizedHost.isEmpty || domain.isEmpty) return false;
  return normalizedHost == domain || normalizedHost.endsWith('.$domain');
}

/// Returns the matched paywall domain if [uri] points to a paywalled document
/// mill, or `null` if permitted.
String? matchPaywalledExamDomain(Uri uri) {
  final host = normalizeDiscoveryHost(uri.host);
  if (host.isEmpty) return null;
  for (final domain in kEduPaywalledExamDomains) {
    if (matchesExactDomainOrSubdomain(host, domain)) return domain;
  }
  // mbalib.com document paywalls live on doc.mbalib.com (above) and /doc or /view paths on mbalib.com.
  if (host == 'mbalib.com' || host == 'www.mbalib.com') {
    final lowerPath = uri.path.toLowerCase();
    if (lowerPath.isEmpty ||
        lowerPath == '/' ||
        lowerPath.startsWith('/doc') ||
        lowerPath.startsWith('/view') ||
        lowerPath.contains('wenku')) {
      return 'mbalib.com';
    }
  }
  return null;
}

/// Returns `true` when [uri] is hosted on an official academic (`.edu`,
/// `.edu.*`, `.ac.*`), government (`.gov`, `.gov.*`), or verified open
/// courseware/textbook domain.
bool isOfficialAcademicSource(Uri uri) {
  final host = normalizeDiscoveryHost(uri.host);
  if (host.isEmpty) return false;
  if (host.endsWith('.edu') ||
      _kEduCountryTldRe.hasMatch(host) ||
      _kAcCountryTldRe.hasMatch(host) ||
      host.endsWith('.gov') ||
      _kGovCountryTldRe.hasMatch(host)) {
    return true;
  }
  for (final domain in kEduOfficialOpenAcademicDomains) {
    if (matchesExactDomainOrSubdomain(host, domain)) return true;
  }
  return false;
}

/// Neither a URL suffix nor a MIME declaration proves the response is a PDF.
bool isDirectPdfResource(Uri uri, {String? contentType, List<int>? responsePrefix}) {
  final mime = contentType?.toLowerCase().split(';').first.trim();
  final pdfHint = mime == null || mime.isEmpty ? uri.path.toLowerCase().endsWith('.pdf') : mime == 'application/pdf';
  return pdfHint && responsePrefix != null && isValidPdfMagicBytes(responsePrefix);
}

/// Classifies a candidate honestly: HTML exam pages are NEVER labeled [EduDiscoveredMaterialRole.examPdf].
EduDiscoveredMaterialRole classifyDiscoveredMaterialRole({
  required Uri uri,
  required String title,
  required String snippet,
  String? contentType,
  List<int>? responsePrefix,
  EduDiscoveredMaterialRole? declaredRole,
}) {
  final directPdf = isDirectPdfResource(uri, contentType: contentType, responsePrefix: responsePrefix);
  if (declaredRole != null) {
    if (declaredRole == EduDiscoveredMaterialRole.examPdf && !directPdf) {
      return EduDiscoveredMaterialRole.examWebpageLinkOnly;
    }
    return declaredRole;
  }

  final combined = '$title $snippet ${uri.path}';
  final looksExam = _kExamPaperCueRe.hasMatch(combined);
  final looksSyllabus = _kSyllabusCueRe.hasMatch(combined);
  final looksTextbook = _kTextbookCueRe.hasMatch(combined);

  if (looksSyllabus && !looksExam) return EduDiscoveredMaterialRole.syllabusPage;
  if (looksTextbook && !looksExam) return EduDiscoveredMaterialRole.openTextbook;
  return directPdf ? EduDiscoveredMaterialRole.examPdf : EduDiscoveredMaterialRole.examWebpageLinkOnly;
}

/// Filters paywalled document mills and invalid/non-HTTP URLs, deduplicates by
/// normalized URL, assigns honest [EduDiscoveredMaterialRole]s, and ranks
/// official academic sources & direct PDFs highest.
EduExamDiscoveryFilterResult filterAndRankExamCandidates(List<EduExamDiscoveryCandidate> candidates) {
  final accepted = <EduRankedExamCandidate>[];
  final blocked = <EduBlockedExamCandidate>[];
  var invalidUrls = 0;
  final seenUrls = <String>{};

  for (final candidate in candidates) {
    final uri = Uri.tryParse(candidate.url.trim());
    if (uri == null || !uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.trim().isEmpty) {
      invalidUrls++;
      continue;
    }

    final host = normalizeDiscoveryHost(uri.host);
    final canonicalUrl = '${uri.scheme}://$host${uri.hasPort ? ':${uri.port}' : ''}${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
    if (!seenUrls.add(canonicalUrl)) continue;

    final paywallDomain = matchPaywalledExamDomain(uri);
    if (paywallDomain != null) {
      blocked.add(
        EduBlockedExamCandidate(
          candidate: candidate,
          host: host,
          matchedPaywallDomain: paywallDomain,
          reason: '已屏蔽付费文档站：$paywallDomain',
        ),
      );
      continue;
    }

    final official = isOfficialAcademicSource(uri);
    final directPdf = isDirectPdfResource(
      uri,
      contentType: candidate.contentType,
      responsePrefix: candidate.responsePrefix,
    );
    final role = classifyDiscoveredMaterialRole(
      uri: uri,
      title: candidate.title,
      snippet: candidate.snippet,
      contentType: candidate.contentType,
      responsePrefix: candidate.responsePrefix,
      declaredRole: candidate.declaredRole,
    );

    var score = 0;
    if (official) score += 40;
    if (directPdf) score += 35;
    score += switch (role) {
      EduDiscoveredMaterialRole.examPdf => 20,
      EduDiscoveredMaterialRole.syllabusPage => 12,
      EduDiscoveredMaterialRole.openTextbook => 10,
      EduDiscoveredMaterialRole.examWebpageLinkOnly => 4,
    };
    if (uri.scheme == 'https') score += 3;
    if (candidate.year != null && candidate.year! >= 2018 && candidate.year! <= 2030) score += 4;

    final reasons = <String>[
      if (official) '官方/高校学术域',
      if (directPdf) 'PDF 文件头已匹配' else '未核实为 PDF（不可直接切题）',
    ];

    accepted.add(
      EduRankedExamCandidate(
        candidate: candidate,
        host: host,
        role: role,
        isOfficialSource: official,
        isDirectPdfUrl: directPdf,
        score: score,
        trustReason: reasons.join(' · '),
      ),
    );
  }

  accepted.sort((a, b) {
    final scoreCmp = b.score.compareTo(a.score);
    if (scoreCmp != 0) return scoreCmp;
    if (a.isDirectPdfUrl != b.isDirectPdfUrl) return a.isDirectPdfUrl ? -1 : 1;
    if (a.isOfficialSource != b.isOfficialSource) return a.isOfficialSource ? -1 : 1;
    return a.candidate.title.compareTo(b.candidate.title);
  });

  return EduExamDiscoveryFilterResult(
    accepted: List<EduRankedExamCandidate>.unmodifiable(accepted),
    blocked: List<EduBlockedExamCandidate>.unmodifiable(blocked),
    rejectedInvalidUrlCount: invalidUrls,
  );
}

/// Strictly validates whether [bytes] starts with the `%PDF-` magic header
/// (skipping an optional UTF-8 BOM and leading ASCII whitespace only).
///
/// Rejects HTML login walls, 404 pages, JSON errors, or binary non-PDF files
/// masquerading under a `.pdf` URL.
bool isValidPdfMagicBytes(List<int> bytes) => inspectPdfMagicBytes(bytes).isValid;

/// Detailed PDF magic-byte check returning optional detected version and reason.
EduPdfMagicCheckResult inspectPdfMagicBytes(List<int> bytes) {
  if (bytes.length < 5) {
    return const EduPdfMagicCheckResult(isValid: false, rejectionReason: '文件过短，不包含 %PDF- 文件头');
  }
  var offset = 0;
  // Skip optional UTF-8 BOM (EF BB BF).
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    offset = 3;
  }
  // Skip leading ASCII whitespace only (space, tab, LF, CR); never skip arbitrary HTML.
  var skippedWhitespace = 0;
  while (offset < bytes.length && skippedWhitespace < 64) {
    final b = bytes[offset];
    if (b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D) {
      offset++;
      skippedWhitespace++;
    } else {
      break;
    }
  }
  if (bytes.length - offset < 5) {
    return const EduPdfMagicCheckResult(isValid: false, rejectionReason: '未找到有效的 %PDF- 文件头');
  }
  final matchesHeader =
      bytes[offset] == 0x25 && // %
      bytes[offset + 1] == 0x50 && // P
      bytes[offset + 2] == 0x44 && // D
      bytes[offset + 3] == 0x46 && // F
      bytes[offset + 4] == 0x2D; // -
  if (!matchesHeader) {
    return const EduPdfMagicCheckResult(
      isValid: false,
      rejectionReason: '响应内容不是真实 PDF（可能是登录页、拦截页或 404 网页）',
    );
  }

  String? version;
  if (bytes.length - offset >= 8) {
    final major = bytes[offset + 5];
    final dot = bytes[offset + 6];
    final minor = bytes[offset + 7];
    if (major >= 0x30 && major <= 0x39 && dot == 0x2E && minor >= 0x30 && minor <= 0x39) {
      version = '${String.fromCharCode(major)}.${String.fromCharCode(minor)}';
    }
  }
  return EduPdfMagicCheckResult(isValid: true, version: version);
}

/// Curated offline catalog of verified open university textbooks & course guides
/// spanning major STEM, CS/AI, and Economics subjects.
const List<EduVerifiedTextbook> kEduVerifiedTextbookCatalog = <EduVerifiedTextbook>[
  EduVerifiedTextbook(
    id: 'openstax-calculus',
    subject: '高等数学 / 微积分',
    title: 'Calculus Volume 1–3 (OpenStax)',
    authors: 'Gilbert Strang, Edwin Herman',
    publisherOrSchool: 'OpenStax · Rice University',
    licenseLabel: 'CC BY-NC-SA 开源教材',
    url: 'https://openstax.org/details/books/calculus-volume-1',
    summary: '涵盖极限、导数、分部/换元积分、级数与多元微积分，配套完整例题与分节习题。',
    aliases: ['高数', '高等数学', '微积分', 'calculus', 'math'],
    acronyms: ['CALC'],
    topics: ['极限', '导数', '不定积分', '定积分', '级数', '多元微积分'],
  ),
  EduVerifiedTextbook(
    id: 'pauls-calculus-notes',
    subject: '高等数学 / 微积分',
    title: "Paul's Online Math Notes: Calculus I–III & Differential Equations",
    authors: 'Paul Dawkins',
    publisherOrSchool: 'Lamar University (.edu)',
    licenseLabel: '高校公开讲义',
    url: 'https://tutorial.math.lamar.edu/',
    summary: '考前速查友好，分题型拆解微积分与常微分方程的常见变形套路与易错点。',
    aliases: ['高数', '微积分', '常微分方程', '微分方程', 'calculus', 'differential equations'],
    acronyms: ['ODE'],
    topics: ['微分方程', '分部积分', '泰勒展开', '拉普拉斯变换'],
  ),
  EduVerifiedTextbook(
    id: 'beezer-linear-algebra',
    subject: '线性代数',
    title: 'A First Course in Linear Algebra',
    authors: 'Robert A. Beezer',
    publisherOrSchool: 'University of Puget Sound (.edu)',
    licenseLabel: 'GNU FDL 开源教材',
    url: 'https://linear.ups.edu/',
    summary: '严谨梳理线性方程组、矩阵秩、向量空间、特征值对角化与正交分解。',
    aliases: ['线代', '线性代数', '矩阵论', 'linear algebra'],
    acronyms: ['LA'],
    topics: ['矩阵', '行列式', '特征值', '正交对角化', '二次型'],
  ),
  EduVerifiedTextbook(
    id: 'mit-1806-linear-algebra',
    subject: '线性代数',
    title: 'MIT 18.06 Linear Algebra OpenCourseWare',
    authors: 'Gilbert Strang',
    publisherOrSchool: 'MIT OpenCourseWare (.edu)',
    licenseLabel: 'CC BY-NC-SA 公开课',
    url: 'https://ocw.mit.edu/courses/18-06-linear-algebra-spring-2010/',
    summary: '四大基本子空间几何直觉、最小二乘与奇异值分解，附历年公开作业与试卷。',
    aliases: ['线代', '线性代数', 'linear algebra', 'mit 18.06', 'svd'],
    acronyms: ['LA', 'SVD'],
    topics: ['四大子空间', '投影', '特征分解', '奇异值分解'],
  ),
  EduVerifiedTextbook(
    id: 'harvard-stat110-probability',
    subject: '概率论与数理统计',
    title: 'Introduction to Probability (Harvard Stat 110)',
    authors: 'Joseph K. Blitzstein, Jessica Hwang',
    publisherOrSchool: 'Harvard University (.edu)',
    licenseLabel: '高校开放阅读版',
    url: 'https://projects.iq.harvard.edu/stat110/home',
    summary: '深入浅出讲解条件概率、贝叶斯公式、随机变量分布、期望方差与极限定理。',
    aliases: ['概率论', '概率统计', '数理统计', 'probability', 'statistics'],
    acronyms: ['PROB', 'STAT'],
    topics: ['条件概率', '贝叶斯公式', '正态分布', '大数定律', '中心极限定理'],
  ),
  EduVerifiedTextbook(
    id: 'openstax-university-physics',
    subject: '大学物理',
    title: 'University Physics Volume 1–3 (OpenStax)',
    authors: 'Samuel J. Ling, Jeff Sanny, William Moebs',
    publisherOrSchool: 'OpenStax · Rice University',
    licenseLabel: 'CC BY 开源教材',
    url: 'https://openstax.org/details/books/university-physics-volume-1',
    summary: '完整覆盖力学、热学、电磁学、光学与近代物理，配概念自检与计算题。',
    aliases: ['大物', '大学物理', '力学', '电磁学', 'physics'],
    acronyms: ['PHYS'],
    topics: ['牛顿力学', '刚体转动', '高斯定理', '麦克斯韦方程', '波动光学'],
  ),
  EduVerifiedTextbook(
    id: 'feynman-lectures-physics',
    subject: '大学物理',
    title: 'The Feynman Lectures on Physics',
    authors: 'Richard P. Feynman, Robert B. Leighton, Matthew Sands',
    publisherOrSchool: 'Caltech (.edu)',
    licenseLabel: 'Caltech 官方免费在线版',
    url: 'https://www.feynmanlectures.caltech.edu/',
    summary: '经典物理直觉参考，适合考前打通守恒律、电磁场与量子概念的底层理解。',
    aliases: ['大学物理', '费曼物理学讲义', '物理', 'physics', 'feynman'],
    acronyms: ['PHYS'],
    topics: ['能量守恒', '电磁感应', '干涉衍射', '量子力学基础'],
  ),
  EduVerifiedTextbook(
    id: 'mit-6002-circuits',
    subject: '电路原理',
    title: 'MIT 6.002 Circuits and Electronics & Open Electric Circuits',
    authors: 'Anant Agarwal, Jeffrey H. Lang',
    publisherOrSchool: 'MIT OpenCourseWare (.edu)',
    licenseLabel: 'CC BY-NC-SA 公开课',
    url: 'https://ocw.mit.edu/courses/6-002-circuits-and-electronics-spring-2007/',
    summary: '节点电压法、戴维南/诺顿等效、一阶/二阶动态电路暂态分析与交流相量法。',
    aliases: ['电路', '电路原理', '电路分析', '模电', 'circuits', 'electronics'],
    acronyms: ['EE', 'KCL', 'KVL'],
    topics: ['基尔霍夫定律', '戴维南等效', '动态电路', '正弦稳态', '运放'],
  ),
  EduVerifiedTextbook(
    id: 'openstax-signals-systems',
    subject: '信号与系统',
    title: 'Signals and Systems (OpenStax / LibreTexts)',
    authors: 'Richard Baraniuk et al.',
    publisherOrSchool: 'Rice University / LibreTexts',
    licenseLabel: 'CC BY 开源教材',
    url: 'https://eng.libretexts.org/Bookshelves/Electrical_Engineering/Signal_Processing_and_Modeling/Signals_and_Systems_(Baraniuk_et_al.)',
    summary: 'LTI 系统卷积、傅里叶级数与变换、拉普拉斯变换、Z 变换与采样定理系统梳理。',
    aliases: ['信号与系统', '信号处理', 'signals and systems', 'dsp'],
    acronyms: ['DSP', 'LTI'],
    topics: ['卷积', '傅里叶变换', '拉普拉斯变换', 'Z变换', '奈奎斯特采样'],
  ),
  EduVerifiedTextbook(
    id: 'open-data-structures',
    subject: '数据结构与算法',
    title: 'Open Data Structures (Pat Morin)',
    authors: 'Pat Morin',
    publisherOrSchool: 'Carleton University',
    licenseLabel: 'CC BY 开源教材',
    url: 'https://opendatastructures.org/',
    summary: '数组链表、栈队列、哈希表、二叉树/红黑树、堆与图算法复杂度分析与实现。',
    aliases: ['数据结构', '算法', '数据结构与算法', 'data structures', 'algorithms'],
    acronyms: ['DS', 'DSA'],
    topics: ['链表', '哈希表', '红黑树', '优先队列', '最短路', '排序'],
  ),
  EduVerifiedTextbook(
    id: 'erickson-algorithms',
    subject: '数据结构与算法',
    title: 'Algorithms (Jeff Erickson)',
    authors: 'Jeff Erickson',
    publisherOrSchool: 'University of Illinois Urbana-Champaign (.edu)',
    licenseLabel: 'CC BY 开源教材',
    url: 'https://jeffe.cs.illinois.edu/teaching/algorithms/',
    summary: '递归分治、动态规划、贪心、图论与 NP 完全性，附大量高质量大学考题。',
    aliases: ['算法', '算法导论', '数据结构与算法', 'algorithms', 'dynamic programming'],
    acronyms: ['DSA', 'DP'],
    topics: ['递归', '动态规划', '贪心算法', '最小生成树', '网络流', 'NP完全'],
  ),
  EduVerifiedTextbook(
    id: 'ostep-operating-systems',
    subject: '操作系统',
    title: 'Operating Systems: Three Easy Pieces (OSTEP)',
    authors: 'Remzi H. Arpaci-Dusseau, Andrea C. Arpaci-Dusseau',
    publisherOrSchool: 'University of Wisconsin-Madison (.edu)',
    licenseLabel: '官方免费 PDF',
    url: 'https://pages.cs.wisc.edu/~remzi/OSTEP/',
    summary: '进程调度、虚拟内存分页与置换、并发锁/死锁与文件系统持久化核心考纲全覆盖。',
    aliases: ['操作系统', 'operating systems', 'ostep', 'xv6'],
    acronyms: ['OS'],
    topics: ['进程调度', '虚拟内存', '页表', '并发锁', '死锁', '文件系统'],
  ),
  EduVerifiedTextbook(
    id: 'systems-approach-networks',
    subject: '计算机网络',
    title: 'Computer Networks: A Systems Approach',
    authors: 'Larry Peterson, Bruce Davie',
    publisherOrSchool: 'Systems Approach Open Book',
    licenseLabel: 'CC BY 开源教材',
    url: 'https://book.systemsapproach.org/',
    summary: '链路层、IP 子网划分与路由协议、TCP 拥塞控制与流量控制、HTTP/DNS 协议详解。',
    aliases: ['计网', '计算机网络', '网络原理', 'computer networks', 'networking'],
    acronyms: ['CN', 'TCP', 'IP'],
    topics: ['子网划分', '路由协议', 'TCP拥塞控制', '滑动窗口', 'DNS', 'HTTPS'],
  ),
  EduVerifiedTextbook(
    id: 'mml-book',
    subject: '人工智能与机器学习',
    title: 'Mathematics for Machine Learning',
    authors: 'Marc Peter Deisenroth, A. Aldo Faisal, Cheng Soon Ong',
    publisherOrSchool: 'Cambridge / Official Open PDF',
    licenseLabel: '官方免费 PDF',
    url: 'https://mml-book.github.io/',
    summary: '连接线性代数、矩阵微积分、概率推断与线性回归、PCA、GMM、SVM 推导。',
    aliases: ['人工智能', '机器学习', '深度学习', 'machine learning', 'artificial intelligence'],
    acronyms: ['AI', 'ML'],
    topics: ['反向传播', '最大似然', '主成分分析', '支持向量机', '贝叶斯推断'],
  ),
  EduVerifiedTextbook(
    id: 'stanford-cs229-notes',
    subject: '人工智能与机器学习',
    title: 'Stanford CS229 Machine Learning Course Notes',
    authors: 'Andrew Ng, Tengyu Ma',
    publisherOrSchool: 'Stanford University (.edu)',
    licenseLabel: '高校公开讲义',
    url: 'https://cs229.stanford.edu/',
    summary: '监督学习、广义线性模型、正则化、偏差方差权衡、EM 算法与核方法精炼推导。',
    aliases: ['人工智能', '机器学习', 'stanford cs229', 'machine learning'],
    acronyms: ['AI', 'ML'],
    topics: ['逻辑回归', '正则化', '偏差方差', 'EM算法', '核方法'],
  ),
  EduVerifiedTextbook(
    id: 'jurafsky-slp-nlp',
    subject: '自然语言处理',
    title: 'Speech and Language Processing (3rd ed. Open Draft)',
    authors: 'Dan Jurafsky, James H. Martin',
    publisherOrSchool: 'Stanford University (.edu)',
    licenseLabel: '作者官方免费开放版',
    url: 'https://web.stanford.edu/~jurafsky/slp3/',
    summary: '语言模型、词向量、Transformer 注意力机制、序列标注与大语言模型原理。',
    aliases: ['自然语言处理', '人工智能', 'natural language processing', 'transformer'],
    acronyms: ['NLP', 'AI', 'LLM'],
    topics: ['N-gram', '词嵌入', 'Transformer', '注意力机制', '句法分析'],
  ),
  EduVerifiedTextbook(
    id: 'szeliski-computer-vision',
    subject: '计算机视觉',
    title: 'Computer Vision: Algorithms and Applications (2nd ed.)',
    authors: 'Richard Szeliski',
    publisherOrSchool: 'Official Author Open Edition',
    licenseLabel: '作者官方免费 PDF',
    url: 'https://szeliski.org/Book/',
    summary: '图像滤波、特征检测与匹配、相机标定、对极几何、三维重建与视觉识别。',
    aliases: ['计算机视觉', '图像处理', '人工智能', 'computer vision'],
    acronyms: ['CV', 'AI'],
    topics: ['卷积滤波', '特征点匹配', '相机模型', '对极几何', '目标检测'],
  ),
  EduVerifiedTextbook(
    id: 'econometrics-with-r',
    subject: '计量经济学',
    title: 'Introduction to Econometrics with R',
    authors: 'Christoph Hanck, Martin Arnold, Alexander Gerber, Martin Schmelzer',
    publisherOrSchool: 'University of Duisburg-Essen',
    licenseLabel: '开源在线教材',
    url: 'https://www.econometrics-with-r.org/',
    summary: 'OLS 回归、假设检验、异方差稳健标准误、面板数据固定效应与工具变量法。',
    aliases: ['计量经济学', '计量', '经济学', 'econometrics', 'ols'],
    acronyms: ['ECON', 'OLS', 'IV'],
    topics: ['最小二乘回归', '假设检验', '异方差', '工具变量', '面板数据'],
  ),
  EduVerifiedTextbook(
    id: 'openstax-economics',
    subject: '微观与宏观经济学',
    title: 'Principles of Economics 3e (OpenStax)',
    authors: 'David Shapiro, Daniel MacDonald, Steven A. Greenlaw',
    publisherOrSchool: 'OpenStax · Rice University',
    licenseLabel: 'CC BY 开源教材',
    url: 'https://openstax.org/details/books/principles-economics-3e',
    summary: '供需弹性、消费者选择、市场结构、GDP/通胀与货币财政政策核心概念与例题。',
    aliases: ['经济学', '微观经济学', '宏观经济学', 'economics', 'microeconomics', 'macroeconomics'],
    acronyms: ['ECON'],
    topics: ['供需均衡', '弹性', '垄断竞争', 'IS-LM', '货币政策'],
  ),
];

/// Searches the curated offline textbook catalog with exact standalone acronym
/// matching (e.g. `AI`, `ML`, `OS`, `DS`, `NLP`, `CV` match standalone tokens
/// even adjacent to CJK/punctuation, without false substring matches inside
/// unrelated words like `cost`, `main`, `methods`, or `html`).
List<EduVerifiedTextbook> searchVerifiedTextbooks(
  String query, {
  List<EduVerifiedTextbook> catalog = kEduVerifiedTextbookCatalog,
}) {
  final cleaned = _cleanQueryField(query);
  if (cleaned.isEmpty) return List<EduVerifiedTextbook>.unmodifiable(catalog);

  final asciiTokens = [
    for (final m in _kAsciiTokenRe.allMatches(cleaned)) m.group(0)!.toLowerCase(),
  ];
  final cjkSegments = [
    for (final m in RegExp(r'[\u4E00-\u9FFF]+').allMatches(cleaned)) m.group(0)!,
  ];

  final scored = <({EduVerifiedTextbook book, int score, int index})>[];
  for (var i = 0; i < catalog.length; i++) {
    final book = catalog[i];
    final score = _scoreTextbookMatch(book, asciiTokens: asciiTokens, cjkSegments: cjkSegments);
    if (score > 0) {
      scored.add((book: book, score: score, index: i));
    }
  }

  scored.sort((a, b) {
    final cmp = b.score.compareTo(a.score);
    return cmp != 0 ? cmp : a.index.compareTo(b.index);
  });
  return List<EduVerifiedTextbook>.unmodifiable([for (final entry in scored) entry.book]);
}

int _scoreTextbookMatch(
  EduVerifiedTextbook book, {
  required List<String> asciiTokens,
  required List<String> cjkSegments,
}) {
  final acronymSet = {for (final a in book.acronyms) a.toLowerCase()};
  final subjectLower = book.subject.toLowerCase();
  final titleLower = book.title.toLowerCase();
  final aliasLowers = [for (final a in book.aliases) a.toLowerCase()];
  final topicLowers = [for (final t in book.topics) t.toLowerCase()];
  final metaLower = '${book.authors} ${book.publisherOrSchool} ${book.summary}'.toLowerCase();

  final titleWordTokens = _extractLowerAsciiTokens('$subjectLower $titleLower ${aliasLowers.join(' ')}');
  final topicWordTokens = _extractLowerAsciiTokens(topicLowers.join(' '));

  var score = 0;
  var matchedGroups = 0;

  for (final token in asciiTokens) {
    var tokenScore = 0;
    if (acronymSet.contains(token)) {
      tokenScore += 90;
    } else if (token.length <= 3) {
      // Short Latin acronyms/codes match ONLY exact standalone tokens (never substrings like 'os' in 'cost').
      if (titleWordTokens.contains(token)) {
        tokenScore += 65;
      } else if (topicWordTokens.contains(token)) {
        tokenScore += 40;
      }
    } else {
      if (aliasLowers.any((a) => a == token) || titleWordTokens.contains(token)) {
        tokenScore += 70;
      } else if (titleLower.contains(token) || subjectLower.contains(token)) {
        tokenScore += 50;
      } else if (aliasLowers.any((a) => a.contains(token)) || topicLowers.any((t) => t.contains(token))) {
        tokenScore += 35;
      } else if (metaLower.contains(token)) {
        tokenScore += 18;
      }
    }
    if (tokenScore > 0) {
      score += tokenScore;
      matchedGroups++;
    }
  }

  for (final seg in cjkSegments) {
    var segScore = 0;
    if (book.subject.contains(seg)) {
      segScore += 80;
    } else if (book.aliases.any((a) => a.contains(seg))) {
      segScore += 72;
    } else if (book.topics.any((t) => t.contains(seg))) {
      segScore += 48;
    } else if (book.title.contains(seg) || book.summary.contains(seg)) {
      segScore += 30;
    } else if (seg.length >= 4) {
      // Match compound Chinese phrases like "高数微积分复习" or "操作系统复习" via prefix/alias containment.
      for (final alias in book.aliases) {
        if (_kCjkRe.hasMatch(alias) && alias.length >= 2 && seg.contains(alias)) {
          segScore += 62;
          break;
        }
      }
      if (segScore == 0) {
        for (final topic in book.topics) {
          if (_kCjkRe.hasMatch(topic) && topic.length >= 2 && seg.contains(topic)) {
            segScore += 36;
            break;
          }
        }
      }
    }
    if (segScore > 0) {
      score += segScore;
      matchedGroups++;
    }
  }

  if (matchedGroups == 0) return 0;
  return score;
}

Set<String> _extractLowerAsciiTokens(String input) => {
  for (final m in _kAsciiTokenRe.allMatches(input)) m.group(0)!.toLowerCase(),
};

String _cleanQueryField(String raw) => raw.replaceAll(_kControlCharsRe, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
