<p align="center">
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<p align="center">
  <img src="docs/assets/hero-dsh-edu.jpg" alt="DSH-EDU: Focused, Interactive-Whiteboard Open-Source Study Companion" width="100%">
</p>

<p align="center">
  <b>DSH-EDU</b> is an open-source, studio-grade personal study companion built for undergraduate coursework and final exam review (covering both STEM problem-solving and humanities/essay subjects). It combines a 120fps interactive handwriting whiteboard, universal interactive labs, offline material intake with verbatim source provenance, and an honest anti-self-deception closed-book mastery loop.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License AGPL-3.0" src="https://img.shields.io/badge/License-AGPL--3.0-1F5E7A?style=flat-square"></a>
  <a href="ASSETS.md"><img alt="Brand Assets" src="https://img.shields.io/badge/Brand-Original%20DSH--EDU-2F8F83?style=flat-square"></a>
</p>

## Highlights & Studio Learning Experience

DSH-EDU keeps the study workspace calm, focused, and inviting: non-study entertainment and developer-heavy entry points (Tavern, Companion room, Pets, Whale Island, Community, Phone accessibility control, remote multi-host management, terminal, external multi-agent orchestration, and enterprise connectors) stay tucked away while the underlying engine remains clean and maintainable. No forced scheduling forms and no fabricated mastery percentages—everything focuses on five core pillars:

- **Academic Studio Desk & Personal Subject Bookshelf** ([edu_studio_tokens.dart](app/lib/ui/edu/edu_studio_tokens.dart), [edu_study_desk.dart](app/lib/ui/edu/edu_study_desk.dart), [edu_bookshelf_drawer.dart](app/lib/ui/edu/edu_bookshelf_drawer.dart), [edu_study_event_pill.dart](app/lib/ui/edu/edu_study_event_pill.dart)):
  - Warm ivory paper (light) and deep chalk-slate (dark) study themes with a clean Study Desk home showing a minimal "Continue last item" bar and subject shortcuts;
  - 3-tab personal Bookshelf Drawer (`Bookshelf` / `Pending` / `Chats`) organizing imported course materials, archived whiteboard snapshots, and `$DSH_HOME/dsh-edu/ledger.json` status badges (`unattempted`, `assisted/gap`, `independent_pass`, `missing_source`, `self_checked`) by subject;
  - Quiet `EduStudyEventPill` capsules summarize local study-ledger (`ledger.mjs`) and math-verification (`verify-math`) tool calls cleanly instead of noisy developer terminal cards, with raw command/output available on tap.
- **120fps Native 2D Infinite Whiteboard: Streaming, Spatial Branching, WordBoundary Sync & Offline Export** ([app/lib/board/](app/lib/board/), [app/lib/ui/board/](app/lib/ui/board/), [edu_board_call.dart](app/lib/speech/call/edu_board_call.dart)):
  - **Incremental streaming & spatial side branching**: renders ```` ```dsh-board ```` / ```` ```dsh-board-stream ```` progressively as steps arrive ([edu_board_stream.dart](app/lib/board/edu_board_stream.dart)) and spawns connected side-branch columns via ```` ```dsh-board-patch ```` ([edu_board_patch.dart](app/lib/board/edu_board_patch.dart): `branch_from`, `append_step`, `update_step`, `replace_step`) with curved dashed arrows and labels—preserving existing notes and ink when students ask follow-up questions;
  - **Live handwriting reveal, bundled handwriting fonts & multi-column follow (v2.2.0)**: bundles **LXGW WenKai** and **Caveat** (SIL OFL 1.1) for warm lecture handwriting alongside `EduBoardHandwriteReveal` line-by-line/formula reveal with an angled nib, `EduBoardTitleBrush` highlighter washes, wide-screen `followRect` camera continuity, and elastic pinch-zoom settle;
  - **Corner-preserving ink, superellipse lasso & tablet shortcuts (v2.2.0)**: unifies canvas, scratchpad, and VLM snapshots on shared `EduInkStrokeRenderer` (corner-preserving Bezier joins, O(1) `Expando` path cache, chalkboard dry-grain texture, 140ms eraser dissolve), adds 320ms 48-point superellipse sub-region circle-to-ask lasso, and enables palm-safe 2-finger undo, 3-finger redo, and stylus double-tap eraser shortcuts;
  - **Voice-gated timeline, WordBoundary sync & LIFO checkpoint resume**: forwards Edge TTS millisecond `WordBoundary` timings through [edu_board_timeref.dart](app/lib/board/edu_board_timeref.dart) and [edu_board_player.dart](app/lib/board/edu_board_player.dart) for voice-gated writing, anticipatory dynamic cues, and LIFO pause/resume across student interruptions (with graceful offline/system-TTS fallback);
  - **Isolated 120fps rendering, atomic archive & zero-network export**: dedicated `ValueNotifier` and `RepaintBoundary` layers isolate camera, writing, ink, and cue repaints with full `AppMotion.reduced` compliance across 3 surfaces (warm whiteboard, grid paper, dark chalkboard), tablet 80/20 split-view, handwriting focus mode, and full-duplex voice lecturing; includes an atomic file-backed archive ([edu_board_archive.dart](app/lib/board/edu_board_archive.dart)) and offline Markdown + print-ready HTML exporter with inline vector `<svg>` ink rendering ([edu_board_exporter.dart](app/lib/board/edu_board_exporter.dart)).
- **Inline Student Scratchpad & Mistake-First Ink-to-Vision Grading** ([edu_board_scratchpad.dart](app/lib/ui/board/edu_board_scratchpad.dart), [edu_board_vision_payload.dart](app/lib/board/edu_board_vision_payload.dart), [edu_board_ink_snapshot.dart](app/lib/ui/board/edu_board_ink_snapshot.dart)):
  - Collapsible ruled/grid "My Scratchpad" beside steps (blue/red pen, eraser, undo/redo, gesture lock) alongside full-canvas ink, line/arrow snapping, and circle-to-ask lasso;
  - Crops relevant strokes + `#N` step header boxes offscreen into a crisp high-contrast light-paper PNG (auto-converting dark chalkboard strokes for VLM accuracy) paired with a surgical mistake-first prompt (affirm correct work first, pinpoint only the first substantive error, attach a red `dsh-board-cue`).
- **Universal Interactive Labs & Predict-Observe-Explain Micro-Gates** ([edu_board_labs.dart](app/lib/ui/board/edu_board_labs.dart), [app/lib/ui/board/labs/](app/lib/ui/board/labs/), [edu_math_expr.dart](app/lib/board/edu_math_expr.dart)):
  - Alongside classic tangent slope, midpoint Riemann integral, and 2D vector/linear-transform labs, ships 6 universal interactive labs: arbitrary-expression calculus & up to 6th-order Taylor expansion (`expr_calculus`), Fourier synthesis / Nyquist sampling & aliasing / sliding convolution (`signal_wave`), Bayes conditional-probability area & Normal/Binomial/Poisson distributions (`probability_area`), step-by-step Gaussian elimination to RREF (`matrix_steps`), causal/comparison/timeline concept maps (`concept_map`), and active-recall cloze cards (`cloze_recall`);
  - Any step or lab can attach a 5-second `EduPredictGateCard` intuition check before reveal, plus embedded `dsh-ui` v2 interactive plots.
- **Offline Material Intake, Verbatim Source Provenance & Exam Sprint Time-Box** ([app/lib/edu/](app/lib/edu/), [edu_material_intake_sheet.dart](app/lib/ui/edu/edu_material_intake_sheet.dart), [edu_source_viewer_sheet.dart](app/lib/ui/edu/edu_source_viewer_sheet.dart), [edu_sprint_bar.dart](app/lib/ui/edu/edu_sprint_bar.dart)):
  - Pure-Dart offline extraction for `TXT / MD / CSV / DOCX / PPTX / XLSX / PDF` ([edu_material_parser.dart](app/lib/edu/edu_material_parser.dart) with zip-bomb, path-traversal, XXE, and prompt-injection defenses), automatic exam question splitting with zero-leak answer masking ([edu_exam_splitter.dart](app/lib/edu/edu_exam_splitter.dart)), and atomic persistence to the offline subject bookshelf ([edu_workspace_bridge.dart](app/lib/edu/edu_workspace_bridge.dart));
  - Clickable provenance chips open a warm-paper Source Viewer sheet highlighting verbatim excerpts, guarding masked reference answers (logging `viewed` upon reveal), and offering a one-tap "Send to Whiteboard" handoff;
  - Optional 15/25-minute calm Exam Sprint time-box (`EduSprintController` + `EduSprintBar`) triaging assisted/wrong items first, with zero-dialog defer/skip and a zero-answer-leak Markdown review summary.
- **Hard Anti-Self-Deception Closed-Book Loop & Zero-Key Edge TTS** ([study_ledger_state.dart](app/lib/state/study_ledger_state.dart), [edu_closed_book_gate.dart](app/lib/ui/board/edu_closed_book_gate.dart), [SKILL.md](app/assets/skills/dsh-edu/SKILL.md), [edge_tts.dart](app/lib/speech/edge_tts.dart)):
  - **Three honest-mastery teaching guardrails**:
    1. **Anti-self-deception**: Requesting a hint or viewing an answer/source logs `assisted` / `viewed` atomically via `StudyLedgerLocalWriter` or zero-dependency [ledger.mjs](app/assets/skills/dsh-edu/ledger.mjs) (sharing one `.lock` protocol). Assisted/viewed items are strictly blocked from upgrading directly to `independent_pass` until the student solves a fresh, structurally distinct variant unassisted in `EduClosedBookGatePanel`—verified locally via exact rational & algebraic equivalence (`EduMathVerifier` / `verify-math`, e.g. `2(x-1)+1 == 2x-1`, `12/32 == 3/8 == 0.375`)—which clears the original item and schedules optional spaced retests (`1d → 3d → 7d → 14d`). Essay self-checks are never promoted to objective mastery.
    2. **No fabrication**: Missing answer keys or scanned PDFs without text layers are marked `missing_source` without guessing; generic student-requested examples are explicitly labeled as non-course references.
    3. **Zero friction**: Students can inspect source pages and leave immediately, interrupt or switch subjects at any time, and keep drafts persisted in the composer (`DraftStore`).
  - **Default zero-key Edge TTS**: Pure-Dart Microsoft Edge Read Aloud neural speech synthesis (5 curated Chinese/English voices, `WordBoundary` timing, zero API key, zero extra native binary size) with automatic fallback to device system TTS on network/rate-limit errors.

## Architecture Directory

| Path | Description |
| --- | --- |
| `app/lib/state/` | Education edition switch `edu_edition.dart`, focus mode, reactive study ledger & client-native atomic writer `study_ledger_state.dart` (with spaced retests) |
| `app/lib/board/` | Pure-Dart whiteboard engine: models, streaming parser, spatial branching patches, WordBoundary TimeRef sync, world-space ink, offline Markdown/Vector-SVG HTML exporter, atomic board archive, Ink-to-Vision region capture, local algebraic verifier `edu_math_expr.dart`, and 6 universal lab specs |
| `app/lib/edu/` | Pure-Dart study material pipeline: offline multi-format parser `edu_material_parser.dart`, zero-leak exam splitter & sprint planner `edu_exam_splitter.dart`, offline bookshelf model/repository `edu_bookshelf_model.dart` / `edu_bookshelf_store.dart`, and unified Riverpod bridge `edu_workspace_bridge.dart` |
| `app/lib/ui/board/`, `app/lib/ui/board/labs/` | 120fps native 2D infinite whiteboard canvas, step cards, isolated controllers, offscreen ink PNG snapshot renderer, inline student scratchpad, closed-book verification panel, full-duplex voice dock, and universal interactive lab widgets |
| `app/lib/ui/edu/` | Academic Studio visual tokens `edu_studio_tokens.dart`, Study Desk home `edu_study_desk.dart`, Bookshelf Drawer `edu_bookshelf_drawer.dart`, Material Intake sheet `edu_material_intake_sheet.dart`, Source Viewer sheet `edu_source_viewer_sheet.dart`, Exam Sprint bar `edu_sprint_bar.dart`, and Study Event Pill `edu_study_event_pill.dart` |
| `app/lib/speech/edge_tts.dart`, `app/lib/speech/call/edu_board_call.dart` | Pure-Dart Edge TTS client (with `WordBoundary` timings & fallback) and full-duplex whiteboard voice lecturing |
| `app/assets/skills/dsh-edu/` | Managed tutoring skill: `SKILL.md`, zero-dependency local anti-self-deception ledger & `verify-math` script `ledger.mjs` (installed as `scripts/ledger.mjs`), and `ui-preset.json` |
| `packages/` | DSH client and core Dart packages (underlying compatibility preserved; non-study entries hidden at the education shell layer) |
| `runtime/edu-opt/` | Pure-JS backend pedagogical optimization engine: exact math/worked-chain/speech verification `verify.mjs`, spoiler-free exam splitter `split-exam.mjs`, LinUCB contextual-bandit director `edu-director.mjs`, 5-wall anti-benchmaxxing harness `eval-opt.mjs`, and CLI `edu-opt-cli.mjs` |
| `runtime/` | Upstream DSH local runtime assembly, patch chain, and tests (including `runtime/tests/dsh-edu-ledger.test.mjs` and `runtime/tests/dsh-edu-opt.test.mjs`) |
| `legacy/web-plugin/` | Archived early DSH Web interactive whiteboard plugin (`dsh-polypilot-edu`, MIT licensed) |
| `ASSETS.md` / `NOTICE` / `THIRD_PARTY_NOTICES.md` | Original asset catalog, upstream attributions, and third-party license notices |

## Verification

Requires Flutter `3.47.7`, Node `>= 20` (verified on Node `22.24.0`), and Python 3. Set `DSH_TEST_FONT_DIR` to a directory containing the Noto Sans CJK font files when running Flutter widget tests.

```bash
# 1. Local anti-self-deception ledger, backend pedagogical optimizer & 5-wall anti-benchmaxxing gate, ui-preset, l10n & docs hygiene
node --test runtime/tests/dsh-edu-ledger.test.mjs runtime/tests/dsh-edu-opt.test.mjs
node runtime/edu-opt/edu-opt-cli.mjs --verify-anti-benchmax
node app/assets/skills/dsh-go-ui/check.mjs app/assets/skills/dsh-edu/ui-preset.json
python3 app/tool/l10n_merge.py --check
python3 tooling/check_docs_hygiene.py

# 2. Flutter static analysis & 5-pillar cross-module end-to-end journey test
cd app
flutter pub get
flutter analyze
flutter test test/edu/edu_100x_journey_test.dart

# 3. Full DSH-EDU, whiteboard, shell, speech & architecture test suite
flutter test \
  test/edu \
  test/board \
  test/state/study_ledger_state_test.dart \
  test/chat/edu_study_empty_state_test.dart \
  test/chat/edu_chat_cleanup_test.dart \
  test/drawer/edu_ledger_drawer_test.dart \
  test/settings/edge_tts_settings_test.dart \
  test/shell/quick_panel_test.dart \
  test/shell/edu_shell_smoke_test.dart \
  test/shell/shell_logic_test.dart \
  test/shell/root_gate_autostart_test.dart \
  test/speech/edge_tts_test.dart \
  test/companion/companion_voice_source_test.dart \
  test/ui_config/schema_sync_test.dart \
  test/ui_config/skill_install_test.dart \
  test/arch/import_direction_test.dart \
  test/arch/social_boundary_test.dart
```

### Android & macOS Release Build Notes

To build a sideloadable AGPL-3.0 Android `arm64` APK with the bundled local runtime, prepare `runtime/out/arm64-v8a` and pass `--no-companion --no-star` to omit external non-AGPL companion packs and star prompts; on macOS, build and ad-hoc sign the desktop release bundle via `tooling/desktop/macos/build-client.sh`:

```bash
# Android arm64 Release APK (AGPL-3.0 clean)
bash runtime/build-runtime.sh arm64-v8a
bash tooling/build-apk.sh -f arm64 --no-companion --no-star

# macOS arm64 Release desktop bundle (outputs dist/DSH-EDU.zip)
bash tooling/desktop/macos/build-client.sh
```

> To compare against the original full shell during development, pass `--dart-define=DSH_EDU_EDITION=false`.

## Known Boundaries

- **Distribution**: Android inherits `targetSdk = 28` for local rootfs execution (sideload APK only; not eligible for Google Play). iOS requires self-signed IPA; HarmonyOS requires sideloaded HAP.
- **Model inference**: The Agent runtime, offline material extraction, local algebraic verification, and study ledger execute locally on device, while LLM tutoring, multimodal handwriting grading, variant generation, and voice lecturing still require internet connectivity and a user-configured model API key.
- **Edge TTS**: Relies on Microsoft's unofficial Read Aloud WebSocket endpoint (internet required; falls back to system TTS with staggered cue timing on error).
- **Unofficial notice**: DSH-EDU is an independent open-source community education derivative with no official affiliation with DeepSeek. AI explanations, variants, and checks can be wrong—always verify exam and coursework answers against official course materials and instructor requirements.

## Acknowledgements & License

DSH-EDU builds on and draws inspiration from the following open-source projects and communities:

- **[DSH-Go](https://github.com/ccch1mneyyy/dsh-go)** by [ccch1mneyyy](https://github.com/ccch1mneyyy) (AGPL-3.0) — upstream cross-platform mobile/desktop client shell, speech architecture, and on-device runtime foundation, adapted with prior notice to the author.
- **[DSH-Grind](https://github.com/SenmuuuuW/dsh-Grind)** by [SenmuuuuW](https://github.com/SenmuuuuW) (MIT) — learning plugin whose live whiteboard teaching, circle-to-ask, predict-first, and past-exam study workflows inspired DSH-EDU's interactive study studio.
- **[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)** — underlying agent runtime and tool-calling protocol.
- **Open-Source Fonts (SIL OFL 1.1)** — bundled **[LXGW WenKai](https://github.com/lxgw/LxgwWenKai)**, **[Caveat](https://github.com/googlefonts/caveat)**, and **[JetBrains Mono](https://github.com/JetBrains/JetBrainsMono)** (full license texts and hashes in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [ASSETS.md](ASSETS.md)).

### Licensing & Asset Compliance

- Source code modifications and original DSH-EDU visual assets are licensed under **[AGPL-3.0](LICENSE)** (`sdk/`, `examples/`, and archived `legacy/web-plugin/` retain MIT).
- All non-AGPL upstream brand names, logos, and mascot assets listed in upstream `ASSETS.md` have been removed and replaced with original DSH-EDU artwork (see [ASSETS.md](ASSETS.md), [NOTICE](NOTICE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).
