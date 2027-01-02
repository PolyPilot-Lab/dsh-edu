// Verifies DSH-EDU's default thinking=off policy in models_state.dart,
// SessionsController.createForConnection, ModelSheet, ComposerModelPill, and
// ModelChip, preserving non-EDU upstream defaults, explicit user selections,
// remote-host isolation, cold-start catalog resolution, and lockout-free effort selection.

import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:dsh_app/ui/common/segmented_pill.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import '../phone/support.dart' show FixedActiveHost;
import '../plugins/support/fake_plugin_host.dart' show FakeMuxLink;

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

class _FakeSessionHost extends DshCarrier {
  _FakeSessionHost(this.catalogJson);

  Map<String, Object?> catalogJson;
  VoidCallback? onCatalog;
  VoidCallback? onCreate;
  Future<RpcResult> Function(Map<String, Object?> request)? onSelectModel;
  final List<(String, Map<String, Object?>)> calls = [];

  int callCount(String endpoint) => calls.where((c) => c.$1 == endpoint).length;

  List<Map<String, Object?>> selectModelRequests() => [
    for (final (endpoint, args) in calls)
      if (endpoint == 'session/selectModel') (args['request']! as Map).cast<String, Object?>(),
  ];

  @override
  String get kind => 'fake-edu-session';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls.add((endpoint, args));
    switch (endpoint) {
      case 'models/catalog':
        onCatalog?.call();
        return RpcOk(catalogJson);
      case 'session/create':
        onCreate?.call();
        return const RpcOk({'sessionId': 'fresh-edu-1'});
      case 'session/selectModel':
        final req = (args['request']! as Map).cast<String, Object?>();
        if (onSelectModel != null) return await onSelectModel!(req);
        return RpcOk({
          'selected': {
            'provider': req['provider'],
            'model': req['model'],
            'reasoningEffort': ?req['reasoningEffort'],
          },
        });
      case 'session/list':
        return const RpcOk({'sessions': <Object?>[]});
      case 'workspaces/list':
        return const RpcOk({'workspaces': <Object?>[]});
    }
    return RpcError(DshRemoteException('gateway/method-not-found', 'no handler for $endpoint'));
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => FakeMuxLink();

  @override
  Future<void> close() async {}
}

Map<String, Object?> _hostCatalogJson({
  String? persistedEffort,
  List<Map<String, Object?>>? efforts,
  bool includeSecondModel = false,
}) => {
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
            'efforts':
                efforts ??
                [
                  {'id': 'off', 'name': 'Off'},
                  {'id': 'low', 'name': 'Low'},
                  {'id': 'high', 'name': 'High'},
                  {'id': 'max', 'name': 'Max'},
                ],
          },
        },
        if (includeSecondModel)
          {
            'id': 'deepseek-pro',
            'name': 'DeepSeek-V4-Pro',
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

  group('eduDefaultOffSelection & effectiveNewChatSelection', () {
    test('returns off or none only when Host default has no persisted effort and model supports off/none', () {
      final unpersistedOff = _catalog(
        defaultSelection: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
      );
      expect(
        eduDefaultOffSelection(unpersistedOff)?.toJson(),
        {'provider': 'deepseek-official', 'model': 'deepseek-flash', 'reasoningEffort': 'off'},
      );

      final unpersistedNone = _catalog(
        defaultSelection: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
        models: [_model(const [_none, _low, _high], defaultEffort: 'high')],
      );
      expect(eduDefaultOffSelection(unpersistedNone)?.reasoningEffort, 'none');

      final noOff = _catalog(
        defaultSelection: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
        models: [_model(const [_low, _high], defaultEffort: 'high')],
      );
      expect(eduDefaultOffSelection(noOff), isNull);

      final persisted = _catalog(
        defaultSelection: const ModelSelection(
          provider: 'deepseek-official',
          model: 'deepseek-flash',
          reasoningEffort: 'high',
        ),
      );
      expect(eduDefaultOffSelection(persisted), isNull);
      expect(eduDefaultOffSelection(null), isNull);
    });

    test('effectiveNewChatSelection shows off only on unpersisted local EDU host', () {
      final fresh = _catalog(
        defaultSelection: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
      );
      expect(effectiveNewChatSelection(null, fresh, edu: true, isLocalHost: true)?.reasoningEffort, 'off');
      expect(effectiveNewChatSelection(null, fresh, edu: true, isLocalHost: false)?.reasoningEffort, isNull);
      expect(effectiveNewChatSelection(null, fresh, edu: false, isLocalHost: true)?.reasoningEffort, isNull);

      const explicit = ModelSelection(
        provider: 'deepseek-official',
        model: 'deepseek-flash',
        reasoningEffort: 'high',
      );
      expect(effectiveNewChatSelection(explicit, fresh, edu: true, isLocalHost: true)?.reasoningEffort, 'high');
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

  group('SessionsController.createForConnection EDU thinking=off propagation', () {
    Future<_FakeSessionHost> createSession({
      required bool edu,
      String? persistedEffort,
      List<Map<String, Object?>>? efforts,
      ModelSelection? pendingModel,
      bool replaceDraft = false,
      HostRef target = HostRef.local,
      bool replaceScope = false,
      bool preloadCatalog = true,
      bool suppressEduDefault = false,
      bool useCreate = false,
      bool Function()? isCurrent,
      void Function(_FakeSessionHost host)? onHost,
      VoidCallback? onCatalog,
      Future<RpcResult> Function(Map<String, Object?> request)? onSelectModel,
    }) async {
      final host = _FakeSessionHost(_hostCatalogJson(persistedEffort: persistedEffort, efforts: efforts))
        ..onCatalog = onCatalog
        ..onSelectModel = onSelectModel;
      onHost?.call(host);
      final client = DshClient.withCarrier(host);
      final conn = HostConnection(
        client: client,
        isLocal: target.isLocal,
        kind: target.kind,
        hostId: target.isLocal ? null : target.id,
        workingDirectory: target.isLocal ? null : '/workspace',
      );
      final container = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(() => FixedActiveHost(target)),
          eduEditionProvider.overrideWithValue(edu),
          activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(conn)),
          readListLiveConnectionProvider.overrideWithValue(conn),
          readListIdentityProvider.overrideWithValue(null),
          localRuntimeProvider.overrideWith(StaticRuntime.new),
          settingsProvider.overrideWith(() => TestSettings(const AppSettings(loaded: true))),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await client.close();
      });
      await client.mux.ready();
      if (preloadCatalog) {
        final catalogSub = container.listen(currentModelCatalogProvider, (_, _) {});
        addTearDown(catalogSub.close);
        await container.read(modelCatalogProvider.future);
      }
      if (pendingModel != null) {
        container.read(pendingModelProvider.notifier).select(pendingModel);
      }
      if (replaceDraft) {
        host.onCreate = () => container.read(currentSessionProvider.notifier).select(null);
      }
      if (replaceScope) {
        container.read(modelSelectionScopeProvider);
        host.onCreate = () => container.invalidate(modelSelectionScopeProvider);
      }
      Future<String> run() {
        if (useCreate) {
          return isCurrent != null
              ? SessionsController.withCreateCurrentCheck(
                  isCurrent,
                  () => container.read(sessionsProvider.notifier).create(),
                )
              : container.read(sessionsProvider.notifier).create();
        }
        return container
            .read(sessionsProvider.notifier)
            .createForConnection(conn, isCurrent: isCurrent ?? () => true);
      }

      final id = await (suppressEduDefault ? SessionsController.withoutEduDefaultEffort(run) : run());
      expect(id, 'fresh-edu-1');
      return host;
    }

    test('dispatches session/selectModel with reasoningEffort=off on fresh EDU session', () async {
      final host = await createSession(edu: true);
      expect(host.selectModelRequests(), [
        {
          'sessionId': 'fresh-edu-1',
          'provider': 'deepseek-official',
          'model': 'deepseek-flash',
          'reasoningEffort': 'off',
        },
      ]);
    });

    test('awaits modelCatalogProvider on cold start when currentModelCatalogProvider is not yet loaded', () async {
      final host = await createSession(edu: true, preloadCatalog: false);
      expect(host.callCount('models/catalog'), greaterThanOrEqualTo(1));
      expect(host.selectModelRequests(), [
        {
          'sessionId': 'fresh-edu-1',
          'provider': 'deepseek-official',
          'model': 'deepseek-flash',
          'reasoningEffort': 'off',
        },
      ]);
    });

    test('withoutEduDefaultEffort suppresses automatic model writes and catalog reads for non-chat callers', () async {
      final host = await createSession(edu: true, preloadCatalog: false, suppressEduDefault: true);
      expect(host.selectModelRequests(), isEmpty);
      expect(host.callCount('models/catalog'), 0);
    });

    test('survives DshRemoteException from session/selectModel without failing creation or invalidating catalog', () async {
      final host = await createSession(
        edu: true,
        onSelectModel: (_) async => RpcError(DshRemoteException('session/model-unavailable', 'busy')),
      );
      expect(host.selectModelRequests(), hasLength(1));
      expect(host.callCount('models/catalog'), 1, reason: 'failed selectModel must not trigger redundant reload');
    });

    test('superseded isCurrent during setModel does not invalidate modelCatalogProvider', () async {
      var alive = true;
      late _FakeSessionHost host;
      await expectLater(
        () => createSession(
          edu: true,
          onHost: (h) => host = h,
          isCurrent: () => alive,
          onSelectModel: (req) async {
            alive = false;
            return RpcOk({'selected': req});
          },
        ),
        throwsA(isA<DshClosedException>()),
      );
      // Let any listener-driven provider rebuild run while catalogSub is still active.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(host.selectModelRequests(), hasLength(1));
      expect(
        host.callCount('models/catalog'),
        1,
        reason: 'superseded creation must not invalidate modelCatalogProvider',
      );
    });

    test('withCreateCurrentCheck retires automatic model writes inside create()', () async {
      var alive = true;
      late _FakeSessionHost host;
      await expectLater(
        () => createSession(
          edu: true,
          useCreate: true,
          preloadCatalog: false,
          onHost: (h) => host = h,
          isCurrent: () => alive,
          onCatalog: () => alive = false,
        ),
        throwsA(isA<DshClosedException>()),
      );
      expect(host.callCount('models/catalog'), 1);
      expect(
        host.selectModelRequests(),
        isEmpty,
        reason: 'retiring isCurrent before setModel must skip session/selectModel',
      );
    });

    test('a new draft supersedes the automatic model write even when both selections are null', () async {
      final host = await createSession(edu: true, replaceDraft: true);
      expect(host.selectModelRequests(), isEmpty);
    });

    for (final target in const [HostRef.ssh('ssh'), HostRef.relay('relay')]) {
      test('never writes an automatic EDU default to ${target.kind}', () async {
        final host = await createSession(edu: true, target: target);
        expect(host.selectModelRequests(), isEmpty);
      });
    }

    test('a replaced model selection scope retires the automatic write', () async {
      final host = await createSession(edu: true, replaceScope: true);
      expect(host.selectModelRequests(), isEmpty);
    });

    test('skips session/selectModel when non-EDU', () async {
      final host = await createSession(edu: false);
      expect(host.selectModelRequests(), isEmpty);
    });

    test('skips session/selectModel when user picked a pending model', () async {
      final host = await createSession(
        edu: true,
        pendingModel: const ModelSelection(
          provider: 'deepseek-official',
          model: 'deepseek-flash',
          reasoningEffort: 'high',
        ),
      );
      expect(host.selectModelRequests(), isEmpty);
    });

    test('skips session/selectModel when Host already persisted reasoningEffort', () async {
      final host = await createSession(edu: true, persistedEffort: 'high');
      expect(host.selectModelRequests(), isEmpty);
    });

    test('skips session/selectModel when model lacks off and none', () async {
      final host = await createSession(
        edu: true,
        efforts: [
          {'id': 'low', 'name': 'Low'},
          {'id': 'high', 'name': 'High'},
        ],
      );
      expect(host.selectModelRequests(), isEmpty);
    });
  });

  group('ModelSheet, ComposerModelPill, and ModelChip with real modelCatalogProvider', () {
    Future<(DshClient, HostConnection)> connectHost({
      HostRef target = HostRef.local,
      String? persistedEffort,
      bool includeSecondModel = true,
    }) async {
      final host = _FakeSessionHost(
        _hostCatalogJson(persistedEffort: persistedEffort, includeSecondModel: includeSecondModel),
      );
      final client = DshClient.withCarrier(host);
      await client.mux.ready();
      final conn = HostConnection(
        client: client,
        isLocal: target.isLocal,
        kind: target.kind,
        hostId: target.isLocal ? null : target.id,
        workingDirectory: target.isLocal ? null : '/workspace',
      );
      return (client, conn);
    }

    testWidgets('fresh local EDU Host highlights 不思考 and lets user pick 高 OR 不思考 without lockout', (tester) async {
      final (client, conn) = await connectHost();
      addTearDown(client.close);

      ModelSelection? picked;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) {
              final catalog = ref.watch(currentModelCatalogProvider);
              return Scaffold(
                body: TextButton(
                  onPressed: () => showModelSheet(
                    context,
                    current: catalog?.defaultSelection,
                    onSelected: (selection) => picked = selection,
                  ),
                  child: const Text('Open'),
                ),
              );
            },
          ),
          overrides: [
            activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
            eduEditionProvider.overrideWithValue(true),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(conn)),
            readListLiveConnectionProvider.overrideWithValue(conn),
            readListIdentityProvider.overrideWithValue(null),
            settingsProvider.overrideWith(() => TestSettings(const AppSettings(loaded: true))),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Open #1: highlighted effort must reflect Turn-1 EDU off, and tapping 高 must work directly (no lockout).
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.widget<SegmentedPill<String>>(find.byType(SegmentedPill<String>)).selected, 'off');

      await tester.tap(find.text('高'));
      await tester.pump();
      expect(picked?.provider, 'deepseek-official');
      expect(picked?.model, 'deepseek-flash');
      expect(picked?.reasoningEffort, 'high');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      // Open #2: tapping the already-highlighted 不思考 on an unpersisted default must also commit via onReselect.
      picked = null;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('不思考'));
      await tester.pump();
      expect(picked?.provider, 'deepseek-official');
      expect(picked?.model, 'deepseek-flash');
      expect(picked?.reasoningEffort, 'off');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    });

    testWidgets('ModelSheet honors eduEditionProvider=false override for default highlight, onReselect, and model pick', (
      tester,
    ) async {
      final (client, conn) = await connectHost();
      addTearDown(client.close);

      ModelSelection? picked;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) {
              final catalog = ref.watch(currentModelCatalogProvider);
              return Scaffold(
                body: TextButton(
                  onPressed: () => showModelSheet(
                    context,
                    current: catalog?.defaultSelection,
                    onSelected: (selection) => picked = selection,
                  ),
                  child: const Text('Open'),
                ),
              );
            },
          ),
          overrides: [
            activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
            eduEditionProvider.overrideWithValue(false),
            activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(conn)),
            readListLiveConnectionProvider.overrideWithValue(conn),
            readListIdentityProvider.overrideWithValue(null),
            settingsProvider.overrideWith(() => TestSettings(const AppSettings(loaded: true))),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.widget<SegmentedPill<String>>(find.byType(SegmentedPill<String>)).selected, 'high');

      // Tapping another model while eduEditionProvider == false uses upstream defaultEffort ('high'), not 'off'.
      await tester.tap(find.text('V4 Pro'));
      await tester.pumpAndSettle();
      expect(picked?.model, 'deepseek-pro');
      expect(picked?.reasoningEffort, 'high');
    });

    testWidgets(
      'ComposerModelPill shows 不思考 and ModelChip exposes it semantically only on fresh local EDU Host without 320dp 1.3x overflow',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final (localClient, localConn) = await connectHost(target: HostRef.local);
        addTearDown(localClient.close);

        await tester.pumpWidget(
          KeyedSubtree(
            key: const ValueKey('local-host'),
            child: testApp(
              Scaffold(
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ModelChip(selection: null, onSelected: (_) {}),
                    const SizedBox(height: 12),
                    ComposerModelPill(selection: null, onSelected: (_) {}),
                  ],
                ),
              ),
              overrides: [
                activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
                eduEditionProvider.overrideWithValue(true),
                activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(localConn)),
                readListLiveConnectionProvider.overrideWithValue(localConn),
                readListIdentityProvider.overrideWithValue(null),
                settingsProvider.overrideWith(() => TestSettings(const AppSettings(loaded: true))),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Phone composer footer shows 不思考 visually; header ModelChip declutters visual 不思考 in EDU
        // while still resolving effectiveNewChatSelection -> off in its accessible semantics.
        expect(
          find.descendant(of: find.byType(ComposerModelPill), matching: find.textContaining('不思考')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: find.byType(ModelChip), matching: find.textContaining('不思考')),
          findsNothing,
        );
        expect(
          find.descendant(of: find.byType(ModelChip), matching: find.text('V4.1 Flash')),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('模型：V4.1 Flash，思考深度不思考'), findsNWidgets(2));
        expect(tester.takeException(), isNull);

        // On a remote SSH host in EDU, neither widget claims 不思考 because automatic EDU write is local-only.
        final (sshClient, sshConn) = await connectHost(target: const HostRef.ssh('ssh'));
        addTearDown(sshClient.close);

        await tester.pumpWidget(
          KeyedSubtree(
            key: const ValueKey('ssh-host'),
            child: testApp(
              Scaffold(
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ModelChip(selection: null, onSelected: (_) {}),
                    const SizedBox(height: 12),
                    ComposerModelPill(selection: null, onSelected: (_) {}),
                  ],
                ),
              ),
              overrides: [
                activeHostProvider.overrideWith(() => FixedActiveHost(const HostRef.ssh('ssh'))),
                eduEditionProvider.overrideWithValue(true),
                activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(sshConn)),
                readListLiveConnectionProvider.overrideWithValue(sshConn),
                readListIdentityProvider.overrideWithValue(null),
                settingsProvider.overrideWith(() => TestSettings(const AppSettings(loaded: true))),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('不思考'), findsNothing);
        expect(find.bySemanticsLabel('模型：V4.1 Flash，思考深度不思考'), findsNothing);
        expect(find.bySemanticsLabel('模型：V4.1 Flash'), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
