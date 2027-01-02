import 'dart:ui' show Color;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum EduDeskTheme {
  soft('柔光'),
  neon('霓虹'),
  bamboo('竹影'),
  classic('原版');

  const EduDeskTheme(this.label);
  final String label;
}

enum EduPaper {
  amber('麦芽', Color(0xFFF2E5BC), Color(0xFFAF3A03)),
  lilac('丁香', Color(0xFFF2E9E1), Color(0xFF907AA9)),
  blue('雾蓝', Color(0xFFE6E9EF), Color(0xFF7287FD)),
  olive('青橄榄', Color(0xFFEFEBD4), Color(0xFF8DA101));

  const EduPaper(this.label, this.background, this.accent);
  final String label;
  final Color background;
  final Color accent;
}

final eduDeskThemeProvider = NotifierProvider<DeskSelection<EduDeskTheme>, EduDeskTheme>(
  () => DeskSelection('edu_desk_theme', EduDeskTheme.values),
);
final eduPaperProvider = NotifierProvider<DeskSelection<EduPaper>, EduPaper>(
  () => DeskSelection('edu_desk_paper', EduPaper.values),
);

/// Persist the two brightness modes independently, including across system mode changes.
class DeskSelection<T extends Enum> extends Notifier<T> {
  DeskSelection(this.preferenceKey, this.options);

  final String preferenceKey;
  final List<T> options;
  bool _chosen = false;
  Future<void> _writes = Future.value();

  @override
  T build() {
    _restore();
    return options.first;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _chosen) return;
      final saved = prefs.getString(preferenceKey);
      state = options.where((value) => value.name == saved).firstOrNull ?? options.first;
    } catch (_) {
      // The desk can still be used without a preferences backend.
    }
  }

  Future<void> select(T value) {
    _chosen = true;
    state = value;
    return _writes = _writes.then((_) => _persist(value));
  }

  Future<void> _persist(T value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ref.mounted && state == value) await prefs.setString(preferenceKey, value.name);
    } catch (_) {
      // Keep the selection for this session.
    }
  }
}
