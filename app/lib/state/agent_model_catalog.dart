// A local Codex can list models without creating a thread. Keep this list
// scoped to the open picker, separate from capabilities learned in a session.
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'hosts_state.dart';

class CodexModelCatalog {
  const CodexModelCatalog({required this.models, required this.effortsByModel, this.defaultModel});

  final List<AgentOption> models;
  final Map<String, List<AgentOption>> effortsByModel;
  final String? defaultModel;

  List<AgentOption> effortsFor(String? model) => effortsByModel[model ?? defaultModel] ?? const [];
}

typedef CodexModelLoader = Future<CodexModelCatalog> Function();

/// Only the macOS desktop runner supplies a local CLI.
final codexModelLoaderProvider = Provider<CodexModelLoader?>((ref) => null);

final _catalogProvider = FutureProvider.autoDispose<CodexModelCatalog>(
  (ref) => ref.watch(codexModelLoaderProvider)!(),
  retry: (_, _) => null,
);

/// A different Host or a custom API channel must never see this Mac's models.
final agentModelCatalogProvider = Provider.autoDispose.family<AsyncValue<CodexModelCatalog>?, String>((ref, backend) {
  if (backend != 'codex' ||
      ref.watch(codexModelLoaderProvider) == null ||
      !ref.watch(activeHostProvider).isThisComputer) {
    return null;
  }
  final snapshot = ref.watch(agentBackendsProvider);
  if (snapshot.isLoading) return const AsyncLoading();
  final info = snapshot.value?.backends.where((b) => b.id == backend).firstOrNull;
  if (info == null || !info.installed || info.activeChannel != null || info.apiKey != null || info.signInMissing) {
    return null;
  }
  return ref.watch(_catalogProvider);
});

void retryAgentModelCatalog(WidgetRef ref) => ref.invalidate(_catalogProvider);
