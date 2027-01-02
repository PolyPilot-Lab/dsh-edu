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

test("finals benchmark is strictly deterministic for a given seed and covers all 6 axes & 8 subjects in ID + OOD", () => {
  const scenarios = buildAllFinalsScenarios();
  assert.equal(scenarios.length, 46);

  const run1 = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 400 });
  const run2 = runFinalsBenchmark({ seed: 2027, bootstrapSamples: 400 });
  assert.deepEqual(run1, run2, "identical seed must produce byte-identical benchmark output");

  assert.equal(run1.idScenarios, 23);
  assert.equal(run1.oodScenarios, 23);
  assert.deepEqual(Object.keys(run1.byAxis), BENCHMARK_AXES.map((a) => a.id));
  assert.deepEqual(Object.keys(run1.bySubject), [...BENCHMARK_SUBJECTS]);

  for (const sub of BENCHMARK_SUBJECTS) {
    assert.ok(run1.bySubject[sub].idCount >= 1, `subject ${sub} missing ID coverage`);
    assert.ok(run1.bySubject[sub].oodCount >= 1, `subject ${sub} missing OOD coverage`);
  }
});

test("anti-benchmaxxing invariants enforce honest dsh-Grind leads, OOD separation, and non-trivial variance", () => {
  const report = runFinalsBenchmark({ seed: 2027 });
  const inv = report.antiBenchmaxInvariants;

  assert.equal(inv.disjointIdOod, true);
  assert.equal(inv.balancedIdOod, true);
  assert.equal(inv.all8SubjectsInBothIdAndOod, true);
  assert.equal(inv.nonTrivialVarianceAcrossAllSystems, true);
  assert.equal(inv.honestGrindLeadsExposed, true);
  assert.equal(inv.allPassed, true);

  // Honesty check: dsh-Grind MUST genuinely lead on 2-col layout, multi-paper bundle, web discovery, OCR/crop & pacing!
  assert.ok(report.byAxis.F.sprintVsGrindDelta < -0.5, `expected honest Axis F deficit, got ${report.byAxis.F.sprintVsGrindDelta}`);
  for (const expectedGrindWin of [
    "A-id-phys-2col",
    "A-id-circuits-multipaper",
    "A-ood-econ-2col-multipaper",
    "F-id-web-material-discovery",
    "F-id-live-pacing-controls",
    "F-id-visual-crop-and-ocr",
  ]) {
    assert.ok(
      inv.grindLeadsScenarioIds.includes(expectedGrindWin),
      `expected dsh-Grind to honestly lead on ${expectedGrindWin}`,
    );
  }

  // Genuine overall & OOD lift with statistically significant paired bootstrap 95% CI > 0
  assert.ok(report.weightedOverall["dsh-edu-sprint"] > report.weightedOverall["dsh-edu-base"]);
  assert.ok(report.weightedOverall["dsh-edu-sprint"] > report.weightedOverall["dsh-grind"]);
  assert.ok(report.weightedOverall["dsh-edu-sprint"] > report.weightedOverall.plain);
  assert.ok(report.pairedBootstrap95CI.overall_sprint_vs_plain.ciLow > 0);
  assert.ok(report.pairedBootstrap95CI.overall_sprint_vs_base.ciLow > 0);
  assert.ok(report.pairedBootstrap95CI.overall_sprint_vs_grind.ciLow > 0);
  assert.ok(report.pairedBootstrap95CI.ood_sprint_vs_grind.ciLow > 0);

  // Every scenario score must stay finite and within [0, 1]
  for (const row of report.scenarioResults) {
    for (const sys of BENCHMARK_SYSTEMS) {
      const s = row.scores[sys];
      assert.ok(typeof s === "number" && Number.isFinite(s) && s >= 0 && s <= 1, `${row.id}/${sys} out of range: ${s}`);
    }
  }
});

test("automatic deficit diagnostic report surfaces actionable ranked optimization targets", () => {
  const report = runFinalsBenchmark({ seed: 2027 });
  assert.ok(report.optimizationTargets.length >= 5);

  const ids = new Set(report.optimizationTargets.map((t) => t.id));
  for (const required of [
    "web_material_discovery",
    "visual_crop_ocr",
    "native_live_pacing_ui",
    "2col_multipaper_split",
    "inline_spoiler_and_solution_truncation",
    "cross_subject_marginal_allocator",
  ]) {
    assert.ok(ids.has(required), `missing expected deficit target: ${required}`);
  }

  // Verify priority ordering is monotonically non-increasing
  for (let i = 1; i < report.optimizationTargets.length; i++) {
    assert.ok(
      report.optimizationTargets[i - 1].priorityScore >= report.optimizationTargets[i].priorityScore,
      "optimizationTargets must be sorted descending by priorityScore",
    );
  }

  for (const target of report.optimizationTargets) {
    assert.ok(target.affectedFiles.length > 0);
    assert.ok(target.failingScenarios.length > 0);
    assert.ok(target.rootCause.length > 10);
    assert.ok(target.proposedFix.length > 10);
  }

  const md = formatFinalsBenchmarkMarkdown(report);
  assert.ok(md.includes("## Overall & Per-Axis Comparison"));
  assert.ok(md.includes("## Paired Bootstrap 95% Confidence Intervals"));
  assert.ok(md.includes("## Ranked Deficits & Next Optimization Targets"));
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
