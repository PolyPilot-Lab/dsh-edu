// Lightweight local persistence for infinite whiteboard ink strokes and
// step reveal progress, keyed per host, conversation and board in SharedPreferences.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Handwriting stroke reveal speed preset for DSH-EDU infinite whiteboard steps.
///
/// The fastest preset ([upstream]) disables artificial stroke throttling so each
/// step reveals immediately at the upstream LLM's output speed.
enum EduBoardWritePace {
  /// Calm, deliberate chalk/pen writing (~7 chars/s).
  slow(label: '偏慢', charsPerSecond: 7, minMs: 1400, maxMs: 18000),

  /// Default reading-pace reveal (~12 chars/s, matching natural Chinese reading speed).
  normal(label: '适中', charsPerSecond: 12, minMs: 900, maxMs: 12000),

  /// Brisk review pace (~18 chars/s).
  fast(label: '较快', charsPerSecond: 18, minMs: 550, maxMs: 5500),

  /// Fastest mode: follows upstream LLM generation speed without artificial delay.
  upstream(label: '最快', charsPerSecond: 0, minMs: 0, maxMs: 0);

  const EduBoardWritePace({
    required this.label,
    required this.charsPerSecond,
    required this.minMs,
    required this.maxMs,
  });

  final String label;
  final int charsPerSecond;
  final int minMs;
  final int maxMs;

  /// Whether stroke output runs directly at the upstream LLM's output speed.
  bool get isUpstreamSpeed => this == EduBoardWritePace.upstream;

  /// Human-readable description for Settings, always noting that the fastest
  /// setting matches the upstream LLM's output speed.
  String get description => switch (this) {
    EduBoardWritePace.slow => '从容逐笔板书（约 7 字/秒），适合边听边记；最快档为上游大模型速度',
    EduBoardWritePace.normal => '自然阅读节奏（约 12 字/秒，约等于阅读速度）；最快档为上游大模型速度',
    EduBoardWritePace.fast => '较快板书节奏（约 18 字/秒）；最快档为上游大模型速度',
    EduBoardWritePace.upstream => '最快速度即为上游大模型输出速度，收到内容即刻落板，不额外限速',
  };

  /// Computes the step writing duration in milliseconds for [charCount].
  int durationMsForChars(int charCount) {
    if (isUpstreamSpeed || charsPerSecond <= 0) return 0;
    final safeChars = charCount < 0 ? 0 : charCount;
    return (safeChars * 1000 / charsPerSecond).round().clamp(minMs, maxMs);
  }

  static EduBoardWritePace parse(String? raw) => switch (raw) {
    'slow' => EduBoardWritePace.slow,
    'fast' => EduBoardWritePace.fast,
    'upstream' => EduBoardWritePace.upstream,
    _ => EduBoardWritePace.normal,
  };
}

abstract final class EduBoardStore {
  // Legacy preferences have no ownership metadata. Never import them into a
  // named conversation, even when the model chose the same board ID.
  static String _key(String field, String boardId, String? sessionId, String? hostScope) {
    final owner = sessionId?.trim();
    if (hostScope != null) {
      return 'edu_board.$field.v3.${jsonEncode([hostScope, owner ?? '', boardId.trim()])}';
    }
    if (owner == null || owner.isEmpty) return 'edu_board.$field.v1.$boardId';
    return 'edu_board.$field.v2.${jsonEncode([owner, boardId.trim()])}';
  }

  static const _surfaceKey = 'edu_board.surface.v1';
  static const _writePaceKey = 'edu_board.write_pace.v1';
  static const _advanceModeKey = 'edu_board.advance_mode.v1';
  static const _expandPolicyKey = 'edu_board.expand_policy.v1';
  static const _expandStreakKey = 'edu_board.expand_streak.v1';
  static const _chatRailHintSeenKey = 'edu_board.chat_rail_hint_seen.v1';
  static const _homeTutorialSeenKey = 'edu_board.home_tutorial_seen.v1';

  static Future<bool> loadHomeTutorialSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_homeTutorialSeenKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> saveHomeTutorialSeen({bool seen = true}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_homeTutorialSeenKey, seen);
    } catch (_) {}
  }

  static Future<bool> loadChatRailHintSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_chatRailHintSeenKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> saveChatRailHintSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_chatRailHintSeenKey, true);
    } catch (_) {}
  }

  static Future<String?> loadWritePace() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_writePaceKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveWritePace(String paceName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_writePaceKey, paceName);
    } catch (_) {}
  }

  static Future<String?> loadAdvanceMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_advanceModeKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAdvanceMode(String modeName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_advanceModeKey, modeName);
    } catch (_) {}
  }

  static Future<String?> loadExpandPolicy() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_expandPolicyKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveExpandPolicy(String policyName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_expandPolicyKey, policyName);
    } catch (_) {}
  }

  static Future<int?> loadExpandStreak() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_expandStreakKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveExpandStreak(int streak) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_expandStreakKey, streak);
    } catch (_) {}
  }

  static Future<String?> loadSurface() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_surfaceKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSurface(String surfaceName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_surfaceKey, surfaceName);
    } catch (_) {}
  }

  static Future<String?> loadInk(String boardId, {String? sessionId, String? hostScope}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_key('ink', boardId, sessionId, hostScope));
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveInk(String boardId, String encodedJson, {String? sessionId, String? hostScope}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (encodedJson == '[]') {
        await prefs.remove(_key('ink', boardId, sessionId, hostScope));
      } else {
        await prefs.setString(_key('ink', boardId, sessionId, hostScope), encodedJson);
      }
    } catch (_) {}
  }

  static Future<int?> loadRevealedCount(String boardId, {String? sessionId, String? hostScope}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_key('reveal', boardId, sessionId, hostScope));
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveRevealedCount(String boardId, int count, {String? sessionId, String? hostScope}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_key('reveal', boardId, sessionId, hostScope), count);
    } catch (_) {}
  }

  static const _penCasePosKey = 'edu_board.pencase_pos.v1';
  static Future<void>? _penCaseWrites;
  static int _penCaseRevision = 0;
  static String? _pendingPenCasePosition;

  /// Loads persisted normalized pen-case coordinates `(dx, dy)` in `[0.0, 1.0]`.
  static Future<({double dx, double dy})?> loadPenCasePosition() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // A newly mounted board can reopen before the previous drag reaches disk.
      final raw = _pendingPenCasePosition ?? prefs.getString(_penCasePosKey);
      if (raw == null || raw.isEmpty) return null;
      final parts = raw.split(',');
      if (parts.length != 2) return null;
      final dx = double.tryParse(parts[0]);
      final dy = double.tryParse(parts[1]);
      if (dx == null || dy == null || !dx.isFinite || !dy.isFinite) return null;
      return (dx: dx.clamp(0.0, 1.0), dy: dy.clamp(0.0, 1.0));
    } catch (_) {
      return null;
    }
  }

  /// Persists normalized pen-case coordinates `(dx, dy)` in `[0.0, 1.0]`.
  static Future<void> savePenCasePosition(double dx, double dy) {
    if (!dx.isFinite || !dy.isFinite) return Future<void>.value();
    final revision = ++_penCaseRevision;
    final value = '${dx.clamp(0.0, 1.0).toStringAsFixed(4)},${dy.clamp(0.0, 1.0).toStringAsFixed(4)}';
    _pendingPenCasePosition = value;
    final previous = _penCaseWrites;
    return _penCaseWrites = () async {
      try {
        if (previous != null) await previous;
        if (revision != _penCaseRevision) return;
        final prefs = await SharedPreferences.getInstance();
        if (revision != _penCaseRevision) return;
        await prefs.setString(_penCasePosKey, value);
      } catch (_) {
        // Layout preferences are best effort; keep later saves runnable.
      } finally {
        if (revision == _penCaseRevision) {
          _pendingPenCasePosition = null;
          _penCaseWrites = null;
        }
      }
    }();
  }
}
