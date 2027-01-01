import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduBoardActiveSurfaceNotifier cold-start hydration', () {
    for (final surface in EduBoardSurface.values) {
      test('hydrates persisted ${surface.name} immediately without opening EduBoardPage', () async {
        SharedPreferences.setMockInitialValues({'edu_board.surface.v1': surface.name});
        final container = ProviderContainer();
        addTearDown(container.dispose);

        expect(container.read(eduBoardActiveSurfaceProvider), isNull);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(eduBoardActiveSurfaceProvider), surface);
      });
    }

    test('stays null (follow app brightness) when no saved surface or value is unrecognized', () async {
      SharedPreferences.setMockInitialValues({});
      final emptyContainer = ProviderContainer();
      addTearDown(emptyContainer.dispose);
      expect(emptyContainer.read(eduBoardActiveSurfaceProvider), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(emptyContainer.read(eduBoardActiveSurfaceProvider), isNull);

      SharedPreferences.setMockInitialValues({'edu_board.surface.v1': 'unknown-surface'});
      final invalidContainer = ProviderContainer();
      addTearDown(invalidContainer.dispose);
      expect(invalidContainer.read(eduBoardActiveSurfaceProvider), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(invalidContainer.read(eduBoardActiveSurfaceProvider), isNull);
    });

    test('a first-frame split fallback yields to hydration and cannot undo a later clear', () async {
      SharedPreferences.setMockInitialValues({'edu_board.surface.v1': 'chalkboard'});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(eduBoardActiveSurfaceProvider.notifier);

      notifier.useFallback(EduBoardSurface.whiteboard);
      expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.whiteboard);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(eduBoardActiveSurfaceProvider), EduBoardSurface.chalkboard);

      notifier.clear();
      notifier.useFallback(EduBoardSurface.whiteboard);
      expect(container.read(eduBoardActiveSurfaceProvider), isNull);
    });

    test('explicit set or clear before hydration completes is not overwritten by stale disk value', () async {
      SharedPreferences.setMockInitialValues({'edu_board.surface.v1': 'chalkboard'});

      final setContainer = ProviderContainer();
      addTearDown(setContainer.dispose);
      setContainer.read(eduBoardActiveSurfaceProvider.notifier).set(EduBoardSurface.gridPaper);
      await Future<void>.delayed(Duration.zero);
      expect(setContainer.read(eduBoardActiveSurfaceProvider), EduBoardSurface.gridPaper);

      final clearContainer = ProviderContainer();
      addTearDown(clearContainer.dispose);
      clearContainer.read(eduBoardActiveSurfaceProvider.notifier).clear();
      await Future<void>.delayed(Duration.zero);
      expect(clearContainer.read(eduBoardActiveSurfaceProvider), isNull);
    });
  });
}
