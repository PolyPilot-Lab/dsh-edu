// Quitting DSH Go ends the agent sessions on this computer with it (docs/design/desktop.md). The
// Host outlives the app by design, but a Codex thread stays locked to the process that has it open:
// a session left behind keeps ChatGPT's Codex off that thread. Closing the window to the tray keeps
// every session; quitting ends them, and asks first while one is still working.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart' show remoteConnectionProvider;
import '../../state/hosts_state.dart' show HostRef;
import '../../ui/common/app_dialog.dart';
import '../../ui/theme/theme.dart';
import '../window.dart';

/// How long quitting waits on the Host, to read its sessions or to end them. Past it the app quits
/// anyway: the Host still carries out an end it was sent, and ends idle sessions on its own later.
const _hostPatience = Duration(seconds: 5);

/// [DesktopWindow.beforeQuit]: ends the agent sessions on this computer's Host, asking first while
/// one is working. False when the person stays.
Future<bool> endAgentsBeforeQuit(BuildContext context, WidgetRef ref) async {
  final thisComputer = remoteConnectionProvider(HostRef.thisComputer);
  // Not connected in this run: reading it now would connect, and could start the Host.
  if (!ref.exists(thisComputer)) return true;
  final client = ref.read(thisComputer).value?.client;
  if (client == null || !client.canReachAgentBackends) return true;
  final List<AgentLiveSession> live;
  try {
    live = (await client.agentBackends(only: const []).timeout(_hostPatience)).live;
  } on Object {
    return true;
  }
  if (live.isEmpty) return true;
  final working = live.where((s) => s.status == 'running' || s.status == 'requires-action').length;
  if (working > 0) {
    await DesktopWindow.instance.bringForward();
    if (!context.mounted || !await _stopWorking(context, working)) return false;
  }
  final channel = client.openAgentChannel();
  try {
    await channel.closeAll().timeout(_hostPatience);
  } on Object {
    // See _hostPatience.
  } finally {
    unawaited(channel.dispose());
  }
  return true;
}

Future<bool> _stopWorking(BuildContext context, int working) async {
  final l10n = context.l10n;
  final stop = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.desktopQuitAgentsTitle),
      content: Text([
        l10n.desktopQuitAgentsBody(working),
        if (DesktopWindow.instance.hidesOnClose)
          Platform.isMacOS ? l10n.desktopQuitAgentsKeepMac : l10n.desktopQuitAgentsKeepTray,
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: DshColors.of(dialog).danger,
            foregroundColor: DshColors.of(dialog).onDanger,
          ),
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(l10n.desktopQuitAgentsStop),
        ),
      ],
    ),
  );
  return stop ?? false;
}
