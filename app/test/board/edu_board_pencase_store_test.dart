import 'dart:async';

import 'package:dsh_app/board/edu_board_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _SlowPreferences extends InMemorySharedPreferencesStore {
  _SlowPreferences() : super.withData({});

  final started = Completer<void>();
  final release = Completer<void>();
  int writes = 0;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (++writes == 1) {
      started.complete();
      await release.future;
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  test('a slow pen case save cannot overwrite a later drag on reopen', () async {
    final previous = SharedPreferencesStorePlatform.instance;
    final store = _SlowPreferences();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });

    final first = EduBoardStore.savePenCasePosition(0, 0.2);
    await store.started.future;
    final middle = EduBoardStore.savePenCasePosition(0.5, 0.4);
    final last = EduBoardStore.savePenCasePosition(1, 0.8);
    final reopened = await EduBoardStore.loadPenCasePosition();
    final inFlight = store.writes;
    store.release.complete();
    await Future.wait([first, middle, last]);
    SharedPreferences.resetStatic();
    expect(await EduBoardStore.loadPenCasePosition(), (dx: 1.0, dy: 0.8));
    expect(reopened, (dx: 1.0, dy: 0.8));
    expect(inFlight, 1);
    expect(store.writes, 2);
  });

  test('loadPenCasePosition rejects malformed/non-finite prefs and clamps out-of-range values', () async {
    for (final bad in <Object>['', 'bad', '0.5', '0.1,0.2,0.3', 'NaN,0.5', 'Infinity,-1', true]) {
      SharedPreferences.setMockInitialValues({'edu_board.pencase_pos.v1': bad});
      expect(await EduBoardStore.loadPenCasePosition(), isNull, reason: 'bad=$bad');
    }

    SharedPreferences.setMockInitialValues({'edu_board.pencase_pos.v1': '-2.0,3.5'});
    expect(await EduBoardStore.loadPenCasePosition(), (dx: 0.0, dy: 1.0));

    SharedPreferences.setMockInitialValues({});
    await EduBoardStore.savePenCasePosition(double.nan, 0.5);
    await EduBoardStore.savePenCasePosition(0.5, double.infinity);
    expect(await EduBoardStore.loadPenCasePosition(), isNull);
  });
}
