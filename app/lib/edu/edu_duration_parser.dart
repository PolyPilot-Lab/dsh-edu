// Pure-Dart deterministic colloquial Chinese & English study-duration parser
// with strict recurring-rate ambiguity rejection for DSH-EDU.
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

/// Outcome status of [parseColloquialStudyMinutes].
enum EduDurationParseStatus {
  /// Parsed a concrete finite study budget cleanly.
  ok,

  /// Rejected a recurring/per-day rate (e.g. `每天2小时`, `2h per day`, `daily 1h`)
  /// so the caller asks the learner for a total review span instead of guessing.
  ambiguousRecurring,

  /// Empty, negative, zero, clock-time, absurd, or unrecognized input.
  invalid,
}

/// Structured output of [parseColloquialStudyMinutes], explicitly separating
/// realistic study-budget minutes from wall-clock multi-day spans.
final class EduDurationParseResult {
  const EduDurationParseResult._({
    required this.status,
    this.studyMinutes,
    this.wallClockMinutes,
    this.spanDays,
    this.isMultiDay = false,
    this.isApproximate = false,
    this.clarificationPrompt,
  });

  const EduDurationParseResult.ok({
    required int studyMinutes,
    int? wallClockMinutes,
    int? spanDays,
    bool isMultiDay = false,
    bool isApproximate = false,
  }) : this._(
         status: EduDurationParseStatus.ok,
         studyMinutes: studyMinutes,
         wallClockMinutes: wallClockMinutes ?? studyMinutes,
         spanDays: spanDays,
         isMultiDay: isMultiDay,
         isApproximate: isApproximate,
       );

  const EduDurationParseResult.ambiguousRecurring({
    String clarificationPrompt = '你说的是每天/每周的节奏，还需要告诉我总共有几天或一共能投入多少小时，我才能准确排路线。',
  }) : this._(
         status: EduDurationParseStatus.ambiguousRecurring,
         clarificationPrompt: clarificationPrompt,
       );

  const EduDurationParseResult.invalid({
    String clarificationPrompt = '未能识别有效的复习总时长，请告诉我具体时间（如「45 分钟」「2 小时」或「3 天」）。',
  }) : this._(
         status: EduDurationParseStatus.invalid,
         clarificationPrompt: clarificationPrompt,
       );

  final EduDurationParseStatus status;

  /// Realistic study-budget minutes (`240/day` for 1–2 day sprints, `150/day`
  /// for multi-day cycles `> 2` days, exact minutes for sub-day budgets).
  /// Null unless [status] is [EduDurationParseStatus.ok].
  final int? studyMinutes;

  /// Calendar wall-clock minutes (`1440` per full day; equals [studyMinutes]
  /// for single-session inputs).
  final int? wallClockMinutes;

  /// Whole-day span when expressed in days/weeks (`1` for `一天`, `3` for `三天`,
  /// `7` for `一周`), else `null`.
  final int? spanDays;

  /// True for multi-day spans (`spanDays != null && spanDays! > 1`).
  final bool isMultiDay;

  /// True for staged review cycles (`wallClockMinutes >= 1440`, matching
  /// `kEduExamReviewDurations` where `>= 1 天` is a review cycle).
  bool get isCycle => (wallClockMinutes ?? 0) >= 1440;

  /// True for colloquial blocks (`一晚上`, `一下午`) or fuzzy ranges (`两三个小时`).
  final bool isApproximate;

  /// Actionable prompt for the UI when [status] is not [EduDurationParseStatus.ok].
  final String? clarificationPrompt;

  bool get isOk => status == EduDurationParseStatus.ok && studyMinutes != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduDurationParseResult &&
          status == other.status &&
          studyMinutes == other.studyMinutes &&
          wallClockMinutes == other.wallClockMinutes &&
          spanDays == other.spanDays &&
          isMultiDay == other.isMultiDay &&
          isApproximate == other.isApproximate &&
          clarificationPrompt == other.clarificationPrompt;

  @override
  int get hashCode => Object.hash(
    status,
    studyMinutes,
    wallClockMinutes,
    spanDays,
    isMultiDay,
    isApproximate,
    clarificationPrompt,
  );

  @override
  String toString() =>
      'EduDurationParseResult(status: ${status.name}, studyMinutes: $studyMinutes, '
      'wallClockMinutes: $wallClockMinutes, spanDays: $spanDays, isMultiDay: $isMultiDay, '
      'isApproximate: $isApproximate)';
}

/// Sustainable study minutes assumed per full day for 1–2 day review sprints
/// (`4 hours / day`: `1 天 = 240 min`, `2 天 = 480 min`).
const int kEduStudyMinutesPerFullDay = 240;

/// Sustainable study minutes assumed per day for multi-day review cycles
/// (`> 2` days, `2.5 hours / day`: `3 天 = 450 min`, `1 周 = 1050 min`).
const int kEduStudyMinutesPerCycleDay = 150;

/// Sustainable study minutes assumed for a 1-week review cycle (`7 × 150 = 1050`).
const int kEduStudyMinutesPerWeek = 7 * kEduStudyMinutesPerCycleDay;

/// Upper bound on raw untrusted input length to prevent quadratic RegExp scanning.
const int kEduMaxDurationInputLength = 512;

/// Maximum accepted span (`60` calendar days) to reject absurd typos like `999天`.
const int _kMaxSpanDays = 60;
const int _kMaxDirectStudyMinutes = 24 * 60 * 14; // 14 full days of raw hours

/// Converts a calendar day span into sustainable study-budget minutes using the
/// shared exam-review budget curve (`<= 2` days: `240m/day`; `> 2` days: `150m/day`).
int eduStudyMinutesForDays(double days) {
  final rate = days <= 2.0 ? kEduStudyMinutesPerFullDay : kEduStudyMinutesPerCycleDay;
  return (days * rate).round();
}

// Exact canonical output of `formatEduReviewDurationLabel` for compound day + sub-day
// spans (`1 天 1 小时`, `1 天 30 分钟`, `2 天 3 小时`, `1 天 2 小时 30 分钟`).
// Spaces around `天` distinguish formatter output from colloquial rates (`1天2小时`).
final _kCanonicalDayCompoundRe = RegExp(
  r'^(\d+)\s+天\s+(?:(\d+)\s+小时(?:\s+(\d+)\s+分钟)?|(\d+)\s+分钟)$',
);

// Strict recurring / per-day / per-week rate patterns (MUST reject!).
final _kChineseRecurringRe = RegExp(
  r'(?:每天|每日|每晚|每早|每上午|每下午|每周|每星期|每礼拜|每月|天天|日均|平均每(?:天|日|周)|每(?:天|日|晚|周)\s*[学看刷抽花]|/\s*(?:天|日|周|星期|礼拜))',
);

// Colloquial Chinese per-day/week rate without `每`, e.g. `一天2小时`, `一天复习2小时`,
// `一天2-3小时`, `一天一个半小时`, `一个星期3小时`, `一周3小时`.
final _kImplicitChineseRateRe = RegExp(
  r'(?:^|[^\d一二两三四五六七八九十百])(?:一|1)\s*(?:个\s*(?:星期|礼拜)|(?:天|日|周|星期|礼拜))'
  r'(?!\s*[零又])'
  r'(?:\s*(?:大概|大约|约|能|可以|最多|至少|也就|差不多))?'
  r'(?:\s*(?:复习|学习|学|看|刷|抽|花|安排|左右))?'
  r'\s*(?:一个?半|半|[一二两三四五六七八九十]+|\d+(?:\.\d+)?(?:\s*[-~～至到]\s*\d+(?:\.\d+)?)?)'
  r'\s*(?:个?\s*(?:小时|钟头)|分钟|分(?![数钟子解类之法钱])|(?:hours?|hrs?|hr|h|minutes?|mins?|min|m)(?=$|[^a-zA-Z0-9]))',
  caseSensitive: false,
);

final _kEnglishRecurringRe = RegExp(
  r'(?:\b(?:daily|nightly|weekly|monthly)\b'
  r'|\b(?:per|every|each)\s+(?:day|night|morning|afternoon|evening|week|month)\b'
  r'|/\s*(?:day|d|wk|week)\b'
  r'|\b(?:half\s+(?:an?\s+)?|an?|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty(?:-five)?|fifty|sixty|ninety|\d+(?:\.\d+)?(?:\s*(?:-|to)\s*\d+(?:\.\d+)?)?)\s*(?:hours?|hrs?|hr|h|minutes?|mins?|min|m)\s+a\s+(?:day|week|night|morning|afternoon|evening)\b)',
  caseSensitive: false,
);

// Negative value guard (e.g. `-30分钟`, `-2h`, `负两小时`).
// Excludes binary range hyphens preceded by a digit (e.g. `2 - 3小时`, `1.5 - 2.5h`).
final _kNegativeDurationRe = RegExp(
  r'(?:(?:^|[,，(（:])\s*-\s*\d|(?<![\d.])\s-\s*\d|负\s*[一二两三四五六七八九十\d])',
);

// Score phrase guard so exam targets (`目标考80-90分`, `考了90分`, `满分100分`, `零分起步`)
// are stripped before numeric range and zero/minute matching.
final _kExamScorePhraseRe = RegExp(
  r'(?:(?:考|拿|得|满分|目标|总分|及格|提|涨|差|丢)\s*(?:了|到|上|是|为|个)?\s*'
  r'(?:[一二两三四五六七八九十百零]+|\d+(?:\.\d+)?)'
  r'(?:\s*[-~～至到]\s*(?:[一二两三四五六七八九十百零]+|\d+(?:\.\d+)?))?'
  r'\s*分(?!钟)|(?:零|0)\s*分(?:起步|基础))',
);

// Calendar date guard so exam dates (`6月15日考试`, `2026年5月1日期末`) are never read as day spans.
final _kCalendarDateRe = RegExp(
  r'(?:\d{2,4}\s*年\s*)?(?:\d{1,2}|[一二三四五六七八九十]{1,3})\s*月\s*(?:\d{1,2}|[一二三四五六七八九十]{1,3})\s*[日号]',
);

// Valid positive-hour + zero-minute compound (`1小时0分`, `2h 0m`) stripped before zero guard.
final _kPositiveHourZeroMinRe = RegExp(
  r'((?:[一二两三四五六七八九十百]+|[1-9]\d*)\s*(?:个?\s*(?:小时|钟头)|(?:hours?|hrs?|hr|h)(?![a-zA-Z])))\s*(?:零|又|\band\b)?\s*0+(?:\.0+)?\s*(?:分钟|分(?![数钟子解类之法钱])|(?:minutes?|mins?|min|m)(?=$|[^a-zA-Z0-9]))',
  caseSensitive: false,
);

// Zero duration guard (e.g. `0分钟`, `0小时`, `0天`, `零分钟`, `0h`, `0 min`).
final _kZeroDurationRe = RegExp(
  r'(?:^|[^\d.])(?:0+(?:\.0+)?|零)\s*(?:个?\s*(?:小时|钟头)|分钟|分(?![数钟子解类之法钱起])|天|日|周(?![期年])|星期|礼拜|(?:hours?|hrs?|hr|h|minutes?|mins?|min|m|days?|weeks?|wks?)(?=$|[^a-zA-Z0-9]))',
  caseSensitive: false,
);

// Clock time guard (e.g. `下午3点`, `晚上8点半`, `晚上8点15分`, `八点十五分`, `14:30`, `3pm`).
final _kClockTimeRe = RegExp(
  r'(?:(?:\d{1,2}|(?<!有)[一二两三四五六七八九十]{1,3})\s*点(?:\s*(?:半|整|(?:\d{1,2}|[一二两三四五六七八九十零]{1,3})\s*分(?!钟)))?'
  r'|\b\d{1,2}:\d{2}\b'
  r'|\b\d{1,2}\s*(?:am|pm)\b)',
  caseSensitive: false,
);

// Explicit numeric range with unit: `2-3小时`, `2 - 3小时`, `1.5~2.5h`, `30-45分钟`, `2-3天`, `2 to 3 hours`.
final _kNumericRangeRe = RegExp(
  r'(?<![a-zA-Z\d.])(\d+(?:\.\d+)?)\s*(?:[-~～至到]|\bto\b)\s*(\d+(?:\.\d+)?)\s*'
  r'(?:个?\s*(小时)|钟头|(分钟)|分(?![数钟子解类之法钱])|(天)|日|(周|星期|礼拜)(?![期年])'
  r'|(hours?|hrs?|h)(?=$|[^a-zA-Z0-9])'
  r'|(minutes?|mins?|min|m)(?=$|[^a-zA-Z0-9])'
  r'|(days?)(?=$|[^a-zA-Z0-9])'
  r'|(weeks?|wks?)(?=$|[^a-zA-Z0-9]))',
  caseSensitive: false,
);

// Fuzzy Chinese adjacent-number hour range: `两三个小时`, `一两小时`, `三四个小时`, `一两个小时`.
// Group 2 includes `两` and excludes `十` so `八十小时`/`九十小时` parse as 80/90 hours.
final _kChineseFuzzyHourRangeRe = RegExp(
  r'(?<![一二两三四五六七八九十百零])([一二两三四五六七八九])([二两三四五六七八九])\s*个?\s*(?:小时|钟头)',
);

// Fuzzy Chinese day range: `两三天`, `一两天`, `三四天`.
// Group 2 includes `两` and excludes `十` so `八十天`/`九十天` are rejected by `_kMaxSpanDays`.
final _kChineseFuzzyDayRangeRe = RegExp(
  r'(?<![一二两三四五六七八九十百零])([一二两三四五六七八九])([二两三四五六七八九])\s*(?:天|日)',
);

// Half-hour / N-and-a-half hours: `半小时`, `半个小时`, `一个半小时`, `1小时半`, `half an hour`, `an hour and a half`.
final _kChineseHalfHourRe = RegExp(
  r'(?:([一二两三四五六七八九十百零]+|\d+)\s*个?\s*半\s*(?:小时|钟头)|([一二两三四五六七八九十百零]+|\d+)\s*(?:个?小时|钟头)\s*半|半\s*个?\s*(?:小时|钟头))',
);

final _kEnglishNAndHalfHourRe = RegExp(
  r'\b(\d+|an?|one|two|three|four|five|six|seven|eight|nine|ten)\s+(?:hours?|hrs?)\s+and\s+a\s+half\b',
  caseSensitive: false,
);

final _kEnglishHalfHourRe = RegExp(r'\bhalf\s+(?:an?\s+)?hour\b', caseSensitive: false);

// Compound days + hours/minutes (`2天3小时`, `1天零2小时`, `2 days 3 hours`, `1 day and 2 hours`).
final _kDayCompoundRe = RegExp(
  r'(?:(?<![一二两三四五六七八九十百零\d])([一二两三四五六七八九十]+|\d+)\s*(?:天|日)\s*(?:零|又)?\s*'
  r'(?:([一二两三四五六七八九十百零]+|\d+)\s*(?:个?\s*(?:小时|钟头)|(?:hours?|hrs?|hr|h)(?=$|[^a-zA-Z0-9]))(?:\s*(?:零|又)?\s*([一二两三四五六七八九十百零]+|\d+)\s*(?:分钟|分(?![数钟子解类之法钱])|(?:minutes?|mins?|min|m)(?=$|[^a-zA-Z0-9])))?'
  r'|([一二两三四五六七八九十百零]+|\d+)\s*(?:分钟|分(?![数钟子解类之法钱])|(?:minutes?|mins?|min|m)(?=$|[^a-zA-Z0-9])))'
  r'|\b(\d+|one|two|three|four|five|six|seven|a)\s+days?\s+(?:and\s+)?(?:(\d+|one|two|three|four|five|six|seven|eight|nine|ten)\s+(?:hours?|hrs?)(?:\s+(?:and\s+)?(\d+|fifteen|twenty|thirty|forty(?:-five)?|fifty)\s+(?:minutes?|mins?))?|(\d+|fifteen|twenty|thirty|forty(?:-five)?|fifty)\s+(?:minutes?|mins?))\b)',
  caseSensitive: false,
);

// Compound hours + minutes: `1小时30分`, `1小时又30分钟`, `1h30m`, `2h 0m`, `1 hour and 30 minutes`, `one hour 30 minutes`.
final _kCompoundHourMinRe = RegExp(
  r'(?:(?<![a-zA-Z\d.])([一二两三四五六七八九十百零]+|\d+)\s*(?:个?\s*(?:小时|钟头)|(?:hours?|hrs?|hr|h)(?![a-zA-Z]))'
  r'|\b(an?|one|two|three|four|five|six|seven|eight|nine|ten)\s+(?:hours?|hrs?)\b)'
  r'\s*(?:零|又|\band\b)?\s*'
  r'(?:([一二两三四五六七八九十百零]+|\d+)\s*(?:分钟|分(?![数钟子解类之法钱])|(?:minutes?|mins?|min|m)(?=$|[^a-zA-Z0-9]))'
  r'|\b(fifteen|twenty|thirty|forty(?:-five)?|fifty)\s+(?:minutes?|mins?)\b)',
  caseSensitive: false,
);

// Standard single hour expression: `两小时`, `2h`, `2.5小时`, `1.5 hrs`, `两个小时`, `two hours`.
// Boundary guards prevent chemical formulas (`C2H5OH`, `2H2 + O2`) from matching.
final _kHourRe = RegExp(
  r'(?:(?<![a-zA-Z\d.])([一二两三四五六七八九十百零]+|\d+(?:\.\d+)?)\s*(?:个?\s*(?:小时|钟头)|(?:hours?|hrs?|hr|h)(?=$|[^a-zA-Z0-9]))'
  r'|\b(an?|one|two|three|four|five|six|seven|eight|nine|ten)\s+(?:hours?|hrs?)\b)',
  caseSensitive: false,
);

// Standard minute expression: `四十五分钟`, `一百零五分钟`, `90min`, `45m`, `30 minutes`, `十五分`.
// Lookahead after `分` excludes math/score terms (`二分法`, `三分之一`, `分数`, `分子`).
final _kMinuteRe = RegExp(
  r'(?:(?<![a-zA-Z\d.])([一二两三四五六七八九十百零]+|\d+(?:\.\d+)?)\s*(?:分钟|分(?![数钟子解类之法钱])|(?:minutes?|mins?|min|m)(?=$|[^a-zA-Z0-9]))'
  r'|\b(fifteen|twenty|thirty|forty(?:-five)?|fifty|sixty|ninety)\s+(?:minutes?|mins?)\b)',
  caseSensitive: false,
);

// Quarter-hour expressions: `一刻钟` (15), `三刻钟` (45).
final _kQuarterHourRe = RegExp(r'(?<![一二两三四五六七八九十百零\d])([一二两三123])\s*刻钟');

// N-and-a-half week expressions (`一个半星期`, `一周半`, `两周半`, `a week and a half`).
final _kHalfWeekCompoundRe = RegExp(
  r'(?:(?<![一二两三四五六七八九十百零\d])([一二两三四五六七八九十]+|\d+)\s*个?\s*半\s*(?:星期|礼拜|周(?![期年]))'
  r'|(?<![一二两三四五六七八九十百零\d])([一二两三四五六七八九十]+|\d+)\s*(?:个?星期|个?礼拜|周(?![期年]))\s*半'
  r'|\b(\d+|a|one|two|three|four)\s+(?:weeks?|wks?)\s+and\s+a\s+half\b)',
  caseSensitive: false,
);

// Week expressions: `一周`, `一个星期`, `两周`, `半周`, `1 week`, `two weeks`.
// Lookahead after `周` rejects physics `半周期`/`2周期函数` and `一周年`.
final _kWeekRe = RegExp(
  r'(?:(半)\s*(?:个?星期|个?礼拜|周(?![期年]))'
  r'|(?<![一二两三四五六七八九十百零\d])([一二两三四五六七八九十]+|\d+(?:\.\d+)?)\s*(?:个?星期|个?礼拜|周(?![期年]))'
  r'|\b(\d+(?:\.\d+)?)\s*(?:weeks?|wks?)\b'
  r'|\b(one|two|three|four|a)\s+(?:weeks?|wks?)\b)',
  caseSensitive: false,
);

// Half-day compound expressions: `一天半`, `两天半`, `a day and a half`.
final _kChineseHalfDayRe = RegExp(
  r'(?:(?<![一二两三四五六七八九十百零\d])([一二两三四五六七八九十]+|\d+)\s*(?:天|日)\s*半'
  r'|\b(\d+|a|one|two|three|four)\s+days?\s+and\s+a\s+half\b)',
  caseSensitive: false,
);

// Half-day block stripped only before `_kDayRe` so `half a day` falls through to step 15
// without suppressing explicit multi-day spans like `今晚开始复习，一共3天`.
final _kHalfDayPhraseRe = RegExp(r'(?:半(?:天|日)|\bhalf\s+(?:a\s+)?day\b)', caseSensitive: false);

// Full/multi-day expressions: `一整天`, `一天`, `三天`, `2 days`, `one day`, `full day`.
// Word boundaries + mandatory space on English word numerals reject `nowadays` / `plan day`.
final _kDayRe = RegExp(
  r'(?:(一整|整整一|整|全)\s*(?:天|日)'
  r'|(?<![一二两三四五六七八九十百零\d])([一二两三四五六七八九十百零]+|\d+(?:\.\d+)?)\s*(?:整?天|日)'
  r'|\b(\d+(?:\.\d+)?)\s*days?\b'
  r'|\b(one|two|three|four|five|six|seven|a|full)\s+days?\b)',
  caseSensitive: false,
);

// Colloquial time-of-day blocks (`一晚上`, `今晚`, `一下午`, `一上午`, `半天`, `通宵`).
final _kEveningAfternoonMorningRe = RegExp(
  r'(?:一(?:个|整)?(?:晚上|晚|下午|上午|早上)|今(?:天)?(?:晚上|晚|下午|上午)|半(?:天|日)|\b(?:tonight|this\s+(?:evening|afternoon|morning)|(?:one|an?)\s+(?:evening|afternoon|morning)|half\s+(?:a\s+)?day)\b)',
  caseSensitive: false,
);

final _kAllNighterRe = RegExp(r'(?:通宵|一整夜|一宿|\ball[- ]?nighter\b)', caseSensitive: false);

/// Deterministically parses colloquial Chinese and English total study duration
/// strings into structured [EduDurationParseResult].
///
/// Explicitly distinguishes realistic study-budget minutes from multi-day
/// calendar spans (`一整天` -> `240` study-min / `1440` wall-clock; `三天` ->
/// `450` study-min / `4320` wall-clock, `isMultiDay: true`; `一周` -> `1050`
/// study-min / `10080` wall-clock) and rejects recurring per-day rates
/// (`每天2小时`, `2h per day`, `daily 1h`) as
/// [EduDurationParseStatus.ambiguousRecurring].
EduDurationParseResult parseColloquialStudyMinutes(String rawInput) {
  if (rawInput.length > kEduMaxDurationInputLength) {
    return const EduDurationParseResult.invalid();
  }
  final normalized = _normalizeDurationInput(rawInput);
  if (normalized.isEmpty) return const EduDurationParseResult.invalid();

  // 0. Exact round-trip for canonical formatted multi-day labels (`1 天 1 小时`, `2 天 3 小时`).
  final canonicalDay = _kCanonicalDayCompoundRe.firstMatch(normalized);
  if (canonicalDay != null) {
    final days = int.tryParse(canonicalDay.group(1)!);
    final hours = canonicalDay.group(2) != null ? int.tryParse(canonicalDay.group(2)!) : 0;
    final mins = canonicalDay.group(3) != null
        ? int.tryParse(canonicalDay.group(3)!)
        : canonicalDay.group(4) != null
        ? int.tryParse(canonicalDay.group(4)!)
        : 0;
    if (days != null &&
        hours != null &&
        mins != null &&
        days > 0 &&
        hours >= 0 &&
        hours < 24 &&
        mins >= 0 &&
        mins < 60) {
      final wallMins = days * 1440 + hours * 60 + mins;
      return _buildDayScaleResult(wallMins / 1440.0, exactWallClockMinutes: wallMins);
    }
  }

  // 1. Reject recurring / per-day / per-week rates first.
  if (_kChineseRecurringRe.hasMatch(normalized) ||
      _kEnglishRecurringRe.hasMatch(normalized) ||
      _kImplicitChineseRateRe.hasMatch(normalized)) {
    return const EduDurationParseResult.ambiguousRecurring();
  }

  // 2. Reject negative durations, then strip non-duration score/date/zero-min noise
  //    before rejecting explicit zero durations.
  if (_kNegativeDurationRe.hasMatch(normalized)) {
    return const EduDurationParseResult.invalid();
  }
  final withoutScores = normalized.replaceAll(_kExamScorePhraseRe, ' ');
  final zeroCheckInput = withoutScores.replaceAllMapped(_kPositiveHourZeroMinRe, (m) => m.group(1)!);
  if (_kZeroDurationRe.hasMatch(zeroCheckInput)) {
    return const EduDurationParseResult.invalid();
  }

  // Strip calendar dates and clock times so explicit durations in mixed sentences
  // (`下午3点后学45分钟`, `6月15日考试，还有3天`) parse cleanly while pure dates/times fail.
  final cleaned = withoutScores.replaceAll(_kCalendarDateRe, ' ').replaceAll(_kClockTimeRe, ' ');

  // 3. Explicit numeric range with unit (`2-3小时`, `2 - 3小时`, `30-45分钟`, `2-3天`).
  final rangeMatch = _kNumericRangeRe.firstMatch(cleaned);
  if (rangeMatch != null) {
    final low = double.tryParse(rangeMatch.group(1)!);
    final high = double.tryParse(rangeMatch.group(2)!);
    if (low == null || high == null || low <= 0 || high <= 0 || high < low) {
      return const EduDurationParseResult.invalid();
    }
    final mid = (low + high) / 2.0;
    final matched = rangeMatch.group(0)!;
    final isHour = rangeMatch.group(3) != null || rangeMatch.group(7) != null || matched.contains('钟头');
    final isMin = rangeMatch.group(4) != null || rangeMatch.group(8) != null || matched.contains('分');
    final isDay = rangeMatch.group(5) != null || rangeMatch.group(9) != null || matched.contains('日');
    final isWeek = rangeMatch.group(6) != null || rangeMatch.group(10) != null;
    if (isWeek) return _buildDayScaleResult(mid * 7.0, isApproximate: true);
    if (isDay) return _buildDayScaleResult(mid, isApproximate: true);
    if (isHour) return _buildSubDayResult((mid * 60.0).round(), isApproximate: true);
    if (isMin) return _buildSubDayResult(mid.round(), isApproximate: true);
  }

  // 4. Fuzzy Chinese hour range (`两三个小时`, `一两小时`, `一两个小时`).
  final fuzzyHourMatch = _kChineseFuzzyHourRangeRe.firstMatch(cleaned);
  if (fuzzyHourMatch != null) {
    final a = _parseChineseNumber(fuzzyHourMatch.group(1)!);
    final b = _parseChineseNumber(fuzzyHourMatch.group(2)!);
    if (a != null && b != null && b > a && b - a <= 2) {
      final midHours = (a + b) / 2.0;
      return _buildSubDayResult((midHours * 60.0).round(), isApproximate: true);
    }
  }

  // 5. Fuzzy Chinese day range (`两三天`, `一两天`).
  final fuzzyDayMatch = _kChineseFuzzyDayRangeRe.firstMatch(cleaned);
  if (fuzzyDayMatch != null) {
    final a = _parseChineseNumber(fuzzyDayMatch.group(1)!);
    final b = _parseChineseNumber(fuzzyDayMatch.group(2)!);
    if (a != null && b != null && b > a && b - a <= 2) {
      return _buildDayScaleResult((a + b) / 2.0, isApproximate: true);
    }
  }

  // 6. Half-hour / N-and-a-half hours (`半小时`, `一个半小时`, `1小时半`, `an hour and a half`).
  final cnHalfHour = _kChineseHalfHourRe.firstMatch(cleaned);
  if (cnHalfHour != null) {
    final prefix = cnHalfHour.group(1) ?? cnHalfHour.group(2);
    if (prefix == null) {
      return const EduDurationParseResult.ok(studyMinutes: 30);
    }
    final whole = _parseFlexibleNumber(prefix);
    if (whole == null || whole <= 0) return const EduDurationParseResult.invalid();
    return _buildSubDayResult(((whole + 0.5) * 60.0).round());
  }
  final enNAndHalf = _kEnglishNAndHalfHourRe.firstMatch(cleaned);
  if (enNAndHalf != null) {
    final whole = _parseFlexibleNumber(enNAndHalf.group(1)!);
    if (whole == null || whole <= 0) return const EduDurationParseResult.invalid();
    return _buildSubDayResult(((whole + 0.5) * 60.0).round());
  }
  if (_kEnglishHalfHourRe.hasMatch(cleaned)) {
    return const EduDurationParseResult.ok(studyMinutes: 30);
  }

  // 7a. Compound days + hours/minutes (`2天3小时`, `1天零2小时`, `2 days 3 hours`).
  final dayCompoundMatch = _kDayCompoundRe.firstMatch(cleaned);
  if (dayCompoundMatch != null) {
    final rawDays = dayCompoundMatch.group(1) ?? dayCompoundMatch.group(5);
    final rawHours = dayCompoundMatch.group(2) ?? dayCompoundMatch.group(6);
    final rawMins =
        dayCompoundMatch.group(3) ?? dayCompoundMatch.group(4) ?? dayCompoundMatch.group(7) ?? dayCompoundMatch.group(8);
    final days = rawDays == null ? null : _parseFlexibleNumber(rawDays);
    final hours = rawHours == null ? 0.0 : _parseFlexibleNumber(rawHours);
    final mins = rawMins == null ? 0.0 : _parseFlexibleNumber(rawMins);
    if (days != null &&
        hours != null &&
        mins != null &&
        days > 0 &&
        hours >= 0 &&
        hours < 24 &&
        mins >= 0 &&
        mins < 60) {
      final wallMins = (days * 1440.0 + hours * 60.0 + mins).round();
      return _buildDayScaleResult(wallMins / 1440.0, exactWallClockMinutes: wallMins);
    }
  }

  // 7b. Compound hours + minutes (`1小时30分`, `1小时0分`, `2h30m`, `1 hour and 30 minutes`).
  final compoundMatch = _kCompoundHourMinRe.firstMatch(cleaned);
  if (compoundMatch != null) {
    final rawHours = compoundMatch.group(1) ?? compoundMatch.group(2);
    final rawMins = compoundMatch.group(3) ?? compoundMatch.group(4);
    final hours = rawHours == null ? null : _parseFlexibleNumber(rawHours);
    final mins = rawMins == null ? null : _parseFlexibleNumber(rawMins);
    if (hours != null && hours > 0 && mins != null && mins >= 0 && mins < 60) {
      return _buildSubDayResult((hours * 60.0 + mins).round());
    }
  }

  // 8. Standard explicit hours (`两小时`, `2h`, `2.5小时`, `1.5 hrs`, `two hours`).
  final hourMatch = _kHourRe.firstMatch(cleaned);
  if (hourMatch != null) {
    final rawNum = hourMatch.group(1) ?? hourMatch.group(2);
    final hours = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (hours == null || hours <= 0) return const EduDurationParseResult.invalid();
    return _buildSubDayResult((hours * 60.0).round());
  }

  // 9. Standard explicit minutes (`四十五分钟`, `一百零五分钟`, `90min`, `45m`, `thirty minutes`).
  final minuteMatch = _kMinuteRe.firstMatch(cleaned);
  if (minuteMatch != null) {
    final rawNum = minuteMatch.group(1) ?? minuteMatch.group(2);
    final mins = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (mins == null || mins <= 0) return const EduDurationParseResult.invalid();
    return _buildSubDayResult(mins.round());
  }

  // 10. Quarter-hour colloquial (`一刻钟`, `三刻钟`).
  final quarterMatch = _kQuarterHourRe.firstMatch(cleaned);
  if (quarterMatch != null) {
    final q = _parseFlexibleNumber(quarterMatch.group(1)!);
    if (q != null && q > 0) return _buildSubDayResult((q * 15.0).round());
  }

  // 11. Weeks (`一个半星期`, `一周半`, `一周`, `一个星期`, `2 weeks`, `半周`).
  final halfWeekMatch = _kHalfWeekCompoundRe.firstMatch(cleaned);
  if (halfWeekMatch != null) {
    final rawNum = halfWeekMatch.group(1) ?? halfWeekMatch.group(2) ?? halfWeekMatch.group(3);
    final whole = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (whole == null || whole <= 0) return const EduDurationParseResult.invalid();
    return _buildDayScaleResult((whole + 0.5) * 7.0);
  }
  final weekMatch = _kWeekRe.firstMatch(cleaned);
  if (weekMatch != null) {
    if (weekMatch.group(1) != null) {
      return _buildDayScaleResult(3.5, isApproximate: true);
    }
    final rawNum = weekMatch.group(2) ?? weekMatch.group(3) ?? weekMatch.group(4);
    final weeks = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (weeks == null || weeks <= 0) return const EduDurationParseResult.invalid();
    return _buildDayScaleResult(weeks * 7.0);
  }

  // 12. Half-day compound (`一天半`, `两天半`, `a day and a half`).
  final halfDayMatch = _kChineseHalfDayRe.firstMatch(cleaned);
  if (halfDayMatch != null) {
    final rawNum = halfDayMatch.group(1) ?? halfDayMatch.group(2);
    final whole = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (whole == null || whole <= 0) return const EduDurationParseResult.invalid();
    return _buildDayScaleResult(whole + 0.5);
  }

  // 13. Full / multi-day spans (`一整天`, `一天`, `三天`, `3 days`, `今晚开始复习，一共3天`).
  final daySearchInput = cleaned.replaceAll(_kHalfDayPhraseRe, ' ');
  final dayMatch = _kDayRe.firstMatch(daySearchInput);
  if (dayMatch != null) {
    if (dayMatch.group(1) != null) {
      return _buildDayScaleResult(1.0);
    }
    final rawNum = dayMatch.group(2) ?? dayMatch.group(3) ?? dayMatch.group(4);
    final days = rawNum == null ? null : _parseFlexibleNumber(rawNum);
    if (days == null || days <= 0) return const EduDurationParseResult.invalid();
    return _buildDayScaleResult(days);
  }

  // 14. Reject pure clock times (`下午3点`, `晚上8点半`, `14:30`) before colloquial blocks.
  if (_kClockTimeRe.hasMatch(normalized)) {
    return const EduDurationParseResult.invalid();
  }

  // 15. Colloquial time-of-day blocks (`一晚上`, `今晚`, `一下午`, `一上午`, `半天`, `通宵`).
  if (_kAllNighterRe.hasMatch(cleaned)) {
    return const EduDurationParseResult.ok(studyMinutes: 300, isApproximate: true);
  }
  if (_kEveningAfternoonMorningRe.hasMatch(cleaned)) {
    return const EduDurationParseResult.ok(studyMinutes: 180, isApproximate: true);
  }

  return const EduDurationParseResult.invalid();
}

EduDurationParseResult _buildSubDayResult(int minutes, {bool isApproximate = false}) {
  if (minutes < 1 || minutes > _kMaxDirectStudyMinutes) {
    return const EduDurationParseResult.invalid();
  }
  return EduDurationParseResult.ok(
    studyMinutes: minutes,
    wallClockMinutes: minutes,
    isApproximate: isApproximate,
  );
}

EduDurationParseResult _buildDayScaleResult(
  double days, {
  int? exactWallClockMinutes,
  bool isApproximate = false,
}) {
  if (!days.isFinite || days <= 0 || days > _kMaxSpanDays) {
    return const EduDurationParseResult.invalid();
  }
  final studyMins = eduStudyMinutesForDays(days);
  if (studyMins < 1) {
    return const EduDurationParseResult.invalid();
  }
  final wallMins = exactWallClockMinutes ?? (days * 1440.0).round();
  final spanDays = days.ceil();
  return EduDurationParseResult.ok(
    studyMinutes: studyMins,
    wallClockMinutes: wallMins,
    spanDays: spanDays,
    isMultiDay: spanDays > 1,
    isApproximate: isApproximate,
  );
}

String _normalizeDurationInput(String raw) {
  final buf = StringBuffer();
  for (final code in raw.trim().runes) {
    if (code >= 0xFF10 && code <= 0xFF19) {
      // Full-width digits ０..９ -> 0..9.
      buf.writeCharCode(code - 0xFF10 + 0x30);
    } else if (code == 0xFF0E) {
      buf.write('.');
    } else if (code == 0xFF0F) {
      buf.write('/');
    } else if (code == 0xFF0D || code == 0x2013 || code == 0x2014) {
      buf.write('-');
    } else if (code == 0xFF1A) {
      buf.write(':');
    } else if (code == 0x3000) {
      buf.write(' ');
    } else {
      buf.writeCharCode(code);
    }
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

double? _parseFlexibleNumber(String raw) {
  final clean = raw.trim().toLowerCase();
  if (clean.isEmpty) return null;
  final direct = double.tryParse(clean);
  if (direct != null) return direct;
  const englishWords = <String, double>{
    'a': 1,
    'an': 1,
    'full': 1,
    'one': 1,
    'two': 2,
    'three': 3,
    'four': 4,
    'five': 5,
    'six': 6,
    'seven': 7,
    'eight': 8,
    'nine': 9,
    'ten': 10,
    'fifteen': 15,
    'twenty': 20,
    'thirty': 30,
    'forty': 40,
    'forty-five': 45,
    'fifty': 50,
    'sixty': 60,
    'ninety': 90,
  };
  if (englishWords.containsKey(clean)) return englishWords[clean];
  return _parseChineseNumber(clean);
}

double? _parseChineseNumber(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return null;
  const digits = <String, int>{
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '俩': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  const units = <String, int>{'十': 10, '百': 100};

  var total = 0;
  var current = 0;
  var sawAny = false;

  for (var i = 0; i < clean.length; i++) {
    final ch = clean[i];
    if (digits.containsKey(ch)) {
      current = digits[ch]!;
      sawAny = true;
    } else if (units.containsKey(ch)) {
      final unit = units[ch]!;
      if (current == 0 && ch == '十' && !sawAny) {
        total += 10;
      } else {
        total += (current == 0 ? 1 : current) * unit;
      }
      current = 0;
      sawAny = true;
    } else {
      return null;
    }
  }
  if (!sawAny) return null;
  return (total + current).toDouble();
}
