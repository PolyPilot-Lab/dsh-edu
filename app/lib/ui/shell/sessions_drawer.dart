// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/agent_engine_bar.dart';
import '../../board/edu_board_archive.dart';
import '../../board/edu_board_model.dart';
import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_layout_state.dart';
import '../../edu/edu_bookshelf_batch_import.dart';
import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_bookshelf_store.dart';
import '../../edu/edu_micro_retest_queue.dart';
import '../../edu/edu_pending_retest.dart';
import '../../edu/edu_workspace_bridge.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../runtime/local_footprint.dart';
import '../../speech/call/chat_call.dart';
import '../../speech/call/voice_call.dart' show CallConversation;
import '../../state/agent_backend_state.dart';
import '../../state/attachments.dart' show attachmentPickerProvider;
import '../../state/bots_state.dart';
import '../../state/compose_inbox.dart';
import '../../state/composer_insert.dart';
import '../../state/connection_state.dart';
import '../../state/edu_board_split_state.dart';
import '../../state/edu_edition.dart';
import '../../state/edu_host_scope.dart';
import '../../state/edu_material_intake_guard.dart';
import '../../state/engine_control.dart';
import '../../state/hosts_state.dart';
import '../../state/drawer_view_state.dart';
import '../../state/session_attention_state.dart';
import '../../state/session_deletion_state.dart';
import '../../state/session_list_refresh.dart';
import '../../state/sessions_state.dart';
import '../../state/slim_mode_state.dart';
import '../../state/study_ledger_state.dart';
import '../../state/read_list_cache.dart';
import '../../state/read_list_identity.dart';
import '../../state/workspaces_state.dart';
import '../board/edu_board_page.dart';
import '../board/edu_board_study.dart';
import '../bots/bots_page.dart' show BotsPage, UnreadBadge;
import '../chat/media/media_format.dart' show chatTitleShown;
import '../companion/companion_drawer_row.dart';
import '../companion/companion_page.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/desktop_file_drop_zone.dart' show isForegroundRoute;
import '../common/empty_view.dart';
import '../common/focus_hygiene.dart';
import '../common/pressable.dart';
import '../common/scroll_edge_fade.dart';
import '../common/smooth_size.dart';
import '../common/read_list_status.dart';
import '../common/status_dot.dart';
import '../edu/edu_bookshelf_drawer.dart';
import '../edu/edu_bookshelf_material_actions.dart';
import '../edu/edu_bookshelf_views.dart';
import '../edu/edu_material_intake_sheet.dart';
import '../edu/edu_media_source_picker.dart';
import '../edu/edu_micro_retest_sheet.dart';
import '../edu/edu_native_retest.dart';
import '../engine/file_sharing_actions.dart';
import '../engine/root_maintenance_banner.dart';
import '../onboarding/local_install.dart';
import '../modes/mode_switch.dart';
import '../remote/host_status.dart';
import '../remote/host_switcher.dart' show showHostSheet;
import '../remote/network_details_sheet.dart' show showRemoteNetworkDetails;
import '../safe_mode/engine_failure_card.dart';
import '../safe_mode/safe_mode_banner.dart';
import '../share/share_entry.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/text_prompt.dart';
import '../workspace/workspace_switcher.dart';
import '../workspace/workspaces_page.dart';
import 'adaptive/adaptive_layout.dart' show LeftPane, WindowClass;
import 'adaptive/adaptive_scaffold.dart' show AdaptiveChrome;
import 'account_notice_card.dart';
import 'auto_resume_banner.dart';
import 'drawer_top_line.dart';
import 'drawer/agent_session_list.dart';
import 'drawer/drawer_actions.dart';
import 'drawer/drawer_destination.dart';
import 'drawer/archive_notice.dart';
import 'drawer/drawer_filter_bar.dart';
import 'drawer/drawer_list.dart';
import 'drawer/selection_bars.dart';
import 'drawer/session_deletion.dart';
import 'drawer/study_ledger_list.dart';
import 'session_search_page.dart';

export '../../state/drawer_view_state.dart' show SessionDay, sessionDayOf;
export 'drawer/drawer_destination.dart';
export 'drawer/session_tile.dart' show SessionTile;

/// Display title for a session: DSH's generated title (a generation
/// request's header left out), else a neutral fallback.
String sessionTitle(SessionSummary s) {
  final t = s.title?.trim();
  return t == null || t.isEmpty ? appL10n.commonUntitledChat : chatTitleShown(t);
}

/// The soft fill behind the current conversation (drawer and search).
Color sessionSelectionColor(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return scheme.primary.withValues(alpha: scheme.brightness == Brightness.dark ? 0.18 : 0.09);
}

/// The sessions drawer: brand and "新对话" on top, search, the workspace
/// switcher with the list's options, the status filters, the active host's
/// conversations (pinned, folders, then by day), and an identity bar at the
/// bottom (the host, 网页版, 设置). In multi-select the brand row and the
/// identity bar give way to the selection header and its action bar.
class SessionsDrawer extends ConsumerWidget {
  const SessionsDrawer({
    super.key,
    required this.onClose,
    required this.onOpen,
    this.now,
    this.identityBarHeight,
    this.drawerMotion,
  });

  final VoidCallback onClose;
  final ValueChanged<DrawerDestination> onOpen;

  /// Clock override for grouping (tests).
  final DateTime? now;

  /// Told the height of the identity bar (and of the action bar over it in
  /// multi-select) once it is laid out: the pulled-over drawer's notices
  /// stand above it.
  final ValueNotifier<double>? identityBarHeight;

  /// The pulled-over drawer's 0 → 1 animation (null for the persistent
  /// sidebar). While it moves, the panel drops its backdrop blur: a moving
  /// glass surface re-samples the whole chat behind it every frame, which is
  /// the expensive part on mid-range GPUs.
  final Animation<double>? drawerMotion;

  /// Where the content sits in from either edge: the search bar, the rows'
  /// highlights and the identity bar's keys.
  static const contentEdge = 10.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void newChat() {
      if (ref.read(activeAgentBackendProvider) != null) {
        unawaited(ref.read(agentChatProvider.notifier).newChat());
      } else {
        ref.read(currentSessionProvider.notifier).select(null);
      }
      onClose();
    }

    void manageWorkspaces() {
      dismissEditableFocus();
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage()));
      // Close once the page covers us, so "back" lands on the chat.
      Future<void>.delayed(AppMotion.slow, onClose);
    }

    final selecting =
        ref.watch(drawerSelectionProvider.select((s) => s != null)) && ref.watch(drawerScopeProvider)?.readOnly != true;
    // The drawer stays mounted with the shell: it keeps the unread record
    // following what the person opens and leaves.
    ref.listen(drawerSeenProvider, (_, _) {});
    // Folders forget conversations the host no longer has.
    ref.listen(sessionsProvider, (_, next) {
      if (!next.hasValue || next.isLoading) return;
      final known = {for (final s in ref.read(sessionsProvider.notifier).allSessions) s.sessionId};
      if (known.isNotEmpty) unawaited(ref.read(drawerViewProvider.notifier).forgetMissing(known));
    });
    // Hidden (closed by a tap, a swipe or back): multi-select ends with it.
    if (selecting && !TickerMode.valuesOf(context).enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) ref.read(drawerSelectionProvider.notifier).end();
      });
    }
    final quick = AppMotion.of(context, AppMotion.quick);
    // A phone on its side: the top of the drawer (brand, search, filters)
    // would leave room for two conversations, so it scrolls away with them.
    final short = MediaQuery.sizeOf(context).height < WindowClass.compactHeight;
    final edu = ref.watch(eduEditionProvider);
    // What WorkspaceSwitcher shows anything for: the host's workspaces, or a
    // read-only list it is keeping on screen meanwhile.
    final switcher =
        !edu && (ref.watch(workspacesProvider.select((s) => s.ready)) || ref.watch(drawerScopeProvider)?.readOnly == true);
    // 精简模式: her row goes with her room, and 模式 with the last mode besides 工作
    // (网页界面 is still in 设置 › 界面).
    final companion = ref.watch(slimModeProvider.select((s) => s.shows(SlimFeature.companion)));
    final modes = ref.watch(slimModeProvider.select((s) => s.modes.length > 1));
    final top = <Widget>[
      AnimatedSwitcher(
        duration: quick,
        child: selecting
            ? DrawerSelectionHeader(key: const ValueKey('selecting'), now: now)
            : Padding(
                key: const ValueKey('brand'),
                // The lockup lines up with the rows' text (20); the
                // button's edge with the search bar's and the rows'
                // edges (10).
                padding: const EdgeInsets.fromLTRB(20, 14, 10, 10),
                child: LayoutBuilder(
                  builder: (context, box) => Row(
                    children: [
                      // On a narrow drawer with large text the lockup gives
                      // way a little rather than the keys.
                      const Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FittedBox(fit: BoxFit.scaleDown, child: DrawerTopLine()),
                        ),
                      ),
                      // 模式 (网页界面 is in it), quietly: the one solid element stays 新对话.
                      if (modes) ...[const ModeKey(), const SizedBox(width: 8)],
                      // When even the lockup's room is not enough, 新对话
                      // keeps its glyph and lets its words go.
                      NewChatButton(
                        onTap: newChat,
                        compact: NewChatButton.widthOf(context) > box.maxWidth - (modes ? 36 + 8 : 0),
                      ),
                    ],
                  ),
                ),
              ),
      ),
      SafeModeBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onDetails: () => onOpen(DrawerDestination.engine),
      ),
      RootMaintenanceBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onDetails: () => onOpen(DrawerDestination.engine),
      ),
      if (!edu)
        AutoResumeBanner(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          onOpen: (id) {
            ref.read(currentSessionProvider.notifier).select(id);
            onClose();
          },
        ),
      AccountNoticeCard(padding: const EdgeInsets.fromLTRB(10, 0, 10, 8), onLeave: onClose),
      SessionSearchBar(
        onClose: onClose,
        trailing: switcher ? null : _ViewOptionsKey(onClose: onClose, besideSearch: true),
      ),
      // Whose conversations the list below is.
      if (!edu) AgentEngineBar(onLeave: onClose),
      // 伙伴小屋 has a fixed place here, whatever list or host is showing.
      if (companion)
        CompanionDrawerRow(
          onTap: () {
            dismissEditableFocus();
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CompanionPage(sections: true)));
            // Close once the page covers us, so "back" lands on the chat.
            Future<void>.delayed(AppMotion.slow, onClose);
          },
        ),
      // The workspace switcher (once the host's workspace list has
      // arrived) and the list's options, then the status filters. With no
      // switcher the options sit beside the search bar instead of alone on an
      // empty row.
      if (switcher)
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: Row(
            children: [
              Expanded(child: WorkspaceSwitcher(onManage: manageWorkspaces)),
              _ViewOptionsKey(onClose: onClose),
            ],
          ),
        ),
      if (ref.watch(activeAgentBackendProvider) == null)
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: const DrawerFilterBar(),
        ),
    ];
    final list = ScrollEdgeFade(
      child: DrawerSessionList(onClose: onClose, now: now),
    );

    const radius = BorderRadius.only(topRight: Radius.circular(AppShape.xl), bottomRight: Radius.circular(AppShape.xl));
    final content = Material(
      type: MaterialType.transparency,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (edu && !selecting) ...[
              const SafeModeBanner(
                padding: EdgeInsets.fromLTRB(10, 8, 10, 4),
              ),
              const RootMaintenanceBanner(
                padding: EdgeInsets.fromLTRB(10, 0, 10, 4),
              ),
              AccountNoticeCard(padding: const EdgeInsets.fromLTRB(10, 0, 10, 4), onLeave: onClose),
              Expanded(
                child: Consumer(
                  builder: (context, ref, _) {
                    final onHomeDesk = ref.watch(currentSessionProvider.select((id) => id == null));
                    return EduBookshelfDrawerHost(
                      onClose: onClose,
                      now: now,
                      showStudioHeader: !onHomeDesk,
                      onGoDesk: onHomeDesk
                          ? null
                          : () {
                              ref.read(currentSessionProvider.notifier).select(null);
                              onClose();
                            },
                    );
                  },
                ),
              ),
            ] else if (short)
              Expanded(
                child: NestedScrollView(
                  headerSliverBuilder: (context, _) => [
                    SliverToBoxAdapter(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top),
                    ),
                  ],
                  body: list,
                ),
              )
            else ...[
              ...top,
              Expanded(child: list),
            ],
            // The action bar lies exactly over the identity bar, which
            // keeps its size while hidden: same height at any text size.
            _ReportHeight(
              height: identityBarHeight,
              child: Stack(
                children: [
                  AnimatedOpacity(
                    opacity: selecting ? 0 : 1,
                    duration: quick,
                    child: IgnorePointer(
                      ignoring: selecting,
                      child: ExcludeSemantics(
                        excluding: selecting,
                        child: IdentityBar(
                          onHost: () => showHostSheet(context, onManage: () => onOpen(DrawerDestination.remote)),
                          onLocalDetails: edu ? null : () => onOpen(DrawerDestination.engine),
                          onFeatures: () => onOpen(DrawerDestination.features),
                          onSettings: () => onOpen(DrawerDestination.settings),
                          onSettingsHold: () => onOpen(DrawerDestination.settingsSearch),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: quick,
                      child: selecting
                          ? SelectionActionBar(
                              key: const ValueKey('selecting'),
                              onMove: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  moveToFolderFlow(
                                    context,
                                    ref,
                                    ref.read(drawerSelectionProvider)?.toList() ?? const [],
                                  );
                                }
                              },
                              onPin: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) pinSelectionFlow(context, ref);
                              },
                              onArchive: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  archiveSelectionFlow(context, ref);
                                }
                              },
                              onDelete: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  unawaited(deleteSelectionFlow(context, ref));
                                }
                              },
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final motion = drawerMotion;
    if (motion == null) {
      return GlassSurface(tier: GlassTier.sheet, borderRadius: radius, child: content);
    }
    return SlidingGlass(motion: motion, tier: GlassTier.sheet, borderRadius: radius, child: content);
  }
}

/// Tells [height] the child's height after each layout that changes it (on
/// the next frame: nothing above is rebuilt while laying out).
class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({required this.height, required super.child});

  final ValueNotifier<double>? height;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReportHeight(height);

  @override
  void updateRenderObject(BuildContext context, _RenderReportHeight renderObject) => renderObject.height = height;
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.height);

  ValueNotifier<double>? height;

  @override
  void performLayout() {
    super.performLayout();
    final target = height;
    final value = size.height;
    if (target == null || target.value == value) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached && identical(height, target)) target.value = value;
    });
  }
}

/// "新对话": the drawer's one solid primary element, a 36dp pill.
class NewChatButton extends StatelessWidget {
  const NewChatButton({super.key, required this.onTap, this.compact = false});

  final VoidCallback onTap;

  /// Only the glyph, in a 36dp circle: for a row too narrow for the words.
  final bool compact;

  /// How wide the pill with its words is, in [context]'s text size.
  static double widthOf(BuildContext context) {
    final label = TextPainter(
      text: TextSpan(text: context.l10n.commonNewChat, style: Theme.of(context).textTheme.labelLarge),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final width = 12 + 20 + 4 + label.width + 15;
    label.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: l10n.commonNewChat,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        child: Material(
          color: scheme.primary,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36, minWidth: 36),
              child: compact
                  ? Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Icon(AppIcons.newChat, size: 20, color: scheme.onPrimary),
                    )
                  : Padding(
                      // The glyph carries ~3dp of its own air on the left: 12 + 3
                      // reads as the 15 on the right.
                      padding: const EdgeInsets.fromLTRB(12, 0, 15, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.newChat, size: 20, color: scheme.onPrimary),
                          const SizedBox(width: 4),
                          Text(
                            l10n.commonNewChat,
                            style: theme.textTheme.labelLarge?.copyWith(color: scheme.onPrimary),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「对话列表」 options at the end of the workspace row, its circle on the 10
/// line; only while there are conversations to organise.
class _ViewOptionsKey extends ConsumerWidget {
  const _ViewOptionsKey({required this.onClose, this.besideSearch = false});

  final VoidCallback onClose;

  /// Inside the search bar's row, whose padding already ends on the 10 line.
  final bool besideSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activeAgentBackendProvider) != null) return const SizedBox.shrink();
    final scope = ref.watch(drawerScopeProvider);
    final filtered = ref.watch(drawerFilterProvider) != DrawerFilter.all;
    ref.watch(sessionsProvider);
    late final hasArchived = ref.read(sessionsProvider.notifier).archivedSessions.isNotEmpty;
    if (scope == null || (scope.sessions.isEmpty && !filtered && !hasArchived)) return const SizedBox.shrink();
    return Padding(
      padding: besideSearch ? const EdgeInsets.only(left: 6) : const EdgeInsets.only(right: 10),
      child: DrawerViewButton(onTap: () => openDrawerViewOptions(context, ref, onClose: onClose)),
    );
  }
}

/// The active host's conversations as the drawer lists them (also the desktop sidebar's).
class DrawerSessionList extends ConsumerWidget {
  const DrawerSessionList({
    super.key,
    required this.onClose,
    this.now,
    this.showStudyLedger = true,
    this.onOpenLedgerItem,
  });

  final VoidCallback onClose;
  final DateTime? now;

  /// When false, renders the real past conversation list even in EDU edition
  /// when the study ledger is non-empty (used by the 「对话」 tab in the bookshelf drawer).
  final bool showStudyLedger;

  /// Optional native handler replacing [resumeStudyLedgerItem] when hosted
  /// inside [EduBookshelfDrawerHost].
  final ValueChanged<StudyLedgerItem>? onOpenLedgerItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    if (ref.watch(activeAgentBackendProvider) != null) return AgentSessionDrawerList(onClose: onClose);
    final sessions = ref.watch(sessionsProvider);
    if (TickerMode.valuesOf(context).enabled && ModalRoute.isCurrentOf(context) != false) {
      ref.watch(sessionListRefreshProvider(SessionArchiveFilter.active));
    }
    final identity = ref.watch(readListIdentityProvider);
    final workspace = ref.watch(selectedWorkspaceProvider);
    // DSH-EDU: with local study records the drawer is the question list;
    // without any record the ordinary conversation list below takes over, but
    // not under 待独立过: there it would list chats awaiting approval.
    final edu = ref.watch(eduEditionProvider);
    if (showStudyLedger) {
      final ledger = edu ? ref.watch(studyLedgerProvider).value ?? StudyLedger.empty : StudyLedger.empty;
      if (ledger.isNotEmpty || (edu && ref.watch(drawerFilterProvider) == DrawerFilter.pending)) {
        void openItem(StudyLedgerItem item) {
          final nativeOpen = onOpenLedgerItem;
          if (nativeOpen != null) {
            nativeOpen(item);
            return;
          }
          resumeStudyLedgerItem(ref, item);
          onClose();
        }

        return StudyLedgerList(
          ledger: ledger,
          filter: ref.watch(drawerFilterProvider),
          onOpen: openItem,
        );
      }
    } else if (edu && ref.watch(drawerFilterProvider) != DrawerFilter.all) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && ref.read(drawerFilterProvider) != DrawerFilter.all) {
          ref.read(drawerFilterProvider.notifier).set(DrawerFilter.all);
        }
      });
    }
    // Null while loading, or while a selected workspace's members haven't
    // arrived (rather than flash every conversation).
    final scope = ref.watch(drawerScopeProvider);
    if (scope == null) {
      // A computer whose DSH does not run has no conversations to list: that is no failure.
      if (ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh == false))) {
        return _Centered(child: EmptyView(compact: true, title: l10n.computerNoChatsYet));
      }
      final liveConn = ref.watch(readListLiveConnectionProvider);
      if (liveConn == null && !sessions.isLoading) return const _EmptyState();
      if (sessions.hasError) {
        return _Centered(
          child: EmptyView(
            compact: true,
            icon: AppIcons.offline,
            title: l10n.shellChatsLoadFailed,
            actionLabel: l10n.commonRetry,
            onAction: () => ref.read(sessionsProvider.notifier).refresh(),
          ),
        );
      }
      if (liveConn != null && liveConn.hasDsh && !sessions.isLoading && sessions.hasValue) {
        final prefs = ref.watch(workspacePrefsProvider);
        final registry = ref.watch(workspacesProvider);
        final cache = ref.read(readListCacheProvider);
        final registryCurrent = cache.current(registry, identity, liveConn.client);
        final staleWorkspace =
            prefs.loaded &&
            prefs.selected != null &&
            (registry.status == WorkspacesStatus.failed ||
                (registryCurrent && registry.ready && workspace == null));
        if (staleWorkspace) {
          final staleId = prefs.selected;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            if (ref.read(workspacePrefsProvider).selected == staleId) {
              unawaited(ref.read(workspacePrefsProvider.notifier).select(null));
            }
          });
        }
        // Once the live host confirms zero conversations, settle directly to the
        // empty state: there are no rows that could flash across workspace filters.
        if (sessions.value!.isEmpty && cache.current(sessions.value!, identity, liveConn.client)) {
          return const _EmptyState();
        }
      }
      return const _SkeletonList();
    }
    // DS Bot's conversations (its Bots' chats, groups, members' sessions)
    // fold into one row that opens the Bot pages.
    final botReady = ref.watch(dsBotProvider.select((s) => s.ready));
    final showBots = !edu && (scope.bots.isNotEmpty || (workspace == null && botReady));
    if (scope.sessions.isEmpty && !showBots && ref.watch(drawerViewProvider).folders.isEmpty) {
      if (scope.readOnly) return _Centered(child: Text(readListStatusText(scope.status)));
      return workspace == null ? const _EmptyState() : const _WorkspaceEmptyState();
    }
    return DrawerConversationList(
      now: now,
      onNewChat: onClose,
      readOnly: scope.readOnly,
      leading: showBots
          ? DsBotDrawerRow(
              running: scope.bots.any((s) => s.running),
              onTap: () {
                dismissEditableFocus();
                Navigator.of(context).push(BotsPage.route());
                // Close once the page covers us, so "back" lands on the chat.
                Future<void>.delayed(AppMotion.slow, onClose);
              },
            )
          : null,
      onOpen: (id) {
        if (ref.read(readListIdentityProvider) != identity ||
            ref.read(drawerScopeProvider)?.sessions.any((s) => s.sessionId == id) != true) {
          return;
        }
        ref.read(currentSessionProvider.notifier).select(id);
        onClose();
      },
      onLongPress: (s) {
        final current = ref.read(drawerScopeProvider);
        if (ref.read(readListIdentityProvider) == identity &&
            current?.readOnly == false &&
            current!.sessions.any((row) => identical(row, s))) {
          _showActions(context, ref, s);
        }
      },
    );
  }

  Future<void> _showActions(BuildContext context, WidgetRef ref, SessionSummary s) async {
    // Consent belongs to the host/generation present before the action sheet.
    final owner = captureSessionDeletionOwner(ref);
    try {
      await _showOwnedActions(context, ref, s, owner);
    } finally {
      owner?.close();
    }
  }

  Future<void> _showOwnedActions(
    BuildContext context,
    WidgetRef ref,
    SessionSummary s,
    SessionDeletionOwner? deletionOwner,
  ) async {
    final title = sessionTitle(s);
    final workspaces = ref.read(workspacesProvider);
    final organization = ref.read(drawerOrganizationProvider);
    final pinned = organization.isPinned(s.sessionId);
    final inFolder = organization.folderIdFor(s.sessionId) != null;
    final action = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.8),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SheetHeader(title),
                SheetGroup(
                  children: [
                    // Pinning lives in the host's workspace registry.
                    if (workspaces.ready)
                      ListTile(
                        leading: Icon(pinned ? AppIcons.pinActive : AppIcons.pin),
                        title: Text(pinned ? context.l10n.shellUnpin : context.l10n.commonPin),
                        onTap: () => Navigator.pop(sheet, pinned ? 'unpin' : 'pin'),
                      ),
                    ListTile(
                      leading: const Icon(AppIcons.rename),
                      title: Text(context.l10n.commonRename),
                      onTap: () => Navigator.pop(sheet, 'rename'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.moveToFolder),
                      title: Text(inFolder ? context.l10n.shellMoveToOtherFolder : context.l10n.shellMoveToFolder),
                      onTap: () => Navigator.pop(sheet, 'folder'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.share),
                      title: Text(context.l10n.commonShare),
                      onTap: () => Navigator.pop(sheet, 'share'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.multiSelect),
                      title: Text(context.l10n.shellMultiSelect),
                      onTap: () => Navigator.pop(sheet, 'select'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.archive),
                      title: Text(context.l10n.shellArchive),
                      subtitle: Text(context.l10n.shellArchiveStopsTurn),
                      onTap: () => Navigator.pop(sheet, 'archive'),
                    ),
                    SessionDeleteTile(
                      ids: [s.sessionId],
                      owner: deletionOwner,
                      onTap: () {
                        if (deletionOwner?.isCurrent(ref) == true) Navigator.pop(sheet, 'delete');
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (action) {
      case 'pin' || 'unpin':
        try {
          final notifier = ref.read(workspacesProvider.notifier);
          for (final id in organization.pinTargets(s.sessionId)) {
            if (!context.mounted || deletionOwner?.isCurrent(ref) != true) return;
            await (action == 'pin' ? notifier.pinSession(id) : notifier.unpinSession(id));
          }
        } catch (_) {
          messenger?.showSnackBar(
            SnackBar(content: Text(action == 'pin' ? appL10n.shellPinFailed : appL10n.shellUnpinFailed)),
          );
        }
      case 'share':
        await shareConversation(context, s.sessionId);
      case 'folder':
        await moveToFolderFlow(context, ref, [s.sessionId]);
      case 'select':
        ref.read(drawerSelectionProvider.notifier).start(s.sessionId);
      case 'rename':
        final next = await _askTitle(context, s.title?.trim() ?? '');
        if (next == null || next.isEmpty || next == s.title) return;
        try {
          await ref.read(sessionsProvider.notifier).rename(s.sessionId, next);
        } catch (_) {
          messenger?.showSnackBar(SnackBar(content: Text(appL10n.shellRenameFailed)));
        }
      case 'delete':
        if (deletionOwner != null && deletionOwner.isCurrent(ref)) {
          await deleteSessionsFlow(context, ref, [s.sessionId], owner: deletionOwner);
        }
      case 'archive':
        unawaited(
          scheduleArchiveNotice(context, ref, [
            s.sessionId,
          ], s.running ? appL10n.shellChatStoppedArchived(title) : appL10n.shellChatArchived(title)),
        );
    }
  }

  Future<String?> _askTitle(BuildContext context, String initial) {
    return showTextPrompt(
      context,
      title: context.l10n.shellRenameChat,
      initial: initial,
      hint: context.l10n.shellChatTitle,
      maxLength: 80,
    );
  }
}

/// DS Bot's conversations as one row above the list: the glyph on the 20
/// text line, 「DS Bot」, then a breathing dot while a Bot works and the
/// unread count. Opens the Bot pages.
class DsBotDrawerRow extends ConsumerWidget {
  const DsBotDrawerRow({super.key, required this.running, required this.onTap});

  final bool running;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final unread = ref.watch(dsBotInboxProvider.select((i) => i.total));
    final shape = Squircle.border(AppShape.md);
    return Semantics(
      button: true,
      label: [
        'DS Bot',
        if (running) l10n.shellCurrentlyRunning,
        if (unread > 0) l10n.shellUnreadCount(unread),
      ].join(l10n.shellSemanticsSeparator),
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            splashFactory: rowSplash(context),
            customBorder: shape,
            child: SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Icon(AppIcons.bot, size: 20, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'DS Bot',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontSize: 15,
                          height: 1.4,
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (running) ...[const SizedBox(width: 10), const StatusDot(tone: StatusTone.busy, size: 7)],
                    if (unread > 0) ...[const SizedBox(width: 10), UnreadBadge(unread)],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Loading: a few quiet placeholder rows on the same grid as the real ones,
/// breathing slowly (still under reduced motion).
class _SkeletonList extends StatefulWidget {
  const _SkeletonList();

  @override
  State<_SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<_SkeletonList> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath);
  late final Animation<double> _opacity = _breath.drive(
    Tween(begin: 0.55, end: 1.0).chain(CurveTween(curve: AppMotion.std)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _breath
        ..stop()
        ..value = 1;
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final fill = scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.09 : 0.07);
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
    );
    const widths = [0.72, 0.5, 0.64, 0.42, 0.58];
    return Semantics(
      label: l10n.shellLoadingChats,
      child: FadeTransition(
        opacity: _opacity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final row = constraints.maxWidth - 40;
            return ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 19, bottom: 9),
                  child: Align(alignment: Alignment.centerLeft, child: bar(28, 8)),
                ),
                for (final w in widths)
                  SizedBox(
                    height: 44,
                    child: Align(alignment: Alignment.centerLeft, child: bar(row * w, 10)),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Keeps an empty view in the upper third of the list area.
class _Centered extends StatelessWidget {
  const _Centered({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Align(
            alignment: const Alignment(0, -0.4),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: child),
          ),
        ),
      ),
    );
  }
}

/// The selected workspace has no conversations yet.
class _WorkspaceEmptyState extends ConsumerWidget {
  const _WorkspaceEmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return _Centered(
      child: EmptyView(
        compact: true,
        icon: AppIcons.folderOpen,
        title: l10n.shellWorkspaceNoChats,
        message: l10n.shellWorkspaceNewChatsHint,
        actionLabel: l10n.remoteWorkspaceAllChats,
        onAction: () => ref.read(workspacePrefsProvider.notifier).select(null),
      ),
    );
  }
}

/// No sessions: either the engine (or remote host) isn't up yet, or there
/// simply are none.
class _EmptyState extends ConsumerWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final host = ref.watch(activeHostProvider);
    if (!host.isLocal) return _RemoteEmptyState(host: host);
    final status = ref.watch(localRuntimeProvider.select((s) => s.status));
    if (status.rootMaintenanceEnabled) {
      return _Centered(
        child: EmptyView(
          compact: true,
          icon: AppIcons.tool,
          title: l10n.fileSharingBannerTitle,
          message: l10n.fileSharingBannerBody,
          actionLabel: l10n.fileSharingBannerExitAndStart,
          onAction: () => unawaited(FileSharingActions.disableRootMaintenance(context, restart: true)),
        ),
      );
    }
    if (EngineFailureCard.visibleFor(status)) {
      return const SingleChildScrollView(padding: EdgeInsets.fromLTRB(10, 8, 10, 16), child: EngineFailureCard());
    }
    final view = switch (status.phase) {
      RuntimePhase.running => EmptyView(
        compact: true,
        icon: AppIcons.chat,
        title: l10n.shellNoChatsYet,
        message: l10n.shellNewChatsHint,
      ),
      RuntimePhase.starting => EmptyView(
        compact: true,
        icon: AppIcons.loading,
        title: l10n.shellEngineStarting,
        message: l10n.shellChatsAfterStarting,
      ),
      RuntimePhase.installed || RuntimePhase.error => EmptyView(
        compact: true,
        icon: AppIcons.power,
        title: l10n.shellEngineNotRunning,
        message: l10n.shellChatsAfterStarting,
        actionLabel: l10n.shellStartEngine,
        onAction: () => unawaited(EngineControl.ensureStarted(ProviderScope.containerOf(context))),
      ),
      RuntimePhase.notInstalled when status.runtimeMissing => switch (localMissingCopy(
        l10n,
        available: ref.watch(localRuntimeProvider.select((s) => s.available)),
      )) {
        final copy => EmptyView(
          compact: true,
          icon: AppIcons.thisPhone,
          title: copy.title,
          actionLabel: copy.action,
          onAction: () => unawaited(openLocalInstall(context)),
        ),
      },
      _ => EmptyView(
        compact: true,
        icon: AppIcons.power,
        title: l10n.shellEngineNotRunning,
        message: l10n.shellEngineStatusHint,
      ),
    };
    return _Centered(child: view);
  }
}

/// Empty list on a remote host: connecting, failed (with the reason and a
/// retry), or connected with no conversations yet.
class _RemoteEmptyState extends ConsumerWidget {
  const _RemoteEmptyState({required this.host});

  final HostRef host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(hostNameProvider(host)) ?? l10n.commonRemoteHost;
    final status = ref.watch(hostLinkStatusProvider(host)).value ?? HostLinkStatus.idle;
    final liveConnected = ref.watch(
      activeConnectionProvider.select(
        (c) =>
            !c.isLoading &&
            !c.hasError &&
            c.value != null &&
            c.value!.hasDsh &&
            c.value!.kind == host.kind &&
            c.value!.hostId == host.id,
      ),
    );
    void retry() => ref.read(remoteConnectionProvider(host).notifier).retry();
    final effectivePhase =
        status.phase == HostLinkPhase.idle && liveConnected ? HostLinkPhase.connected : status.phase;
    final view = switch (effectivePhase) {
      HostLinkPhase.connected => EmptyView(
        compact: true,
        icon: AppIcons.chat,
        title: l10n.shellNoChatsYet,
        message: l10n.shellNewChatsHint,
      ),
      HostLinkPhase.failed => EmptyView(
        compact: true,
        icon: AppIcons.disconnected,
        title: l10n.shellHostUnreachable(name),
        message: status.error?.message ?? l10n.commonConnectionFailed,
        actionLabel: status.error?.retryable ?? true ? l10n.commonRetry : null,
        onAction: retry,
      ),
      HostLinkPhase.reconnecting => EmptyView(
        compact: true,
        icon: AppIcons.reconnecting,
        title: l10n.shellHostReconnecting(name),
        message: status.error?.message,
        actionLabel: l10n.shellRetryNow,
        onAction: retry,
      ),
      _ => EmptyView(
        compact: true,
        icon: AppIcons.reconnecting,
        title: l10n.shellHostConnecting(name),
        message: status.step == null ? l10n.shellHostChatsAfterConnecting : '${status.step!.label}…',
      ),
    };
    return _Centered(child: view);
  }
}

/// The drawer's footer: the host icon opens its details; the name and dropdown
/// switch hosts. 全部功能 and 设置 follow as two equal round buttons.
class IdentityBar extends ConsumerWidget {
  const IdentityBar({
    super.key,
    required this.onHost,
    required this.onFeatures,
    required this.onSettings,
    this.onSettingsHold,
    this.onLocalDetails,
  });

  final VoidCallback onHost;

  /// Local hosts have engine details, not a remote network path.
  final VoidCallback? onLocalDetails;

  /// 全部功能: what there is to do now. (网页版 is in 全部功能, in 设置 ›
  /// 界面 and in 模式.)
  final VoidCallback onFeatures;
  final VoidCallback onSettings;

  /// ⚙ held down: straight to settings search.
  final VoidCallback? onSettingsHold;

  /// The round keys, and the host pill's height beside them.
  static const keySize = 44.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? (host.isLocal ? l10n.commonThisPhone : l10n.commonRemoteHost);
    final view = watchHostStatus(ref, host, showRelayPath: true);
    final statusLabel = view.label;
    final edu = ref.watch(eduEditionProvider);
    final tint = hostKindTint(host.kind);
    if (edu) {
      final showStatus = view.tone != StatusTone.ok;
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 13),
        child: Row(
          children: [
            if (showStatus) ...[
              const SizedBox(width: 10),
              StatusDot(tone: view.tone, size: 7),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                ),
              ),
              const SizedBox(width: 8),
            ] else
              const Spacer(),
            _RoundButton(
              icon: AppIcons.settings,
              tooltip: l10n.commonSettings,
              onTap: onSettings,
              onLongPress: onSettingsHold,
            ),
          ],
        ),
      );
    }
    return Padding(
      // Same 10 / 20 grid as the rows above: the highlight's edge at 10, the
      // avatar on the 20 text line, the last button's edge at 10. The host
      // pill is as tall as the round keys beside it (44; taller only for
      // large text).
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 13),
      child: Row(
        children: [
          Expanded(
            child: Row(
              key: const ValueKey('identity-host-controls'),
              children: [
                const SizedBox(width: 6),
                IconButton(
                  key: const ValueKey('identity-host-details'),
                  tooltip: host.isLocal ? l10n.phoneEngineTitle : l10n.remoteNetworkDetails,
                  onPressed: host.isLocal ? onLocalDetails : () => showRemoteNetworkDetails(context, host),
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints.tightFor(width: keySize, height: keySize),
                  style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  icon: DecoratedBox(
                    decoration: ShapeDecoration(color: colors.identity[tint], shape: const CircleBorder()),
                    child: SizedBox.square(
                      dimension: 36,
                      child: Icon(hostKindIcon(host.kind), size: 19, color: colors.onIdentity[tint]),
                    ),
                  ),
                ),
                Expanded(
                  child: Semantics(
                    button: true,
                    label: l10n.shellCurrentHostLabel(name, statusLabel),
                    onTap: onHost,
                    excludeSemantics: true,
                    child: InkWell(
                      key: const ValueKey('identity-host-switcher'),
                      onTap: onHost,
                      customBorder: Squircle.border(AppShape.md),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: IdentityBar.keySize),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            children: [
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        StatusDot(tone: view.tone, size: 6),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: AnimatedSwitcher(
                                            duration: AppMotion.of(context, AppMotion.quick),
                                            layoutBuilder: (current, previous) => Stack(
                                              alignment: Alignment.centerLeft,
                                              children: [...previous, ?current],
                                            ),
                                            child: Text(
                                              statusLabel,
                                              key: ValueKey(statusLabel),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppType.tabular(
                                                theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(AppIcons.dropdown, size: 18, color: colors.textTertiary),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _RoundButton(icon: AppIcons.allFeatures, tooltip: l10n.hubSettingsAllFeatures, onTap: onFeatures),
          const SizedBox(width: 8),
          _RoundButton(
            icon: AppIcons.settings,
            tooltip: l10n.commonSettings,
            onTap: onSettings,
            onLongPress: onSettingsHold,
          ),
        ],
      ),
    );
  }
}

/// 44dp pill-glass circle (no blur: the drawer is already glass).
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap, this.onLongPress});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final hold = onLongPress;
    Widget button = SizedBox.square(
      dimension: IdentityBar.keySize,
      child: GlassSurface(
        tier: GlassTier.pill,
        circle: true,
        onTap: onTap,
        child: Center(child: Icon(icon, size: 22, color: Theme.of(context).colorScheme.onSurface)),
      ),
    );
    if (hold != null) {
      button = GestureDetector(
        onLongPress: () {
          Feel.press();
          hold();
        },
        child: button,
      );
    }
    return Tooltip(
      message: tooltip,
      // Holding it does something of its own.
      triggerMode: hold == null ? null : TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        label: tooltip,
        onTap: onTap,
        onLongPress: hold,
        excludeSemantics: true,
        child: button,
      ),
    );
  }
}

// ── DSH-EDU 「我的书桌 · 科目书架」 drawer integration ─────────────────────────

class _EduSubjectBucket {
  _EduSubjectBucket({
    required this.id,
    required this.name,
    this.daysUntilExam,
    this.canRename = false,
    List<EduDrawerMaterialItem>? materials,
    List<EduDrawerBoardItem>? boards,
    List<StudyLedgerItem>? ledgerItems,
  }) : materials = materials ?? <EduDrawerMaterialItem>[],
       boards = boards ?? <EduDrawerBoardItem>[],
       ledgerItems = ledgerItems ?? <StudyLedgerItem>[];

  final String id;
  final String name;
  int? daysUntilExam;
  bool canRename;
  final List<EduDrawerMaterialItem> materials;
  final List<EduDrawerBoardItem> boards;
  final List<StudyLedgerItem> ledgerItems;
  final Set<String> seenBoardIds = <String>{};
}

@visibleForTesting
({List<EduDrawerSubjectGroup> active, List<EduDrawerArchivedSubject> archived}) buildEduBookshelfSectionsForTest({
  required EduBookshelfState bookshelf,
  required StudyLedger ledger,
  required List<EduBoardSnapshot> archivedBoards,
  required DateTime now,
}) => _buildEduBookshelfSections(
  bookshelf: bookshelf,
  ledger: ledger,
  archivedBoards: archivedBoards,
  now: now,
);

({List<EduDrawerSubjectGroup> active, List<EduDrawerArchivedSubject> archived}) _buildEduBookshelfSections({
  required EduBookshelfState bookshelf,
  required StudyLedger ledger,
  required List<EduBoardSnapshot> archivedBoards,
  required DateTime now,
}) {
  final archivedNormNames = <String>{
    for (final book in bookshelf.archivedBooks) ...[
      book.normalizedName,
      if (book.ledgerSubject != null) normalizeEduSubjectName(book.effectiveLedgerSubject),
    ],
  };
  final archivedBoardIds = <String>{
    for (final book in bookshelf.archivedBooks) ...book.boardIds,
  };

  final bucketsByNormName = <String, _EduSubjectBucket>{};
  final bucketsByBookId = <String, _EduSubjectBucket>{};
  final boardIdToBookId = <String, String>{};
  final ordered = <_EduSubjectBucket>[];

  _EduSubjectBucket ensureBucket({
    required String id,
    required String name,
    int? daysUntilExam,
    bool canRename = false,
  }) {
    final norm = normalizeEduSubjectName(name);
    final existing = bucketsByNormName[norm];
    if (existing != null) {
      existing.daysUntilExam ??= daysUntilExam;
      existing.canRename = existing.canRename || canRename;
      return existing;
    }
    final bucket = _EduSubjectBucket(
      id: id,
      name: name,
      daysUntilExam: daysUntilExam,
      canRename: canRename,
    );
    bucketsByNormName[norm] = bucket;
    ordered.add(bucket);
    return bucket;
  }

  for (final book in bookshelf.activeBooks) {
    final bucket = ensureBucket(
      id: book.id,
      name: book.name,
      daysUntilExam: book.daysUntilExam(now),
      canRename: true,
    );
    bucketsByBookId[book.id] = bucket;
    if (book.ledgerSubject != null) {
      final ledgerNorm = normalizeEduSubjectName(book.effectiveLedgerSubject);
      if (ledgerNorm.isNotEmpty) {
        bucketsByNormName.putIfAbsent(ledgerNorm, () => bucket);
      }
    }
    for (final material in book.materials) {
      bucket.materials.add(
        EduDrawerMaterialItem(
          id: material.id,
          subjectId: book.id,
          fileName: material.fileName,
          pageCount: material.pageCount,
          questionCount: material.questionCount,
        ),
      );
    }
    for (final boardId in book.boardIds) {
      boardIdToBookId.putIfAbsent(boardId, () => book.id);
    }
  }

  // Archived bookshelf subjects MUST NOT be resurrected into the active list
  // by historical StudyLedger entries carrying the same subject name.
  for (final subject in ledger.subjects) {
    final norm = normalizeEduSubjectName(subject.name);
    if (norm.isEmpty || archivedNormNames.contains(norm)) continue;
    final bucket = ensureBucket(id: 'ledger-${subject.name}', name: subject.name);
    bucket.ledgerItems.addAll(subject.items);
  }

  for (final snap in archivedBoards) {
    if (archivedBoardIds.contains(snap.shelfKey)) continue;
    final linkedBookId = boardIdToBookId[snap.shelfKey];
    final rawSubject = snap.subject?.trim();
    final hasExplicitSubject = rawSubject != null && rawSubject.isNotEmpty;
    final effectiveSubject = hasExplicitSubject ? rawSubject : '白板笔记';
    final effectiveNorm = normalizeEduSubjectName(effectiveSubject);
    if (linkedBookId == null && archivedNormNames.contains(effectiveNorm)) {
      continue;
    }
    final boardItem = EduDrawerBoardItem(
      id: snap.id,
      sessionId: snap.sessionId,
      title: snap.title,
      stepCount: snap.stepCount,
      inkCount: snap.inkStrokeCount,
      revealedCount: snap.revealedCount,
      summary: snap.summary,
      labLabels: snap.labLabels,
      sourceFileName: snap.sourceFileName,
      updatedAtLabel: formatEduRecordTimeLabel(snap.updatedAtDateTime, now),
    );
    _EduSubjectBucket? target;
    if (linkedBookId != null) {
      target = bucketsByBookId[linkedBookId];
    }
    target ??=
        bucketsByNormName[effectiveNorm] ??
        ensureBucket(
          id: hasExplicitSubject ? 'board-subj-$effectiveNorm' : 'board-subj-unfiled',
          name: effectiveSubject,
        );
    if (target.seenBoardIds.add(snap.shelfKey)) {
      target.boards.add(boardItem);
    }
  }

  final active = [
    for (final b in ordered)
      EduDrawerSubjectGroup(
        id: b.id,
        name: b.name,
        daysUntilExam: b.daysUntilExam,
        dueRetestCount: b.ledgerItems.where((item) => item.isDueForRetest(now)).length,
        materials: List.unmodifiable(b.materials),
        boards: List.unmodifiable(b.boards),
        ledgerItems: List.unmodifiable(b.ledgerItems),
        canRename: b.canRename,
      ),
  ];

  final archived = [
    for (final book in bookshelf.archivedBooks)
      EduDrawerArchivedSubject(
        id: book.id,
        name: book.name,
        materialCount: book.totalMaterials,
        boardCount: book.boardIds.length,
      ),
  ];

  return (active: active, archived: archived);
}

/// Shared DSH-EDU 「我的书桌 · 科目书架」 drawer/sidebar host connecting
/// [eduBookshelfProvider], [studyLedgerProvider], [eduBoardSnapshotsProvider],
/// [EduMaterialIntakePipeline], [EduSourceViewerSheet], and [EduBoardPage].
class EduBookshelfDrawerHost extends ConsumerStatefulWidget {
  const EduBookshelfDrawerHost({
    super.key,
    required this.onClose,
    this.now,
    this.showStudioHeader = true,
    this.showChatsSearchBar = true,
    this.onGoDesk,
  });

  final VoidCallback onClose;
  final DateTime? now;
  final bool showStudioHeader;
  final bool showChatsSearchBar;
  final VoidCallback? onGoDesk;

  @override
  ConsumerState<EduBookshelfDrawerHost> createState() => _EduBookshelfDrawerHostState();
}

class _EduBookshelfDrawerHostState extends ConsumerState<EduBookshelfDrawerHost> {
  EduDrawerTab? _selectedTab;
  String? _focusedSubjectId;
  int _focusedSubjectSeq = 0;
  int _selectSubjectSeq = 0;
  bool _batchImporting = false;
  bool _retesting = false;

  @override
  void initState() {
    super.initState();
    final initialFocus = ref.read(eduBookshelfFocusSubjectProvider);
    if (initialFocus != null && !initialFocus.consumed) {
      _focusedSubjectId = initialFocus.subjectId;
      _focusedSubjectSeq = initialFocus.seq;
      _selectedTab = EduDrawerTab.bookshelf;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(eduBookshelfFocusSubjectProvider.notifier).markConsumed(initialFocus.seq);
      });
    }
    ref.listenManual(eduBookshelfFocusSubjectProvider, (_, next) {
      if (next == null) {
        if (_focusedSubjectId != null || _focusedSubjectSeq != 0) {
          setState(() {
            _focusedSubjectId = null;
            _focusedSubjectSeq = 0;
          });
        }
        return;
      }
      if (next.consumed || next.seq == _focusedSubjectSeq) return;
      setState(() {
        _focusedSubjectId = next.subjectId;
        _focusedSubjectSeq = next.seq;
        _selectedTab = EduDrawerTab.bookshelf;
      });
      ref.read(eduBookshelfFocusSubjectProvider.notifier).markConsumed(next.seq);
    });
    // Clear any already-consumed one-shot focus request once activeSubjectId
    // advances externally (import, new subject, archive fallback).
    ref.listenManual(eduBookshelfProvider.select((s) => s.activeSubjectId), (previous, next) {
      if (previous == next) return;
      if (ref.read(eduBookshelfFocusSubjectProvider)?.consumed == true) {
        ref.read(eduBookshelfFocusSubjectProvider.notifier).clear();
      }
    });
  }

  Future<EduIntakePreview> _analyzeIntakePreview(String name, Uint8List? bytes, String? text) async =>
      previewEduIntakeMaterial(name, bytes, text);

  Future<void> _importMaterial() => _openMaterialIntake(intent: EduIntakeIntent.importMaterial);

  Future<void> _addSubject() => _openMaterialIntake(intent: EduIntakeIntent.createSubject);

  bool _canSelectDeskSubject() {
    if (ref.read(currentSessionProvider) != null || ref.read(activeAgentBackendProvider) != null) return false;
    return isDesktop
        ? !ref.read(desktopLayoutProvider).folded
        : AdaptiveChrome.layoutOf(context)?.left == LeftPane.sidebar;
  }

  Future<void> _selectDeskSubject(String id) async {
    if (!_canSelectDeskSubject()) return;
    final shelf = ref.read(eduBookshelfProvider);
    if (shelf.bookById(id) == null) return;
    final seq = ++_selectSubjectSeq;
    try {
      await ref.read(eduBookshelfProvider.notifier).setActiveSubject(id);
    } catch (_) {
      if (mounted && _selectSubjectSeq == seq && _canSelectDeskSubject() && identical(shelf, ref.read(eduBookshelfProvider))) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('科目切换失败，请重试')));
      }
    }
  }

  Future<void> _openMaterialIntake({required EduIntakeIntent intent}) =>
      ref.read(eduMaterialIntakeGuardProvider).run(() => _runMaterialIntake(intent));

  Future<void> _runMaterialIntake(EduIntakeIntent intent) async {
    final origin = ComposeOrigin.capture(ref);
    bool current() => mounted && origin.isCurrent(ref);
    final picker = ref.read(attachmentPickerProvider);
    try {
      await ref.read(eduBookshelfProvider.notifier).ready;
    } on EduBookshelfReadException {
      if (mounted && current()) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('书架暂时无法读取，请稍后重试')),
        );
      }
      return;
    }
    if (!mounted || !current() || !isForegroundRoute(context)) return;
    final bookshelfState = ref.read(eduBookshelfProvider);
    final ledger = ref.read(studyLedgerProvider).value ?? StudyLedger.empty;
    final subjects = bookshelfState.selectableSubjectNames(ledger.subjects.map((s) => s.name));

    final result = await showEduMaterialIntakeSheet(
      context,
      intent: intent,
      existingSubjects: subjects,
      onAnalyzePreview: _analyzeIntakePreview,
      onPickFile: () => pickEduIntakeFile(picker),
      onPickPhoto: () => pickEduIntakePhoto(context, picker),
    );
    if (result == null || !current()) return;

    if (!result.hasMaterial || result.mode == EduIntakeMode.createSubjectOnly) {
      final bookshelf = ref.read(eduBookshelfProvider.notifier);
      final book = await bookshelf.ensureSubject(result.subject.trim());
      if (!current()) return;
      await bookshelf.setActiveSubject(book.id);
      if (current()) setState(() => _selectedTab = EduDrawerTab.bookshelf);
      return;
    }

    final analyzed = EduMaterialIntakePipeline.analyze(
      fileName: result.sourceName,
      bytes: result.imageBytes,
      rawText: result.rawText,
    );
    EduMaterialRecord? savedMaterial;
    try {
      savedMaterial = await EduMaterialIntakePipeline.persistToBookshelf(
        bookshelf: ref.read(eduBookshelfProvider.notifier),
        subjectName: result.subject,
        analyzed: analyzed,
      );
      if (!current()) return;
      final book = ref.read(eduBookshelfProvider).bookByNameOrLedgerSubject(result.subject);
      if (book != null) {
        await ref.read(eduBookshelfProvider.notifier).setActiveSubject(book.id);
      }
    } on Object {
      // Best-effort offline persistence when filesystem is unavailable.
    }
    if (!current()) return;

    final target = origin.afterSelectingNewChat;
    final request = buildEduIntakeRequest(
      result,
      analyzed,
      origin: target,
      subject: ref.read(eduBookshelfProvider).ledgerSubjectForName(result.subject),
      savedMaterial: savedMaterial,
    );
    if (request == null) return;
    setState(() => _selectedTab = EduDrawerTab.bookshelf);
    ref.read(currentSessionProvider.notifier).select(null);
    if (!mounted || !target.isCurrent(ref)) return;
    ref.read(composeInboxProvider.notifier).push(request);
    if (mounted && target.isCurrent(ref)) widget.onClose();
  }

  void _openBoardDoc(EduBoardDoc doc, {EduBoardSnapshot? snapshot}) {
    dismissEditableFocus();
    final shellWindow = AdaptiveChrome.layoutOf(context)?.window ?? MediaQuery.sizeOf(context);
    final splitCapable = WindowClass.ofSize(shellWindow) == WindowClass.expanded;
    final activeSessionId = ref.read(currentSessionProvider);
    if (splitCapable) {
      ref.read(eduBoardSplitOpenProvider.notifier).openWith(
        doc: doc,
        archivedSnapshot: snapshot,
        sessionId: activeSessionId,
      );
      widget.onClose();
      return;
    }

    final container = ProviderScope.containerOf(context, listen: false);
    final archive = ref.read(eduBoardArchiveProvider);
    final effectiveSessionId = snapshot == null ? activeSessionId : snapshot.sessionId;
    var pinnedSessionId = effectiveSessionId;

    CallConversation callFactory() => ChatCallConversation(container, () async {
      try {
        if (container.read(eduBoardArchiveProvider) != archive) return null;
        final existing = pinnedSessionId ?? container.read(currentSessionProvider);
        if (existing != null && existing.isNotEmpty) {
          pinnedSessionId = existing;
          return existing;
        }
        final created = await container.read(sessionsProvider.notifier).create();
        pinnedSessionId = created;
        container.read(currentSessionProvider.notifier).select(created);
        return created;
      } on Object {
        return null;
      }
    });

    widget.onClose();
    unawaited(
      Navigator.of(context)
          .push(
            EduBoardPage.route(
              doc: doc,
              rawBoardJson: snapshot?.rawBoardJson,
              archive: archive,
              onQuote: (passage) {
                container.read(composerInsertProvider.notifier).request(
                  ComposerInsert(token: passage, sessionId: container.read(currentSessionProvider)),
                );
              },
              study: EduBoardStudy(container, effectiveSessionId),
              onSubmitInkVision: (snapshot, prompt) {
                if (container.read(eduBoardArchiveProvider) != archive) return;
                if (container.read(currentSessionProvider) != activeSessionId) return;
                container.read(composerInsertProvider.notifier).request(
                  ComposerInsert(
                    token: prompt,
                    sessionId: activeSessionId,
                    attachment: snapshot,
                  ),
                );
              },
              callConversationFactory: callFactory,
            ),
          )
          .whenComplete(() {
            try {
              bumpEduBoardArchive(container);
            } on Object {
              // Container may already be disposed during teardown.
            }
          }),
    );
  }

  Future<void> _openArchivedBoard(EduDrawerBoardItem item) async {
    final archive = ref.read(eduBoardArchiveProvider);
    final session = ref.read(currentSessionProvider);
    EduBoardSnapshot? snap;
    try {
      snap = await archive.loadSnapshot(item.id, sessionId: item.sessionId);
    } catch (_) {
      snap = null;
    }
    if (!mounted || archive != ref.read(eduBoardArchiveProvider) || session != ref.read(currentSessionProvider)) return;
    final doc = snap?.parseBoardDoc();
    if (doc == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('未能读取该白板快照，请在原对话中重新打开')),
      );
      return;
    }
    _openBoardDoc(doc, snapshot: snap);
  }

  Future<void> _openMaterial(EduDrawerMaterialItem item) async {
    final bookId = item.subjectId;
    if (bookId == null) return;
    final owningBook = ref.read(eduBookshelfProvider).bookById(bookId);
    if (owningBook == null || owningBook.archived) return;
    final record = owningBook.materials.where((material) => material.id == item.id).firstOrNull;
    if (record == null || !mounted) return;

    final container = ProviderScope.containerOf(context, listen: false);
    final fileName = record.fileName;
    final materialId = record.id;
    await showEduMaterialSourceViewer(
      context,
      ref,
      owningBook,
      record,
      onDeleteMaterial: ({required onError, required onDeleted}) async {
        if (!mounted) return;
        await deleteEduMaterialsWithUndo(
          context,
          bookshelf: container.read(eduBookshelfProvider.notifier),
          materialIdsBySubject: {bookId: {materialId}},
          fileNames: [fileName],
          onError: onError,
          onDeleted: onDeleted,
        );
      },
      onSendToBoard: (s) {
        final trimmed = s.pageText.trim();
        final excerpt = trimmed.length > 700 ? '${trimmed.substring(0, 700)}…' : trimmed;
        final prompt = excerpt.isEmpty
            ? '请把「${s.fileName} · ${s.pageLabel}」送上互动白板（```dsh-board）分步细讲。'
            : '请把「${s.fileName} · ${s.pageLabel}」送上互动白板（```dsh-board）分步细讲，并保留原页溯源标签：\n$excerpt';
        container.read(currentSessionProvider.notifier).select(null);
        container.read(composerInsertProvider.notifier).request(
          ComposerInsert(token: prompt, sessionId: null),
        );
        if (mounted) widget.onClose();
      },
    );
  }

  Future<bool> _renameSubject(EduDrawerSubjectGroup subject) async {
    final bookshelfState = ref.read(eduBookshelfProvider);
    final book = bookshelfState.bookById(subject.id);
    if (book == null || !mounted) return false;
    final colliding = {
      for (final other in bookshelfState.books)
        if (other.id != book.id) other.normalizedName,
    };
    final nextName = await showRenameEduSubjectDialog(
      context,
      currentName: book.name,
      collidingNormalizedNames: colliding,
    );
    if (nextName == null || nextName == book.name || !mounted) return false;

    final scaffold = Scaffold.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final renamed = await ref.read(eduBookshelfProvider.notifier).renameSubject(book.id, nextName);
      if (renamed && scaffold?.mounted == true && messenger != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            key: const ValueKey('edu-subject-rename-success'),
            content: Text('已将科目重命名为「$nextName」'),
          ),
        );
      }
      return renamed;
    } on Object catch (error) {
      if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            key: const ValueKey('edu-subject-rename-error'),
            content: Text(
              error is EduBookshelfReadException ? '重命名失败：书架暂时无法读取，请稍后重试' : '重命名失败：未能保存到本地书架',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<bool> _archiveSubject(EduDrawerSubjectGroup subject) async {
    final scaffold = Scaffold.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final notifier = ref.read(eduBookshelfProvider.notifier);
    final existingBook = ref.read(eduBookshelfProvider).bookById(subject.id);
    try {
      final archived = existingBook != null
          ? await notifier.archiveSubject(existingBook.id, true)
          : await notifier.archiveSubjectByName(subject.name, true);
      if (archived) {
        Feel.tick();
        if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
          messenger
            ..clearSnackBars()
            ..removeCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              key: const ValueKey('edu-subject-archive-success'),
              content: Text('已归档「${subject.name}」，可在底部「已归档科目」恢复'),
            ),
          );
        }
      }
      return archived;
    } on Object catch (error) {
      if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            key: const ValueKey('edu-subject-archive-error'),
            content: Text(
              error is EduBookshelfReadException ? '归档失败：书架暂时无法读取，请稍后重试' : '归档失败：未能保存到本地书架',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<bool> _unarchiveSubject(EduDrawerArchivedSubject subject) async {
    final scaffold = Scaffold.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final restored = await ref.read(eduBookshelfProvider.notifier).archiveSubject(subject.id, false);
      if (restored) {
        Feel.tick();
        if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
          messenger
            ..clearSnackBars()
            ..removeCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              key: const ValueKey('edu-subject-unarchive-success'),
              content: Text('已恢复「${subject.name}」到书架'),
            ),
          );
        }
      }
      return restored;
    } on Object catch (error) {
      if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            key: const ValueKey('edu-subject-unarchive-error'),
            content: Text(
              error is EduBookshelfReadException ? '取消归档失败：书架暂时无法读取，请稍后重试' : '取消归档失败：未能保存到本地书架',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<void> _batchImportFromTopBar() async {
    if (_batchImporting) return;
    try {
      await ref.read(eduBookshelfProvider.notifier).ready;
    } on EduBookshelfReadException {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            key: ValueKey('edu-batch-import-error'),
            content: Text('书架暂时无法读取，请稍后重试'),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    final bookshelfState = ref.read(eduBookshelfProvider);
    final ledger = ref.read(studyLedgerProvider).value ?? StudyLedger.empty;
    final activeSubjects = bookshelfState.selectableSubjectNames(ledger.subjects.map((s) => s.name));
    final activeBook = bookshelfState.activeSubject;
    final initial = (activeBook != null && !activeBook.archived) ? activeBook.name : activeSubjects.firstOrNull;
    final chosen = await showBatchImportSubjectPickerDialog(
      context,
      activeSubjects: activeSubjects,
      initialSubject: initial,
    );
    if (chosen == null || !mounted) return;
    await _batchImportToSubjectName(chosen);
  }

  Future<void> _batchImportToSubjectName(String subjectName) async {
    if (_batchImporting) return;
    _batchImporting = true;
    final scaffold = Scaffold.maybeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final notifier = ref.read(eduBookshelfProvider.notifier);
    final runner = ref.read(eduBatchImportRunnerProvider);
    try {
      await notifier.ready;
      if (!mounted) return;
      final report = await runner(
        (sources) => EduBookshelfBatchImporter.importSources(
          bookshelf: notifier,
          subjectName: subjectName,
          sources: sources,
        ),
      );
      if (report == null) return;

      var activeSubjectWriteFailed = false;
      if (report.hasSuccess && mounted) {
        final book = ref.read(eduBookshelfProvider).bookByNameOrLedgerSubject(report.subjectName);
        if (book != null) {
          if (book.archived) {
            try {
              await notifier.archiveSubject(book.id, false);
            } on Object {
              // Non-fatal if unarchive write fails after import.
            }
          }
          try {
            await notifier.setActiveSubject(book.id);
          } on Object {
            // Non-fatal: imported materials are already persisted on disk.
            activeSubjectWriteFailed = true;
          }
        }
        if (mounted) setState(() => _selectedTab = EduDrawerTab.bookshelf);
      }

      if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            key: const ValueKey('edu-batch-import-summary'),
            content: Text(
              activeSubjectWriteFailed
                  ? '${report.formatSummary()}（当前科目切换未保存）'
                  : report.formatSummary(),
            ),
            duration: const Duration(seconds: 5),
            persist: false,
            action: report.failed.length > 1
                ? SnackBarAction(
                    label: '详情',
                    onPressed: () {
                      if (mounted) unawaited(_showBatchImportReportDialog(report));
                    },
                  )
                : null,
          ),
        );
      }
    } on EduBookshelfReadException {
      if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
        messenger.showSnackBar(
          const SnackBar(
            key: ValueKey('edu-batch-import-error'),
            content: Text('书架暂时无法读取，请稍后重试'),
          ),
        );
      }
    } on Object {
      if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
        messenger.showSnackBar(
          const SnackBar(
            key: ValueKey('edu-batch-import-error'),
            content: Text('批量导入失败：无法读取所选文件'),
          ),
        );
      }
    } finally {
      _batchImporting = false;
    }
  }

  Future<void> _showBatchImportReportDialog(EduBatchImportReport report) => showAppDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      key: const ValueKey('edu-batch-import-report-dialog'),
      title: Text('批量导入结果 · ${report.subjectName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (report.succeeded.isNotEmpty) ...[
              Text('已导入 ${report.succeeded.length} 份：', style: Theme.of(dialog).textTheme.labelMedium),
              const SizedBox(height: 4),
              for (final item in report.succeeded) Text('· ${item.fileName}'),
            ],
            if (report.failed.isNotEmpty) ...[
              if (report.succeeded.isNotEmpty) const SizedBox(height: 10),
              Text('失败 ${report.failed.length} 份：', style: Theme.of(dialog).textTheme.labelMedium),
              const SizedBox(height: 4),
              for (final item in report.failed) Text('· ${item.fileName}：${item.reason}'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('知道了')),
      ],
    ),
  );

  Future<bool> _deleteMaterial(String subjectId, EduDrawerMaterialItem item) => deleteEduMaterialsWithUndo(
    context,
    bookshelf: ref.read(eduBookshelfProvider.notifier),
    materialIdsBySubject: {subjectId: {item.id}},
    fileNames: [item.fileName],
  );

  Future<bool> _deleteMaterials(Map<String, List<EduDrawerMaterialItem>> bySubject) => deleteEduMaterialsWithUndo(
    context,
    bookshelf: ref.read(eduBookshelfProvider.notifier),
    materialIdsBySubject: {
      for (final entry in bySubject.entries) entry.key: {for (final m in entry.value) m.id},
    },
    fileNames: [
      for (final list in bySubject.values)
        for (final m in list) m.fileName,
    ],
  );

  Future<void> _startRetest(EduDrawerSubjectGroup subject, DateTime effectiveNow) async {
    final dueItems = [
      for (final item in subject.ledgerItems)
        if (item.isDueForRetest(effectiveNow)) item,
    ];
    await showNativeLedgerRetest(
      context,
      ref,
      dueItems.isEmpty ? subject.ledgerItems : dueItems,
      now: effectiveNow,
    );
  }

  void _draftRetest(String prompt) {
    final target = ComposeOrigin.capture(ref).afterSelectingNewChat;
    bool current() => mounted && target.isCurrent(ref);
    ref.read(currentSessionProvider.notifier).select(null);
    if (!current()) return;
    ref.read(composeInboxProvider.notifier).push(ComposeRequest(text: prompt, origin: target));
    if (current()) widget.onClose();
  }

  Future<void> _startPendingMicroRetest(
    EduBookshelfState bookshelf,
    StudyLedger ledger,
    List<StudyLedgerItem> targets,
    DateTime effectiveNow,
  ) async {
    if (_retesting) return;
    final origin = ComposeOrigin.capture(ref);
    var closed = false;
    ModalRoute<Object?>? sheetRoute;
    bool ownerCurrent() =>
        mounted && origin.isCurrent(ref) && identical(bookshelf, ref.read(eduBookshelfProvider));
    bool sheetActive() => ownerCurrent() && !closed && (sheetRoute?.isCurrent ?? true);

    final cards = eduPendingRetestCards(bookshelf: bookshelf, ledger: ledger, targets: targets);
    final queue = EduMicroRetestQueue.buildQueue([for (final entry in cards.values) entry.card], now: effectiveNow);
    if (queue.isEmpty) {
      _draftRetest(eduRetestVariantDraft(ledger, targets.first));
      return;
    }

    final writer = ref.read(studyLedgerWriterProvider);
    final navigator = Navigator.of(context, rootNavigator: MediaQuery.sizeOf(context).width >= 720);
    String? followup;
    _retesting = true;
    try {
      await showEduMicroRetestSheet(
        context,
        items: queue,
        autoBuildQueue: false,
        now: effectiveNow,
        verifyAnswer: (item, answer) => verifyPendingRetestAnswer(cards[item.id]!.question, answer),
        // The modal lives on its own route. Retire it with its owner even
        // when the drawer itself has already rebuilt for the next session.
        wrap: (sheet) => Consumer(
          builder: (context, owner, _) {
            sheetRoute = ModalRoute.of(context);
            owner.watch(activeHostProvider);
            owner.watch(eduHostScopeProvider);
            owner.watch(currentSessionProvider);
            owner.watch(currentSessionRevisionProvider);
            owner.watch(eduBookshelfProvider);
            if (ownerCurrent()) return sheet;
            return Material(
              child: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('复测来源已变更，点击关闭'),
                ),
              ),
            );
          },
        ),
        onRecord: (item, answer, passed) async {
          const stale = '主机、会话或题目已变更，请重新打开复测。';
          if (!sheetActive()) return stale;
          final entry = cards[item.id]!;
          final result = await writer.recordPendingRetest(
            original: entry.original,
            passed: passed,
            samePromptKeys: entry.samePromptKeys,
            isCurrent: sheetActive,
            now: widget.now ?? ref.read(drawerClockProvider)(),
          );
          if (!sheetActive()) return stale;
          if (result.blocked != null) {
            bumpStudyLedger(ref);
            return stale;
          }
          return result.ok ? null : '复测记录未保存，请重试。';
        },
        onSendWeaknessToTutor: (prompt) {
          if (!sheetActive() || followup != null || !navigator.mounted) return;
          followup = prompt;
          navigator.maybePop();
        },
      );
      if (ownerCurrent() && followup != null) _draftRetest(followup!);
    } finally {
      closed = true;
      _retesting = false;
    }
  }

  Future<void> _openLedgerItemNative(StudyLedgerItem item) => openEduLedgerItemNative(
    context,
    ref,
    item,
    now: widget.now,
    onSelectedSession: widget.onClose,
    onOpenMaterial: (book, material) => _openMaterial(
      EduDrawerMaterialItem(
        id: material.id,
        fileName: material.fileName,
        pageCount: material.pages.length,
        questionCount: material.questionCount,
        subjectId: book.id,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final effectiveNow = widget.now ?? ref.watch(drawerClockProvider)();
    final bookshelf = ref.watch(eduBookshelfProvider);
    final ledger = ref.watch(studyLedgerProvider).value ?? StudyLedger.empty;
    final archivedBoards = ref.watch(eduBoardSnapshotsProvider).asData?.value ?? const <EduBoardSnapshot>[];
    final scope = ref.watch(drawerScopeProvider);
    final hasExistingChats = scope != null && scope.sessions.isNotEmpty;

    final sections = _buildEduBookshelfSections(
      bookshelf: bookshelf,
      ledger: ledger,
      archivedBoards: archivedBoards,
      now: effectiveNow,
    );
    final subjects = sections.active;
    final retestTargets = eduRetestTargets(subjects.expand((s) => s.ledgerItems), effectiveNow);
    final archivedSubjects = sections.archived;

    final effectiveTab =
        _selectedTab ??
        (subjects.isEmpty && archivedSubjects.isEmpty && hasExistingChats
            ? EduDrawerTab.chats
            : EduDrawerTab.bookshelf);
    final activeSubjectInList =
        bookshelf.activeSubjectId != null && subjects.any((s) => s.id == bookshelf.activeSubjectId);
    final initialExpanded = <String>{
      if (activeSubjectInList)
        bookshelf.activeSubjectId!
      else if (subjects.isNotEmpty)
        subjects.first.id,
    };

    // In the 「对话」 tab, whenever any study subjects/ledger records exist (or
    // on desktop sidebar), hide the legacy EDU pending DrawerFilterBar and pass
    // showStudyLedger: false so real past chat conversations always display.
    final showLegacyEmptyLedgerFilter =
        widget.showChatsSearchBar && subjects.isEmpty && ref.watch(activeAgentBackendProvider) == null;
    final chatsFallback = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showChatsSearchBar)
          SessionSearchBar(
            onClose: widget.onClose,
            trailing: _ViewOptionsKey(onClose: widget.onClose, besideSearch: true),
          ),
        if (showLegacyEmptyLedgerFilter)
          SmoothSize(
            duration: AppMotion.of(context, AppMotion.standard),
            curve: AppMotion.std,
            alignment: Alignment.topCenter,
            child: const DrawerFilterBar(),
          ),
        Expanded(
          child: ScrollEdgeFade(
            child: DrawerSessionList(
              onClose: widget.onClose,
              now: widget.now,
              showStudyLedger: showLegacyEmptyLedgerFilter,
              onOpenLedgerItem: (item) => unawaited(_openLedgerItemNative(item)),
            ),
          ),
        ),
      ],
    );

    final canSelectDeskSubject =
        ref.watch(currentSessionProvider.select((id) => id == null)) &&
        ref.watch(activeAgentBackendProvider.select((b) => b == null)) &&
        (isDesktop
            ? !ref.watch(desktopLayoutProvider.select((l) => l.folded))
            : AdaptiveChrome.maybeOf(context)?.layout.left == LeftPane.sidebar);

    return EduBookshelfDrawerBody(
      subjects: subjects,
      archivedSubjects: archivedSubjects,
      selectedTab: effectiveTab,
      showStudioHeader: widget.showStudioHeader,
      onGoDesk: widget.onGoDesk,
      onTabChanged: (tab) {
        if (tab == EduDrawerTab.chats && !showLegacyEmptyLedgerFilter &&
            ref.read(drawerFilterProvider) != DrawerFilter.all) {
          ref.read(drawerFilterProvider.notifier).set(DrawerFilter.all);
        }
        setState(() => _selectedTab = tab);
      },
      initialExpandedSubjectIds: initialExpanded,
      focusedSubjectId: _focusedSubjectId,
      focusedSubjectSeq: _focusedSubjectSeq,
      activeSubjectId: bookshelf.activeSubjectId,
      onExpandSubject: canSelectDeskSubject ? (id) => unawaited(_selectDeskSubject(id)) : null,
      chatsFallback: chatsFallback,
      onImportMaterial: () => unawaited(_importMaterial()),
      onBatchImport: () => unawaited(_batchImportFromTopBar()),
      onAddSubject: () => unawaited(_addSubject()),
      onRenameSubject: _renameSubject,
      onArchiveSubject: _archiveSubject,
      onUnarchiveSubject: _unarchiveSubject,
      onBatchImportToSubject: (s) => _batchImportToSubjectName(s.name),
      onTrySampleBoard: () => _openBoardDoc(eduSampleBoard()),
      onOpenMaterial: (m) => unawaited(_openMaterial(m)),
      onDeleteMaterial: _deleteMaterial,
      onDeleteMaterials: _deleteMaterials,
      onOpenBoard: (b) => unawaited(_openArchivedBoard(b)),
      onOpenLedgerItem: (item) => unawaited(_openLedgerItemNative(item)),
      onStartRetest: (subject) => unawaited(_startRetest(subject, effectiveNow)),
      onStartMicroRetest: retestTargets.isEmpty
          ? null
          : () => unawaited(_startPendingMicroRetest(bookshelf, ledger, retestTargets, effectiveNow)),
    );
  }
}
