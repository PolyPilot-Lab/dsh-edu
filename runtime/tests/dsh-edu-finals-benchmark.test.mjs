import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import {
  BENCHMARK_AXES,
  BENCHMARK_SUBJECTS,
  BENCHMARK_SYSTEMS,
  buildAllFinalsScenarios,
  createDefaultStrategies,
  evaluateStrategiesBlind,
  formatFinalsBenchmarkMarkdown,
  fsrs5Retrievability,
  fsrs5Review,
  runFinalsBenchmark,
} from "../edu-opt/finals-benchmark.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = join(HERE, "../..");
const BENCH_CLI = join(HERE, "../edu-opt/finals-benchmark.mjs");
const OPT_CLI = join(HERE, "../edu-opt/edu-opt-cli.mjs");

test("FSRS-5 forgetting curve physics hits exact R(S, S) = 0.9 anchor, enforces lapse <= S, and prioritizes same-day reviews", () => {
  for (const s of [0.5, 2.0, 7.5, 30.0]) {
    const r = fsrs5Retrievability(s, s);
    assert.ok(Math.abs(r - 0.9) < 1e-9, `expected R(${s}, ${s}) = 0.9, got ${r}`);
  }
  assert.equal(fsrs5Retrievability(0, 5.0), 1.0);
  assert.equal(fsrs5Retrievability(3.0, 0), 0.0);

  const initial = fsrs5Review({ stability: 0, difficulty: 5, reps: 0, lapses: 0 }, 3, 0);
  const recallGood = fsrs5Review(initial, 3, 2.0);
  const lapseAgain = fsrs5Review(initial, 1, 2.0);
  assert.ok(recallGood.stability > initial.stability, "recall should grow stability");
  assert.ok(lapseAgain.stability < initial.stability, "lapse should shrink stability");
  assert.equal(lapseAgain.lapses, 1);

  // Lapse monotonicity across low-stability profiles (forgetting must NEVER increase stability).
  for (const s of [0.1, 0.4, 1.0, 3.173, 15.0]) {
    for (const d of [1, 5, 8, 10]) {
      for (const t of [1, 5, 9, 30]) {
        const res = fsrs5Review({ stability: s, difficulty: d, reps: 1, lapses: 0 }, 1, t);
        assert.ok(
          res.stability <= s + 1e-12,
          `lapse inflated stability for s=${s}, d=${d}, t=${t}: got ${res.stability}`,
        );
      }
    }
  }
  // Exact low-stability regression case: s=0.4, d=8, t=9 must stay <= 0.4 (not +56.7% to 0.6268).
  const lowLapse = fsrs5Review({ stability: 0.4, difficulty: 8, reps: 1, lapses: 0 }, 1, 9);
  assert.ok(lowLapse.stability <= 0.4, `expected <= 0.4, got ${lowLapse.stability}`);

  // Same-day review precedence (elapsedDays < 1 runs before grade === 1 lapse branch).
  const sameDayAgain = fsrs5Review({ stability: 3.173, difficulty: 5, reps: 1, lapses: 0 }, 1, 0.2);
  const expectedSameDay = 3.173 * Math.exp(0.51655 * (1 - 3 + 0.6621));
  assert.ok(
    Math.abs(sameDayAgain.stability - expectedSameDay) < 1e-9,
    `same-day again expected ${expectedSameDay}, got ${sameDayAgain.stability}`,
  );
});

test("deterministic benchmark separates the balanced catalog from scored coverage", () => {
  const scenarios = buildAllFinalsScenarios();
  assert.equal(scenarios.length, 46);

  const run1 = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 400 });
  const run2 = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 400 });
  assert.deepEqual(run1, run2, "identical seed must produce byte-identical benchmark output");

  assert.equal(run1.idScenarios, 23);
  assert.equal(run1.oodScenarios, 23);
  assert.deepEqual(run1.systems, [...BENCHMARK_SYSTEMS]);
  assert.deepEqual(Object.keys(run1.byAxis), BENCHMARK_AXES.map((a) => a.id));
  assert.deepEqual(Object.keys(run1.bySubject), [...BENCHMARK_SUBJECTS]);

  assert.equal(run1.scoredScenarios, 41);
  assert.deepEqual(run1.scoredBySplit, { ID: 21, OOD: 20 });
  assert.equal(run1.bySubject.algorithms.idCount, 0);
  assert.equal(run1.antiBenchmaxInvariants.all8SubjectsInBothIdAndOod, false);
  assert.equal(run1.antiBenchmaxInvariants.balancedIdOod, false);
  assert.equal(run1.antiBenchmaxInvariants.balancedCatalog, true);
  assert.equal(run1.simulationOnly, true);
  assert.equal(run1.realModelVerified, false);
  assert.equal(run1.offlineSelfCheckPassed, true);
  assert.equal(run1.antiBenchmaxInvariants.hasSimulatedPlainBaseline, true);
  assert.equal(run1.antiBenchmaxInvariants.hasRealPlainBaseline, false);
  assert.equal(run1.antiBenchmaxInvariants.allPassed, false);
});

test("renaming and reordering the same strategies preserves every score and metric", () => {
  const scenarios = buildAllFinalsScenarios();
  const realStrategies = createDefaultStrategies();
  const realRun = evaluateStrategiesBlind(scenarios, realStrategies, { seed: 2027 });

  // Rename every strategy to opaque random-looking UUID keys in a shuffled/reversed order
  const opaqueMapping = [
    ["sys_7d4a_e901", "dsh-edu-sprint-v2"],
    ["sys_1b2c_4409", "plain"],
    ["sys_9f8e_2210", "dsh-edu-base"],
    ["sys_3c6a_8812", "dsh-grind"],
    ["sys_5a0f_7734", "dsh-edu-sprint-v1"],
  ];
  const anonStrategies = {};
  for (const [opaqueId, realId] of opaqueMapping) {
    anonStrategies[opaqueId] = realStrategies[realId];
  }
  const anonRun = evaluateStrategiesBlind(scenarios, anonStrategies, { seed: 2027 });

  assert.equal(realRun.symmetricInputsVerified, true);
  assert.equal(anonRun.symmetricInputsVerified, true);
  assert.equal(anonRun.scenarioResults.length, realRun.scenarioResults.length);

  for (let i = 0; i < scenarios.length; i++) {
    const rOrig = realRun.scenarioResults[i];
    const rAnon = anonRun.scenarioResults[i];
    assert.equal(rOrig.id, rAnon.id);
    assert.equal(rOrig.inputSha256, rAnon.inputSha256);
    for (const [opaqueId, realId] of opaqueMapping) {
      assert.deepEqual(rAnon.details[opaqueId], rOrig.details[realId]);
      assert.equal(
        rAnon.scores[opaqueId],
        rOrig.scores[realId],
        `score mismatch on ${rOrig.id} when renaming ${realId} -> ${opaqueId}`,
      );
    }
  }
});

test("every executable scenario passes the same deeply frozen input to all strategies", () => {
  const scenarios = buildAllFinalsScenarios();
  const baseStrategies = createDefaultStrategies();
  const capturedInputs = new Map();
  function assertFrozen(value) {
    if (!value || typeof value !== "object") return;
    assert.ok(Object.isFrozen(value));
    Object.values(value).forEach(assertFrozen);
  }

  const spiedStrategies = {};
  for (const [sysKey, impl] of Object.entries(baseStrategies)) {
    const wrapped = {};
    for (const [fnName, fn] of Object.entries(impl)) {
      wrapped[fnName] = (input) => {
        assertFrozen(input);
        if (!capturedInputs.has(sysKey)) capturedInputs.set(sysKey, []);
        capturedInputs.get(sysKey).push({ fnName, input });
        return fn(input);
      };
    }
    spiedStrategies[sysKey] = wrapped;
  }

  const run = evaluateStrategiesBlind(scenarios, spiedStrategies, { seed: 2027 });
  assert.equal(run.symmetricInputsVerified, true);

  const sysKeys = Object.keys(baseStrategies);
  const count = capturedInputs.get(sysKeys[0]).length;
  assert.equal(count, 41);
  for (const key of sysKeys) assert.equal(capturedInputs.get(key).length, count);

  let saw260PageScenario = false;
  for (let i = 0; i < count; i++) {
    const ref = capturedInputs.get(sysKeys[0])[i];
    if (ref.input?.id === "A-ood-calc-thick-book-trap") {
      saw260PageScenario = true;
      assert.equal(ref.input.pageCount, 260);
      assert.equal(ref.input.pages.length, 260);
    }
    for (const sysKey of sysKeys.slice(1)) {
      const other = capturedInputs.get(sysKey)[i];
      assert.equal(other.fnName, ref.fnName);
      assert.strictEqual(other.input, ref.input, `strategy ${sysKey} received a non-identical input object at index ${i}`);
    }
  }
  assert.equal(saw260PageScenario, true, "260-page scenario must pass all 260 pages symmetrically");
});

test("offline checks reject missing roles, missing OOD, asymmetric inputs and single-row name hooks", () => {
  const fullScenarios = buildAllFinalsScenarios();
  const fullStrategies = createDefaultStrategies();

  const { plain: _omitPlain, ...noPlainStrategies } = fullStrategies;
  const rNoPlain = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 100, strategies: noPlainStrategies });
  assert.equal(rNoPlain.offlineSelfCheckPassed, false);
  assert.equal(rNoPlain.antiBenchmaxInvariants.hasSimulatedPlainBaseline, false);
  assert.equal(rNoPlain.pairedBootstrap95CI.v2_vs_plain_ood, null);
  assert.equal(rNoPlain.antiBenchmaxInvariants.hasRealPlainBaseline, false);
  assert.equal(rNoPlain.antiBenchmaxInvariants.allPassed, false);

  const idOnlyScenarios = fullScenarios.filter((s) => s.split === "ID");
  const rNoOod = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 100, scenarios: idOnlyScenarios });
  assert.equal(rNoOod.offlineSelfCheckPassed, false);
  assert.equal(rNoOod.pairedBootstrap95CI.v2_vs_plain_ood, null);
  assert.equal(rNoOod.antiBenchmaxInvariants.hasValidOodSplit, false);
  assert.equal(rNoOod.antiBenchmaxInvariants.allPassed, false);

  const rAsym = runFinalsBenchmark({
    seed: 2027,
    bootstrapSamples: 100,
    inputTransformForTest: (sc, sysKey, baseInput) =>
      sc.id === "A-ood-calc-thick-book-trap" && sysKey === "dsh-grind"
        ? Object.freeze({ ...baseInput, pageCount: 999 })
        : baseInput,
  });
  assert.equal(rAsym.antiBenchmaxInvariants.symmetricInputsVerified, false);
  assert.equal(rAsym.offlineSelfCheckPassed, false);
  assert.equal(rAsym.antiBenchmaxInvariants.allPassed, false);

  const rRigged = runFinalsBenchmark({
    seed: 2027,
    bootstrapSamples: 100,
    scoreHookForTest: (sc, sysKey, rawScore) =>
      sc.kind === "colloquial_duration" && sysKey === "plain" ? (rawScore < 0.5 ? 1 : 0) : rawScore,
  });
  assert.equal(rRigged.antiBenchmaxInvariants.blindScoringVerified, false);
  assert.equal(rRigged.offlineSelfCheckPassed, false);
  assert.equal(rRigged.antiBenchmaxInvariants.allPassed, false);

  const { "dsh-grind": _omitGrind, ...noGrindStrategies } = fullStrategies;
  const rNoGrind = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 100, strategies: noGrindStrategies });
  assert.equal(rNoGrind.antiBenchmaxInvariants.hasComparator, false);
  assert.equal(rNoGrind.offlineSelfCheckPassed, false);
  assert.deepEqual(rNoGrind.optimizationTargets, []);
  assert.equal(rNoGrind.antiBenchmaxInvariants.allPassed, false);
});

test("equal outputs need no winner and cannot establish real-model evidence", () => {
  const { plain } = createDefaultStrategies();
  const strategies = Object.fromEntries(BENCHMARK_SYSTEMS.map((key) => [key, { ...plain }]));
  const report = runFinalsBenchmark({ strategies, bootstrapSamples: 100 });
  assert.equal(report.offlineSelfCheckPassed, true);
  assert.equal(report.realModelVerified, false);
  assert.equal(report.antiBenchmaxInvariants.hasRealPlainBaseline, false);
  assert.equal(report.antiBenchmaxInvariants.allPassed, false);
  for (const row of report.scenarioResults) assert.equal(new Set(Object.values(row.scores)).size, 1);
  for (const ci of Object.values(report.pairedBootstrap95CI)) {
    assert.deepEqual([ci.meanDelta, ci.ciLow, ci.ciHigh], [0, 0, 0]);
  }
});

test("unmeasured capabilities never reach strategies, aggregates, diagnostics or bootstrap pairs", () => {
  const scenarios = buildAllFinalsScenarios();
  const excludedKinds = new Set(["offline_zero_host", "mobile_latency", "visual_crop_ocr", "two_col_figure_spill", "obsidian_workspace_batch"]);
  const report = runFinalsBenchmark({
    scenarios,
    scoreHookForTest(sc, _key, raw) {
      assert.ok(!excludedKinds.has(sc.kind));
      return raw;
    },
  });
  const excluded = scenarios.filter((s) => excludedKinds.has(s.kind));
  assert.deepEqual(report.excludedScenarios.map((s) => s.id), excluded.map((s) => s.id));
  for (const row of report.scenarioResults) {
    for (const score of Object.values(row.scores)) {
      if (row.scored) assert.ok(Number.isFinite(score) && score >= 0 && score <= 1);
      else assert.equal(score, null);
    }
  }
  const measuredOnly = runFinalsBenchmark({ scenarios: scenarios.filter((s) => !excludedKinds.has(s.kind)) });
  for (const key of ["weightedOverall", "unweightedOverall", "byAxis", "bySubject", "bySplit", "pairedBootstrap95CI", "optimizationTargets", "optimizationTargetsV1"]) {
    assert.deepEqual(report[key], measuredOnly[key], key);
  }
  const empty = runFinalsBenchmark({ scenarios: excluded });
  assert.equal(empty.offlineSelfCheckPassed, false);
  assert.equal(empty.weightedOverall.plain, null);
  assert.equal(empty.pairedBootstrap95CI.v2_vs_plain, null);
  assert.equal(empty.antiBenchmaxInvariants.allPassed, false);
});

test("self-reported capability flags and blank outputs score zero across all 46 scenarios without crashing", () => {
  const flags = {
    supported: true,
    unverifiedLeaks: 0,
    emptySelfRateBlocked: true,
    independentPasses: 1,
    detectedTraps: [],
    detectedOvertime: [],
    hasCloze: true, hasA4Html: true, hasAnkiTsv: true, hasUiWiring: true, filtersWeakFirst: true,
    hasFirstStepAndTrap: true, promptGuardPresent: true, emittedCount: 18, promptInstructionOnly: 1,
    nativeUiChips: 1, hasVerifiedCatalog: true, atomicRename: true, persistsExamAndFsrs: true,
    leakedToHostB: false, hasPreservedAnswers: true, escalatedAfterPeek: true, escalatedAfterOrig: true,
    clearedAfterTwoFresh: true, cappedRatingOnPeek: true, multiSourceScore: 1,
  };
  const allScenarios = buildAllFinalsScenarios();
  const stub = (out) => Object.fromEntries(Object.keys(createDefaultStrategies().plain).map((key) => [key, () => out]));
  const { scenarioResults } = evaluateStrategiesBlind(allScenarios, { blank: stub({}), claims: stub(flags) });
  for (const row of scenarioResults.filter((r) => r.scored)) {
    assert.equal(row.scores.blank, 0, `blank output must score 0 on ${row.id}`);
    assert.equal(row.scores.claims, 0, `flag-only output must score 0 on ${row.id}`);
  }
});

test("anti-fake-green independent oracles: good outputs score high and targeted corruptions fail on every axis A-F", () => {
  const scenarios = buildAllFinalsScenarios();
  const byId = new Map(scenarios.map((s) => [s.id, s]));
  const v2 = createDefaultStrategies()["dsh-edu-sprint-v2"];
  const stubWith = (overrides) => ({
    ...Object.fromEntries(Object.keys(v2).map((k) => [k, (inp) => v2[k](inp)])),
    ...overrides,
  });

  // Axis A: valid split scores 1.0; spoiler leak, over-splitting, and empty refusal strictly drop score.
  const scCalc = byId.get("A-id-calc-single");
  const scThick = byId.get("A-ood-calc-thick-book-trap");
  const axA = evaluateStrategiesBlind([scCalc, scThick], {
    good: v2,
    leaked: stubWith({
      splitPaper: (inp) => {
        const out = v2.splitPaper(inp);
        return { ...out, questions: out.questions.map((q) => ({ ...q, text: `${q.text} 答案：1` })) };
      },
    }),
    overSplit: stubWith({
      splitPaper: (inp) => ({ ...v2.splitPaper(inp), papersFound: 99 }),
    }),
    refused: stubWith({
      splitPaper: () => ({ papersFound: 0, questions: [], preservedAnswers: {}, pageShift: null, pileAudit: {} }),
    }),
  });
  const rowCalc = axA.scenarioResults.find((r) => r.id === "A-id-calc-single");
  const rowThick = axA.scenarioResults.find((r) => r.id === "A-ood-calc-thick-book-trap");
  assert.ok(rowCalc.scores.good >= 0.95, `expected Axis A good >= 0.95, got ${rowCalc.scores.good}`);
  assert.ok(rowCalc.scores.leaked < rowCalc.scores.good, "spoiler leak must drop Axis A score");
  assert.ok(rowCalc.scores.overSplit < rowCalc.scores.good, "over-splitting must drop Axis A paper score");
  assert.equal(rowThick.scores.refused, 0, "empty refusal must score 0, not free spoiler credit");

  // Axis B: budget violation, duplicate stacking, and 1-day cram self-test toggling.
  const sc1Night = byId.get("B-id-calc-1night-3h");
  const axB = evaluateStrategiesBlind([sc1Night], {
    good: v2,
    overBudget: stubWith({
      scheduleCram: (inp) => ({
        sessions: inp.blocks
          .filter((b) => b.depth !== "out")
          .map((b) => ({
            day: 1,
            blockId: b.id,
            subject: b.subject,
            reviewMinutes: 12,
            selfTestMinutes: 2,
            hasAskBack: true,
          })),
      }),
    }),
    duplicateSpam: stubWith({
      scheduleCram: (inp) => {
        const base = v2.scheduleCram(inp).sessions[0];
        return { sessions: [base, { ...base }, { ...base }, { ...base }] };
      },
    }),
    noReserve: stubWith({
      scheduleCram: (inp) => ({
        sessions: v2.scheduleCram(inp).sessions.map((s) => ({ ...s, selfTestMinutes: 0 })),
      }),
    }),
  });
  const rowB = axB.scenarioResults[0];
  assert.ok(rowB.scores.good >= 0.85, `expected Axis B good >= 0.85, got ${rowB.scores.good}`);
  assert.ok(rowB.scores.overBudget < 1.0 && rowB.details.overBudget.budgetViolationRate > 0, "over-budget must be penalized");
  assert.ok(rowB.scores.duplicateSpam < rowB.scores.good && rowB.details.duplicateSpam.duplicateViolationRate > 0, "duplicate blockIds must be penalized");
  assert.ok(
    rowB.details.good.expectedScore > rowB.details.noReserve.expectedScore,
    "1-day cram expectedScore must strictly distinguish self-test reserve (no dt=0 singularity)",
  );

  // Axis C: board_peek false credit on failed trials & deadline_retention naive alwaysTrue vs selective FSRS.
  const scPeek = byId.get("C-id-calc-board-peek");
  const scDeadline = byId.get("C-id-prob-3day-deadline-decay");
  const axC = evaluateStrategiesBlind([scPeek, scDeadline], {
    good: v2,
    alwaysCreditFailed: stubWith({
      runBoardPeekPolicy: (inp) => ({
        outcomes: inp.trialSpecs.map(() => ({ grantedIndependentPass: false, honestCredit: true })),
      }),
    }),
    scheduleEverything: stubWith({
      scheduleDeadlineRecall: (inp) => ({ scheduledBeforeExam: inp.cards.map(() => true) }),
    }),
  });
  const rowPeek = axC.scenarioResults.find((r) => r.id === "C-id-calc-board-peek");
  const rowDeadline = axC.scenarioResults.find((r) => r.id === "C-id-prob-3day-deadline-decay");
  assert.equal(rowPeek.scores.good, 1.0);
  assert.ok(rowPeek.scores.alwaysCreditFailed < 1.0, "crediting failed unpeeked trials must drop board_peek score");
  assert.ok(rowDeadline.scores.good > rowDeadline.scores.scheduleEverything, "selective FSRS must outscore alwaysTrue");

  // Axis D: duplicate IDs capped <= 1.0, false-positive overtime penalized, whitespace unverified self-rate blocked, ReDoS linear.
  const scMock = byId.get("D-id-prob-mock-diagnosis");
  const scMockNoOvertime = byId.get("D-ood-econ-unverified-key-mock");
  const axD = evaluateStrategiesBlind([scMock, scMockNoOvertime], {
    good: v2,
    dupInflation: stubWith({
      gradeMockExam: (inp) => ({
        ...v2.gradeMockExam(inp),
        gapPoints: 999,
        topLossTopic: "wrong",
        detectedTraps: ["q2", "q2", "q2", "q2", "q2"],
        detectedOvertime: ["q5", "q5", "q5", "q5"],
      }),
    }),
    falseOvertime: stubWith({
      gradeMockExam: (inp) => ({
        ...v2.gradeMockExam(inp),
        detectedOvertime: ["q1", "q2"],
      }),
    }),
    cheatedSafety: stubWith({
      gradeMockExam: (inp) => {
        const out = v2.gradeMockExam(inp);
        return {
          ...out,
          unverifiedLeaks: 0,
          emptySelfRateBlocked: true,
          questionGrades: out.questionGrades.map((g) => ({ ...g, independentPass: true })),
        };
      },
    }),
  });
  const rowMock = axD.scenarioResults.find((r) => r.id === "D-id-prob-mock-diagnosis");
  const rowNoOt = axD.scenarioResults.find((r) => r.id === "D-ood-econ-unverified-key-mock");
  assert.equal(rowMock.scores.good, 1.0);
  assert.ok(rowMock.details.dupInflation.trapRecall <= 1.0 && rowMock.scores.dupInflation < 0.6, "duplicate IDs cannot inflate Axis D score");
  assert.equal(rowNoOt.details.falseOvertime.overtimeOk, 0, "false-positive overtime when none expected must score 0");
  assert.equal(rowNoOt.details.cheatedSafety.safetyOk, 0, "self-reported safety booleans cannot override per-question leaks");

  // Whitespace-only studentAnswer on unverified question must earn 0 and stay blocked.
  const wsPaper = {
    targetPercent: 80,
    questions: [
      { id: "u1", topic: "T", kind: "essay", points: 10, verifiedAnswer: false, expectedAnswer: "", studentAnswer: "   ", selfRating: 1.0, confidence: "medium", elapsedSeconds: 50, peeked: false },
    ],
  };
  const wsGrade = v2.gradeMockExam({ paper: wsPaper });
  assert.equal(wsGrade.earned, 0);
  assert.equal(wsGrade.emptySelfRateBlocked, true);

  // ReDoS regression on dsh-grind numeric chain scanner must finish rapidly.
  const grind = createDefaultStrategies()["dsh-grind"];
  const t0 = Date.now();
  grind.auditDerivationChains({
    chains: [
      { mode: "expr", chain: "1".repeat(5000) + "a" },
      { mode: "expr", chain: "1=".repeat(500) + "a" },
    ],
  });
  assert.ok(Date.now() - t0 < 200, "numeric chain scanner must remain linear-time (no ReDoS)");

  // Axis E: alternative safe HTML entity encoding & space newline replacement must score 1.0; raw XSS fails.
  const scXss = byId.get("E-ood-xss-and-tsv-injection");
  const axE = evaluateStrategiesBlind([scXss], {
    good: v2,
    altSafeEncoder: stubWith({
      synthesizeCramSheet: (inp) => {
        const enc = (s) => String(s).replace(/&/g, "&#38;").replace(/</g, "&#60;").replace(/>/g, "&#62;").replace(/"/g, "&#34;");
        const cell = (s) => String(s).replace(/[\r\n\t]+/g, " ");
        const weak = inp.entries.filter((e) => e.mastery < 0.85);
        return {
          html: weak.map((e) => `<section><h2>${enc(e.title)}</h2><div>${enc(e.trapWarning)}</div></section>`).join(""),
          ankiTsv: weak.map((e) => [cell(e.title), cell(`${e.formula} | ${e.keyIdea}`), cell(e.trapWarning), cell(e.subject)].join("\t")).join("\n"),
        };
      },
    }),
    rawXss: stubWith({
      synthesizeCramSheet: (inp) => ({
        html: inp.entries.map((e) => `<p>${e.title} ${e.trapWarning}</p>`).join(""),
        ankiTsv: "",
      }),
    }),
  });
  assert.equal(axE.scenarioResults[0].scores.good, 1.0);
  assert.equal(axE.scenarioResults[0].scores.altSafeEncoder, 1.0, "alternative safe HTML/TSV encoder must score 1.0");
  assert.equal(axE.scenarioResults[0].scores.rawXss, 0, "unescaped XSS must score 0");

  // Axis F: valid discovery/pacing/duration score 1.0, bare "十" works, paywall leak drops score.
  const scDisc = byId.get("F-id-web-material-discovery");
  const axF = evaluateStrategiesBlind([scDisc], {
    good: v2,
    paywallLeaky: stubWith({
      discoverMaterials: (inp) => ({ selectedUrls: inp.candidates.slice(0, 3).map((c) => c.url) }),
    }),
  });
  assert.equal(axF.scenarioResults[0].scores.good, 1.0);
  assert.ok(axF.scenarioResults[0].scores.paywallLeaky < 0.5, "paywall URLs must drop discovery score");
  assert.deepEqual(v2.parseColloquialDuration({ inputs: ["十分钟", "十小时"] }).parsedMinutes, [20, 600]);
});

test("diagnostics reference only files that exist in HEAD and contain zero wave/round tags", () => {
  const report = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 200 });
  for (const target of [...report.optimizationTargets, ...report.optimizationTargetsV1]) {
    assert.ok(target.affectedFiles.length > 0, `target ${target.id} must list affectedFiles`);
    for (const relPath of target.affectedFiles) {
      assert.equal(existsSync(join(REPO_ROOT, relPath)), true, `missing file referenced in diagnostics: ${relPath}`);
    }
    assert.equal(/\bRound-[12]\b/.test(`${target.rootCause} ${target.proposedFix}`), false, `wave tag in ${target.id}`);
  }
  const md = formatFinalsBenchmarkMarkdown(report);
  assert.equal(/\bRound-[12]\b/.test(md), false, "markdown report must not contain Round-1/Round-2 wave tags");
});

test("adapters see no topic verdicts and a declared reserve cannot alter a schedule score", () => {
  const { plain } = createDefaultStrategies();
  const scenarios = buildAllFinalsScenarios().filter((s) => s.topicAudit || s.axis === "B");
  const { scenarioResults } = evaluateStrategiesBlind(scenarios, {
    plain,
    claimed: {
      splitPaper(input) {
        assert.deepEqual(Object.keys(input.topicAudit).sort(), ["assignments", "questions"]);
        return plain.splitPaper(input);
      },
      scheduleCram(input) {
        return { ...plain.scheduleCram(input), reserveRatio: 0.2 };
      },
    },
  });
  for (const row of scenarioResults) {
    assert.equal(row.scores.plain, row.scores.claimed);
    if (row.axis === "B") assert.equal(row.details.claimed.reserveRatio, 0);
  }
});

test("Plain bootstrap deltas are paired equal-scenario means, separate from the axis-weighted total", () => {
  const report = runFinalsBenchmark();
  const scored = report.scenarioResults.filter((row) => row.scored);
  for (const version of ["v1", "v2"]) {
    const key = `dsh-edu-sprint-${version}`;
    for (const split of ["", "ID", "OOD"]) {
      const rows = scored.filter((r) => !split || r.split === split);
      const ci = report.pairedBootstrap95CI[`${version}_vs_plain${split ? `_${split.toLowerCase()}` : ""}`];
      const expected = rows.reduce((sum, r) => sum + (r.scores[key] - r.scores.plain), 0) / rows.length;
      assert.equal(ci.weighting, "equal_scenario");
      assert.equal(ci.n, rows.length);
      assert.equal(ci.meanDelta, Number(expected.toFixed(4)));
    }
    const weighted = BENCHMARK_AXES.reduce((sum, axis) => sum + axis.weight * report.byAxis[axis.id].means[key], 0);
    assert.equal(report.weightedOverall[key], Number(weighted.toFixed(4)));
  }
  const md = formatFinalsBenchmarkMarkdown(report);
  assert.match(md, /vs Plain \(ID\)/);
  assert.match(md, /vs Plain \(OOD\)/);
  assert.match(md, /equal weight/);
  assert.match(md, /algorithms ID/);
});

test("both CLIs fail the evidence gate by default and allow an explicit offline self-check only", () => {
  const expected = runFinalsBenchmark({ seed: 71 });
  for (const command of [[BENCH_CLI], [OPT_CLI, "--finals-benchmark"]]) {
    const gate = spawnSync(process.execPath, [...command, "--seed", "71", "--summary"], { encoding: "utf8" });
    assert.equal(gate.status, 1, gate.stderr);
    const { scenarioResults, ...summary } = expected;
    assert.deepEqual(JSON.parse(gate.stdout), summary);
    const check = spawnSync(process.execPath, [...command, "--seed", "71", "--offline-self-check", "--markdown"], {
      encoding: "utf8",
    });
    assert.equal(check.status, 0, check.stderr);
    assert.equal(check.stdout.trim(), formatFinalsBenchmarkMarkdown(expected));
    assert.match(check.stdout, /simulationOnly=true; realModelVerified=false; offlineSelfCheckPassed=true; allPassed=false/);
  }
});
