// Lightweight local persistence for infinite whiteboard ink strokes and
// step reveal progress, keyed per host, conversation and board in SharedPreferences.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Handwriting stroke reveal speed preset for DSH-EDU infinite whiteboard steps.
///
/// The fastest preset ([upstream]) disables artificial stroke throttling so each
/// step reveals immediately at the upstream LLM's output speed.
enum EduBoardWritePace {
  /// Calm, deliberate chalk/pen writing (~5 chars/s).
  slow(label: '偏慢', charsPerSecond: 5, minMs: 1800, maxMs: 24000),

  /// Default balanced pace (~8 chars/s — stays genuinely 8 chars/s even on 120-char steps).
  normal(label: '适中', charsPerSecond: 8, minMs: 1200, maxMs: 16000),

  /// Brisk review pace (~14 chars/s).
  fast(label: '较快', charsPerSecond: 14, minMs: 700, maxMs: 6500),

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
    EduBoardWritePace.slow => '从容逐笔板书（约 5 字/秒），适合边听边记；最快档为上游大模型速度',
    EduBoardWritePace.normal => '自然手写节奏（约 8 字/秒，默认偏慢更跟眼）；最快档为上游大模型速度',
    EduBoardWritePace.fast => '较快板书节奏（约 14 字/秒）；最快档为上游大模型速度',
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

typedef EduPendingInk = ({String document, bool archived, int time, Map<String, double> heights});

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

  static Future<String?> loadInk(String boardId, {String? sessionId, String? hostScope}) async =>
      (await loadInkRecord(boardId, sessionId: sessionId, hostScope: hostScope)).ink;

  /// A bare legacy list only fills a vacancy. A failed archive write is a
  /// newer edit, including an explicit erase, and owns its card geometry.
  static Future<({String? ink, EduPendingInk? pending})> loadInkRecord(
    String boardId, {
    String? sessionId,
    String? hostScope,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key('ink', boardId, sessionId, hostScope));
      if (raw == null || !raw.startsWith('{')) return (ink: raw, pending: null);
      if (jsonDecode(raw) case {
        'pendingInk': final String ink,
        'document': final String document,
        'archived': final bool archived,
        'time': final int time,
        'heights': final Map heights,
      }) {
        return (
          ink: ink,
          pending: (
            document: document,
            archived: archived,
            time: time,
            heights: {
              for (final MapEntry(:key, :value) in heights.entries)
                if (key is String && value is num && value.isFinite && value > 0) key: value.toDouble(),
            },
          ),
        );
      }
    } catch (_) {}
    return (ink: null, pending: null);
  }

  static Future<void> saveInk(
    String boardId,
    String encodedJson, {
    String? sessionId,
    String? hostScope,
    EduPendingInk? pending,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _key('ink', boardId, sessionId, hostScope);
      if (pending != null) {
        await prefs.setString(key, jsonEncode({
          'pendingInk': encodedJson,
          'document': pending.document,
          'archived': pending.archived,
          'time': pending.time,
          'heights': pending.heights,
        }));
      } else if (encodedJson == '[]') {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, encodedJson);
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
}
