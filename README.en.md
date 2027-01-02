<p align="center">
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<p align="center">
  <img src="docs/assets/hero-dsh-edu.jpg" alt="DSH-EDU — Import course slides to generate practice problems, with an interactive whiteboard" width="100%">
</p>

<h1 align="center">Turn lecture slides into points on your final</h1>

<p align="center">
  <b>DSH-EDU · An open-source AI workbook for university students</b><br>
  Drop in slides. Build your own question bank.
</p>

<p align="center">
  <b><a href="https://polypilot-lab.github.io/dsh-edu-site/#practice">Try a Live Problem Online</a></b> ·
  <a href="https://github.com/PolyPilot-Lab/dsh-edu/releases"><b>Download for macOS / Android</b></a> ·
  <a href="docs/guide/en/02-models.md">Set up a model</a> ·
  <a href="https://polypilot-lab.github.io/dsh-edu-site/">Website</a> (<a href="https://github.com/PolyPilot-Lab/dsh-edu-site">source</a>) ·
  <a href="#community-and-feedback">Community</a>
</p>

<p align="center">
  <a href="https://github.com/PolyPilot-Lab/dsh-edu/releases"><img alt="Release" src="https://img.shields.io/github/v/release/PolyPilot-Lab/dsh-edu?include_prereleases&label=Release&color=1F5E7A&style=flat-square"></a>
  <a href="https://github.com/PolyPilot-Lab/dsh-edu/actions/workflows/ci.yml"><img alt="DSH-EDU CI" src="https://img.shields.io/github/actions/workflow/status/PolyPilot-Lab/dsh-edu/ci.yml?branch=main&label=CI&style=flat-square"></a>
  <a href="LICENSE"><img alt="License AGPL-3.0" src="https://img.shields.io/badge/License-AGPL--3.0-1F5E7A?style=flat-square"></a>
  <a href="ASSETS.md"><img alt="Brand Assets" src="https://img.shields.io/badge/Brand-Original%20DSH--EDU-2F8F83?style=flat-square"></a>
</p>

<p align="center">
  <img src="docs/assets/banner.png" alt="The DSH-EDU study desk in four light and four dark themes" width="100%">
</p>

## Start with one problem from class

- Import a PPTX deck, a PDF with selectable text, or paste a problem directly — reference answers stay masked while you try first.
- Check a hint whenever you get stuck; any item where you view a hint or answer is logged under **Pending** on your bookshelf.
- Open **Closed-Book Retest** and solve a fresh variant on the same concept unassisted to mark the original **Independently Solved** (essay items record self-checks against source pages separately).

### Why not just use a plain chat box?

| Final-exam study bottleneck | Plain AI chat | DSH-EDU |
| --- | --- | --- |
| Reading a solution feels like knowing it | Scrolls past and fosters false confidence | Viewing any hint or answer logs **Pending** until a fresh closed-book variant passes unassisted |
| Asking about one step buries the proof | Linear chat scatters derivations | Native 2D infinite whiteboard opens a side branch without overwriting existing steps or ink |
| Slide answers spoil the problem | Pasting a full slide reveals the solution | Offline exam splitter masks answers per question with one-tap original-page provenance |
| AI guesses whether your algebra matches | Hallucinates equivalence or misses the first error | Local exact math equivalence verifier (`verify-math`) + handwritten scratchpad mistake-first grading |

### Interface preview

The preview below automatically adapts to GitHub's light and dark themes:

<table>
  <tr>
    <td width="74%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/edu-board-showcase-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/edu-board-showcase-light.png">
        <img src="docs/assets/edu-board-showcase-light.png" alt="DSH-EDU interactive whiteboard showing two-column calculus labs (tangent slope and Riemann sum) with a red callout cue and voice narration bar" width="100%">
      </picture>
      <br>
      <b>Interactive Whiteboard &amp; Live Labs</b><br>
      <sub>Two-column calculus board (tangent slope &amp; Riemann sum) with dynamic callout cues, ink lasso, and voice narration</sub>
    </td>
    <td width="26%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/edu-source-reveal-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/edu-source-reveal-light.png">
        <img src="docs/assets/edu-source-reveal-light.png" alt="DSH-EDU verbatim source viewer sheet for university calculus with per-question masked answers, viewed status logging, and a draft request for a whiteboard explanation" width="100%">
      </picture>
      <br>
      <b>Verbatim Source &amp; Masked Answers</b><br>
      <sub>Highlights original slide pages, keeps each answer masked until revealed (logged as viewed), and prepares a whiteboard request for you to review and send</sub>
    </td>
  </tr>
</table>

## Features and implementation

<details>
<summary>Explore the bookshelf, interactive whiteboard, document parser, and closed-book retests</summary>

- **Academic Studio Desk & Personal Subject Bookshelf** ([edu_studio_tokens.dart](app/lib/ui/edu/edu_studio_tokens.dart), [edu_study_desk.dart](app/lib/ui/edu/edu_study_desk.dart), [edu_bookshelf_drawer.dart](app/lib/ui/edu/edu_bookshelf_drawer.dart), [edu_study_event_pill.dart](app/lib/ui/edu/edu_study_event_pill.dart)):
  - Warm ivory paper (light) and deep chalk-slate (dark) study themes with a clean Study Desk home showing a minimal "Continue last item" bar and subject shortcuts;
  - 3-tab personal Bookshelf Drawer (`Bookshelf` / `Pending` / `Chats`) organizing imported course materials, archived whiteboard snapshots, and `$DSH_HOME/dsh-edu/ledger.json` status badges (`unattempted`, `assisted/gap`, `independent_pass`, `missing_source`, `self_checked`) by subject;
  - Quiet `EduStudyEventPill` capsules summarize local study-ledger (`ledger.mjs`) and math-verification (`verify-math`) tool calls cleanly instead of noisy developer terminal cards, with raw command/output available on tap.
- **120fps Native 2D Infinite Whiteboard: Streaming, Spatial Branching, WordBoundary Sync & Offline Export** ([app/lib/board/](app/lib/board/), [app/lib/ui/board/](app/lib/ui/board/), [edu_board_call.dart](app/lib/speech/call/edu_board_call.dart)):
  - **Incremental streaming & spatial side branching**: renders ```` ```dsh-board ```` / ```` ```dsh-board-stream ```` progressively as steps arrive ([edu_board_stream.dart](app/lib/board/edu_board_stream.dart)) and spawns connected side-branch columns via ```` ```dsh-board-patch ```` ([edu_board_patch.dart](app/lib/board/edu_board_patch.dart): `branch_from`, `append_step`, `update_step`, `replace_step`) with curved dashed arrows and labels—preserving existing notes and ink when students ask follow-up questions;
  - The [app manifest](app/pubspec.yaml) includes LXGW WenKai and Caveat. See the [third-party notices](THIRD_PARTY_NOTICES.md) for licensing details.
  - During narration, the [whiteboard](app/lib/ui/board/edu_board_page.dart) uses [word timestamps](app/lib/board/edu_board_timeref.dart) to show annotations as the speaker reaches each phrase. When timestamps are unavailable, it estimates the timing.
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

</details>

## Architecture Directory

| Path | Description |
| --- | --- |
| `app/lib/state/` | Education edition switch `edu_edition.dart`, focus mode, reactive study ledger & client-native atomic writer `study_ledger_state.dart` (with spaced retests) |
| `app/lib/board/` | Pure-Dart whiteboard engine: models, streaming parser, spatial branching patches, WordBoundary TimeRef sync, world-space ink, offline Markdown/Vector-SVG HTML exporter, atomic board archive, Ink-to-Vision region capture, local algebraic verifier `edu_math_expr.dart`, and 6 universal lab specs |
| `app/lib/edu/` | Pure-Dart study material pipeline: offline multi-format parser `edu_material_parser.dart`, zero-leak exam splitter & sprint planner `edu_exam_splitter.dart`, offline bookshelf model/repository `edu_bookshelf_model.dart` / `edu_bookshelf_store.dart`, and unified Riverpod bridge `edu_workspace_bridge.dart` |
| `app/lib/ui/board/`, `app/lib/ui/board/labs/` | 120fps native 2D infinite whiteboard canvas, step cards, isolated controllers, offscreen ink PNG snapshot renderer, inline student scratchpad, closed-book verification panel, full-duplex voice dock, and universal interactive lab widgets |
| `app/lib/ui/edu/` | Academic Studio visual tokens `edu_studio_tokens.dart`, Study Desk home `edu_study_desk.dart`, Bookshelf Drawer `edu_bookshelf_drawer.dart`, Material Intake sheet `edu_material_intake_sheet.dart`, Source Viewer sheet `edu_source_viewer_sheet.dart`, Exam Sprint bar `edu_sprint_bar.dart`, and Study Event Pill `edu_study_event_pill.dart` |
| `app/lib/speech/edge_tts.dart`, `app/lib/speech/call/edu_board_call.dart` | Pure-Dart Edge TTS client (with `WordBoundary` timings & fallback) and full-duplex whiteboard voice lecturing |
| `app/assets/skills/dsh-edu/`, `edu-board/`, `edu-practice/`, `edu-source/` | Managed tutoring skills: `dsh-edu` (core tutoring guide, bundled `ledger.mjs`, and `ui-preset.json`) plus entry skills `edu-board` (direct whiteboard lecture), `edu-practice` (masked-answer practice), and `edu-source` (original-page lookup) |
| `sdk/edu-skill/` | Single source of truth for the local anti-self-deception ledger and real-number equivalence verifier (`ledger.mjs`, `real-equivalence.mjs`), bundled into `app/assets/skills/dsh-edu/ledger.mjs` via `node sdk/edu-skill/sync.mjs` |
| `packages/` | DSH client and core Dart packages (underlying compatibility preserved; non-study entries hidden at the education shell layer) |
| `runtime/edu-opt/` | Pure-JS backend pedagogical optimization engine: exact math/worked-chain/speech verification `verify.mjs`, spoiler-free exam splitter `split-exam.mjs`, LinUCB contextual-bandit director `edu-director.mjs`, 5-wall anti-benchmaxxing harness `eval-opt.mjs`, and CLI `edu-opt-cli.mjs` |
| `runtime/` | Upstream DSH local runtime assembly, patch chain, and tests (including `runtime/tests/dsh-edu-ledger.test.mjs` and `runtime/tests/dsh-edu-opt.test.mjs`) |
| `legacy/web-plugin/` | Archived early DSH Web interactive whiteboard plugin (`dsh-polypilot-edu`, MIT licensed) |
| `ASSETS.md` / `NOTICE` / `THIRD_PARTY_NOTICES.md` | Original asset catalog, upstream attributions, and third-party license notices |

## Community and Feedback

Scan the QR code below with QQ to join the **DSH-EDU QQ Beta Group** (Chinese) for release updates and study-workflow discussion, or [open a GitHub Issue](https://github.com/PolyPilot-Lab/dsh-edu/issues/new/choose) for bug reports, feature requests, and courseware/whiteboard feedback (see [CONTRIBUTING.en.md](CONTRIBUTING.en.md)).

<p align="center">
  <img src="docs/assets/edu-qq-group-qr.png" alt="DSH-EDU QQ beta group QR code" width="220">
  <br>
  <sub>Scan with QQ to join the "DSH-EDU体验群" group</sub>
</p>

## Verification

Requires Flutter `3.47.7`, Node `>= 20` (CI and local verified on Node `22.24.0`), and Python 3. Before running Flutter widget tests, ensure `DSH_TEST_FONT_DIR` points to a directory containing `NotoSansCJK-{Light,Regular,Bold}.ttc` (defaults to `/usr/share/fonts/noto-cjk` on Linux; on macOS, export `DSH_TEST_FONT_DIR="$HOME/Developer/dsh-test-fonts"` matching the macOS build script, otherwise widget tests fail immediately with `Test font missing`).

```bash
# 1. Managed skill sync, local anti-self-deception ledger, backend pedagogical optimizer & 5-wall anti-benchmaxxing gate, ui-preset, l10n, offline replay viewer & docs hygiene
node sdk/edu-skill/sync.mjs --check
node --test runtime/tests/dsh-edu-ledger.test.mjs runtime/tests/dsh-edu-opt.test.mjs
node runtime/edu-opt/edu-opt-cli.mjs --verify-anti-benchmax
node app/assets/skills/dsh-go-ui/check.mjs app/assets/skills/dsh-edu/ui-preset.json
python3 app/tool/l10n_merge.py --check
python3 app/tool/make_replay_viewer.py --check
node --test tooling/tests/share-landing.test.mjs
python3 tooling/check_docs_hygiene.py
python3 -m unittest tooling/test_check_docs_hygiene.py

# 2. Flutter static analysis & 5-pillar cross-module end-to-end journey test
# macOS example: export DSH_TEST_FONT_DIR="$HOME/Developer/dsh-test-fonts"
cd app
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub test/edu/edu_100x_journey_test.dart

# 3. Full DSH-EDU core test suite (aligned with .github/workflows/ci.yml)
flutter test --no-pub --concurrency=4 \
  test/edu \
  test/board \
  test/state/study_ledger_state_test.dart \
  test/state/composer_insert_test.dart \
  test/chat/edu_study_empty_state_test.dart \
  test/chat/composer_insert_flow_test.dart \
  test/chat/draft_store_test.dart \
  test/chat/edu_chat_cleanup_test.dart \
  test/drawer/edu_ledger_drawer_test.dart \
  test/settings/edge_tts_settings_test.dart \
  test/settings/privacy_edu_test.dart \
  test/shell/quick_panel_test.dart \
  test/shell/edu_shell_smoke_test.dart \
  test/shell/shell_logic_test.dart \
  test/shell/root_gate_autostart_test.dart \
  test/desktop/desktop_render_perf_test.dart \
  test/desktop/quit_agents_test.dart \
  test/speech/edge_tts_test.dart \
  test/companion/companion_voice_test.dart \
  test/companion/companion_voice_source_test.dart \
  test/companion/companion_voice_boundaries_test.dart \
  test/ui_config/schema_sync_test.dart \
  test/ui_config/edu_skill_install_test.dart \
  test/ui_config/skill_install_test.dart \
  test/arch/import_direction_test.dart \
  test/arch/social_boundary_test.dart
```

### Android & macOS Release Build Notes

To build a sideloadable AGPL-3.0 Android `arm64` APK with the bundled local runtime, prepare `runtime/out/arm64-v8a` and pass `--no-companion --no-star` to omit external non-AGPL companion packs and star prompts. Note that `runtime/build-runtime.sh` targets an `x86_64 Linux` host and uses Bash 4+ associative arrays (`declare -A`), so it fails under macOS's stock Bash 3.2. On Apple Silicon macOS, build and locally ad-hoc sign the desktop release bundle via `tooling/desktop/macos/build-client.sh`:

```bash
# Android arm64 Release APK (AGPL-3.0 clean; run runtime/build-runtime.sh on x86_64 Linux / Bash 4+)
bash runtime/build-runtime.sh arm64-v8a
bash tooling/build-apk.sh -f arm64 --no-companion --no-star

# macOS arm64 Release desktop bundle (outputs dist/DSH-EDU.zip, locally ad-hoc signed)
bash tooling/desktop/macos/build-client.sh
```

> To compare against the original full shell during development, pass `--dart-define=DSH_EDU_EDITION=false`.

## Known Boundaries

- **Prerelease and signing.** Download and install [v0.7.0-alpha](https://github.com/PolyPilot-Lab/dsh-edu/releases/tag/v0.7.0-alpha) manually. Back up important study records before upgrading and verify downloads against `SHA256SUMS.txt`. The Android `arm64-v8a` APK uses an **Android Debug** signature for sideload testing (an existing install signed with a different key cannot be upgraded in place), and the Apple Silicon macOS ZIP uses a local **ad-hoc** signature without Apple notarization (Gatekeeper may warn on first launch).
- **Distribution**: Android inherits `targetSdk = 28` for local rootfs execution (sideload APK only; not eligible for Google Play). iOS requires self-signed IPA; HarmonyOS requires sideloaded HAP.
- The DSH runtime, document parser, math verifier, and study ledger run locally. **AI explanations, handwriting feedback, and new practice problems require an internet connection.** Your model provider receives the content you send and may charge for usage.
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
