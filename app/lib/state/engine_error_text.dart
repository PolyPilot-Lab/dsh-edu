import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../l10n/l10n.dart';

/// The link to the engine broke, or never came up.
bool engineUnreachable(Object error) =>
    error is DshTransportException ||
    error is DshCarrierLostException ||
    error is DshClosedException ||
    error is TimeoutException;

/// Distinct, student-friendly recovery reasons for known [DshCarrierRefusedException] codes.
/// Unknown codes keep [appL10n.stateEngineAuthFailed] for backward compatibility.
String _carrierRefusedReason(String code) => switch (code) {
  'ACCOUNT_AUTH_REQUIRED' => appL10n.stateEngineAuthExpired,
  'CONNECTION_REPLACED' => appL10n.stateEngineConnectionReplaced,
  'HARNESS_VERSION_INCOMPATIBLE' => appL10n.stateEngineVersionIncompatible,
  'PEER_IDENTITY_MISMATCH' => appL10n.stateEnginePeerIdentityMismatch,
  _ => appL10n.stateEngineAuthFailed,
};

/// The reasons every page words the same way: the link, the sign-in, a
/// conversation that is gone, and recognized gateway failures. Null for anything else;
/// each page then says it its own way, or says nothing.
String? engineErrorReason(Object error) => switch (error) {
  _ when engineUnreachable(error) => appL10n.commonEngineUnreachable,
  DshCarrierRefusedException(:final code) => _carrierRefusedReason(code),
  DshHttpException(statusCode: 401 || 403) => appL10n.stateEngineAuthFailed,
  DshRemoteException(code: 'session/not-found') => appL10n.stateChatMissing,
  DshRemoteException(code: 'session/format-unsupported') => appL10n.stateChatFormatUnsupported,
  DshRemoteException(
    code: 'gateway/service-unavailable' || 'gateway/context-unavailable' || 'gateway/lookup-unavailable',
  ) =>
    appL10n.stateEngineServiceUnavailable,
  DshRemoteException(
    code: 'gateway/definition-unavailable' || 'gateway/invocation-unavailable' || 'gateway/method-unavailable',
  ) =>
    appL10n.stateEngineOperationUnavailable,
  DshRemoteException(code: 'gateway/cancelled') => appL10n.commonCancelled,
  DshRemoteException(code: 'gateway/peer-disposed') => appL10n.commonEngineUnreachable,
  DshRemoteException(code: 'gateway/method-not-found' || 'gateway/not-found') => appL10n.stateEngineUnsupported,
  _ => null,
};
