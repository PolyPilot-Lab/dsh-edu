// Lightweight local persistence for infinite whiteboard ink strokes and
// step reveal progress, keyed per host, conversation and board in SharedPreferences.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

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
}
