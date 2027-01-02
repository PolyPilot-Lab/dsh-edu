// Verifies DSH-EDU's default thinking=off reasoning effort policy in
// models_state.dart while preserving non-EDU upstream defaults and any
// explicitly persisted or selected user effort preference.

import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../engine_settings/support.dart';

const _off = ReasoningEffort('off', 'Off', null);
const _none = ReasoningEffort('none', 'None', null);
const _low = ReasoningEffort('low', 'Low', null);
const _medium = ReasoningEffort('medium', 'Medium', null);
const _high = ReasoningEffort('high', 'High', null);
const _max = ReasoningEffort('max', 'Max', null);

ModelInfo _model(
  List<ReasoningEffort> efforts, {
  String provider = 'deepseek-official',
  String id = 'deepseek-flash',
  String? defaultEffort,
}) => ModelInfo(
  provider: provider,
  id: id,
  name: id,
  efforts: efforts,
  defaultEffort: defaultEffort,
);

ModelCatalog _catalog({
  required ModelSelection? defaultSelection,
  List<ModelInfo>? models,
}) {
  final list = models ?? [_model(const [_off, _low, _high, _max], defaultEffort: 'high')];
  final byProvider = <String, List<ModelInfo>>{};
  for (final m in list) {
    byProvider.putIfAbsent(m.provider, () => []).add(m);
  }
  return ModelCatalog(
    defaultSelection: defaultSelection,
    routableProviders: byProvider.keys.toList(),
    groups: [for (final e in byProvider.entries) ProviderGroup(e.key, e.key, e.value)],
    failures: const [],
  );
}

Map<String, Object?> _hostCatalogJson({String? persistedEffort}) => {
  'default': {
    'provider': 'deepseek-official',
    'model': 'deepseek-flash',
    'reasoningEffort': ?persistedEffort,
  },
  'routableProviders': ['deepseek-official'],
  'groups': [
    {
      'id': 'deepseek-official',
      'name': 'DeepSeek',
      'models': [
        {
          'id': 'deepseek-flash',
          'name': 'DeepSeek-V4.1-Flash',
          'reasoning': {
            'defaultEffort': 'high',
            'efforts': [
              {'id': 'off', 'name': 'Off'},
              {'id': 'low', 'name': 'Low'},
              {'id': 'high', 'name': 'High'},
              {'id': 'max', 'name': 'Max'},
            ],
          },
        },
      ],
    },
  ],
  'failures': <Object?>[],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('startingEffort', () {
    test('defaults to off or none in EDU mode when no explicit preference is given', () {
      expect(startingEffort(_model(const [_off, _low, _high, _max], defaultEffort: 'high'), edu: true), 'off');
      expect(startingEffort(_model(const [_off, _low, _medium, _high]), edu: true), 'off');
      expect(startingEffort(_model(const [_none, _low, _high], defaultEffort: 'high'), edu: true), 'none');
      expect(startingEffort(_model(const [_low, _high], defaultEffort: 'high'), edu: true), 'high');
      expect(startingEffort(_model(const [_low, _high]), edu: true), 'low');
      expect(startingEffort(_model(const []), edu: true), isNull);
    });

    test('preserves upstream non-EDU fallback untouched when edu is false', () {
      expect(startingEffort(_model(const [_off, _low, _high, _max], defaultEffort: 'high'), edu: false), 'high');
      expect(startingEffort(_model(const [_off, _low, _medium, _high]), edu: false), 'medium');
      expect(startingEffort(_model(const [_off, _high, _max]), edu: false), 'high');
      expect(startingEffort(_model(const [_low, _high]), edu: false), 'low');
      expect(startingEffort(_model(const [_off]), edu: false), 'off');
      expect(startingEffort(_model(const [_off, _medium], defaultEffort: 'max'), edu: false), 'medium');
    });

    test('honors a supported explicit user effort in both EDU and non-EDU modes', () {
      final flash = _model(const [_off, _low, _high, _max], defaultEffort: 'high');
      expect(startingEffort(flash, edu: true, explicitEffort: 'high'), 'high');
      expect(startingEffort(flash, edu: true, explicitEffort: 'low'), 'low');
      expect(startingEffort(flash, edu: false, explicitEffort: 'off'), 'off');
      expect(
        startingEffort(flash, edu: true, explicitEffort: 'medium'),
        'off',
        reason: 'unsupported explicit effort falls back to edition default',
      );
    });
  });

  group('applyEduDefaultEffort', () {
    test('sets off on unpersisted default selection in EDU mode', () {
      final raw = _catalog(
        defaultSelection: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
      );
      final adjusted = applyEduDefaultEffort(raw, edu: true);
      expect(adjusted.defaultSelection?.provider, 'deepseek-official');
      expect(adjusted.defaultSelection?.model, 'deepseek-flash');
      expect(adjusted.defaultSelection?.reasoningEffort, 'off');
    });

    test('preserves explicitly persisted reasoning effort in EDU mode', () {
      final raw = _catalog(
        defaultSelection: const ModelSelection(
          provider: 'deepseek-official',
          model: 'deepseek-flash',
          reasoningEffort: 'high',
        ),
      );
      final adjusted = applyEduDefaultEffort(raw, edu: true);
      expect(identical(adjusted, raw), isTrue);
      expect(adjusted.defaultSelection?.reasoningEffort, 'high');
    });

    test('leaves non-EDU catalogs untouched', () {
      final raw = _catalog(
        defaultSelection: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
      );
      final adjusted = applyEduDefaultEffort(raw, edu: false);
      expect(identical(adjusted, raw), isTrue);
      expect(adjusted.defaultSelection?.reasoningEffort, isNull);
    });
  });

  group('accountRouteFor', () {
    final catalog = _catalog(
      defaultSelection: null,
      models: [
        _model(const [_off, _low, _high], provider: deepSeekAccountRoute, id: 'deepseek-flash', defaultEffort: 'high'),
      ],
    );

    test('keeps explicit supported effort and applies edition default only when missing/unsupported', () {
      const explicit = ModelSelection(
        provider: 'deepseek-official',
        model: 'deepseek-flash',
        reasoningEffort: 'high',
      );
      expect(accountRouteFor(catalog, explicit, edu: true)?.reasoningEffort, 'high');

      const unsupported = ModelSelection(
        provider: 'deepseek-official',
        model: 'deepseek-flash',
        reasoningEffort: 'max',
      );
      expect(accountRouteFor(catalog, unsupported, edu: true)?.reasoningEffort, 'off');
      expect(accountRouteFor(catalog, unsupported, edu: false)?.reasoningEffort, 'high');
    });
  });

  group('Riverpod providers with eduEditionProvider', () {
    test('startingEffortProvider and defaultReasoningEffortProvider follow eduEditionProvider', () {
      final flash = _model(const [_off, _low, _high, _max], defaultEffort: 'high');
      final unpersisted = _catalog(
        defaultSelection: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
        models: [flash],
      );
      final persisted = _catalog(
        defaultSelection: const ModelSelection(
          provider: 'deepseek-official',
          model: 'deepseek-flash',
          reasoningEffort: 'low',
        ),
        models: [flash],
      );

      final eduContainer = ProviderContainer(
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          currentModelCatalogProvider.overrideWithValue(unpersisted),
        ],
      );
      addTearDown(eduContainer.dispose);
      expect(eduContainer.read(startingEffortProvider(flash)), 'off');
      expect(eduContainer.read(defaultReasoningEffortProvider), 'off');

      final eduPersisted = ProviderContainer(
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          currentModelCatalogProvider.overrideWithValue(persisted),
        ],
      );
      addTearDown(eduPersisted.dispose);
      expect(eduPersisted.read(defaultReasoningEffortProvider), 'low');

      final nonEduContainer = ProviderContainer(
        overrides: [
          eduEditionProvider.overrideWithValue(false),
          currentModelCatalogProvider.overrideWithValue(unpersisted),
        ],
      );
      addTearDown(nonEduContainer.dispose);
      expect(nonEduContainer.read(startingEffortProvider(flash)), 'high');
      expect(nonEduContainer.read(defaultReasoningEffortProvider), 'high');
    });

    test('modelCatalogProvider applies off only in EDU when Host omits reasoningEffort', () async {
      Future<ModelCatalog?> load({required bool edu, String? persistedEffort}) async {
        final host = FakeSettingsHost()..modelCatalog = _hostCatalogJson(persistedEffort: persistedEffort);
        final client = DshClient.withCarrier(host);
        final container = ProviderContainer(
          overrides: [
            ...engineOverrides(client),
            eduEditionProvider.overrideWithValue(edu),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await client.close();
        });
        await client.mux.ready();
        return container.read(modelCatalogProvider.future);
      }

      final eduFresh = await load(edu: true);
      expect(eduFresh?.defaultSelection?.reasoningEffort, 'off');

      final eduExplicit = await load(edu: true, persistedEffort: 'high');
      expect(eduExplicit?.defaultSelection?.reasoningEffort, 'high');

      final nonEduFresh = await load(edu: false);
      expect(nonEduFresh?.defaultSelection?.reasoningEffort, isNull);
    });
  });
}
