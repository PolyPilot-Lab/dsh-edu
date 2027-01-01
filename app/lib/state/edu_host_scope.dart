import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hosts_state.dart';

/// An SSH profile can be repointed without changing its ID. Never reuse the
/// old ID-only namespace, even before the saved profile has loaded.
String eduHostScopeOf(HostRef host, SshHostConfig? ssh) {
  final identity = [
    host.kind.name,
    host.id,
    if (host.kind == HostKind.ssh) ...[
      ssh?.host,
      ssh?.port,
      ssh?.user,
      if (ssh != null && ssh.dshMode == SshDshMode.attachOnly) ssh.remotePort,
    ],
  ];
  return sha256.convert(utf8.encode(jsonEncode(identity))).toString();
}

final eduHostScopeProvider = Provider<String>((ref) {
  final host = ref.watch(activeHostProvider);
  final ssh = host.kind == HostKind.ssh ? ref.watch(hostsProvider.select((s) => s.sshById(host.id))) : null;
  return eduHostScopeOf(host, ssh);
});
