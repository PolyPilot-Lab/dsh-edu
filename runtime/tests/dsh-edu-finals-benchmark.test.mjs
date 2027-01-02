import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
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

test("finals benchmark is strictly deterministic and covers all 6 axes & 8 subjects in balanced ID + OOD", () => {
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

  for (const sub of BENCHMARK_SUBJECTS) {
    assert.ok(run1.bySubject[sub].idCount >= 1, `subject ${sub} missing ID coverage`);
    assert.ok(run1.bySubject[sub].oodCount >= 1, `subject ${sub} missing OOD coverage`);
  }
});

test("anonymization and permutation invariance mathematically proves zero system-name scoring", () => {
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
      assert.equal(
        rAnon.scores[opaqueId],
        rOrig.scores[realId],
        `score mismatch on ${rOrig.id} when renaming ${realId} -> ${opaqueId}`,
      );
    }
  }
});

test("every strategy receives deep-frozen, identical symmetric inputs on all 46 scenarios (incl. 260-page exam)", () => {
  const scenarios = buildAllFinalsScenarios();
  const baseStrategies = createDefaultStrategies();
  const capturedInputs = new Map(); // scenarioIdx -> Map(sysKey -> input)

  const spiedStrategies = {};
  for (const [sysKey, impl] of Object.entries(baseStrategies)) {
    const wrapped = {};
    for (const [fnName, fn] of Object.entries(impl)) {
      wrapped[fnName] = (input) => {
        assert.equal(Object.isFrozen(input), true, `input passed to ${sysKey}.${fnName} must be frozen`);
        const key = `${fnName}:${capturedInputs.get(sysKey)?.length || 0}`;
        if (!capturedInputs.has(sysKey)) capturedInputs.set(sysKey, []);
        capturedInputs.get(sysKey).push({ fnName, input, key });
        return fn(input);
      };
    }
    spiedStrategies[sysKey] = wrapped;
  }

  const run = evaluateStrategiesBlind(scenarios, spiedStrategies, { seed: 2027 });
  assert.equal(run.symmetricInputsVerified, true);

  const sysKeys = Object.keys(baseStrategies);
  const count = capturedInputs.get(sysKeys[0]).length;
  assert.equal(count, 46, "every strategy must be invoked once per scenario");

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

test("hardened antiBenchmaxInvariants.allPassed rejects missing plain, missing/small OOD, asymmetric inputs, and system-name hooks", () => {
  const fullScenarios = buildAllFinalsScenarios();
  const fullStrategies = createDefaultStrategies();

  // 1. Missing plain baseline -> MUST FAIL
  const { plain: _omitPlain, ...noPlainStrategies } = fullStrategies;
  const rNoPlain = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 100, strategies: noPlainStrategies });
  assert.equal(rNoPlain.antiBenchmaxInvariants.hasRealPlainBaseline, false);
  assert.equal(rNoPlain.antiBenchmaxInvariants.allPassed, false);

  // 2. Degenerate plain baseline identical to candidate -> MUST FAIL
  const rSamePlain = runFinalsBenchmark({
    seed: 2027,
    bootstrapSamples: 100,
    strategies: { ...fullStrategies, plain: fullStrategies["dsh-edu-sprint-v2"] },
  });
  assert.equal(rSamePlain.antiBenchmaxInvariants.hasRealPlainBaseline, false);
  assert.equal(rSamePlain.antiBenchmaxInvariants.allPassed, false);

  // 3. Empty OOD split (ID-only scenarios) -> MUST FAIL
  const idOnlyScenarios = fullScenarios.filter((s) => s.split === "ID");
  const rNoOod = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 100, scenarios: idOnlyScenarios });
  assert.equal(rNoOod.antiBenchmaxInvariants.hasValidOodSplit, false);
  assert.equal(rNoOod.antiBenchmaxInvariants.allPassed, false);

  // 4. Asymmetric input mutation for one system -> MUST FAIL
  const rAsym = runFinalsBenchmark({
    seed: 2027,
    bootstrapSamples: 100,
    inputTransformForTest: (sc, sysKey, baseInput) =>
      sc.id === "A-ood-calc-thick-book-trap" && sysKey === "dsh-grind"
        ? Object.freeze({ ...baseInput, pageCount: 999 })
        : baseInput,
  });
  assert.equal(rAsym.antiBenchmaxInvariants.symmetricInputsVerified, false);
  assert.equal(rAsym.antiBenchmaxInvariants.allPassed, false);

  // 5. System-name-dependent scorer tampering -> MUST FAIL blindScoringVerified
  const rRigged = runFinalsBenchmark({
    seed: 2027,
    bootstrapSamples: 100,
    scoreHookForTest: (_sc, sysKey, rawScore) => (sysKey === "dsh-edu-sprint-v2" ? Math.min(1, rawScore + 0.15) : rawScore),
  });
  assert.equal(rRigged.antiBenchmaxInvariants.blindScoringVerified, false);
  assert.equal(rRigged.antiBenchmaxInvariants.allPassed, false);

  // 6. Missing comparator (dsh-grind) -> MUST FAIL
  const { "dsh-grind": _omitGrind, ...noGrindStrategies } = fullStrategies;
  const rNoGrind = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 100, strategies: noGrindStrategies });
  assert.equal(rNoGrind.antiBenchmaxInvariants.honestComparatorLeadsExposed, false);
  assert.equal(rNoGrind.antiBenchmaxInvariants.allPassed, false);
});

test("Round-1 vs Round-2 progression shows statistically significant lift while honestly preserving remaining dsh-Grind leads", () => {
  const report = runFinalsBenchmark({ seed: 2027 });
  const inv = report.antiBenchmaxInvariants;
  assert.equal(inv.allPassed, true, `expected allPassed, got ${JSON.stringify(inv)}`);

  // Round-1 honest baseline still exposes dsh-Grind leads on >= 6 scenarios and Axis F < 0
  assert.ok(inv.v1GrindLeadsScenarioIds.length >= 6);
  assert.ok(report.byAxis.F.v1VsGrindDelta < -0.5);

  // Round-2 (v2) closes Axes A, B, and F deficits cleanly over Round-1 (v1)
  assert.ok(report.byAxis.A.means["dsh-edu-sprint-v2"] > report.byAxis.A.means["dsh-edu-sprint-v1"] + 0.15);
  assert.ok(report.byAxis.B.means["dsh-edu-sprint-v2"] > report.byAxis.B.means["dsh-edu-sprint-v1"]);
  assert.ok(report.byAxis.F.means["dsh-edu-sprint-v2"] > report.byAxis.F.means["dsh-edu-sprint-v1"] + 0.45);
  assert.ok(report.weightedOverall["dsh-edu-sprint-v2"] > report.weightedOverall["dsh-edu-sprint-v1"]);
  assert.ok(report.weightedOverall["dsh-edu-sprint-v2"] > report.weightedOverall["dsh-grind"]);
  assert.ok(report.pairedBootstrap95CI.v2_vs_v1.ciLow > 0);
  assert.ok(report.pairedBootstrap95CI.v2_vs_grind.ciLow > 0);
  assert.ok(report.pairedBootstrap95CI.v2_vs_grind_ood.ciLow > 0);

  // Honesty check: even after Round-2, dsh-Grind STILL honestly leads on real unclosed gaps (VLM OCR / cross-page spill / Obsidian+workspace)
  assert.ok(inv.v2GrindLeadsScenarioIds.includes("F-id-visual-crop-and-ocr"));
  assert.ok(inv.v2GrindLeadsScenarioIds.includes("F-ood-2col-figure-spill"));
  assert.ok(inv.v2GrindLeadsScenarioIds.includes("F-ood-obsidian-and-workspace-batch"));

  // Every score stays finite in [0, 1]
  for (const row of report.scenarioResults) {
    for (const sys of BENCHMARK_SYSTEMS) {
      const s = row.scores[sys];
      assert.ok(typeof s === "number" && Number.isFinite(s) && s >= 0 && s <= 1, `${row.id}/${sys} out of range: ${s}`);
    }
  }

  const md = formatFinalsBenchmarkMarkdown(report);
  assert.ok(md.includes("Sprint-v1"));
  assert.ok(md.includes("Sprint-v2"));
  assert.ok(md.includes("## Remaining Honest Deficits After Round-2"));
});

test("direct CLI and edu-opt-cli --finals-benchmark emit valid JSON & Markdown with exit code 0", () => {
  const rawDirect = execFileSync(process.execPath, [BENCH_CLI, "--summary", "--seed", "2027"], {
    encoding: "utf8",
  });
  const parsedDirect = JSON.parse(rawDirect);
  assert.equal(parsedDirect.seed, 2027);
  assert.equal(parsedDirect.totalScenarios, 46);
  assert.equal(parsedDirect.antiBenchmaxInvariants.allPassed, true);

  const rawViaOpt = execFileSync(process.execPath, [OPT_CLI, "--finals-benchmark", "--summary", "--seed", "2027"], {
    encoding: "utf8",
  });
  const parsedViaOpt = JSON.parse(rawViaOpt);
  assert.deepEqual(parsedViaOpt.weightedOverall, parsedDirect.weightedOverall);
  assert.deepEqual(parsedViaOpt.byAxis, parsedDirect.byAxis);

  const rawMd = execFileSync(process.execPath, [OPT_CLI, "--finals-benchmark", "--markdown", "--seed", "2027"], {
    encoding: "utf8",
  });
  assert.ok(rawMd.includes("Weighted Overall"));
});
