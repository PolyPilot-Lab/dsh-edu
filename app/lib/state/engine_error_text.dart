import 'dart:async';

import 'package:dsh_client/dsh_client.dart';

import '../l10n/l10n.dart';

/// The link to the engine broke, or never came up.
bool engineUnreachable(Object error) =>
    error is DshTransportException ||
    error is DshCarrierLostException ||
    error is DshClosedException ||
    error is TimeoutException;

String _localizedText({required String zh, required String en}) => AppLocale.isEnglish ? en : zh;

/// Distinct, student-friendly recovery reasons for known [DshCarrierRefusedException] codes.
/// Unknown codes keep [appL10n.stateEngineAuthFailed] for backward compatibility.
String carrierRefusedReason(String code) => switch (code) {
  'ACCOUNT_AUTH_REQUIRED' => _localizedText(
    zh: '登录状态已失效，请重新登录',
    en: 'Sign-in expired. Please sign in again.',
  ),
  'CONNECTION_REPLACED' => _localizedText(
    zh: '连接已在其他设备接管，请重新连接',
    en: 'Connection was taken over on another device. Please reconnect.',
  ),
  'HARNESS_VERSION_INCOMPATIBLE' => _localizedText(
    zh: '当前应用版本不兼容，请更新后再试',
    en: 'This app version is incompatible. Please update and try again.',
  ),
  'PEER_IDENTITY_MISMATCH' => _localizedText(
    zh: '目标设备身份已变化，请重新确认后再连接',
    en: 'Device identity changed. Please verify and reconnect.',
  ),
  _ => appL10n.stateEngineAuthFailed,
};

/// The reasons every page words the same way: the link, the sign-in, a
/// conversation that is gone, and recognized gateway failures. Null for anything else;
/// each page then says it its own way, or says nothing.
String? engineErrorReason(Object error) => switch (error) {
  _ when engineUnreachable(error) => appL10n.commonEngineUnreachable,
  DshCarrierRefusedException(:final code) => carrierRefusedReason(code),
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
