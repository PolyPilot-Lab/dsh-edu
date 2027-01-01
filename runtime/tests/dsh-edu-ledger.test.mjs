import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { RETEST_INTERVAL_DAYS, loadLedger, runCommand, verifyMath } from "../../app/assets/skills/dsh-edu/ledger.mjs";

const LEDGER_SCRIPT = join(dirname(fileURLToPath(import.meta.url)), "../../app/assets/skills/dsh-edu/ledger.mjs");

function withTmpLedger(fn) {
  const dir = mkdtempSync(join(tmpdir(), "dsh-edu-ledger-"));
  const filePath = join(dir, "ledger.json");
  try {
    fn(filePath, dir);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test("unassisted first pass marks independent_pass directly", () => {
  withTmpLedger((filePath) => {
    const res = runCommand(["check", "--key", "高数/复习卷-T1", "--result", "independent_pass", "--session", "s1"], {
      filePath,
      now: "2026-12-31T10:00:00Z",
    });
    assert.equal(res.ok, true);
    assert.equal(res.item.status, "independent_pass");
    assert.equal(res.item.assisted, false);
  });
});

test("assisted or viewed attempt blocks direct independent_pass until unseen variant passes unassisted", () => {
  withTmpLedger((filePath) => {
    // 1. Assisted item cannot pass on same key, and retest-start bypass does not exist.
    const a = runCommand(["assist", "--key", "高数/复习卷-T2", "--note", "链式求导卡步"], {
      filePath,
      now: "2026-12-31T10:01:00Z",
    });
    assert.equal(a.ok, true);
    assert.equal(a.item.status, "assisted_or_gap");
    assert.equal(a.item.assisted, true);

    const noBypass = runCommand(["retest-start", "--key", "高数/复习卷-T2"], { filePath });
    assert.equal(noBypass.ok, false);

    const blocked = runCommand(["check", "--key", "高数/复习卷-T2", "--result", "independent_pass"], {
      filePath,
      now: "2026-12-31T10:02:00Z",
    });
    assert.equal(blocked.ok, false);
    assert.equal(blocked.blocked, "assisted_attempt");
    assert.equal(blocked.item.status, "assisted_or_gap");

    // 2. Viewing answer/source on unattempted item also blocks direct independent_pass on same key.
    runCommand(["view", "--key", "高数/复习卷-T3", "--source", "原卷P1"], {
      filePath,
      now: "2026-12-31T10:03:00Z",
    });
    const blockedAfterView = runCommand(["pass", "--key", "高数/复习卷-T3"], {
      filePath,
      now: "2026-12-31T10:04:00Z",
    });
    assert.equal(blockedAfterView.ok, false);
    assert.equal(blockedAfterView.blocked, "assisted_attempt");
    assert.equal(blockedAfterView.item.status, "viewed");

    // 3. Passing a distinct unseen variant clears both the variant and the original pending item cleanly.
    const variantPass = runCommand(
      [
        "check",
        "--key",
        "高数/复习卷-T2-变式1",
        "--result",
        "independent_pass",
        "--variant-of",
        "高数/复习卷-T2",
        "--structure",
        "复合指数求导",
      ],
      { filePath, now: "2026-12-31T10:05:00Z" },
    );
    assert.equal(variantPass.ok, true);
    assert.equal(variantPass.item.status, "independent_pass");
    assert.equal(variantPass.item.variantOf, "高数/复习卷-T2");

    // Re-checking the already cleared original item must NOT regress back to assisted_or_gap.
    const recheck = runCommand(["check", "--key", "高数/复习卷-T2", "--result", "independent_pass"], {
      filePath,
      now: "2026-12-31T10:06:00Z",
    });
    assert.equal(recheck.ok, true);
    assert.equal(recheck.item.status, "independent_pass");
    assert.equal(recheck.item.assisted, false);

    // Only T3 remains pending.
    const pending = runCommand(["list", "--subject", "高数", "--pending"], { filePath });
    assert.deepEqual(
      pending.items.map((x) => x.key),
      ["高数/复习卷-T3"],
    );
  });
});

test("essay self-check works after unassisted answer, blocks after prior view/assist, and handles self-check flags safely", () => {
  withTmpLedger((filePath) => {
    // Unassisted essay answer followed by self-check -> self_checked (never independent_pass).
    const okCheck = runCommand(["check", "--key", "公共决策/第2页-案例1", "--result", "self_checked", "--source", "讲义P2"], {
      filePath,
      now: "2026-12-31T10:01:00Z",
    });
    assert.equal(okCheck.ok, true);
    assert.equal(okCheck.item.status, "self_checked");

    runCommand(["missing", "--key", "公共决策/第4章", "--note", "仅目录缺正文"], {
      filePath,
      now: "2026-12-31T10:02:00Z",
    });

    // Assisted essay stays assisted_or_gap even if user taps self_checked.
    runCommand(["assist", "--key", "公共决策/第3页-案例2"], { filePath, now: "2026-12-31T10:03:00Z" });
    const assistedSelf = runCommand(["check", "--key", "公共决策/第3页-案例2", "--result", "self_checked"], {
      filePath,
      now: "2026-12-31T10:04:00Z",
    });
    assert.equal(assistedSelf.ok, true);
    assert.equal(assistedSelf.item.status, "assisted_or_gap");

    // Viewed-before-answering essay also stays assisted_or_gap.
    runCommand(["view", "--key", "公共决策/第5页-案例3"], { filePath, now: "2026-12-31T10:05:00Z" });
    const viewedSelf = runCommand(["self-check", "--key", "公共决策/第5页-案例3", "--result", "ok", "--session", "--note", "已先翻页"], {
      filePath,
      now: "2026-12-31T10:06:00Z",
    });
    assert.equal(viewedSelf.ok, true);
    assert.equal(viewedSelf.item.status, "assisted_or_gap");
    assert.equal(viewedSelf.item.note, "已先翻页");

    const all = runCommand(["list", "--subject", "公共决策"], { filePath });
    assert.deepEqual(
      all.items.map((x) => x.key),
      ["公共决策/第2页-案例1", "公共决策/第4章", "公共决策/第3页-案例2", "公共决策/第5页-案例3"],
    );
    const pending = runCommand(["list", "--subject", "公共决策", "--pending"], { filePath });
    assert.deepEqual(
      pending.items.map((x) => x.key),
      ["公共决策/第4章", "公共决策/第3页-案例2", "公共决策/第5页-案例3"],
    );
    assert.equal(all.latest.key, "公共决策/第5页-案例3");
  });
});

test("CLI entrypoint executes via relative path and symlink path with spaces/CJK", () => {
  withTmpLedger((filePath, dir) => {
    const outRel = execFileSync(process.execPath, ["./ledger.mjs", "assist", "--key", "线代/第1题"], {
      cwd: dirname(LEDGER_SCRIPT),
      env: { ...process.env, DSH_EDU_LEDGER: filePath },
      encoding: "utf8",
    });
    const parsedRel = JSON.parse(outRel);
    assert.equal(parsedRel.ok, true);
    assert.equal(parsedRel.item.assisted, true);

    const linkPath = join(dir, "学习 链接.mjs");
    symlinkSync(LEDGER_SCRIPT, linkPath);
    const outLink = execFileSync(process.execPath, [linkPath, "list", "--pending"], {
      cwd: dir,
      env: { ...process.env, DSH_EDU_LEDGER: filePath },
      encoding: "utf8",
    });
    const parsedLink = JSON.parse(outLink);
    assert.equal(parsedLink.ok, true);
    assert.equal(parsedLink.count, 1);
  });
});


test("spaced-retest scheduling (1d->3d->7d->14d), fail reset, and list --due", () => {
  withTmpLedger((filePath) => {
    assert.deepEqual([...RETEST_INTERVAL_DAYS], [1, 3, 7, 14]);

    // First independent_pass schedules stage 0 -> +1 day.
    const p0 = runCommand(["pass", "--key", "高数/微积分-T1", "--session", "s1"], {
      filePath,
      now: "2026-12-01T10:00:00Z",
    });
    assert.equal(p0.ok, true);
    assert.equal(p0.item.reviewStage, 0);
    assert.equal(p0.item.nextReviewAt, "2026-12-02T10:00:00.000Z");

    // Not due yet 1 second before deadline; due right at deadline.
    const beforeDue = runCommand(["list", "--due", "--now", "2026-12-02T09:59:59Z"], { filePath });
    assert.equal(beforeDue.ok, true);
    assert.equal(beforeDue.count, 0);

    const atDue = runCommand(["list", "--due", "--now", "2026-12-02T10:00:00Z"], { filePath });
    assert.equal(atDue.ok, true);
    assert.deepEqual(
      atDue.items.map((x) => x.key),
      ["高数/微积分-T1"],
    );

    // Retest pass #1: stage 0 -> 1 (+3 days)
    const r1 = runCommand(["retest", "--key", "高数/微积分-T1", "--result", "pass", "--now", "2026-12-02T10:00:00Z"], {
      filePath,
    });
    assert.equal(r1.ok, true);
    assert.equal(r1.item.reviewStage, 1);
    assert.equal(r1.item.nextReviewAt, "2026-12-05T10:00:00.000Z");

    // Retest pass #2: stage 1 -> 2 (+7 days)
    const r2 = runCommand(["retest", "--key", "高数/微积分-T1", "--result", "pass", "--now", "2026-12-05T10:00:00Z"], {
      filePath,
    });
    assert.equal(r2.ok, true);
    assert.equal(r2.item.reviewStage, 2);
    assert.equal(r2.item.nextReviewAt, "2026-12-12T10:00:00.000Z");

    // Retest pass #3: stage 2 -> 3 (+14 days)
    const r3 = runCommand(["retest", "--key", "高数/微积分-T1", "--result", "pass", "--now", "2026-12-12T10:00:00Z"], {
      filePath,
    });
    assert.equal(r3.ok, true);
    assert.equal(r3.item.reviewStage, 3);
    assert.equal(r3.item.nextReviewAt, "2026-12-26T10:00:00.000Z");

    // Retest pass #4 stays capped at stage 3 (+14 days)
    const r4 = runCommand(["retest", "--key", "高数/微积分-T1", "--result", "pass", "--now", "2026-12-26T10:00:00Z"], {
      filePath,
    });
    assert.equal(r4.ok, true);
    assert.equal(r4.item.reviewStage, 3);
    assert.equal(r4.item.nextReviewAt, "2027-01-09T10:00:00.000Z");

    // Retest fail resets to needs_review + stage 0 and removes nextReviewAt.
    const rf = runCommand(
      [
        "retest",
        "--key",
        "高数/微积分-T1",
        "--result",
        "fail",
        "--mistake",
        "积分换元上下限忘改",
        "--now",
        "2027-01-09T10:00:00Z",
      ],
      { filePath },
    );
    assert.equal(rf.ok, true);
    assert.equal(rf.item.status, "needs_review");
    assert.equal(rf.item.reviewStage, 0);
    assert.equal(rf.item.nextReviewAt, undefined);
    assert.equal(rf.item.mistake, "积分换元上下限忘改");

    // Failed item is no longer listed in --due (it is now in --pending).
    const dueAfterFail = runCommand(["list", "--due", "--now", "2027-02-01T00:00:00Z"], { filePath });
    assert.equal(dueAfterFail.count, 0);

    // Anti-self-deception guardrail: retest --result pass cannot bypass assisted/viewed/needs_review.
    const blockedNeedsReview = runCommand(["retest", "--key", "高数/微积分-T1", "--result", "pass"], { filePath });
    assert.equal(blockedNeedsReview.ok, false);
    assert.equal(blockedNeedsReview.blocked, "not_independent_pass");

    runCommand(["assist", "--key", "高数/微积分-T2"], { filePath, now: "2027-01-09T10:00:00Z" });
    const blockedAssisted = runCommand(["retest", "--key", "高数/微积分-T2", "--result", "pass"], { filePath });
    assert.equal(blockedAssisted.ok, false);
    assert.equal(blockedAssisted.blocked, "assisted_attempt");

    // Invalid --now is rejected cleanly.
    const badNow = runCommand(["list", "--due", "--now", "not-a-date"], { filePath });
    assert.equal(badNow.ok, false);
  });
});

test("persists sourceRef, boardId, and mistake metadata while keeping v: 1 schema", () => {
  withTmpLedger((filePath) => {
    const a = runCommand(
      [
        "assist",
        "--key",
        "线代/特征值-T5",
        "--source",
        "期末冲刺卷",
        "--source-ref",
        "同济线代P118-例4",
        "--board-id",
        "board_eigen_5",
        "--mistake",
        "特征多项式展开漏负号",
        "--note",
        "二阶子式符号错",
      ],
      { filePath, now: "2026-12-31T10:00:00Z" },
    );
    assert.equal(a.ok, true);
    assert.equal(a.item.sourceRef, "同济线代P118-例4");
    assert.equal(a.item.boardId, "board_eigen_5");
    assert.equal(a.item.mistake, "特征多项式展开漏负号");

    const disk = loadLedger(filePath);
    assert.equal(disk.v, 1);
    assert.equal(disk.items[0].sourceRef, "同济线代P118-例4");
    assert.equal(disk.items[0].boardId, "board_eigen_5");
    assert.equal(disk.items[0].mistake, "特征多项式展开漏负号");
  });
});

test("verify-math checks missing roots and branch changes beyond ordinary samples", () => {
  assert.equal(verifyMath("x=0", "x^2/x=0").equivalent, false);
  assert.equal(verifyMath("x^2/x=0", "x=0").equivalent, false);
  assert.equal(verifyMath("x=37", "(x-37)^2/(x-37)=0").equivalent, false);
  assert.equal(verifyMath("x=2", "(2*x-4)^2/(2*x-4)=0").equivalent, false);
  assert.equal(verifyMath("x=0", "x^2*x^-1=0").equivalent, false);
  assert.notEqual(verifyMath("x", "x^2/x").equivalent, true);
  assert.notEqual(verifyMath("x^2-2=0", "(x^2-2)^2/(x^2-2)=0").equivalent, true);
  assert.equal(verifyMath("1/x=1", "2/x=2").equivalent, true);
  assert.equal(verifyMath("x", "abs(x+10)-10").equivalent, false);
  assert.equal(verifyMath("x", "abs(x+3000)-3000").equivalent, false);
  assert.equal(verifyMath("x", "sqrt((x+23)^2)-23").equivalent, false);
  assert.notEqual(verifyMath("x", "abs(x+y+100)-100-y").equivalent, true);
  assert.equal(verifyMath("sqrt((x+23)^2)", "abs(x+23)").equivalent, true);
});

test("equations must keep their sampled ratio across a shared absolute-value boundary", () => {
  // Exactly one equation in each pair has the root -11, outside the sample range.
  for (const [a, b] of [
    ["abs(x+10)=1", "2*abs(x+10)=x+11"],
    ["3*abs(x+10)=3", "2*abs(x+10)=x+11"],
    ["abs(x+10)=x+10", "(abs(x+10)-(x+10))*(x+11)=0"],
  ]) {
    assert.equal(verifyMath(a, b).equivalent, null);
    assert.equal(verifyMath(b, a).equivalent, null);
  }
  assert.equal(verifyMath("3*abs(x+10)=3", "2*abs(x+10)=2").equivalent, true);
  assert.equal(verifyMath("2=2*abs(x+10)", "3*abs(x+10)=3").equivalent, true);
  assert.equal(verifyMath("abs(x+10)=abs(x+10)", "2*abs(x+10)=2*abs(x+10)").equivalent, true);
});

test("verify-math handles exact BigInt rationals, percentages, algebraic sampling, equations, and rejects malicious input safely", () => {
  // 1. Exact BigInt rationals, decimals & percentages
  assert.equal(verifyMath("1/2", "0.5").equivalent, true);
  assert.equal(verifyMath("50%", "1/2").equivalent, true);
  assert.equal(verifyMath("12.5%", "1/8").equivalent, true);
  assert.equal(verifyMath("0.1 + 0.2", "0.3").equivalent, true);
  assert.equal(verifyMath("0.1 + 0.2", "0.3").reason, "exact_rational_equal");
  assert.equal(verifyMath("-3/6", "-0.5").equivalent, true);
  assert.equal(verifyMath("2^-3", "1/8").equivalent, true);
  assert.equal(verifyMath("(1/3) + (1/6)", "50%").equivalent, true);
  assert.equal(verifyMath("2/3", "0.67").equivalent, false);
  assert.equal(verifyMath("1/3", "33%").equivalent, false);

  // 2. Constants & transcendental expressions
  assert.equal(verifyMath("sin(pi/6)", "1/2").equivalent, true);
  assert.equal(verifyMath("tan(pi/4)", "1").equivalent, true);
  assert.equal(verifyMath("ln(e^2)", "2").equivalent, true);
  assert.equal(verifyMath("exp(0)", "1").equivalent, true);
  assert.equal(verifyMath("sqrt(8)", "2*sqrt(2)").equivalent, true);
  assert.equal(verifyMath("2e - 1", "2*e - 1").equivalent, true);
  assert.equal(verifyMath("sqrt(2)", "1.414").equivalent, false);

  // 3. Algebraic 15-point equivalence (single & multi-variable, trig, log, exp, LaTeX frac)
  assert.equal(verifyMath("(x + 1)^2", "x^2 + 2x + 1").equivalent, true);
  assert.equal(verifyMath("(x - 1)(x + 1)", "x^2 - 1").equivalent, true);
  assert.equal(verifyMath("sin(x)^2 + cos(x)^2", "1").equivalent, true);
  assert.equal(verifyMath("sin^2(x) + cos^2(x)", "1").equivalent, true);
  assert.equal(verifyMath("exp(2*x)", "e^(2x)").equivalent, true);
  assert.equal(verifyMath("ln(x*e)", "ln(x) + 1").equivalent, true);
  assert.equal(verifyMath("\\frac{x^2 - 1}{x - 1}", "x + 1").equivalent, true);
  assert.equal(verifyMath("2x + 3y", "3y + 2x").equivalent, true);
  assert.equal(verifyMath("sqrt(x^2)", "x").equivalent, false);
  assert.equal(verifyMath("x^2 + 1", "x^2 + 2").equivalent, false);
  assert.equal(verifyMath("x", "y").equivalent, false);

  // 4. Equations (lhs = rhs)
  assert.equal(verifyMath("y = 2x - 1", "y - 1 = 2(x - 1)").equivalent, true);
  assert.equal(verifyMath("y = 2x - 1", "2x - y = 1").equivalent, true);
  assert.equal(verifyMath("2x + 4y = 6", "x + 2y = 3").equivalent, true);
  assert.equal(verifyMath("x = 1/2", "2x = 100%").equivalent, true);
  assert.equal(verifyMath("x^2 - 1 = 0", "(x - 1)(x + 1) = 0").equivalent, true);
  assert.equal(verifyMath("y = 2x - 1", "y = 2x + 1").equivalent, false);
  assert.equal(verifyMath("x = 1", "y = 1").equivalent, false);
  assert.equal(verifyMath("y = 2x - 1", "2x - 1").equivalent, false);
  assert.equal(verifyMath("y = 2x - 1", "2x - 1").reason, "equation_vs_expression");
  assert.equal(verifyMath("a = b = c", "a = b").equivalent, null);

  // 5. CLI command integration (including negative leading expressions)
  const cliRes = runCommand(["verify-math", "--expected", "-1/2", "--actual", "-50%"]);
  assert.equal(cliRes.ok, true);
  assert.equal(cliRes.equivalent, true);

  const subOut = execFileSync(
    process.execPath,
    [LEDGER_SCRIPT, "verify-math", "--expected", "y = 2x - 1", "--actual", "y - 1 = 2(x - 1)"],
    { encoding: "utf8" },
  );
  const subParsed = JSON.parse(subOut);
  assert.equal(subParsed.ok, true);
  assert.equal(subParsed.equivalent, true);

  // 6. Safe rejection of malicious / injection / DoS strings (never executes code)
  const malicious = [
    "process.exit(1)",
    "require('fs').readFileSync('/etc/passwd')",
    "(() => 1)()",
    "eval('1+1')",
    "new Function('return 1')()",
    "1; console.log('pwned')",
    "globalThis.constructor",
    "${process.exit(1)}",
    "(".repeat(120) + "1" + ")".repeat(120),
    "1+".repeat(300) + "1",
    "2^(999999999)",
  ];
  for (const payload of malicious) {
    const res = verifyMath("1", payload);
    assert.equal(res.ok, true, `payload should return structured ok:true: ${payload}`);
    assert.equal(res.equivalent, null, `payload must not evaluate as true/false: ${payload}`);
    assert.equal(typeof res.reason, "string");
    assert.ok(res.reason.length > 0);
  }
});

test("verifyMath rejects domain mismatches, power overflow/underflow false positives, false constant equations, rational overflow, and supports inverse trig", () => {
  // 1. Domain mismatch (oneValidOnly > 0)
  const lnRes = verifyMath("ln(x)", "ln(abs(x))");
  assert.equal(lnRes.equivalent, false);
  assert.equal(lnRes.reason, "domain_mismatch");

  const sqrtSqRes = verifyMath("sqrt(x)^2", "x");
  assert.equal(sqrtSqRes.equivalent, false);
  assert.equal(sqrtSqRes.reason, "domain_mismatch");

  const sqrtEqRes = verifyMath("sqrt(x) = 2", "sqrt(abs(x)) = 2");
  assert.equal(sqrtEqRes.equivalent, false);
  assert.equal(sqrtEqRes.reason, "domain_mismatch");

  // Same-domain identities remain equivalent.
  assert.equal(verifyMath("ln(x*e)", "ln(x) + 1").equivalent, true);
  assert.equal(verifyMath("sqrt(x^2)", "abs(x)").equivalent, true);

  // 2. Power overflow/underflow false positives
  assert.notEqual(verifyMath("x^1000", "0").equivalent, true);
  assert.notEqual(verifyMath("x^1000 = 0", "0 = 0").equivalent, true);
  assert.equal(verifyMath("x^5000", "0").equivalent, null);
  assert.equal(verifyMath("x^5000 = 0", "0 = 0").equivalent, null);
  assert.equal(verifyMath("x^5000", "x^5002").equivalent, null);
  assert.equal(verifyMath("(x/10)^1000", "0").equivalent, null);
  assert.equal(verifyMath("e^(-1000)", "0").equivalent, null);

  // 3. Equations: false constant equations, relative per-point ratio, and exact rational pow cap (>100)
  const falseConstEq = verifyMath("1 = 2", "3 = 99");
  assert.equal(falseConstEq.equivalent, false);
  assert.equal(falseConstEq.reason, "equation_false_constants");

  const falseVarConstEq = verifyMath("0*x + 1 = 2", "0*x + 3 = 99");
  assert.equal(falseVarConstEq.equivalent, false);
  assert.equal(falseVarConstEq.reason, "equation_false_constants");

  // Tiny scale factor must still use relative ratio tolerance, not Math.max(1, ...).
  assert.equal(verifyMath("0.00000001*(x - 1) = 0", "x^2 - 1 = 0").equivalent, false);

  // Pure integer/rational expressions exceeding BigInt pow cap (>100) must return null, NOT lossy float true!
  const bigPow = verifyMath("2^101", "2^101 + 1");
  assert.equal(bigPow.equivalent, null);
  assert.equal(bigPow.reason, "rational_overflow");

  const bigPowEq = verifyMath("2^101 = 2^101 + 1", "0 = 0");
  assert.equal(bigPowEq.equivalent, null);
  assert.equal(bigPowEq.reason, "rational_overflow");

  // Within pow cap (<=100), exact BigInt detects +1 difference.
  assert.equal(verifyMath("2^100", "2^100 + 1").equivalent, false);
  assert.equal(verifyMath("2^100", "2^100 + 1").reason, "exact_rational_not_equal");

  // 4. Inverse trig notation: sin^-1(x), cos^-1(x), tan^-1(x) -> asin/acos/atan (NOT reciprocal)
  assert.equal(verifyMath("sin^-1(x)", "asin(x)").equivalent, true);
  assert.equal(verifyMath("sin^-1(x)", "arcsin(x)").equivalent, true);
  assert.equal(verifyMath("sin^{-1}(x)", "\\arcsin(x)").equivalent, true);
  assert.equal(verifyMath("sin^-1(x)", "1/sin(x)").equivalent, false);
  assert.equal(verifyMath("cos^-1(x)", "acos(x)").equivalent, true);
  assert.equal(verifyMath("cos^-1(x)", "1/cos(x)").equivalent, false);
  assert.equal(verifyMath("tan^-1(x)", "atan(x)").equivalent, true);
  assert.equal(verifyMath("tan^-1(x)", "1/tan(x)").equivalent, false);
  assert.equal(verifyMath("sin^-1(1/2)", "pi/6").equivalent, true);
  assert.equal(verifyMath("(sin(x))^-1", "1/sin(x)").equivalent, true);
  assert.equal(verifyMath("sin^-2(x)", "1/sin(x)^2").equivalent, true);
});

test("P1-3: variant pass clears assisted or viewed deadlock even when original status is already independent_pass", () => {
  withTmpLedger((filePath) => {
    // 1. independent_pass -> assist -> blocked on retest -> cleared by variant -> retest succeeds.
    runCommand(["pass", "--key", "高数/T1"], { filePath, now: "2026-12-01T10:00:00Z" });
    const assisted = runCommand(["assist", "--key", "高数/T1"], { filePath, now: "2026-12-02T10:00:00Z" });
    assert.equal(assisted.item.status, "independent_pass");
    assert.equal(assisted.item.assisted, true);

    const blocked = runCommand(["retest", "--key", "高数/T1", "--result", "pass"], {
      filePath,
      now: "2026-12-02T10:05:00Z",
    });
    assert.equal(blocked.ok, false);
    assert.equal(blocked.blocked, "assisted_attempt");

    const variant = runCommand(["pass", "--key", "高数/T1-变式1", "--variant-of", "高数/T1"], {
      filePath,
      now: "2026-12-02T10:10:00Z",
    });
    assert.equal(variant.ok, true);

    const disk = loadLedger(filePath);
    const orig1 = disk.items.find((x) => x.key === "高数/T1");
    assert.equal(orig1.status, "independent_pass");
    assert.equal(orig1.assisted, false);
    assert.equal(orig1.seenAnswer, undefined);
    assert.equal(orig1.clearedBy, "高数/T1-变式1");
    assert.equal(orig1.reviewStage, 0);
    assert.equal(orig1.nextReviewAt, "2026-12-03T10:10:00.000Z");

    const unblocked = runCommand(["retest", "--key", "高数/T1", "--result", "pass"], {
      filePath,
      now: "2026-12-03T10:10:00Z",
    });
    assert.equal(unblocked.ok, true);
    assert.equal(unblocked.item.reviewStage, 1);

    // 2. independent_pass -> view -> blocked on retest -> cleared by variant -> retest succeeds.
    runCommand(["pass", "--key", "高数/T2"], { filePath, now: "2026-12-01T10:00:00Z" });
    const viewed = runCommand(["view", "--key", "高数/T2"], { filePath, now: "2026-12-02T10:00:00Z" });
    assert.equal(viewed.item.status, "independent_pass");
    assert.equal(viewed.item.seenAnswer, true);

    const blockedView = runCommand(["retest", "--key", "高数/T2", "--result", "pass"], {
      filePath,
      now: "2026-12-02T10:05:00Z",
    });
    assert.equal(blockedView.ok, false);
    assert.equal(blockedView.blocked, "assisted_attempt");

    runCommand(["pass", "--key", "高数/T2-变式1", "--variant-of", "高数/T2"], {
      filePath,
      now: "2026-12-02T10:10:00Z",
    });
    const orig2 = loadLedger(filePath).items.find((x) => x.key === "高数/T2");
    assert.equal(orig2.seenAnswer, undefined);
    assert.equal(orig2.assisted, false);
    assert.equal(orig2.clearedBy, "高数/T2-变式1");

    const unblockedView = runCommand(["retest", "--key", "高数/T2", "--result", "pass"], {
      filePath,
      now: "2026-12-03T10:10:00Z",
    });
    assert.equal(unblockedView.ok, true);
  });
});

test("P1-4 & P2-4: lock reclaims stale lock, preserves live foreign lock, and normalizes timestamps to UTC ms ISO", () => {
  withTmpLedger((filePath) => {
    const lockPath = `${filePath}.lock`;

    // 1. Stale lock (>10s old) is reclaimed and cleanly removed after write.
    writeFileSync(lockPath, "99999:0123456789abcdef\n", "utf8");
    const staleDate = new Date(Date.now() - 20_000);
    utimesSync(lockPath, staleDate, staleDate);

    const res = runCommand(["pass", "--key", "高数/时区-T1", "--now", "2026-12-31T18:00:00+08:00"], { filePath });
    assert.equal(res.ok, true);
    assert.equal(existsSync(lockPath), false);
    // Normalized to UTC millisecond ISO (.000Z).
    assert.equal(res.item.updatedAt, "2026-12-31T10:00:00.000Z");
    assert.equal(res.item.nextReviewAt, "2027-01-01T10:00:00.000Z");

    // list --due compares Date.parse across timezone formats.
    const dueExact = runCommand(["list", "--due", "--now", "2027-01-01T18:00:00+08:00"], { filePath });
    assert.equal(dueExact.ok, true);
    assert.deepEqual(
      dueExact.items.map((x) => x.key),
      ["高数/时区-T1"],
    );

    // list latest compares Date.parse even if an older ledger file has mixed formats ('Z' vs '.500Z' vs '+08:00').
    writeFileSync(
      filePath,
      JSON.stringify({
        v: 1,
        items: [
          { key: "高数/A", sessionId: "", status: "needs_review", assisted: false, updatedAt: "2026-12-31T10:00:00Z" },
          {
            key: "高数/B",
            sessionId: "",
            status: "needs_review",
            assisted: false,
            updatedAt: "2026-12-31T10:00:00.500Z",
          },
          {
            key: "高数/C",
            sessionId: "",
            status: "needs_review",
            assisted: false,
            updatedAt: "2026-12-31T18:00:00+08:00",
          },
        ],
      }),
    );
    const listed = runCommand(["list"], { filePath });
    assert.equal(listed.latest.key, "高数/B");

    // 2. Fresh foreign lock causes timeout without deleting or overwriting the foreign token.
    const foreignToken = "88888:fedcba9876543210\n";
    writeFileSync(lockPath, foreignToken, "utf8");
    assert.throws(
      () => runCommand(["assist", "--key", "高数/锁冲突"], { filePath }),
      /Timed out waiting for ledger lock/,
    );
    assert.equal(readFileSync(lockPath, "utf8"), foreignToken);
  });
});

test("a duplicate variant cannot erase a later hint or clear another question", () => {
  withTmpLedger((filePath) => {
    const run = (...args) => runCommand(args, { filePath });
    const pass = (key, original) => run("pass", "--key", key, "--variant-of", original);
    run("assist", "--key", "O");
    assert.equal(pass("V", "O").ok, true);
    assert.equal(pass("V", "O").ok, true);
    run("assist", "--key", "O");
    const before = readFileSync(filePath, "utf8");
    assert.equal(pass("V", "O").blocked, "used_variant");
    assert.equal(pass("V", "another").blocked, "used_variant");
    assert.equal(readFileSync(filePath, "utf8"), before);
    assert.equal(pass("V2", "O").ok, true);
    assert.equal(loadLedger(filePath).items.find((i) => i.key === "O").assisted, false);
  });
});
