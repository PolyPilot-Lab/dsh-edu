// Lightweight local persistence for infinite whiteboard ink strokes and
// step reveal progress, keyed per board id in SharedPreferences.

import 'package:shared_preferences/shared_preferences.dart';

abstract final class EduBoardStore {
  static const _inkPrefix = 'edu_board.ink.v1.';
  static const _revealPrefix = 'edu_board.reveal.v1.';
  static const _surfaceKey = 'edu_board.surface.v1';
  static const _expandPolicyKey = 'edu_board.expand_policy.v1';
  static const _expandStreakKey = 'edu_board.expand_streak.v1';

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

  static Future<String?> loadInk(String boardId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('$_inkPrefix$boardId');
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveInk(String boardId, String encodedJson) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (encodedJson == '[]') {
        await prefs.remove('$_inkPrefix$boardId');
      } else {
        await prefs.setString('$_inkPrefix$boardId', encodedJson);
      }
    } catch (_) {}
  }

  static Future<int?> loadRevealedCount(String boardId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt('$_revealPrefix$boardId');
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveRevealedCount(String boardId, int count) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('$_revealPrefix$boardId', count);
    } catch (_) {}
  }
}
