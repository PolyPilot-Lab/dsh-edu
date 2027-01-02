import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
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
const BENCH_CLI = join(HERE, "../edu-opt/finals-benchmark.mjs");
const OPT_CLI = join(HERE, "../edu-opt/edu-opt-cli.mjs");

test("FSRS-5 forgetting curve physics hits exact R(S, S) = 0.9 anchor and respects lapse vs recall dynamics", () => {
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

test("self-reported capability flags cannot buy points without artifacts or transitions", () => {
  const flags = {
    hasCloze: true, hasA4Html: true, hasAnkiTsv: true, hasUiWiring: true, filtersWeakFirst: true,
    hasFirstStepAndTrap: true, promptGuardPresent: true, emittedCount: 18, promptInstructionOnly: 1,
    nativeUiChips: 1, hasVerifiedCatalog: true, atomicRename: true, persistsExamAndFsrs: true,
    leakedToHostB: false, hasPreservedAnswers: true, escalatedAfterPeek: true, escalatedAfterOrig: true,
    clearedAfterTwoFresh: true, cappedRatingOnPeek: true, multiSourceScore: 1,
  };
  const scenarios = buildAllFinalsScenarios().filter((s) =>
    s.axis === "E" || s.axis === "F" || s.kind === "mock_exam" || s.kind === "peek_then_recover");
  const stub = (out) => Object.fromEntries(Object.keys(createDefaultStrategies().plain).map((key) => [key, () => out]));
  const { scenarioResults } = evaluateStrategiesBlind(scenarios, { blank: stub({}), claims: stub(flags) });
  for (const row of scenarioResults.filter((r) => r.scored)) {
    assert.equal(row.scores.blank, 0, row.id);
    assert.equal(row.scores.claims, 0, row.id);
  }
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
