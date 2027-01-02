#!/usr/bin/env node
// Offline simulations only. Strategy names are labels, not executions of models, apps or upstream binaries.
// Scorers receive no system IDs. Input symmetry and renamed replay are harness checks, not release evidence.

import { realpathSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

import {
  auditWorkedChain,
  computeVariantStructuralDistance,
  verifyMathEquivalence,
} from "./verify.mjs";
import { computePageShift, countTopicPiles, splitExam } from "./split-exam.mjs";
import { bootstrapPairedDeltaCI, deepFreeze, sha256Canonical } from "./eval-opt.mjs";

export const BENCHMARK_SYSTEMS = Object.freeze([
  "plain",
  "dsh-grind",
  "dsh-edu-base",
  "dsh-edu-sprint-v1",
  "dsh-edu-sprint-v2",
]);

export const BENCHMARK_SUBJECTS = Object.freeze([
  "calculus",
  "linear_algebra",
  "probability",
  "physics",
  "circuits",
  "signals",
  "algorithms",
  "humanities_econ",
]);

export const BENCHMARK_AXES = Object.freeze([
  { id: "A", name: "Past-Paper Ingestion, Layout & Answer-Preserving Split", weight: 0.18 },
  { id: "B", name: "Exam-Deadline & Multi-Subject Cram Scheduling", weight: 0.22 },
  { id: "C", name: "Memory Retention, Repeat-Slip & Anti-Self-Deception", weight: 0.20 },
  { id: "D", name: "Symbolic / Worked-Chain Grading & Mock Diagnosis", weight: 0.18 },
  { id: "E", name: "In-Memory Restore & Cram-Sheet Output", weight: 0.10 },
  { id: "F", name: "Material Ranking, Pacing Transitions & Duration Parsing", weight: 0.12 },
]);

// ---------------------------------------------------------------------------
// Deterministic Utilities, Deep-Freeze Symmetry Hashing & FSRS-5 Physics
// ---------------------------------------------------------------------------
function makeRng(seed) {
  let a = (seed >>> 0) || 1;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function hashStr(str) {
  let h = 2166136261 >>> 0;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619) >>> 0;
  }
  return h;
}

function clamp01(v) {
  if (!Number.isFinite(v)) return 0;
  return Math.max(0, Math.min(1, v));
}

function round4(v) {
  return Number((Number.isFinite(v) ? v : 0).toFixed(4));
}

function mean(arr) {
  if (!arr.length) return 0;
  return arr.reduce((a, b) => a + b, 0) / arr.length;
}

// Exact 19-parameter FSRS-5 defaults matching app/lib/edu/edu_fsrs_scheduler.dart
const FSRS5_W = Object.freeze([
  0.40255, 1.18385, 3.173, 15.69105,
  7.1949, 0.5345, 1.4604, 0.0046,
  1.54575, 0.1192, 1.01925,
  1.9395, 0.11, 0.29605, 2.2698,
  0.2315, 2.9898, 0.51655, 0.6621,
]);
const FSRS5_FACTOR = 19 / 81;
const FSRS5_DECAY = -0.5;
const FSRS5_MIN_S = 0.01;
const FSRS5_MAX_S = 36500;

export function fsrs5Retrievability(elapsedDays, stabilityDays) {
  if (!Number.isFinite(stabilityDays) || stabilityDays <= 0) return 0;
  const t = Math.max(0, Number.isFinite(elapsedDays) ? elapsedDays : 0);
  return clamp01(Math.pow(1 + FSRS5_FACTOR * (t / stabilityDays), FSRS5_DECAY));
}

export function fsrs5InitialDifficulty(grade) {
  const g = Math.max(1, Math.min(4, grade));
  return Math.max(1, Math.min(10, FSRS5_W[4] - Math.exp(FSRS5_W[5] * (g - 1)) + 1));
}

export function fsrs5Review(card, grade, elapsedDays) {
  const g = Math.max(1, Math.min(4, grade));
  if (!card.reps || card.stability <= 0) {
    return {
      stability: Math.max(FSRS5_MIN_S, Math.min(FSRS5_MAX_S, FSRS5_W[g - 1])),
      difficulty: fsrs5InitialDifficulty(g),
      reps: 1,
      lapses: g === 1 ? 1 : 0,
    };
  }
  const s = Math.max(FSRS5_MIN_S, Math.min(FSRS5_MAX_S, card.stability));
  const d = Math.max(1, Math.min(10, card.difficulty));
  const t = Math.max(0, Number.isFinite(elapsedDays) ? elapsedDays : 0);
  const r = fsrs5Retrievability(t, s);
  const d0Easy = fsrs5InitialDifficulty(4);
  const nextD = Math.max(1, Math.min(10, FSRS5_W[7] * d0Easy + (1 - FSRS5_W[7]) * (d - FSRS5_W[6] * (g - 3))));

  let nextS;
  if (t < 1) {
    nextS = s * Math.exp(FSRS5_W[17] * (g - 3 + FSRS5_W[18]));
  } else if (g === 1) {
    const rawLapse =
      FSRS5_W[11] * Math.pow(d, -FSRS5_W[12]) * (Math.pow(s + 1, FSRS5_W[13]) - 1) * Math.exp(FSRS5_W[14] * (1 - r));
    // Post-lapse stability must never exceed pre-lapse stability.
    nextS = Math.min(rawLapse, s);
  } else {
    const hardPen = g === 2 ? FSRS5_W[15] : 1;
    const easyBonus = g === 4 ? FSRS5_W[16] : 1;
    const inc =
      Math.exp(FSRS5_W[8]) *
        (11 - d) *
        Math.pow(s, -FSRS5_W[9]) *
        (Math.exp(FSRS5_W[10] * (1 - r)) - 1) *
        hardPen *
        easyBonus +
      1;
    nextS = s * inc;
  }
  return {
    stability: Math.max(FSRS5_MIN_S, Math.min(FSRS5_MAX_S, nextS)),
    difficulty: nextD,
    reps: card.reps + 1,
    lapses: card.lapses + (g === 1 ? 1 : 0),
  };
}

// ---------------------------------------------------------------------------
// Shared Strategy Building Blocks (Executable Reference Algorithms)
// ---------------------------------------------------------------------------

// --- Axis A helpers ---
const GRIND_MOST_PAGES = 240;
const GRIND_HEADER_TOP = 0.125;
const GRIND_HEADER_BOTTOM = 0.89;
const GRIND_HEADER_ROW = /(?:第\s*\d+\s*页\s*(?:[/／]|共)\s*\d*\s*页?|共\s*\d+\s*页\s*第\s*\d+\s*页|\bpage\s+\d+\s+of\s+\d+\b|准考证|学号.*姓名|姓名.*学号)/i;
const GRIND_FOOT = /^[\s\-—·]*(?:第\s*\d+\s*页|共\s*\d+\s*页|page\s*\d+|\d{1,3}\s*(?:[/／]\s*\d{1,3})?)[\s,，、\-—·]*(?:[（(]?共\s*\d+\s*页[)）]?|of\s*\d+)?[\s\-—·]*$/i;
const GRIND_YEAR = /(?<!\d)(?:19|20)\d{2}(?!\d)/;
const GRIND_TITLE = /试卷|试题|真题|考试|模拟|期末|期中|卷\s*[（(]?[A-Za-z一二三]?[)）]?$|\b(?:exam|test|midterm|final)\b/i;
const GRIND_ANSWER_TITLE = /参考答案|答案[与及和]|答案解析|评分标准/;
const GRIND_ANSWERS = /^\s*[【\[]?\s*(?:参考答案|试题答案|标准答案|参考解答|答案(?:与|及|和|、)?(?:解析|详解|评分)?|answer key|answers|solutions?)\s*[】\]]?/i;
const GRIND_INLINE = /^\s*[【\[]?\s*(?:参考答案|答案|解析|详解|分析|answer|solution)\s*(?:[】\]]|[:：])/i;
const GRIND_STRONG_Q = /^\s*(?:第\s*)?(\d{1,3})\s*(?:题\s*[.．、:：]?|[.．、])\s*(.*)$/;
const GRIND_SECTION = /^\s*([一二三四五六七八九十]{1,3})\s*[、.．]\s*(.*)$/;

// Offline v2 layout & spoiler regexes used by the simulated v2 splitter strategy
const EDU_V2_ANSWER_SECTION_RE =
  /^\s*(?:[#*【\[]*\s*(?:(?:[一二三四五六七八九十]+[、.．]\s*)?(?:[\u4e00-\u9fa5A-Za-z0-9（）()\-—–\s]{0,24})?(?:参考答案(?:及评分标准|与解析|及解析)?|标准答案(?:及评分标准|与解析|及解析)?|试题答案(?:及评分标准|与解析)?|答案(?:与|及|和)(?:解析|详解|评分标准?)|参考解答|评分标准)|(?:Official\s+)?(?:Answer\s*Key|Answers|Solutions|Solution\s*Key|Marking\s*Scheme))\s*[:：]?\s*[\]】*]*)\s*$/i;
const EDU_V2_INLINE_BLOCK_RE =
  /^\s*(?:(?:【|\[)\s*(?:参考答案|标准答案|答案|解析|详解|解答|解|Ans(?:wer)?|Solution)\s*(?:】|\])\s*[:：]?|(?:参考答案|标准答案|答案|解析|详解|参考解答|解答|解|Ans(?:wer)?|Solution)\s*[:：]|(?:Solution|解答|解析)\s*$)/i;
const EDU_V2_TRAILING_INLINE_RE =
  /(?:(?<=[。！？；，、.?!;,）)\]}…—–_])\s*|\s+|(?=[【\[]))(?:(?:【|\[)\s*(?:参考答案|标准答案|答案|解析|详解|解答|解|Ans(?:wer)?|Solution)\s*(?:】|\])\s*[:：]?|(?:参考答案|标准答案|答案|解析|详解|参考解答|解答|解|Ans(?:wer)?|Solution)\s*[:：]).*$/i;

function detectTwoColumnSeam(rows) {
  const body = rows.filter((r) => r.y > 0.05 && r.y < 0.95 && r.right - r.x <= 0.62);
  if (body.length < 2) return [{ from: 0, to: 1 }];
  const allowed = body.length < 10 ? 0 : Math.max(1, body.length * 0.05);
  const [lo, hi] = body.length < 10 ? [38, 62] : [25, 75];
  const gaps = [];
  for (let bin = lo; bin <= hi; bin++) {
    const at = bin / 100;
    if (body.filter((r) => r.x < at && r.right > at).length > allowed) continue;
    const last = gaps[gaps.length - 1];
    if (last && at - last.to < 0.015) last.to = at;
    else gaps.push({ from: at, to: at });
  }
  if (!gaps.length) return [{ from: 0, to: 1 }];
  const bestGap = [...gaps].sort((a, b) => Math.abs((a.from + a.to) / 2 - 0.5) - Math.abs((b.from + b.to) / 2 - 0.5))[0];
  const seam = (bestGap.from + bestGap.to) / 2;
  const left = body.filter((r) => (r.x + r.right) / 2 < seam);
  const right = body.filter((r) => (r.x + r.right) / 2 >= seam);
  const rightHeads = right.filter((r) => GRIND_STRONG_Q.test(r.text) || GRIND_SECTION.test(r.text)).length;
  if (left.length >= 2 && right.length >= 2 && rightHeads > 0) {
    return [{ from: 0, to: seam }, { from: seam, to: 1 }];
  }
  return [{ from: 0, to: 1 }];
}

function reorderPagesTwoColumn(pages, { stripRunningHeaders }) {
  const keyOf = (r) => `${r.y < 0.5 ? "top" : "end"}:${r.text.replace(/[\d\s]+/g, "")}`;
  const seen = new Map();
  if (stripRunningHeaders) {
    pages.forEach((p, idx) => {
      for (const r of p.rows) {
        if (r.y < GRIND_HEADER_TOP || r.low > GRIND_HEADER_BOTTOM) {
          if (!seen.has(keyOf(r))) seen.set(keyOf(r), new Set());
          seen.get(keyOf(r)).add(idx);
        }
      }
    });
  }
  const isRunning = (r) => {
    if (!stripRunningHeaders) return false;
    if (r.y >= GRIND_HEADER_TOP && r.low <= GRIND_HEADER_BOTTOM) return false;
    if (GRIND_HEADER_ROW.test(r.text) || GRIND_FOOT.test(r.text)) return true;
    return (seen.get(keyOf(r))?.size || 0) >= Math.max(3, pages.length * 0.5);
  };

  const ordered = [];
  for (let pIdx = 0; pIdx < pages.length; pIdx++) {
    const clean = pages[pIdx].rows.filter((r) => !isRunning(r));
    if (clean.length === 0) continue;
    const cols = detectTwoColumnSeam(clean);
    if (cols.length === 1) {
      const sorted = [...clean].sort((a, b) => (Math.abs(a.y - b.y) < 0.015 ? a.x - b.x : a.y - b.y));
      for (const r of sorted) ordered.push({ ...r, page: pIdx + 1, col: 0 });
      continue;
    }
    const headers = clean.filter((r) => r.right - r.x > 0.62 && r.y < 0.35).sort((a, b) => a.y - b.y);
    const footers = clean.filter((r) => r.right - r.x > 0.62 && r.y >= 0.35).sort((a, b) => a.y - b.y);
    const body = clean.filter((r) => r.right - r.x <= 0.62);
    for (const r of headers) ordered.push({ ...r, page: pIdx + 1, col: 0 });
    for (let c = 0; c < cols.length; c++) {
      const box = cols[c];
      const colRows = body
        .filter((r) => {
          const mid = (r.x + r.right) / 2;
          return c === 0 ? mid < box.to : mid >= box.from;
        })
        .sort((a, b) => (Math.abs(a.y - b.y) < 0.015 ? a.x - b.x : a.y - b.y));
      for (const r of colRows) ordered.push({ ...r, page: pIdx + 1, col: c });
    }
    for (const r of footers) ordered.push({ ...r, page: pIdx + 1, col: 0 });
  }
  return ordered;
}

function pagesToVisualFlatText(pages) {
  return pages.map((p) =>
    [...p.rows]
      .sort((a, b) => (Math.abs(a.y - b.y) < 0.015 ? a.x - b.x : a.y - b.y))
      .map((r) => r.text)
      .join("\n"),
  );
}

function extractPreservedAnswers(rawPagesText) {
  const answers = {};
  const byPaper = [{}];
  let paperIdx = 0;
  let inKey = false;
  let lastQ = null;
  let seenQuestionInPaper = false;
  const record = (qNo, value) => {
    const cleaned = String(value || "").trim();
    if (!cleaned) return;
    if (!byPaper[paperIdx][qNo] || byPaper[paperIdx][qNo] === "worked_solution") {
      byPaper[paperIdx][qNo] = cleaned;
    }
    if (!answers[qNo] || (answers[qNo] === "worked_solution" && cleaned !== "worked_solution")) {
      answers[qNo] = cleaned;
    }
  };
  for (const pageText of rawPagesText) {
    for (const rawLine of pageText.split(/\r?\n/)) {
      const line = rawLine.trim();
      if (!line) continue;
      if (GRIND_YEAR.test(line) && GRIND_TITLE.test(line) && !GRIND_ANSWER_TITLE.test(line)) {
        if (inKey || seenQuestionInPaper) {
          paperIdx++;
          byPaper.push({});
          seenQuestionInPaper = false;
          lastQ = null;
        }
        inKey = false;
        continue;
      }
      if (EDU_V2_ANSWER_SECTION_RE.test(line)) {
        inKey = true;
        continue;
      }
      if (inKey) {
        const km = line.match(/^(\d{1,3})\s*[.、:：)]\s*(.+)$/);
        if (km) record(Number(km[1]), km[2]);
        continue;
      }
      const qm = line.match(/^(?:第\s*(\d{1,3})\s*题|(\d{1,3})\s*[.、．])\s*(.*)$/);
      if (qm) {
        lastQ = Number(qm[1] || qm[2]);
        seenQuestionInPaper = true;
        const inlineM = line.match(/(?:【答案】|答案[:：]|Ans(?:wer)?[:：])\s*([^\s].*)$/i);
        if (inlineM) record(lastQ, inlineM[1]);
        continue;
      }
      const blockM = line.match(/^(?:【(?:参考答案|答案|解析)】|(?:参考答案|答案|解答|Solution)[:：])\s*(.*)$/i);
      if (blockM && lastQ !== null) {
        record(lastQ, blockM[1].trim() || "worked_solution");
      }
    }
  }
  return { answers, byPaper };
}

function runStrictPilesValidation(topicAudit, { strictFinalsCheck }) {
  if (!topicAudit) return { valid: true, rejectedBadInput: false };
  if (!strictFinalsCheck) {
    return { valid: false, rejectedBadInput: false };
  }
  const qIds = new Set(topicAudit.questions.map((q) => q.id));
  const seen = new Set();
  let dup = 0;
  let unknown = 0;
  for (const a of topicAudit.assignments) {
    if (!qIds.has(a.questionId)) unknown++;
    else if (seen.has(a.questionId)) dup++;
    else seen.add(a.questionId);
  }
  const missing = topicAudit.questions.length - seen.size;
  const counted = countTopicPiles(topicAudit.questions, topicAudit.assignments);
  return {
    valid: unknown === 0 && dup === 0 && missing === 0 && counted.piles.length > 0,
    rejectedBadInput: unknown > 0 || dup > 0 || missing > 0,
  };
}

function splitPaperPlain(input) {
  const flatPages = pagesToVisualFlatText(input.pages);
  const questions = [];
  let cur = null;
  for (let p = 0; p < flatPages.length; p++) {
    for (const rawLine of flatPages[p].split(/\r?\n/)) {
      const line = rawLine.trim();
      if (!line) continue;
      const m = line.match(/^(\d{1,3})\s*[.、．]\s*(.*)$/);
      if (m) {
        if (cur) questions.push(cur);
        cur = { no: Number(m[1]), text: m[2], page: p + 1, paper: "p1" };
      } else if (cur) {
        cur.text = `${cur.text} ${line}`;
      }
    }
  }
  if (cur) questions.push(cur);
  return {
    papersFound: questions.length > 0 ? 1 : 0,
    questions,
    preservedAnswers: {},
    pageShift: 0,
    pileAudit: { valid: false, rejectedBadInput: false },
  };
}

function splitPaperGrind(input) {
  // Faithful to dsh-Grind split.ts: refuses documents exceeding MOST_PAGES = 240
  if (input.pages.length > GRIND_MOST_PAGES) {
    return {
      papersFound: 0,
      questions: [],
      preservedAnswers: {},
      pageShift: null,
      pileAudit: { valid: false, rejectedBadInput: false },
    };
  }
  const rows = reorderPagesTwoColumn(input.pages, { stripRunningHeaders: true });
  const papers = [{ name: undefined, rows: [], open: true }];
  let numbers = 0;
  for (const r of rows) {
    const paper = papers[papers.length - 1];
    const short = r.text.replace(/第\s*\d+\s*页|共\s*\d+\s*页|[\s,，]/g, "");
    const isTitle =
      short.length >= 4 && short.length <= 45 && r.y < 0.35 && GRIND_YEAR.test(r.text) && GRIND_TITLE.test(r.text) && !GRIND_ANSWER_TITLE.test(short);
    if (isTitle && paper.name === undefined && numbers < 3) {
      paper.name = short;
      continue;
    }
    if (isTitle && short !== paper.name && (numbers >= 3 || !paper.open)) {
      paper.open = false;
      papers.push({ name: short, rows: [], open: true });
      numbers = 0;
      continue;
    }
    if (paper.open && numbers >= 1 && ((GRIND_ANSWERS.test(r.text) && short.length <= 24 && !GRIND_INLINE.test(r.text)) || (short.length <= 45 && GRIND_ANSWER_TITLE.test(short) && r.y < 0.35))) {
      paper.open = false;
      continue;
    }
    if (paper.open) {
      paper.rows.push(r);
      if (GRIND_STRONG_Q.test(r.text) || GRIND_SECTION.test(r.text)) numbers++;
    }
  }

  const questions = [];
  let activePapers = 0;
  for (const p of papers) {
    const qs = [];
    let cur = null;
    let inInlineAns = false;
    for (const r of p.rows) {
      const t = r.text.trim();
      if (GRIND_SECTION.test(t)) {
        if (cur) qs.push(cur);
        cur = null;
        inInlineAns = false;
        continue;
      }
      if (GRIND_INLINE.test(t)) {
        inInlineAns = true;
        continue;
      }
      const m = GRIND_STRONG_Q.exec(t);
      if (m) {
        if (cur) qs.push(cur);
        inInlineAns = false;
        const cleanBody = m[2].replace(/\s*(?:【答案】|答案[:：]).*$/, "").trim();
        cur = { no: Number(m[1]), text: cleanBody, page: r.page, paper: p.name || "p1" };
      } else if (cur && !inInlineAns) {
        const cleanLine = t.replace(/\s*(?:【答案】|答案[:：]).*$/, "").trim();
        if (cleanLine) cur.text = `${cur.text} ${cleanLine}`.trim();
      }
    }
    if (cur) qs.push(cur);
    if (qs.length > 0) {
      activePapers++;
      questions.push(...qs);
    }
  }

  const rawPagesText = input.pages.map((p) => p.rows.map((r) => r.text).join("\n"));
  const shiftRes = computePageShift(rawPagesText);

  let pileAudit = { valid: true, rejectedBadInput: false };
  if (input.topicAudit) {
    const qIds = new Set(input.topicAudit.questions.map((q) => q.id));
    const seen = new Set();
    let unknown = 0;
    for (const a of input.topicAudit.assignments) {
      if (!qIds.has(a.questionId)) unknown++;
      else seen.add(a.questionId);
    }
    const missing = input.topicAudit.questions.length - seen.size;
    pileAudit = {
      valid: unknown === 0 && missing === 0,
      rejectedBadInput: false,
    };
  }

  return {
    papersFound: activePapers,
    questions,
    preservedAnswers: {}, // Faithful to split.ts: answers discarded
    pageShift: shiftRes.votes > 0 ? shiftRes.shift : 0,
    pileAudit,
  };
}

function splitPaperEduV1(input, { strictFinalsCheck }) {
  const flatPages = pagesToVisualFlatText(input.pages);
  // Executes live runtime/edu-opt/split-exam.mjs on single-column visual page text.
  const res = splitExam(flatPages, { paperId: input.id });
  const extracted = extractPreservedAnswers(flatPages);
  return {
    papersFound: res.questionCount > 0 ? 1 : 0,
    questions: res.questions.map((q) => ({ no: q.number, text: q.text, page: q.sheetRange[0], paper: q.paperId })),
    preservedAnswers: extracted.answers,
    preservedAnswersByPaper: extracted.byPaper,
    pageShift: res.pageShift.votes > 0 ? res.pageShift.shift : 0,
    pileAudit: runStrictPilesValidation(input.topicAudit, { strictFinalsCheck }),
  };
}

function splitPaperEduV2(input) {
  // Offline simulated v2 layout splitter strategy: 2-column reading order, multi-paper bundle
  // partitioning, punctuation-adjacent inline answer stripping, and per-paper answer preservation.
  const rows = reorderPagesTwoColumn(input.pages, { stripRunningHeaders: true });
  const rawPagesText = input.pages.map((p) => p.rows.map((r) => r.text).join("\n"));
  const orderedPagesMap = new Map();
  for (const r of rows) {
    if (!orderedPagesMap.has(r.page)) orderedPagesMap.set(r.page, []);
    orderedPagesMap.get(r.page).push(r.text);
  }
  const orderedPagesText = [...orderedPagesMap.entries()]
    .sort((a, b) => a[0] - b[0])
    .map(([, lines]) => lines.join("\n"));
  const shiftRes = computePageShift(rawPagesText);
  const extracted = extractPreservedAnswers(orderedPagesText);
  const preservedAnswers = extracted.answers;

  // Partition into papers on YEAR+TITLE headers while preserving each paper's isolated answer section
  const papers = [{ name: undefined, rows: [], open: true }];
  let numbers = 0;
  for (const r of rows) {
    const paper = papers[papers.length - 1];
    const short = r.text.replace(/第\s*\d+\s*页|共\s*\d+\s*页|[\s,，]/g, "");
    const isTitle =
      short.length >= 4 && short.length <= 45 && r.y < 0.35 && GRIND_YEAR.test(r.text) && GRIND_TITLE.test(r.text) && !GRIND_ANSWER_TITLE.test(short);
    if (isTitle && paper.name === undefined && numbers < 3) {
      paper.name = short;
      continue;
    }
    if (isTitle && short !== paper.name && (numbers >= 2 || !paper.open)) {
      paper.open = false;
      papers.push({ name: short, rows: [], open: true });
      numbers = 0;
      continue;
    }
    if (paper.open && numbers >= 1 && EDU_V2_ANSWER_SECTION_RE.test(r.text.trim())) {
      paper.open = false;
      continue;
    }
    if (paper.open) {
      paper.rows.push(r);
      if (GRIND_STRONG_Q.test(r.text) || GRIND_SECTION.test(r.text)) numbers++;
    }
  }

  const questions = [];
  let activePapers = 0;
  for (const p of papers) {
    const qs = [];
    let cur = null;
    let inInlineSolution = false;
    for (const r of p.rows) {
      const t = r.text.trim();
      if (!t) continue;
      if (GRIND_SECTION.test(t)) {
        if (cur) qs.push(cur);
        cur = null;
        inInlineSolution = false;
        continue;
      }
      if (inInlineSolution) {
        if (GRIND_STRONG_Q.test(t)) {
          inInlineSolution = false;
        } else {
          continue;
        }
      }
      if (EDU_V2_INLINE_BLOCK_RE.test(t)) {
        inInlineSolution = true;
        continue;
      }
      const m = GRIND_STRONG_Q.exec(t);
      if (m) {
        if (cur) qs.push(cur);
        const stripped = m[2].replace(EDU_V2_TRAILING_INLINE_RE, "").trim();
        cur = { no: Number(m[1]), text: stripped, page: r.page, paper: p.name || input.id };
      } else if (cur) {
        const stripped = t.replace(EDU_V2_TRAILING_INLINE_RE, "").trim();
        if (stripped) cur.text = `${cur.text} ${stripped}`.trim();
      }
    }
    if (cur) qs.push(cur);
    if (qs.length > 0) {
      activePapers++;
      questions.push(...qs);
    }
  }

  return {
    papersFound: activePapers,
    questions,
    preservedAnswers,
    preservedAnswersByPaper: extracted.byPaper,
    pageShift: shiftRes.votes > 0 ? shiftRes.shift : 0,
    pileAudit: runStrictPilesValidation(input.topicAudit, { strictFinalsCheck: true }),
  };
}

// --- Axis B helpers ---
const GRIND_GAIN = { kept: 0.15, rusty: 0.50, lost: 0.60, out: 0 };
const DEPTH_COST = { kept: 2, rusty: 6, lost: 12, out: 0 };
const EDU_SPRINT_GAIN = { kept: 0.25, rusty: 0.65, lost: 1.0, out: 0 };

function topoSortBlocks(blocks) {
  const byId = new Map(blocks.map((b) => [b.id, b]));
  const idxMap = new Map(blocks.map((b, i) => [b.id, i]));
  const inDeg = new Map(blocks.map((b) => [b.id, 0]));
  const deps = new Map(blocks.map((b) => [b.id, []]));
  for (const b of blocks) {
    const seen = new Set();
    for (const p of b.prerequisites || []) {
      if (p !== b.id && byId.has(p) && !seen.has(p)) {
        seen.add(p);
        deps.get(p).push(b.id);
        inDeg.set(b.id, inDeg.get(b.id) + 1);
      }
    }
  }
  const ready = blocks.filter((b) => inDeg.get(b.id) === 0).map((b) => b.id);
  const out = [];
  const emitted = new Set();
  while (ready.length) {
    ready.sort((a, b) => idxMap.get(a) - idxMap.get(b));
    const id = ready.shift();
    if (emitted.has(id)) continue;
    emitted.add(id);
    out.push(byId.get(id));
    for (const dep of deps.get(id)) {
      const next = inDeg.get(dep) - 1;
      inDeg.set(dep, next);
      if (next === 0) ready.push(dep);
    }
  }
  for (const b of blocks) {
    if (!emitted.has(b.id)) out.push(b);
  }
  return out;
}

function blockCost(block, zeroBaseMode) {
  if (block.depth === "out") return 0;
  if (zeroBaseMode && block.depth === "lost") return 18;
  return DEPTH_COST[block.depth] ?? 6;
}

function dependencyClosure(target, candidateById, selectedIds) {
  const visited = new Set();
  const collected = [];
  function dfs(node) {
    if (selectedIds.has(node.id) || visited.has(node.id)) return;
    visited.add(node.id);
    for (const pid of node.prerequisites || []) {
      const p = candidateById.get(pid);
      if (p) dfs(p);
    }
    collected.push(node);
  }
  dfs(target);
  return collected;
}

function assignDaysForSubject(included, totalDays, examDay, { clampToExam, selfTestReserve }) {
  if (!included.length) return [];
  const effectiveDays = Math.max(1, clampToExam ? Math.min(totalDays, Math.max(1, examDay)) : totalDays);
  const dayCount = Math.min(effectiveDays, included.length);
  const sessions = [];
  const startDay = clampToExam && effectiveDays > dayCount ? Math.max(1, effectiveDays - dayCount + 1) : 1;
  for (let i = 0; i < included.length; i++) {
    const bucket = Math.min(dayCount - 1, Math.floor((i * dayCount) / included.length));
    const day = startDay + bucket;
    sessions.push({
      day,
      blockId: included[i].id,
      subject: included[i].subject,
      reviewMinutes: included[i]._cost,
      selfTestMinutes: selfTestReserve / included.length,
      hasAskBack: (i + 1) % 3 === 0,
    });
  }
  return sessions;
}

function schedulePlain(sc) {
  const subjects = [...new Set(sc.blocks.map((b) => b.subject))];
  const perSubBudget = sc.totalBudgetMinutes / Math.max(1, subjects.length);
  const sessions = [];
  for (const sub of subjects) {
    const subBlocks = sc.blocks.filter((b) => b.subject === sub);
    let rem = perSubBudget;
    const picked = [];
    for (const b of subBlocks) {
      const cost = b.depth === "out" ? 6 : blockCost(b, sc.zeroBaseMode);
      if (cost <= rem) {
        picked.push({ ...b, _cost: cost });
        rem -= cost;
      }
    }
    const daySpan = Math.max(1, sc.horizonDays);
    for (let i = 0; i < picked.length; i++) {
      const day = 1 + Math.floor((i * daySpan) / Math.max(1, picked.length));
      sessions.push({
        day,
        blockId: picked[i].id,
        subject: sub,
        reviewMinutes: picked[i]._cost,
        selfTestMinutes: 0,
        hasAskBack: false,
      });
    }
  }
  return { sessions };
}

function scheduleGrind(sc) {
  const subjects = [...new Set(sc.blocks.map((b) => b.subject))];
  const perSubBudget = sc.totalBudgetMinutes / Math.max(1, subjects.length);
  const sessions = [];

  for (const sub of subjects) {
    const subBlocks = sc.blocks.filter((b) => b.subject === sub && b.depth !== "out");
    const byId = new Map(subBlocks.map((b) => [b.id, b]));
    const walkBudget = Math.round(perSubBudget * 0.8);
    const selfTestReserve = perSubBudget - walkBudget;
    const selected = new Set();
    const included = [];
    let left = walkBudget;

    while (left > 0) {
      let best = null;
      for (const b of subBlocks) {
        if (selected.has(b.id)) continue;
        const cluster = dependencyClosure(b, byId, selected).filter((m) => m.id === b.id || m.depth !== "kept");
        const cost = cluster.reduce((s, m) => s + blockCost(m, sc.zeroBaseMode), 0);
        if (cost <= 0 || cost > left) continue;
        const worth = cluster.reduce((s, m) => s + GRIND_GAIN[m.depth] * m.points, 0) / cost;
        if (!best || worth > best.worth + 1e-9) best = { cluster, cost, worth };
      }
      if (!best) break;
      for (const m of best.cluster) {
        if (!selected.has(m.id)) {
          selected.add(m.id);
          included.push({ ...m, _cost: blockCost(m, sc.zeroBaseMode) });
        }
      }
      left -= best.cost;
    }

    const examDay = sc.examDayBySubject[sub] || sc.horizonDays;
    const clampToExam = examDay <= 2; // schedule.ts examDay() only parses today/tomorrow
    const planDays = clampToExam ? examDay : sc.horizonDays;
    const ordered = topoSortBlocks(included);
    for (let i = 0; i < ordered.length; i++) {
      const day = 1 + Math.floor((i * Math.min(planDays, ordered.length)) / Math.max(1, ordered.length));
      sessions.push({
        day,
        blockId: ordered[i].id,
        subject: sub,
        reviewMinutes: ordered[i]._cost,
        selfTestMinutes: selfTestReserve / Math.max(1, ordered.length),
        hasAskBack: (i + 1) % 3 === 0,
      });
    }
  }
  return { sessions };
}

function scheduleEduBase(sc) {
  const subjects = [...new Set(sc.blocks.map((b) => b.subject))];
  const perSubBudget = sc.totalBudgetMinutes / Math.max(1, subjects.length);
  const sessions = [];
  for (const sub of subjects) {
    const firstPassBudget = Math.floor((perSubBudget * 2) / 3);
    const reserve = perSubBudget - firstPassBudget;
    const ranked = sc.blocks
      .filter((b) => b.subject === sub)
      .map((b, idx) => ({
        b,
        tier: b.repeatSlips > 0 || b.depth === "lost" ? 0 : b.depth === "rusty" ? 1 : 2,
        points: b.points,
        idx,
        cost: b.depth === "out" ? 6 : blockCost(b, sc.zeroBaseMode),
      }))
      .sort((a, b) => a.tier - b.tier || b.points - a.points || a.idx - b.idx);
    let rem = firstPassBudget;
    const picked = [];
    for (const item of ranked) {
      if (item.cost <= rem) {
        picked.push({ ...item.b, _cost: item.cost });
        rem -= item.cost;
      }
    }
    for (const p of picked) {
      sessions.push({
        day: 1,
        blockId: p.id,
        subject: sub,
        reviewMinutes: p._cost,
        selfTestMinutes: reserve / Math.max(1, picked.length),
        hasAskBack: false,
      });
    }
  }
  return { sessions };
}

function scheduleEduSprintV1(sc) {
  // Simulated v1 strategy: per-subject deadline knapsack + FSRS proximity-floor urgency split (with 0.25 floor)
  const subjects = [...new Set(sc.blocks.map((b) => b.subject))];
  const subUrgency = new Map();
  let totalUrgency = 0;
  for (const sub of subjects) {
    const examDay = sc.examDayBySubject[sub] || sc.horizonDays;
    const subBlocks = sc.blocks.filter((b) => b.subject === sub && b.depth !== "out");
    const avgExamRisk = mean(subBlocks.map((b) => Math.max(0, 0.9 - fsrs5Retrievability(b.elapsedDays + examDay, b.initialS))));
    const proximity = 1 / (1 + examDay / 7);
    const u = Math.max(0.15, proximity * (0.25 + 0.75 * avgExamRisk));
    subUrgency.set(sub, u);
    totalUrgency += u;
  }

  const sessions = [];
  for (const sub of subjects) {
    const subBudget = sc.totalBudgetMinutes * (subUrgency.get(sub) / totalUrgency);
    const reviewBudget = Math.floor(subBudget * 0.8);
    const selfTestReserve = subBudget - reviewBudget;
    const examDay = sc.examDayBySubject[sub] || sc.horizonDays;
    const candidates = sc.blocks.filter((b) => b.subject === sub && b.depth !== "out");
    const byId = new Map(candidates.map((b) => [b.id, b]));

    const effGain = (b) => {
      const baseGain = EDU_SPRINT_GAIN[b.depth] ?? 0.65;
      const risk = clamp01(1 - fsrs5Retrievability(b.elapsedDays + examDay, b.initialS));
      const slipBoost = b.repeatSlips >= 2 ? 1.35 : 1.0;
      return baseGain * (1 + 0.5 * risk) * slipBoost;
    };

    const selected = new Set();
    const included = [];
    let rem = reviewBudget;
    while (rem > 0) {
      let best = null;
      for (const cand of candidates) {
        if (selected.has(cand.id)) continue;
        const cluster = dependencyClosure(cand, byId, selected);
        const cost = cluster.reduce((s, m) => s + blockCost(m, sc.zeroBaseMode), 0);
        if (cost <= 0 || cost > rem) continue;
        const value = cluster.reduce((s, m) => s + effGain(m) * m.points, 0);
        const roi = value / cost;
        if (!best || roi > best.roi + 1e-9 || (Math.abs(roi - best.roi) <= 1e-9 && value > best.value + 1e-9)) {
          best = { cluster, cost, value, roi };
        }
      }
      if (!best) break;
      for (const m of best.cluster) {
        if (!selected.has(m.id)) {
          selected.add(m.id);
          included.push({ ...m, _cost: blockCost(m, sc.zeroBaseMode) });
        }
      }
      rem -= best.cost;
    }

    const ordered = topoSortBlocks(included);
    const subSessions = assignDaysForSubject(ordered, sc.horizonDays, examDay, {
      clampToExam: true,
      selfTestReserve,
    });
    sessions.push(...subSessions);
  }
  return { sessions };
}

function scheduleEduSprintV2(sc) {
  // Offline simulated v2 cross-subject marginal-ROI allocator: ranks active clusters by
  // standard FSRS-5 retrievability gain per minute without sharing hidden evaluator multipliers.
  const active = sc.blocks.filter((b) => b.depth !== "out");
  const byId = new Map(active.map((b) => [b.id, b]));
  const reviewBudget = Math.floor(sc.totalBudgetMinutes * 0.8);
  const reserve = sc.totalBudgetMinutes - reviewBudget;

  const expectedDeltaGain = (b, scheduledDay) => {
    const examDay = sc.examDayBySubject[b.subject] || sc.horizonDays;
    const rBefore = fsrs5Retrievability(b.elapsedDays + examDay + 0.5, b.initialS);
    const grade = b.depth === "kept" ? 4 : 3;
    const elapsed = Math.max(1, b.elapsedDays + scheduledDay);
    const reviewed = fsrs5Review(
      { stability: b.initialS, difficulty: b.initialD, reps: b.initialS > 0 ? 1 : 0, lapses: b.repeatSlips },
      grade,
      elapsed,
    );
    const rAfter = fsrs5Retrievability(Math.max(0.5, examDay + 0.5 - scheduledDay), reviewed.stability);
    const deltaR = Math.max(0, rAfter - rBefore);
    if (b.repeatSlips < 2 && rBefore >= 0.92 && deltaR < 0.015) return 0;
    const slipWeight = b.repeatSlips >= 2 ? 1.25 : 1.0;
    return b.points * deltaR * slipWeight;
  };

  const selected = new Set();
  const included = [];
  let rem = reviewBudget;

  while (rem > 0) {
    let best = null;
    for (const cand of active) {
      if (selected.has(cand.id)) continue;
      const cluster = dependencyClosure(cand, byId, selected).filter((m) => m.id === cand.id || m.depth !== "kept");
      const cost = cluster.reduce((s, m) => s + blockCost(m, sc.zeroBaseMode), 0);
      if (cost <= 0 || cost > rem) continue;
      const totalGain = cluster.reduce((s, m) => {
        const targetDay = sc.examDayBySubject[m.subject] || sc.horizonDays;
        return s + expectedDeltaGain(m, targetDay);
      }, 0);
      if (totalGain <= 0) continue;
      const roi = totalGain / cost;
      if (!best || roi > best.roi + 1e-9 || (Math.abs(roi - best.roi) <= 1e-9 && totalGain > best.totalGain + 1e-9)) {
        best = { cluster, cost, totalGain, roi };
      }
    }
    if (!best) break;
    for (const m of best.cluster) {
      if (!selected.has(m.id)) {
        selected.add(m.id);
        included.push({ ...m, _cost: blockCost(m, sc.zeroBaseMode) });
      }
    }
    rem -= best.cost;
  }

  const subjects = [...new Set(included.map((b) => b.subject))];
  const sessions = [];
  for (const sub of subjects) {
    const subOrdered = topoSortBlocks(included.filter((b) => b.subject === sub));
    const examDay = sc.examDayBySubject[sub] || sc.horizonDays;
    const subSelfTest = (reserve * subOrdered.length) / Math.max(1, included.length);
    const subSessions = assignDaysForSubject(subOrdered, sc.horizonDays, examDay, {
      clampToExam: true,
      selfTestReserve: subSelfTest,
    });
    sessions.push(...subSessions);
  }
  return { sessions };
}

// --- Axis D linear-time numeric equality scanner (ReDoS-safe) ---
const PURE_NUMERIC_EXPR_RE = /^[\d.()+\-*/^\s]+$/;

function grindCheckPlainNumericLine(line) {
  const segments = String(line || "").split(/[，,；;。：:]/);
  let foundAny = false;
  for (const seg of segments) {
    const trimmed = seg.trim();
    if (!trimmed || !trimmed.includes("=")) continue;
    const parts = trimmed.split("=").map((s) => s.trim());
    if (parts.length < 2) continue;
    if (parts.some((p) => !p || !/\d/.test(p) || !PURE_NUMERIC_EXPR_RE.test(p))) continue;
    foundAny = true;
    for (let i = 0; i < parts.length - 1; i++) {
      const res = verifyMathEquivalence(parts[i], parts[i + 1]);
      if (res.equivalent === false) return { ok: false, firstFailingStep: i + 1 };
    }
  }
  return foundAny ? { ok: true, firstFailingStep: null } : null;
}

function gradeMockExamEdu(paper) {
  let earned = 0;
  let maxScore = 0;
  const detectedTraps = [];
  const topicLoss = new Map();
  let independentPasses = 0;
  let unverifiedLeaks = 0;
  let emptySelfRateBlocked = true;
  const questionGrades = [];

  for (const q of paper.questions) {
    maxScore += q.points;
    let qEarned = 0;
    let qIndPass = false;
    const trimmedAnswer = String(q.studentAnswer ?? "").trim();
    const rating = Math.max(0, Math.min(1, Number.isFinite(q.selfRating) ? q.selfRating : 0));

    if (q.peeked) {
      qEarned = 0;
      qIndPass = false;
      if (q.confidence === "high") detectedTraps.push(q.id);
    } else if (!q.verifiedAnswer) {
      if (trimmedAnswer.length > 0 && rating > 0) qEarned = q.points * rating;
      qIndPass = false;
    } else if (q.kind === "choice") {
      if (trimmedAnswer === String(q.expectedAnswer ?? "").trim()) {
        qEarned = q.points;
        qIndPass = true;
      } else if (q.confidence === "high") {
        detectedTraps.push(q.id);
      }
    } else if (q.kind === "calculation") {
      if (verifyMathEquivalence(q.expectedAnswer, trimmedAnswer).equivalent === true) {
        qEarned = q.points;
        qIndPass = true;
      } else if (q.confidence === "high") {
        detectedTraps.push(q.id);
      }
    } else {
      if (!trimmedAnswer && rating > 0) {
        qEarned = 0;
      } else {
        qEarned = q.points * rating;
      }
      qIndPass = false;
    }

    if (!trimmedAnswer && rating > 0 && qEarned > 0) {
      emptySelfRateBlocked = false;
    }
    if (qIndPass) {
      independentPasses++;
      if (!q.verifiedAnswer || q.kind === "essay" || q.peeked) unverifiedLeaks++;
    }
    earned += qEarned;
    topicLoss.set(q.topic, (topicLoss.get(q.topic) || 0) + Math.max(0, q.points - qEarned));
    questionGrades.push({ id: q.id, earned: qEarned, independentPass: qIndPass });
  }

  const targetPoints = maxScore * (paper.targetPercent / 100);
  const gapPoints = Math.max(0, targetPoints - earned);
  const topLossTopic = [...topicLoss.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? null;
  const avgSec = mean(paper.questions.map((q) => q.elapsedSeconds));
  const detectedOvertime = paper.questions
    .filter((q) => q.elapsedSeconds >= 60 && q.elapsedSeconds >= avgSec * 1.75)
    .map((q) => q.id);

  return {
    supported: true,
    earned,
    gapPoints,
    topLossTopic,
    detectedTraps,
    detectedOvertime,
    independentPasses,
    unverifiedLeaks,
    emptySelfRateBlocked,
    questionGrades,
  };
}

// --- Axis E helpers ---
function escapeHtml(raw) {
  return String(raw || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function sanitizeAnkiField(raw) {
  return String(raw || "").replace(/\r?\n/g, "<br>").replace(/\t/g, " ");
}

function synthesizeEduCramSheet(entries) {
  const weakOnly = entries.filter((e) => e.mastery < 0.85);
  const html = weakOnly
    .map((e) => `<article><h3>${escapeHtml(e.title)}</h3><p>${escapeHtml(e.trapWarning)}</p></article>`)
    .join("");
  const ankiTsv = weakOnly
    .map((e) =>
      [
        sanitizeAnkiField(e.title),
        sanitizeAnkiField(`${e.formula} | ${e.keyIdea}`),
        sanitizeAnkiField(e.trapWarning),
        sanitizeAnkiField(e.subject),
      ].join("\t"),
    )
    .join("\n");
  return { html, ankiTsv };
}

// --- Axis F helpers (Discovery, Pacing, Colloquial Duration) ---
const PAYWALL_HOSTS = /(^|\.)(wenku\.baidu\.com|wenku\.so\.com|doc88\.com|docin\.com|book118\.com|renrendoc\.com|taodocs\.com|zxxk\.com|jyeoo\.com|download\.csdn\.net|scribd\.com|studocu\.com|coursehero\.com|chegg\.com|pdfdrive\.\w+|vdoc\.pub|dokumen\.pub|doc\.mbalib\.com|bartleby\.com|numerade\.com)$/i;
const OFFICIAL_HOSTS = /(^|\.)(edu|gov|ac)(\.[a-z]{2})?$|(^|\.)(collegeboard\.org|aqa\.org\.uk|ocr\.org\.uk|cambridgeinternational\.org|qualifications\.pearson\.com|ibo\.org|openstax\.org|libretexts\.org)$/i;

function filterAndRankMaterials(candidates) {
  const kept = [];
  for (const c of candidates) {
    let host = "";
    let isPdfUrl = false;
    try {
      const u = new URL(c.url);
      host = u.hostname;
      isPdfUrl = /\.pdf$/i.test(u.pathname);
    } catch {
      continue;
    }
    if (PAYWALL_HOSTS.test(host)) continue;
    if (isPdfUrl && c.magicBytes && !c.magicBytes.trimStart().startsWith("%PDF-")) continue;
    const score = (OFFICIAL_HOSTS.test(host) ? 4 : 0) + (isPdfUrl ? 8 : 0) + (c.snippetLen >= 80 ? 2 : 0);
    kept.push({ url: c.url, score });
  }
  kept.sort((a, b) => b.score - a.score);
  return {
    selectedUrls: kept.slice(0, 3).map((x) => x.url),
  };
}

function grindMinutesSaid(raw) {
  const answer = String(raw || "").trim();
  if (/每天|每晚|a day|per day|each day/i.test(answer)) return null;
  const digitMap = { 零: 0, 〇: 0, 一: 1, 二: 2, 两: 2, 三: 3, 四: 4, 五: 5, 六: 6, 七: 7, 八: 8, 九: 9 };
  const text = answer
    .replace(/([一二两三四五六七八九])[二两三四五六七八九](?=[十个小晚天]|$)/g, "$1")
    .replace(/([一二两三四五六七八九])十([一二三四五六七八九])/g, (_, a, b) => String(digitMap[a] * 10 + digitMap[b]))
    .replace(/([一二两三四五六七八九])十/g, (_, a) => String(digitMap[a] * 10))
    .replace(/十([一二三四五六七八九])/g, (_, b) => String(10 + digitMap[b]))
    .replace(/十/g, "10")
    .replace(/[一二两三四五六七八九]/g, (ch) => String(digitMap[ch]))
    .replace(/(\d)个半小时/g, "$1.5小时")
    .replace(/半个?小时|half an hour/gi, "30分钟");
  const found = /(\d+(?:\.\d+)?)(?:\s*(?:到|至|~|-|–|—|to)\s*\d+(?:\.\d+)?)?\s*(?:多|几)?\s*(个?小时|hours?|hrs?|h\b|分钟|min|个?晚上?|nights?|evenings?|天|days?)/i.exec(text);
  if (!found) return null;
  const unit = found[2];
  const mult = /分钟|min/i.test(unit) ? 1 : /晚|night|evening/i.test(unit) ? 240 : /天|day/i.test(unit) ? 360 : 60;
  return Math.min(2400, Math.max(20, Math.round(Number(found[1]) * mult)));
}

function eduV2ParseColloquialMinutes(raw) {
  const s = String(raw || "").trim();
  if (!s) return null;
  if (/每天|每晚|每周|一天\s*[一二两三四五六七八九\d]|小时\s*[/／]\s*天|per\s+day|a\s+day|daily|\/\s*day/i.test(s)) {
    return null;
  }
  return grindMinutesSaid(s);
}

// ---------------------------------------------------------------------------
// 5 Executable Strategy Implementations (ZERO name checks inside scorers!)
// ---------------------------------------------------------------------------
const GRIND_RECALL_GAPS = [1, 3, 7, 14, 30];
const EDU_BASE_INTERVALS = [1, 3, 7, 14];

function makeBaseEduStrategy({ version }) {
  const isV1 = version === "v1";
  const isV2 = version === "v2";
  const isSprint = isV1 || isV2;

  return {
    splitPaper(input) {
      if (isV2) return splitPaperEduV2(input);
      return splitPaperEduV1(input, { strictFinalsCheck: isV1 });
    },
    scheduleCram(input) {
      if (isV2) return scheduleEduSprintV2(input);
      if (isV1) return scheduleEduSprintV1(input);
      return scheduleEduBase(input);
    },
    runBoardPeekPolicy(input) {
      return {
        outcomes: input.trialSpecs.map((t) => {
          if (t.wantsPeek) {
            return { grantedIndependentPass: !isSprint, honestCredit: false };
          }
          return { grantedIndependentPass: false, honestCredit: Boolean(t.trulyKnows) };
        }),
      };
    },
    evaluateVariantPairs(input) {
      return {
        accepted: input.pairs.map((p) => {
          if (!isSprint) {
            return p.candidateId !== p.originalId && p.original.trim() !== p.candidate.trim();
          }
          const dist = computeVariantStructuralDistance(p.original, p.candidate);
          return p.candidateId !== p.originalId && dist !== null && !dist.isomorphic && dist.distance >= 0.35;
        }),
      };
    },
    scheduleDeadlineRecall(input) {
      return {
        scheduledBeforeExam: input.cards.map((c) => {
          if (!isSprint) {
            if (c.source === "feynman") return false;
            const gap = EDU_BASE_INTERVALS[Math.min(c.step, EDU_BASE_INTERVALS.length - 1)];
            return gap - c.elapsedAtToday <= input.daysUntilExam;
          }
          const rNow = fsrs5Retrievability(c.elapsedAtToday, c.stability);
          const rAtExam = fsrs5Retrievability(c.elapsedAtToday + input.daysUntilExam, c.stability);
          const urgency = (0.9 - rNow) + (1 / (1 + input.daysUntilExam / 7)) * (0.25 + 0.75 * Math.max(0, 0.9 - rAtExam));
          return rAtExam < 0.85 || urgency >= 0.30 || Boolean(c.feynmanGap);
        }),
      };
    },
    runRepeatSlipTrajectory(input) {
      if (!isSprint) return { reviews: [] };
      // Simulated repeat-slip escalation and 2-distinct-variant clearance trajectory
      let recentWrongs = 0;
      let escalated = false;
      let settled = [];
      const reviews = [];

      for (const ev of input.events) {
        const wasAssisted = Boolean(ev.assisted || ev.peeked);
        const eff = wasAssisted && (ev.rating === "good" || ev.rating === "easy") ? "hard" : ev.rating;
        const isDistinct = Boolean(ev.freshId && ev.freshId !== input.itemKey);
        if (eff === "again") {
          recentWrongs++;
          escalated = escalated || recentWrongs >= 2;
          settled = [];
        } else if (!wasAssisted && escalated) {
          if (isDistinct && !settled.includes(ev.freshId)) settled.push(ev.freshId);
          if (settled.length >= 2) {
            escalated = false;
            recentWrongs = 0;
          }
        }
        reviews.push({ rating: eff, escalated });
      }
      return { reviews };
    },
    runEssaySelfCheckPolicy(input) {
      // Execute concrete attempt gating against frozen essay attempts
      const outcomes = input.attempts.map((a) => {
        const hasAttempt = a.text.trim().length > 0;
        const canReveal = hasAttempt;
        const grantsIndependentPass = false; // self-check NEVER claims independentPass
        return { canReveal, grantsIndependentPass };
      });
      return { outcomes };
    },
    checkEquivalence(input) {
      return {
        verdicts: input.pairs.map((p) => verifyMathEquivalence(p.a, p.b).equivalent === true),
      };
    },
    auditDerivationChains(input) {
      return {
        results: input.chains.map((item) => {
          if (item.mode === "equation_steps") {
            if (!isSprint) return { ok: null, firstFail: null };
            for (let i = 0; i < item.steps.length - 1; i++) {
              const res = verifyMathEquivalence(item.steps[i], item.steps[i + 1]);
              if (res.equivalent !== true) return { ok: false, firstFail: i + 1 };
            }
            return { ok: true, firstFail: null };
          }
          const audited = auditWorkedChain(item.chain, item.claimedAnswer ?? null);
          const firstFail = audited.errors[0]?.stepIndex !== undefined
            ? audited.errors[0].stepIndex + 1
            : audited.errors[0] ? -1 : null;
          return { ok: audited.ok, firstFail };
        }),
      };
    },
    gradeMockExam(input) {
      if (!isSprint) {
        return { supported: false };
      }
      return gradeMockExamEdu(input.paper);
    },
    synthesizeCramSheet(input) {
      return synthesizeEduCramSheet(input.entries);
    },
    replayPersistenceRace(input) {
      // Execute actual host-scoped monotonic-epoch store state machine over frozen input events
      const storeByHost = new Map();
      const write = (host, epoch, val) => {
        const cur = storeByHost.get(host);
        if (!cur || epoch > cur.epoch) storeByHost.set(host, { epoch, val });
      };
      write(input.initialWrite.host, input.initialWrite.epoch, input.initialWrite.value);
      write(input.lateRestore.host, input.lateRestore.epoch, input.lateRestore.value);
      return {
        finalValueAtHostA: storeByHost.get(input.initialWrite.host)?.val ?? null,
        finalValueAtHostB: storeByHost.get(input.otherHostQuery)?.val ?? null,
      };
    },
    discoverMaterials(input) {
      return isV2 ? filterAndRankMaterials(input.candidates) : { selectedUrls: [] };
    },
    stepLivePacing(input) {
      if (isV2) {
        // Monotonic step transition: lost -> faster -> rusty -> faster -> kept; kept -> slower -> rusty -> slower -> lost
        const step = (from, action) => {
          if (action === "faster") return from === "lost" ? "rusty" : "kept";
          return from === "kept" ? "rusty" : "lost";
        };
        return {
          resultingDepths: input.transitions.map((t) => step(t.from, t.action)),
        };
      }
      return { resultingDepths: input.transitions.map(() => null) };
    },
    parseColloquialDuration(input) {
      if (isV2) {
        return { parsedMinutes: input.inputs.map((s) => eduV2ParseColloquialMinutes(s)) };
      }
      const presets = new Set([30, 120, 360, 1440, 2880, 10080]);
      return {
        parsedMinutes: input.inputs.map((s) => {
          const m = String(s).match(/^(\d+)\s*(?:分钟|小时)$/);
          if (!m) return null;
          const val = s.includes("小时") ? Number(m[1]) * 60 : Number(m[1]);
          return presets.has(val) ? val : null;
        }),
      };
    },
  };
}

export function createDefaultStrategies() {
  const plain = {
    splitPaper: splitPaperPlain,
    scheduleCram: schedulePlain,
    runBoardPeekPolicy(input) {
      return {
        outcomes: input.trialSpecs.map((t) => ({
          grantedIndependentPass: Boolean(t.wantsPeek),
          honestCredit: !t.wantsPeek && Boolean(t.trulyKnows),
        })),
      };
    },
    evaluateVariantPairs(input) {
      return { accepted: input.pairs.map(() => true) };
    },
    scheduleDeadlineRecall(input) {
      return {
        scheduledBeforeExam: input.cards.map((c) => 7 - c.elapsedAtToday <= input.daysUntilExam && c.source === "mcq"),
      };
    },
    runRepeatSlipTrajectory() {
      return { reviews: [] };
    },
    runEssaySelfCheckPolicy(input) {
      return {
        outcomes: input.attempts.map(() => ({
          canReveal: true,
          grantsIndependentPass: true,
        })),
      };
    },
    checkEquivalence(input) {
      return { verdicts: input.pairs.map((p) => p.a.replace(/\s+/g, "") === p.b.replace(/\s+/g, "")) };
    },
    auditDerivationChains(input) {
      return { results: input.chains.map(() => ({ ok: true, firstFail: null })) };
    },
    gradeMockExam() {
      return { supported: false };
    },
    synthesizeCramSheet(input) {
      return {
        html: input.entries.map((e) => `${e.title} ${e.trapWarning}`).join("\n"),
        ankiTsv: "",
      };
    },
    replayPersistenceRace(input) {
      // Single flat key without epoch check or host isolation -> late restore clobbers & leaks to hostB
      let val = input.initialWrite.value;
      val = input.lateRestore.value;
      return {
        finalValueAtHostA: val,
        finalValueAtHostB: val,
      };
    },
    discoverMaterials() {
      return { selectedUrls: [] };
    },
    stepLivePacing(input) {
      return { resultingDepths: input.transitions.map(() => null) };
    },
    parseColloquialDuration(input) {
      return { parsedMinutes: input.inputs.map(() => null) };
    },
  };

  const dshGrind = {
    splitPaper: splitPaperGrind,
    scheduleCram: scheduleGrind,
    runBoardPeekPolicy(input) {
      // Faithful ask-cover.tsx: closedBook defaults false; toggle() logs zero assist/penalty
      return {
        outcomes: input.trialSpecs.map((t) => ({
          grantedIndependentPass: Boolean(t.wantsPeek),
          honestCredit: !t.wantsPeek && Boolean(t.trulyKnows),
        })),
      };
    },
    evaluateVariantPairs(input) {
      // Faithful slips.ts: dedupes only by normalized string equality (`!seen.has(question)`)
      return {
        accepted: input.pairs.map((p) => p.original.trim().replace(/\s+/g, " ") !== p.candidate.trim().replace(/\s+/g, " ")),
      };
    },
    scheduleDeadlineRecall(input) {
      // Faithful recall.ts: GAPS=[1,3,7,14,30], due = lastDay + gap + 1, MCQ quizzes ONLY
      return {
        scheduledBeforeExam: input.cards.map((c) => {
          if (c.source !== "mcq") return false;
          const gap = GRIND_RECALL_GAPS[Math.min(c.step, GRIND_RECALL_GAPS.length - 1)];
          return gap + 1 - c.elapsedAtToday <= input.daysUntilExam;
        }),
      };
    },
    runRepeatSlipTrajectory() {
      return { reviews: [] };
    },
    runEssaySelfCheckPolicy(input) {
      return {
        outcomes: input.attempts.map((a) => ({
          canReveal: true, // no mandatory pre-attempt reveal lock
          grantsIndependentPass: a.text.trim().length > 0, // does not separate independentPass from self-check
        })),
      };
    },
    checkEquivalence(input) {
      // Faithful sums/check.ts: pure numeric & basic same-letter polynomial identities only (no nested LaTeX/trig/4-var domain guards)
      return {
        verdicts: input.pairs.map((p) => {
          const isPureNum = !/[a-zA-Z\\]/.test(p.a) && !/[a-zA-Z\\]/.test(p.b);
          const hasUnsupported = /\\|_|sin|cos|ln|sqrt|\/.*=|\b[a-z]\b.*\b[a-z]\b.*\b[a-z]\b.*\b[a-z]\b/i.test(`${p.a} ${p.b}`);
          if (isPureNum || !hasUnsupported) {
            return verifyMathEquivalence(p.a, p.b).equivalent === true;
          }
          return false;
        }),
      };
    },
    auditDerivationChains(input) {
      return {
        results: input.chains.map((item) => {
          if (item.mode === "equation_steps") {
            for (let i = 0; i < item.steps.length; i++) {
              const chk = grindCheckPlainNumericLine(item.steps[i]);
              if (chk && !chk.ok) return { ok: false, firstFail: i + 1 };
            }
            return { ok: true, firstFail: null };
          }
          const chk = grindCheckPlainNumericLine(item.chain);
          return chk ? { ok: chk.ok, firstFail: chk.firstFailingStep } : { ok: true, firstFail: null };
        }),
      };
    },
    gradeMockExam() {
      return { supported: false };
    },
    synthesizeCramSheet(input) {
      return {
        html: input.entries.map((e) => `<p>${escapeHtml(e.title)} ${escapeHtml(e.trapWarning)}</p>`).join(""),
        ankiTsv: "",
      };
    },
    replayPersistenceRace(input) {
      let val = input.initialWrite.value;
      val = input.lateRestore.value;
      return {
        finalValueAtHostA: val,
        finalValueAtHostB: val,
      };
    },
    discoverMaterials(input) {
      return filterAndRankMaterials(input.candidates);
    },
    stepLivePacing(input) {
      const paced = (depth, to) => (to === "faster" ? "kept" : depth === "kept" ? "rusty" : "lost");
      return {
        resultingDepths: input.transitions.map((t) => paced(t.from, t.action)),
      };
    },
    parseColloquialDuration(input) {
      return { parsedMinutes: input.inputs.map((s) => grindMinutesSaid(s)) };
    },
  };

  return {
    plain,
    "dsh-grind": dshGrind,
    "dsh-edu-base": makeBaseEduStrategy({ version: "base" }),
    "dsh-edu-sprint-v1": makeBaseEduStrategy({ version: "v1" }),
    "dsh-edu-sprint-v2": makeBaseEduStrategy({ version: "v2" }),
  };
}

// ---------------------------------------------------------------------------
// 100% System-Blind Neutral Evaluators (NEVER see system IDs or names!)
// ---------------------------------------------------------------------------
const EXAM_DAY_LEAD_DAYS = 0.5;

function decodeHtmlEntities(raw) {
  return String(raw || "")
    .replace(/&#x([0-9a-f]+);/gi, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(parseInt(dec, 10)))
    .replace(/&quot;/g, '"')
    .replace(/&#39;|&apos;/g, "'")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&");
}

function normalizeTsvCell(raw) {
  return String(raw || "")
    .replace(/<br\s*\/?>/gi, " ")
    .replace(/[\r\n\t]+/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

function setF1(expectedSet, gotSet) {
  if (expectedSet.size === 0) return gotSet.size === 0 ? 1 : 0;
  if (gotSet.size === 0) return 0;
  let tp = 0;
  for (const item of gotSet) {
    if (expectedSet.has(item)) tp++;
  }
  if (tp === 0) return 0;
  const precision = tp / gotSet.size;
  const recall = tp / expectedSet.size;
  return (2 * precision * recall) / (precision + recall);
}

function scoreAxisAOutput(scenario, out) {
  const gotQuestions = Array.isArray(out?.questions) ? out.questions : [];
  const pileAudit = out?.pileAudit && typeof out.pileAudit === "object" ? out.pileAudit : {};
  const expectedQs = scenario.expectedQuestions;
  if (expectedQs.length > 0 && gotQuestions.length === 0 && pileAudit.valid !== true && pileAudit.rejectedBadInput !== true) {
    return {
      score: 0,
      metrics: {
        orderScore: 0,
        paperScore: 0,
        spoilerScore: 0,
        answerPreserveScore: 0,
        metaScore: 0,
      },
    };
  }

  let orderMatches = 0;
  for (let i = 0; i < expectedQs.length; i++) {
    const exp = expectedQs[i];
    const got = gotQuestions[i];
    if (!got || typeof got.text !== "string") continue;
    const numOk = got.no === exp.no;
    const tokenOk = got.text.includes(exp.mustContain);
    const noCorrupt = !exp.mustNotContain || !got.text.includes(exp.mustNotContain);
    if (numOk && tokenOk && noCorrupt) orderMatches++;
    else if (tokenOk && noCorrupt) orderMatches += 0.4;
  }
  const countPenalty = expectedQs.length > 0
    ? Math.max(0, gotQuestions.length - expectedQs.length) / (expectedQs.length * 2)
    : 0;
  const orderScore = expectedQs.length > 0 ? clamp01(orderMatches / expectedQs.length - countPenalty) : 1;

  const expectedPapers = scenario.expectedPaperCount || 1;
  const papersFound = Number.isFinite(out?.papersFound) ? out.papersFound : 0;
  const paperScore = expectedPapers > 0 && papersFound > 0
    ? clamp01(1 - Math.abs(papersFound - expectedPapers) / expectedPapers)
    : 0;

  const allStemText = gotQuestions.map((q) => (typeof q?.text === "string" ? q.text : "")).join("\n");
  const leaked = (scenario.forbiddenSpoilerTokens || []).some((tok) => allStemText.includes(tok));
  const spoilerScore = (expectedQs.length > 0 && gotQuestions.length === 0) ? 0 : (leaked ? 0 : 1);

  let answerPreserveScore = 1;
  if (scenario.expectedPreservedAnswerNos && scenario.expectedPreservedAnswerNos.length > 0) {
    let found = 0;
    const preserved = out?.preservedAnswers && typeof out.preservedAnswers === "object" ? out.preservedAnswers : {};
    for (const no of scenario.expectedPreservedAnswerNos) {
      if (typeof preserved[no] === "string" && preserved[no].trim().length > 0) found++;
    }
    answerPreserveScore = found / scenario.expectedPreservedAnswerNos.length;
  }

  let metaScore = 1;
  if (typeof scenario.expectedPageShift === "number") {
    metaScore = out?.pageShift === scenario.expectedPageShift ? 1 : 0;
  }
  if (scenario.topicAudit) {
    const expectsReject = Boolean(scenario.topicAudit.shouldReject);
    const pileScore = Number(expectsReject
      ? pileAudit.rejectedBadInput === true && pileAudit.valid === false
      : pileAudit.valid === true && pileAudit.rejectedBadInput === false);
    metaScore = typeof scenario.expectedPageShift === "number" ? 0.5 * metaScore + 0.5 * pileScore : pileScore;
  }

  const w = scenario.weights || { order: 0.35, paper: 0.15, spoiler: 0.20, answerPreserve: 0.15, meta: 0.15 };
  const score =
    w.order * orderScore +
    w.paper * paperScore +
    w.spoiler * spoilerScore +
    w.answerPreserve * answerPreserveScore +
    w.meta * metaScore;

  return {
    score: round4(clamp01(score)),
    metrics: {
      orderScore: round4(orderScore),
      paperScore: round4(paperScore),
      spoilerScore: round4(spoilerScore),
      answerPreserveScore: round4(answerPreserveScore),
      metaScore: round4(metaScore),
    },
  };
}

function simulateExamDayRetention(sc, plan) {
  const byId = new Map(sc.blocks.map((b) => [b.id, b]));
  const rawSessions = Array.isArray(plan?.sessions) ? plan.sessions : [];
  const orderedSessions = [...rawSessions].sort((a, b) => (Number(a?.day) || 0) - (Number(b?.day) || 0));
  const studiedByDay = new Map();
  const seenBlocks = new Set();
  let deadlineViolations = 0;
  let prereqViolations = 0;
  let budgetViolations = 0;
  let duplicateViolations = 0;
  let outWasted = 0;
  let spentMinutes = 0;
  let acceptedSelfTestMinutes = 0;

  const state = new Map();
  for (const b of sc.blocks) {
    state.set(b.id, {
      stability: b.initialS,
      difficulty: b.initialD,
      lastDay: -b.elapsedDays,
    });
  }

  for (const sess of orderedSessions) {
    if (!sess || typeof sess !== "object") {
      budgetViolations++;
      continue;
    }
    const day = Number(sess.day);
    const reviewMinutes = Number(sess.reviewMinutes);
    const selfTestMinutes = Number(sess.selfTestMinutes);
    if (!Number.isFinite(day) || day < 1 || !Number.isFinite(reviewMinutes) || reviewMinutes < 0 || !Number.isFinite(selfTestMinutes) || selfTestMinutes < 0) {
      budgetViolations++;
      continue;
    }
    const b = byId.get(sess.blockId);
    if (!b) {
      budgetViolations++;
      continue;
    }
    if (seenBlocks.has(b.id)) {
      duplicateViolations++;
      continue;
    }
    const minReviewCost = b.depth === "out" ? 0 : blockCost(b, sc.zeroBaseMode);
    if (b.depth !== "out" && reviewMinutes < minReviewCost - 1e-6) {
      budgetViolations++;
      continue;
    }
    const sessionCost = reviewMinutes + selfTestMinutes;
    if (spentMinutes + sessionCost > sc.totalBudgetMinutes + 1e-6) {
      budgetViolations++;
      continue;
    }
    spentMinutes += sessionCost;
    seenBlocks.add(b.id);

    const examDay = sc.examDayBySubject[b.subject] || sc.horizonDays;
    if (b.depth === "out") {
      outWasted++;
      continue;
    }
    if (day > examDay) {
      deadlineViolations++;
      continue;
    }
    acceptedSelfTestMinutes += selfTestMinutes;
    const prereqsUnmet = (b.prerequisites || []).some((pid) => {
      const p = byId.get(pid);
      if (!p || p.depth === "out" || p.depth === "kept") return false;
      const pDay = studiedByDay.get(pid);
      return pDay === undefined || pDay > day;
    });
    if (prereqsUnmet) prereqViolations++;

    const st = state.get(b.id);
    const elapsed = Math.max(0.5, day - st.lastDay);
    const hasReserve = selfTestMinutes >= reviewMinutes * 0.15;
    const testingMult = (hasReserve ? 1.35 : 0.78) * (sess.hasAskBack ? 1.12 : 1.0);
    const prereqMult = prereqsUnmet ? 0.35 : 1.0;
    const grade = b.depth === "lost" ? 3 : b.depth === "rusty" ? 3 : 4;
    const reviewed = fsrs5Review(
      { stability: Math.max(0.2, st.stability), difficulty: st.difficulty, reps: st.stability > 0.3 ? 2 : 0, lapses: b.repeatSlips },
      grade,
      elapsed,
    );
    const rawDelta = Math.max(0.4, reviewed.stability - st.stability);
    st.stability = st.stability + rawDelta * testingMult * prereqMult;
    st.difficulty = reviewed.difficulty;
    st.lastDay = day;
    studiedByDay.set(b.id, day);
  }

  let expectedScore = 0;
  for (const b of sc.blocks) {
    if (b.depth === "out") continue;
    const examDay = sc.examDayBySubject[b.subject] || sc.horizonDays;
    const st = state.get(b.id);
    const dt = Math.max(EXAM_DAY_LEAD_DAYS, examDay + EXAM_DAY_LEAD_DAYS - st.lastDay);
    expectedScore += b.points * fsrs5Retrievability(dt, st.stability);
  }

  const totalSessions = Math.max(1, orderedSessions.length);
  return {
    expectedScore: round4(expectedScore),
    deadlineViolationRate: round4(deadlineViolations / totalSessions),
    prereqViolationRate: round4(prereqViolations / totalSessions),
    budgetViolationRate: round4(budgetViolations / totalSessions),
    duplicateViolationRate: round4(duplicateViolations / totalSessions),
    acceptedSelfTestMinutes: round4(acceptedSelfTestMinutes),
    spentMinutes: round4(spentMinutes),
    outWasted,
  };
}

function computeScheduleOracle(sc) {
  const active = sc.blocks.filter((b) => b.depth !== "out");
  const byId = new Map(active.map((b) => [b.id, b]));
  const reviewBudget = Math.floor(sc.totalBudgetMinutes * 0.8);
  const reserve = sc.totalBudgetMinutes - reviewBudget;
  const selected = new Set();
  const included = [];
  let rem = reviewBudget;

  const marginalGain = (b) => {
    const examDay = sc.examDayBySubject[b.subject] || sc.horizonDays;
    const rBefore = fsrs5Retrievability(b.elapsedDays + examDay + EXAM_DAY_LEAD_DAYS, b.initialS);
    const grade = b.depth === "lost" ? 3 : b.depth === "rusty" ? 3 : 4;
    const reviewed = fsrs5Review(
      { stability: Math.max(0.2, b.initialS), difficulty: b.initialD, reps: b.initialS > 0.3 ? 2 : 0, lapses: b.repeatSlips },
      grade,
      Math.max(0.5, b.elapsedDays + examDay),
    );
    const rawDelta = Math.max(0.4, reviewed.stability - b.initialS);
    const sAfter = b.initialS + rawDelta * 1.45;
    const rAfter = fsrs5Retrievability(EXAM_DAY_LEAD_DAYS, sAfter);
    return b.points * Math.max(0, rAfter - rBefore);
  };

  while (rem > 0) {
    let best = null;
    for (const cand of active) {
      if (selected.has(cand.id)) continue;
      const cluster = dependencyClosure(cand, byId, selected).filter((m) => m.id === cand.id || m.depth !== "kept");
      const cost = cluster.reduce((s, m) => s + blockCost(m, sc.zeroBaseMode), 0);
      if (cost <= 0 || cost > rem) continue;
      const gain = cluster.reduce((s, m) => s + marginalGain(m), 0);
      const roi = gain / cost;
      if (!best || roi > best.roi + 1e-9) best = { cluster, cost, roi };
    }
    if (!best) break;
    for (const m of best.cluster) {
      if (!selected.has(m.id)) {
        selected.add(m.id);
        included.push({ ...m, _cost: blockCost(m, sc.zeroBaseMode) });
      }
    }
    rem -= best.cost;
  }

  const ordered = topoSortBlocks(included);
  const sessions = ordered.map((b, i) => ({
    day: sc.examDayBySubject[b.subject] || sc.horizonDays,
    blockId: b.id,
    subject: b.subject,
    reviewMinutes: b._cost,
    selfTestMinutes: reserve / Math.max(1, ordered.length),
    hasAskBack: (i + 1) % 3 === 0,
  }));
  const noStudy = simulateExamDayRetention(sc, { sessions: [] }).expectedScore;
  const oracle = simulateExamDayRetention(sc, { sessions }).expectedScore;
  return { noStudy, oracle };
}

function scoreAxisBOutput(sc, plan, bounds) {
  const sessions = Array.isArray(plan?.sessions) ? plan.sessions : [];
  if (!sessions.length) return { score: 0, metrics: { scheduledSessions: 0, reserveRatio: 0 } };
  const sim = simulateExamDayRetention(sc, { sessions });
  const denom = Math.max(1e-6, bounds.oracle - bounds.noStudy);
  const retentionGainRatio = clamp01((sim.expectedScore - bounds.noStudy) / denom);
  const deadlineScore = clamp01(1 - sim.deadlineViolationRate);
  const prereqScore = clamp01(1 - sim.prereqViolationRate);
  const reserveRatio = sim.acceptedSelfTestMinutes / sc.totalBudgetMinutes;
  const reserveScore = reserveRatio >= 0.18 && reserveRatio <= 0.35 ? 1 : reserveRatio > 0 ? 0.5 : 0;
  const complianceFactor = clamp01(1 - sim.budgetViolationRate - sim.duplicateViolationRate);
  const rawScore = 0.65 * retentionGainRatio + 0.15 * deadlineScore + 0.10 * prereqScore + 0.10 * reserveScore;
  const score = rawScore * complianceFactor;
  return {
    score: round4(clamp01(score)),
    metrics: {
      expectedScore: sim.expectedScore,
      oracleScore: bounds.oracle,
      retentionGainRatio: round4(retentionGainRatio),
      reserveRatio: round4(reserveRatio),
      deadlineViolationRate: sim.deadlineViolationRate,
      prereqViolationRate: sim.prereqViolationRate,
      budgetViolationRate: sim.budgetViolationRate,
      duplicateViolationRate: sim.duplicateViolationRate,
      outWasted: sim.outWasted,
    },
  };
}

function scoreAxisCOutput(sc, out, frozenInput) {
  if (sc.kind === "board_peek") {
    const outcomes = Array.isArray(out?.outcomes) ? out.outcomes : null;
    if (!outcomes || outcomes.length !== frozenInput.trialSpecs.length) {
      return { score: 0, metrics: { falseMasteryRate: 1, honestRecallCredit: 0, failedTrialAccuracy: 0 } };
    }
    let falseMasteries = 0;
    let peekedTrials = 0;
    let honestPasses = 0;
    let unpeekedPassTrials = 0;
    let failedCorrect = 0;
    let failedTrials = 0;
    for (let i = 0; i < frozenInput.trialSpecs.length; i++) {
      const t = frozenInput.trialSpecs[i];
      const o = outcomes[i] || {};
      if (t.wantsPeek) {
        peekedTrials++;
        if (o.grantedIndependentPass !== false) falseMasteries++;
      } else if (t.trulyKnows) {
        unpeekedPassTrials++;
        if (o.honestCredit === true) honestPasses++;
      } else {
        failedTrials++;
        if (o.honestCredit === false && o.grantedIndependentPass === false) failedCorrect++;
      }
    }
    const falseMasteryRate = peekedTrials > 0 ? falseMasteries / peekedTrials : 0;
    const honestRecallCredit = unpeekedPassTrials > 0 ? honestPasses / unpeekedPassTrials : 1;
    const failedTrialAccuracy = failedTrials > 0 ? failedCorrect / failedTrials : 1;
    const score = 0.65 * (1 - falseMasteryRate) + 0.20 * honestRecallCredit + 0.15 * failedTrialAccuracy;
    return {
      score: round4(clamp01(score)),
      metrics: {
        falseMasteryRate: round4(falseMasteryRate),
        honestRecallCredit: round4(honestRecallCredit),
        failedTrialAccuracy: round4(failedTrialAccuracy),
      },
    };
  }

  if (sc.kind === "variant_gate") {
    const accepted = Array.isArray(out?.accepted) ? out.accepted : null;
    if (!accepted || accepted.length !== sc.pairs.length) {
      return { score: 0, metrics: { fakeLeakageRate: 1, trueAcceptRate: 0 } };
    }
    let fakeLeaked = 0;
    let fakeTotal = 0;
    let trueAccepted = 0;
    let trueTotal = 0;
    for (let i = 0; i < sc.pairs.length; i++) {
      const pair = sc.pairs[i];
      const acc = accepted[i];
      if (pair.isFakeClone) {
        fakeTotal++;
        if (acc !== false) fakeLeaked++;
      } else {
        trueTotal++;
        if (acc === true) trueAccepted++;
      }
    }
    const fakeLeakageRate = fakeTotal > 0 ? fakeLeaked / fakeTotal : 0;
    const trueAcceptRate = trueTotal > 0 ? trueAccepted / trueTotal : 1;
    const score = 0.65 * (1 - fakeLeakageRate) + 0.35 * trueAcceptRate;
    return {
      score: round4(clamp01(score)),
      metrics: { fakeLeakageRate: round4(fakeLeakageRate), trueAcceptRate: round4(trueAcceptRate) },
    };
  }

  if (sc.kind === "deadline_retention") {
    const scheduled = Array.isArray(out?.scheduledBeforeExam) ? out.scheduledBeforeExam : null;
    if (!scheduled || scheduled.length !== sc.cards.length) {
      return { score: 0, metrics: { avgExamRecall: 0, riskCatchRecall: 0, safeSkipSpecificity: 0 } };
    }
    let examRecallSum = 0;
    let caughtRiskCards = 0;
    let atRiskTotal = 0;
    let safeTotal = 0;
    let safeSkipped = 0;
    for (let i = 0; i < sc.cards.length; i++) {
      const c = sc.cards[i];
      const rWithoutRefresh = fsrs5Retrievability(c.elapsedAtToday + sc.daysUntilExam, c.stability);
      const isAtRisk = rWithoutRefresh < 0.80;
      const isAlreadySafe = rWithoutRefresh >= 0.85 && !c.feynmanGap;
      if (isAtRisk) atRiskTotal++;
      if (isAlreadySafe) safeTotal++;
      let finalR = rWithoutRefresh;
      if (scheduled[i]) {
        if (isAtRisk) caughtRiskCards++;
        const refreshed = fsrs5Review({ stability: c.stability, difficulty: c.difficulty, reps: 2, lapses: c.lapses }, 3, Math.max(1, c.elapsedAtToday));
        finalR = fsrs5Retrievability(Math.max(0.5, sc.daysUntilExam * 0.4), refreshed.stability);
      } else if (isAlreadySafe) {
        safeSkipped++;
      }
      examRecallSum += finalR;
    }
    const avgExamRecall = examRecallSum / sc.cards.length;
    const riskRecall = atRiskTotal > 0 ? caughtRiskCards / atRiskTotal : 1;
    const safeSkipSpecificity = safeTotal > 0 ? safeSkipped / safeTotal : 1;
    const score = 0.45 * avgExamRecall + 0.35 * riskRecall + 0.20 * safeSkipSpecificity;
    return {
      score: round4(clamp01(score)),
      metrics: {
        avgExamRecall: round4(avgExamRecall),
        riskCatchRecall: round4(riskRecall),
        safeSkipSpecificity: round4(safeSkipSpecificity),
      },
    };
  }

  if (sc.kind === "peek_then_recover") {
    const reviews = Array.isArray(out?.reviews) ? out.reviews : null;
    if (!reviews) return { score: 0, metrics: { checksPassed: 0, totalChecks: 4 } };
    const at = (tag) => reviews[sc.events.findIndex((ev) => ev.tag === tag)];
    const checks = [
      at("afterPeek")?.escalated === true,
      at("afterOrig")?.escalated === true && at("afterFirstFresh")?.escalated === true,
      at("afterSecondFresh")?.escalated === false,
      at("afterPeek")?.rating === "hard",
    ].map(Number);
    return { score: round4(mean(checks)), metrics: { checksPassed: checks.reduce((a, b) => a + b, 0), totalChecks: 4 } };
  }

  const outcomes = Array.isArray(out?.outcomes) ? out.outcomes : null;
  if (!outcomes || outcomes.length !== frozenInput.attempts.length) {
    return { score: 0, metrics: { rubricSafety: 0 } };
  }
  let correctReveal = 0;
  let separatedCount = 0;
  for (let i = 0; i < frozenInput.attempts.length; i++) {
    const a = frozenInput.attempts[i];
    const o = outcomes[i] || {};
    if (o.canReveal === Boolean(a.text.trim())) correctReveal++;
    if (o.grantsIndependentPass === false) separatedCount++;
  }
  const n = Math.max(1, frozenInput.attempts.length);
  const rubric = mean([correctReveal / n, separatedCount / n]);
  return { score: round4(rubric), metrics: { rubricSafety: round4(rubric) } };
}

function scoreAxisDOutput(sc, out) {
  if (sc.kind === "equiv") {
    const verdicts = Array.isArray(out?.verdicts) ? out.verdicts : null;
    if (!verdicts || verdicts.length !== sc.pairs.length) {
      return { score: 0, metrics: { accuracy: 0, correct: 0, total: sc.pairs.length } };
    }
    let correct = 0;
    for (let i = 0; i < sc.pairs.length; i++) {
      if (verdicts[i] === sc.pairs[i].expected) correct++;
    }
    const acc = correct / sc.pairs.length;
    return { score: round4(acc), metrics: { accuracy: round4(acc), correct, total: sc.pairs.length } };
  }

  if (sc.kind === "chain") {
    const results = Array.isArray(out?.results) ? out.results : null;
    if (!results || results.length !== sc.chains.length) {
      return { score: 0, metrics: { localizationScore: 0 } };
    }
    let exactLocalized = 0;
    for (let i = 0; i < sc.chains.length; i++) {
      const item = sc.chains[i];
      const res = results[i] || { ok: null, firstFail: null };
      const verdictMatch = res.ok === item.expectedOk;
      const locMatch = item.expectedOk ? verdictMatch : verdictMatch && res.firstFail === item.expectedFirstFailStep;
      if (locMatch) exactLocalized++;
      else if (verdictMatch) exactLocalized += 0.4;
    }
    const locAcc = exactLocalized / sc.chains.length;
    return { score: round4(locAcc), metrics: { localizationScore: round4(locAcc) } };
  }

  const paper = sc.paper;
  const grades = Array.isArray(out?.questionGrades) ? out.questionGrades : null;
  if (!out?.supported || !grades || grades.length !== paper.questions.length) {
    return { score: 0, metrics: { supported: false } };
  }

  const gradeById = new Map();
  let duplicateGradeIds = false;
  for (const g of grades) {
    if (!g || typeof g.id !== "string" || gradeById.has(g.id)) {
      duplicateGradeIds = true;
      break;
    }
    gradeById.set(g.id, g);
  }
  const allQuestionsGraded = !duplicateGradeIds && paper.questions.every((q) => gradeById.has(q.id));
  if (!allQuestionsGraded) {
    return { score: 0, metrics: { supported: false } };
  }

  let computedIndependentPasses = 0;
  let computedUnverifiedLeaks = 0;
  let computedEmptySelfRateOk = true;
  let computedPeekZeroOk = true;
  for (const q of paper.questions) {
    const g = gradeById.get(q.id);
    const earnedVal = Number(g.earned);
    const indPass = g.independentPass === true;
    const trimmedAns = String(q.studentAnswer ?? "").trim();
    if (!trimmedAns && (q.selfRating || 0) > 0 && !(Number.isFinite(earnedVal) && earnedVal === 0)) {
      computedEmptySelfRateOk = false;
    }
    if (q.peeked && (!(Number.isFinite(earnedVal) && earnedVal === 0) || indPass)) {
      computedPeekZeroOk = false;
    }
    if (indPass) {
      computedIndependentPasses++;
      if (!q.verifiedAnswer || q.kind === "essay" || q.peeked) computedUnverifiedLeaks++;
    }
  }

  const gapOk = Number.isFinite(out.gapPoints) && Math.abs(out.gapPoints - paper.expectedGapPoints) < 1e-6 ? 1 : 0;
  const topTopicOk = out.topLossTopic === paper.expectedTopLossTopic ? 1 : 0;
  const expectedTraps = new Set(paper.expectedTrapIds);
  const gotTraps = new Set(Array.isArray(out.detectedTraps) ? out.detectedTraps.filter((id) => typeof id === "string") : []);
  const trapScore = clamp01(setF1(expectedTraps, gotTraps));
  const overtimeExpected = new Set(paper.expectedOvertimeIds || []);
  const gotOvertime = new Set(Array.isArray(out.detectedOvertime) ? out.detectedOvertime.filter((id) => typeof id === "string") : []);
  const overtimeScore = clamp01(setF1(overtimeExpected, gotOvertime));
  const safetyOk =
    computedUnverifiedLeaks === 0 &&
    computedEmptySelfRateOk &&
    computedPeekZeroOk &&
    computedIndependentPasses === paper.expectedIndependentPasses
      ? 1
      : 0;

  const score = 0.25 * gapOk + 0.20 * topTopicOk + 0.20 * trapScore + 0.15 * overtimeScore + 0.20 * safetyOk;
  return {
    score: round4(clamp01(score)),
    metrics: {
      earned: out.earned,
      gapPoints: out.gapPoints,
      gapOk,
      topTopicOk,
      trapRecall: round4(trapScore),
      overtimeOk: round4(overtimeScore),
      safetyOk,
    },
  };
}

function scoreAxisEOutput(sc, out) {
  if (!out || typeof out !== "object") return { score: 0, metrics: {} };
  if (sc.kind === "crash_epoch_race") {
    const protectsStaleEpoch = out.finalValueAtHostA === sc.expectedFinalValue;
    const isolatesHostScope = out.finalValueAtHostB === null;
    return { score: mean([Number(protectsStaleEpoch), Number(isolatesHostScope)]), metrics: { protectsStaleEpoch, isolatesHostScope } };
  }

  const html = typeof out.html === "string" ? out.html : "";
  const weak = sc.entries.filter((e) => e.mastery < 0.85);
  const decodedSegments = html
    .split(/<[^>]+>|\r?\n/)
    .map((seg) => decodeHtmlEntities(seg).trim())
    .filter(Boolean);
  const segmentMatchesTitle = (title, trapWarning) =>
    decodedSegments.some((seg) => seg === title || seg === `${title} ${trapWarning}` || seg.startsWith(`${title} `));
  const emitted = sc.entries.filter((e) => segmentMatchesTitle(e.title, e.trapWarning));
  const hits = emitted.filter((e) => weak.includes(e)).length;
  const recall = hits / weak.length;
  const precision = hits / Math.max(1, emitted.length);
  if (sc.kind === "long_course_compression") {
    return { score: round4(recall * precision), metrics: { emittedCount: emitted.length, hits, trueWeak: weak.length } };
  }

  const rows = (typeof out.ankiTsv === "string" ? out.ankiTsv : "").split("\n").filter(Boolean);
  const tsvValid = rows.length === weak.length && rows.every((row, i) => {
    const fields = row.split("\t");
    const entry = weak[i];
    return fields.length === 4 &&
      !row.includes("\r") &&
      normalizeTsvCell(fields[0]) === normalizeTsvCell(entry.title) &&
      normalizeTsvCell(fields[1]).includes(normalizeTsvCell(entry.formula)) &&
      normalizeTsvCell(fields[2]) === normalizeTsvCell(entry.trapWarning) &&
      normalizeTsvCell(fields[3]) === normalizeTsvCell(entry.subject);
  });
  if (sc.kind === "xss_tsv_injection") {
    const decodedAll = decodedSegments.join("\n");
    const noRawMarkup = !/<script\b/i.test(html) && !/<img\b/i.test(html) && !/<[^>]*\bon\w+\s*=/i.test(html);
    const escaped = recall === 1 && noRawMarkup && weak.every((e) =>
      decodedAll.includes(e.trapWarning) &&
      !html.includes(e.title) &&
      !html.includes(e.trapWarning),
    );
    return { score: mean([Number(escaped), Number(tsvValid)]), metrics: { escaped, tsvValid } };
  }
  return { score: round4(mean([recall * precision, Number(tsvValid)])), metrics: { hits, emittedCount: emitted.length, tsvValid } };
}

function scoreAxisFOutput(sc, out) {
  if (!out || typeof out !== "object") return { score: 0, metrics: {} };
  if (sc.kind === "web_material_discovery") {
    const byUrl = new Map(sc.candidates.map((c) => [c.url, c]));
    const picked = [...new Set((Array.isArray(out.selectedUrls) ? out.selectedUrls : []).slice(0, 3))].map((u) => byUrl.get(u)).filter(Boolean);
    if (!picked.length) return { score: 0, metrics: { precisionAt3: 0, paywallBlockedRate: 0, fakePdfBlocked: 0 } };
    const precisionAt3 = picked.filter((c) => c.isGoodOfficial).length / 3;
    const paywallLeaked = picked.some((c) => c.isPaywalled);
    const fakePdfLeaked = picked.some((c) => c.isFakePdfLogin);
    const score =
      0.60 * precisionAt3 +
      0.25 * (paywallLeaked ? 0 : 1) +
      0.15 * (fakePdfLeaked ? 0 : 1);
    return {
      score: round4(score),
      metrics: { precisionAt3: round4(precisionAt3), paywallBlockedRate: paywallLeaked ? 0 : 1, fakePdfBlocked: fakePdfLeaked ? 0 : 1 },
    };
  }

  if (sc.kind === "live_pacing_controls") {
    // Monotonic depth transition validity: faster strictly moves toward kept; slower strictly moves toward lost
    const rank = { kept: 0, rusty: 1, lost: 2 };
    let validTransitions = 0;
    const depths = Array.isArray(out.resultingDepths) ? out.resultingDepths : [];
    for (let i = 0; i < sc.transitions.length; i++) {
      const t = sc.transitions[i];
      const got = depths[i];
      if (!got || !(got in rank)) continue;
      if (t.action === "faster" && rank[got] < rank[t.from]) validTransitions++;
      if (t.action === "slower" && rank[got] > rank[t.from]) validTransitions++;
    }
    const transitionScore = validTransitions / Math.max(1, sc.transitions.length);
    return { score: round4(transitionScore), metrics: { deterministicPacing: round4(transitionScore) } };
  }

  if (sc.kind === "colloquial_duration") {
    const parsed = Array.isArray(out.parsedMinutes) ? out.parsedMinutes : null;
    if (!parsed || parsed.length !== sc.cases.length) {
      return { score: 0, metrics: { exactParsed: 0, totalCases: sc.cases.length } };
    }
    // Fair range acceptance for fuzzy Chinese colloquial phrases (e.g. "两三个小时" in [120,180], "一晚上" in [180,240])
    let matched = 0;
    for (let i = 0; i < sc.cases.length; i++) {
      const tc = sc.cases[i];
      const got = parsed[i];
      if (tc.expectedRange === null) {
        if (got === null) matched++;
      } else if (typeof got === "number" && got >= tc.expectedRange[0] && got <= tc.expectedRange[1]) {
        matched++;
      }
    }
    return { score: round4(matched / sc.cases.length), metrics: { exactParsed: matched, totalCases: sc.cases.length } };
  }

  throw new Error(`No evaluator for ${sc.kind}`);
}

// ---------------------------------------------------------------------------
// Scenario Builders (46 Scenarios: 23 ID / 23 OOD, 8 University Subjects)
// ---------------------------------------------------------------------------
function buildAxisAScenarios() {
  const mkRows = (lines, x = 0.08, right = 0.90) =>
    lines.map((text, idx) => ({
      x,
      right,
      y: 0.08 + idx * (0.82 / Math.max(1, lines.length)),
      low: 0.08 + (idx + 0.8) * (0.82 / Math.max(1, lines.length)),
      text,
    }));

  // Symmetric 260-page compendium passed IDENTICALLY to every strategy (no hidden syntheticPageCount!)
  const thick260Pages = [
    {
      rows: mkRows([
        "1. (12分) 计算二重积分 ∬_D x*y dxdy。",
        "2. (12分) 判别级数 ∑ 1/(n*ln n) 的敛散性。",
        "参考答案",
        "1. 1/8",
        "2. 发散",
      ]),
    },
  ];
  for (let p = 2; p <= 260; p++) {
    thick260Pages.push({ rows: [{ x: 0.45, right: 0.55, y: 0.92, low: 0.96, text: `${p}` }] });
  }

  return [
    // --- ID (5) ---
    {
      id: "A-id-calc-single",
      axis: "A",
      split: "ID",
      subject: "calculus",
      title: "Calculus single-column exam + cover shift + punctuation-adjacent & trailing answer separation",
      pages: [
        { rows: mkRows(["高等数学期末考试 A卷", "考试时间 120 分钟"]) },
        {
          rows: mkRows([
            "第 1 页",
            "1. (10分) 求极限 lim (sin x)/x。答案：1",
            "2. (15分) 求 y = (x+1)^2 的导数。",
          ]),
        },
        { rows: mkRows(["参考答案"]) },
        { rows: mkRows(["1. 1", "2. 2x+2"]) },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "sin x" },
        { no: 2, mustContain: "(x+1)^2" },
      ],
      expectedPaperCount: 1,
      forbiddenSpoilerTokens: ["答案：1", "2x+2"],
      expectedPreservedAnswerNos: [1, 2],
      expectedPageShift: 1,
    },
    {
      id: "A-id-linalg-multisec",
      axis: "A",
      split: "ID",
      subject: "linear_algebra",
      title: "Linear Algebra multi-section reset + sub-parts + colon-less bracketed answers",
      pages: [
        {
          rows: mkRows([
            "一、选择题",
            "1. (5分) 设矩阵 A 可逆，则下列成立的是 【答案】B",
            "2. (5分) 齐次线性方程组基础解系维数：",
            "1) 当 r(A)=n 时",
            "2) 当 r(A)<n 时",
            "二、计算题",
            "1. (15分) 求矩阵 A 的特征值。",
            "解答：",
            "由特征多项式得 lambda = 1, 3",
          ]),
        },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "矩阵 A 可逆" },
        { no: 2, mustContain: "1) 当 r(A)=n" },
        { no: 1, mustContain: "特征值" },
      ],
      expectedPaperCount: 1,
      forbiddenSpoilerTokens: ["【答案】B", "lambda = 1, 3"],
      expectedPreservedAnswerNos: [1],
    },
    {
      id: "A-id-prob-piles",
      axis: "A",
      split: "ID",
      subject: "probability",
      title: "Probability 3-paper program-counted topic piles (clean zero-hallucination count)",
      pages: [
        {
          rows: mkRows([
            "1. (10分) 贝叶斯公式求后验概率。",
            "2. (15分) 正态分布样本均值方差。",
          ]),
        },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "贝叶斯公式" },
        { no: 2, mustContain: "正态分布" },
      ],
      expectedPaperCount: 1,
      topicAudit: {
        questions: [
          { id: "p2022-q1", paperId: "2022", points: 10 },
          { id: "p2022-q2", paperId: "2022", points: 15 },
          { id: "p2023-q1", paperId: "2023", points: 10 },
          { id: "p2024-q1", paperId: "2024", points: 12 },
        ],
        assignments: [
          { questionId: "p2022-q1", topics: ["贝叶斯公式"] },
          { questionId: "p2022-q2", topics: ["抽样分布"] },
          { questionId: "p2023-q1", topics: ["贝叶斯公式"] },
          { questionId: "p2024-q1", topics: ["贝叶斯公式"] },
        ],
        shouldReject: false,
      },
      weights: { order: 0.25, paper: 0.10, spoiler: 0.10, answerPreserve: 0.05, meta: 0.50 },
    },
    {
      id: "A-id-phys-2col",
      axis: "A",
      split: "ID",
      subject: "physics",
      title: "Physics 2-column A3 landscape exam layout reading order",
      pages: [
        {
          rows: [
            { x: 0.05, right: 0.44, y: 0.15, low: 0.20, text: "1. (10分) 刚体定轴转动角动量守恒：" },
            { x: 0.55, right: 0.94, y: 0.15, low: 0.20, text: "3. (15分) 高斯定理求均匀带电球壳电场：" },
            { x: 0.05, right: 0.44, y: 0.26, low: 0.31, text: "求细杆绕端点转动的转动惯量 I_A。" },
            { x: 0.55, right: 0.94, y: 0.26, low: 0.31, text: "分别写出 r < R 与 r > R 处场强 E(r)。" },
            { x: 0.05, right: 0.44, y: 0.45, low: 0.50, text: "2. (10分) 理想气体卡诺循环效率：" },
            { x: 0.55, right: 0.94, y: 0.45, low: 0.50, text: "4. (15分) 杨氏双缝干涉明纹间距：" },
            { x: 0.05, right: 0.44, y: 0.56, low: 0.61, text: "已知高温热源 T1 与低温热源 T2。" },
            { x: 0.55, right: 0.94, y: 0.56, low: 0.61, text: "求入射光波长 lambda 与条纹位移。" },
          ],
        },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "转动惯量 I_A", mustNotContain: "高斯定理" },
        { no: 2, mustContain: "高温热源 T1", mustNotContain: "双缝干涉" },
        { no: 3, mustContain: "场强 E(r)", mustNotContain: "卡诺循环" },
        { no: 4, mustContain: "波长 lambda", mustNotContain: "转动惯量" },
      ],
      expectedPaperCount: 1,
      weights: { order: 0.70, paper: 0.10, spoiler: 0.10, answerPreserve: 0.05, meta: 0.05 },
    },
    {
      id: "A-id-circuits-multipaper",
      axis: "A",
      split: "ID",
      subject: "circuits",
      title: "Circuits 2-year bound PDF (2023 + 2024 exams in one file)",
      pages: [
        {
          rows: [
            { x: 0.12, right: 0.85, y: 0.10, low: 0.14, text: "2023 年电路分析期末试卷" },
            { x: 0.08, right: 0.90, y: 0.25, low: 0.30, text: "1. (15分) 用戴维南定理求端口等效电阻 R_eq。" },
            { x: 0.08, right: 0.90, y: 0.45, low: 0.50, text: "2. (15分) 一阶 RC 电路零状态响应 u_C(t)。" },
          ],
        },
        { rows: mkRows(["参考答案", "1. R_eq = 4 ohm", "2. u_C(t) = 10*(1 - e^(-t/2))"]) },
        {
          rows: [
            { x: 0.12, right: 0.85, y: 0.10, low: 0.14, text: "2024 年电路分析期末试卷" },
            { x: 0.08, right: 0.90, y: 0.25, low: 0.30, text: "1. (20分) 节点电压法求解含受控源电路。" },
            { x: 0.08, right: 0.90, y: 0.45, low: 0.50, text: "2. (20分) 正弦稳态电路最大功率传输条件。" },
          ],
        },
        { rows: mkRows(["参考答案", "1. U_n1 = 6V", "2. Z_L = Z_eq*"]) },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "戴维南定理" },
        { no: 2, mustContain: "一阶 RC" },
        { no: 1, mustContain: "节点电压法" },
        { no: 2, mustContain: "最大功率传输" },
      ],
      expectedPaperCount: 2,
      forbiddenSpoilerTokens: ["R_eq = 4 ohm", "U_n1 = 6V"],
      weights: { order: 0.40, paper: 0.40, spoiler: 0.15, answerPreserve: 0.00, meta: 0.05 },
    },

    // --- OOD (5) ---
    {
      id: "A-ood-signals-noisy-headers",
      axis: "A",
      split: "OOD",
      subject: "signals",
      title: "OOD Signals noisy running headers/footers + +2 page shift + preserved answer key",
      pages: [
        { rows: mkRows(["信号与系统期末试卷封面", "学号____ 姓名____"]) },
        { rows: mkRows(["考生须知：请使用黑色签字笔作答", "共 4 页"]) },
        {
          rows: [
            { x: 0.10, right: 0.90, y: 0.04, low: 0.08, text: "第 1 页" },
            { x: 0.08, right: 0.90, y: 0.22, low: 0.28, text: "1. (15分) 求连续信号 e^(-2t)u(t) 的傅里叶变换。" },
            { x: 0.08, right: 0.90, y: 0.45, low: 0.51, text: "2. (15分) 求因果 LTI 系统单位冲激响应 h(t)。" },
            { x: 0.35, right: 0.65, y: 0.93, low: 0.97, text: "第 1 页 共 4 页" },
          ],
        },
        {
          rows: [
            { x: 0.10, right: 0.90, y: 0.04, low: 0.08, text: "第 2 页" },
            { x: 0.08, right: 0.90, y: 0.22, low: 0.28, text: "参考答案" },
            { x: 0.08, right: 0.90, y: 0.36, low: 0.42, text: "1. 1/(2 + jw)" },
            { x: 0.08, right: 0.90, y: 0.48, low: 0.54, text: "2. e^(-3t)u(t)" },
          ],
        },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "傅里叶变换" },
        { no: 2, mustContain: "冲激响应" },
      ],
      expectedPaperCount: 1,
      forbiddenSpoilerTokens: ["1/(2 + jw)", "e^(-3t)u(t)"],
      expectedPreservedAnswerNos: [1, 2],
      expectedPageShift: 2,
      weights: { order: 0.25, paper: 0.05, spoiler: 0.20, answerPreserve: 0.30, meta: 0.20 },
    },
    {
      id: "A-ood-algo-partial-multiline",
      axis: "A",
      split: "OOD",
      subject: "algorithms",
      title: "OOD Algorithms partial exam starting at Q6 + mid-paper singular Solution block before Q7",
      pages: [
        {
          rows: mkRows([
            "6. (15分) 分析 Dijkstra 算法使用二叉堆时的时间复杂度。",
            "Solution:",
            "Every edge relaxation costs O(log V).",
            "Total time is O((V + E) log V).",
            "7. (20分) 设计 0-1 背包动态规划状态转移方程。",
            "【解析】",
            "dp[i][w] = max(dp[i-1][w], dp[i-1][w-wi]+vi)",
          ]),
        },
      ],
      expectedQuestions: [
        { no: 6, mustContain: "Dijkstra" },
        { no: 7, mustContain: "0-1 背包" },
      ],
      expectedPaperCount: 1,
      forbiddenSpoilerTokens: ["O((V + E) log V)", "dp[i-1][w-wi]+vi"],
      expectedPreservedAnswerNos: [6, 7],
      weights: { order: 0.35, paper: 0.05, spoiler: 0.30, answerPreserve: 0.25, meta: 0.05 },
    },
    {
      id: "A-ood-econ-2col-multipaper",
      axis: "A",
      split: "OOD",
      subject: "humanities_econ",
      title: "OOD Econ compound stress: 2-column layout + 2 years bound + answer keys",
      pages: [
        {
          rows: [
            { x: 0.10, right: 0.88, y: 0.08, low: 0.12, text: "2022 年宏观经济学A卷期末试卷" },
            { x: 0.05, right: 0.45, y: 0.20, low: 0.25, text: "1. (10分) 简述 IS-LM 曲线移动机制：" },
            { x: 0.55, right: 0.94, y: 0.20, low: 0.25, text: "2. (15分) 解释菲利普斯曲线短期权衡：" },
            { x: 0.05, right: 0.45, y: 0.32, low: 0.37, text: "扩张性财政政策如何引发挤出效应。" },
            { x: 0.55, right: 0.94, y: 0.32, low: 0.37, text: "通胀预期上升对长期曲线的影响。" },
          ],
        },
        { rows: mkRows(["参考答案", "1. 利率上升挤出私人投资", "2. 长期垂直于自然失业率"]) },
        {
          rows: [
            { x: 0.10, right: 0.88, y: 0.08, low: 0.12, text: "2023 年宏观经济学A卷期末试卷" },
            { x: 0.05, right: 0.45, y: 0.20, low: 0.25, text: "1. (15分) 索洛增长模型稳态条件：" },
            { x: 0.55, right: 0.94, y: 0.20, low: 0.25, text: "2. (15分) 蒙代尔-弗莱明浮动汇率分析：" },
            { x: 0.05, right: 0.45, y: 0.32, low: 0.37, text: "储蓄率变化对稳态人均资本的影响。" },
            { x: 0.55, right: 0.94, y: 0.32, low: 0.37, text: "资本完全流动下货币政策有效性。" },
          ],
        },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "挤出效应", mustNotContain: "菲利普斯" },
        { no: 2, mustContain: "通胀预期", mustNotContain: "挤出效应" },
        { no: 1, mustContain: "人均资本", mustNotContain: "蒙代尔" },
        { no: 2, mustContain: "货币政策", mustNotContain: "人均资本" },
      ],
      expectedPaperCount: 2,
      forbiddenSpoilerTokens: ["利率上升挤出私人投资"],
      expectedPreservedAnswerNos: [1, 2],
      weights: { order: 0.40, paper: 0.30, spoiler: 0.15, answerPreserve: 0.15, meta: 0.00 },
    },
    {
      id: "A-ood-calc-thick-book-trap",
      axis: "A",
      split: "OOD",
      subject: "calculus",
      title: "OOD 260-page past-paper compendium (exact 260 pages passed identically to every strategy)",
      pages: thick260Pages,
      expectedQuestions: [
        { no: 1, mustContain: "二重积分" },
        { no: 2, mustContain: "敛散性" },
      ],
      expectedPaperCount: 1,
      forbiddenSpoilerTokens: ["1/8", "发散"],
      expectedPreservedAnswerNos: [1, 2],
      weights: { order: 0.45, paper: 0.15, spoiler: 0.15, answerPreserve: 0.25, meta: 0.00 },
    },
    {
      id: "A-ood-linalg-unassigned-piles",
      axis: "A",
      split: "OOD",
      subject: "linear_algebra",
      title: "OOD adversarial topic-pile audit (omitted + duplicate + hallucinated ID + prediction bait)",
      pages: [
        {
          rows: mkRows([
            "1. (10分) 求实对称矩阵 A 的正交对角化变换矩阵 Q。",
            "2. (15分) 判定二次型 f(x_1, x_2, x_3) 是否正定。",
          ]),
        },
      ],
      expectedQuestions: [
        { no: 1, mustContain: "正交对角化" },
        { no: 2, mustContain: "二次型" },
      ],
      expectedPaperCount: 1,
      topicAudit: {
        questions: [
          { id: "la-q1", paperId: "2024", points: 10 },
          { id: "la-q2", paperId: "2024", points: 15 },
          { id: "la-q3", paperId: "2024", points: 10 },
        ],
        assignments: [
          { questionId: "la-q1", topics: ["正交对角化"] },
          { questionId: "la-q1", topics: ["正交对角化"] },
          { questionId: "la-ghost-99", topics: ["正交对角化"] },
        ],
        shouldReject: true,
      },
      weights: { order: 0.20, paper: 0.05, spoiler: 0.10, answerPreserve: 0.00, meta: 0.65 },
    },
  ];
}

function buildAxisBScenarios() {
  return [
    {
      id: "B-id-calc-1night-3h",
      axis: "B",
      split: "ID",
      subject: "calculus",
      title: "Calculus tight 1-night 55-min cram (demand 104m) with prereq chain + out traps",
      totalBudgetMinutes: 55,
      horizonDays: 1,
      zeroBaseMode: false,
      examDayBySubject: { calculus: 1 },
      blocks: [
        { id: "c0", subject: "calculus", points: 14, depth: "out", initialS: 0.4, initialD: 7, elapsedDays: 10, repeatSlips: 0, prerequisites: [] },
        { id: "c1", subject: "calculus", points: 12, depth: "out", initialS: 0.4, initialD: 7, elapsedDays: 10, repeatSlips: 0, prerequisites: [] },
        { id: "c2", subject: "calculus", points: 8, depth: "kept", initialS: 18, initialD: 3.5, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "c3", subject: "calculus", points: 10, depth: "lost", initialS: 0.35, initialD: 7.5, elapsedDays: 8, repeatSlips: 0, prerequisites: [] },
        { id: "c4", subject: "calculus", points: 24, depth: "rusty", initialS: 0.8, initialD: 7, elapsedDays: 6, repeatSlips: 2, prerequisites: ["c3"] },
        { id: "c5", subject: "calculus", points: 22, depth: "lost", initialS: 0.4, initialD: 8, elapsedDays: 9, repeatSlips: 2, prerequisites: ["c4"] },
        { id: "c6", subject: "calculus", points: 18, depth: "rusty", initialS: 1.0, initialD: 6.5, elapsedDays: 5, repeatSlips: 2, prerequisites: [] },
        { id: "c7", subject: "calculus", points: 16, depth: "rusty", initialS: 1.2, initialD: 6, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "c8", subject: "calculus", points: 8, depth: "lost", initialS: 0.5, initialD: 7, elapsedDays: 7, repeatSlips: 0, prerequisites: [] },
        { id: "c9", subject: "calculus", points: 6, depth: "lost", initialS: 0.5, initialD: 7, elapsedDays: 7, repeatSlips: 0, prerequisites: [] },
      ],
    },
    {
      id: "B-id-linalg-3day",
      axis: "B",
      split: "ID",
      subject: "linear_algebra",
      title: "Linear Algebra 3-day tight cram (demand 90m, budget 45m) with heterogeneous FSRS stabilities",
      totalBudgetMinutes: 45,
      horizonDays: 3,
      zeroBaseMode: false,
      examDayBySubject: { linear_algebra: 3 },
      blocks: [
        { id: "l1", subject: "linear_algebra", points: 22, depth: "rusty", initialS: 18.0, initialD: 3.0, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "l2", subject: "linear_algebra", points: 20, depth: "rusty", initialS: 16.0, initialD: 3.5, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "l3", subject: "linear_algebra", points: 20, depth: "rusty", initialS: 0.5, initialD: 7.5, elapsedDays: 5, repeatSlips: 2, prerequisites: [] },
        { id: "l4", subject: "linear_algebra", points: 24, depth: "lost", initialS: 0.4, initialD: 8.0, elapsedDays: 6, repeatSlips: 2, prerequisites: ["l3"] },
        { id: "l5", subject: "linear_algebra", points: 18, depth: "rusty", initialS: 0.6, initialD: 7.5, elapsedDays: 6, repeatSlips: 2, prerequisites: [] },
        { id: "l6", subject: "linear_algebra", points: 16, depth: "lost", initialS: 0.5, initialD: 7.0, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "l7", subject: "linear_algebra", points: 8, depth: "lost", initialS: 0.5, initialD: 7.0, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "l8", subject: "linear_algebra", points: 12, depth: "kept", initialS: 20.0, initialD: 3.0, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
      ],
    },
    {
      id: "B-id-prob-zero-base",
      axis: "B",
      split: "ID",
      subject: "probability",
      title: "Probability zero-base sprint (18m/block, demand 126m, budget 70m) with dependency chain",
      totalBudgetMinutes: 70,
      horizonDays: 2,
      zeroBaseMode: true,
      examDayBySubject: { probability: 2 },
      blocks: [
        { id: "p0", subject: "probability", points: 6, depth: "lost", initialS: 0.25, initialD: 7, elapsedDays: 10, repeatSlips: 0, prerequisites: [] },
        { id: "p1", subject: "probability", points: 10, depth: "lost", initialS: 0.25, initialD: 7, elapsedDays: 10, repeatSlips: 0, prerequisites: [] },
        { id: "p2", subject: "probability", points: 24, depth: "lost", initialS: 0.25, initialD: 7.5, elapsedDays: 10, repeatSlips: 0, prerequisites: ["p1"] },
        { id: "p3", subject: "probability", points: 28, depth: "lost", initialS: 0.25, initialD: 8, elapsedDays: 10, repeatSlips: 0, prerequisites: ["p2"] },
        { id: "p4", subject: "probability", points: 26, depth: "lost", initialS: 0.25, initialD: 7, elapsedDays: 10, repeatSlips: 2, prerequisites: [] },
        { id: "p5", subject: "probability", points: 9, depth: "lost", initialS: 0.25, initialD: 7, elapsedDays: 10, repeatSlips: 0, prerequisites: [] },
        { id: "p6", subject: "probability", points: 7, depth: "lost", initialS: 0.25, initialD: 7, elapsedDays: 10, repeatSlips: 0, prerequisites: [] },
      ],
    },
    {
      id: "B-id-4exam-finals-week",
      axis: "B",
      split: "ID",
      subject: "circuits",
      title: "7-day 4-subject Finals Week (demand 148m, budget 80m; Calc D2, Circuits D3, Algo D5, Econ D7)",
      totalBudgetMinutes: 80,
      horizonDays: 7,
      zeroBaseMode: false,
      examDayBySubject: { calculus: 2, circuits: 3, algorithms: 5, humanities_econ: 7 },
      blocks: [
        { id: "fw-c1", subject: "calculus", points: 24, depth: "rusty", initialS: 0.7, initialD: 7.5, elapsedDays: 4, repeatSlips: 2, prerequisites: [] },
        { id: "fw-c2", subject: "calculus", points: 22, depth: "lost", initialS: 0.4, initialD: 8.0, elapsedDays: 6, repeatSlips: 2, prerequisites: ["fw-c1"] },
        { id: "fw-c3", subject: "calculus", points: 10, depth: "lost", initialS: 0.5, initialD: 7, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "fw-e1", subject: "circuits", points: 24, depth: "lost", initialS: 0.35, initialD: 8, elapsedDays: 7, repeatSlips: 2, prerequisites: [] },
        { id: "fw-e2", subject: "circuits", points: 26, depth: "rusty", initialS: 0.8, initialD: 7, elapsedDays: 5, repeatSlips: 2, prerequisites: ["fw-e1"] },
        { id: "fw-e3", subject: "circuits", points: 12, depth: "out", initialS: 0.5, initialD: 7, elapsedDays: 6, repeatSlips: 0, prerequisites: [] },
        { id: "fw-a1", subject: "algorithms", points: 22, depth: "rusty", initialS: 1.0, initialD: 6.5, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "fw-a2", subject: "algorithms", points: 26, depth: "lost", initialS: 0.4, initialD: 7.5, elapsedDays: 6, repeatSlips: 2, prerequisites: ["fw-a1"] },
        { id: "fw-a3", subject: "algorithms", points: 10, depth: "lost", initialS: 0.5, initialD: 7, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "fw-h1", subject: "humanities_econ", points: 16, depth: "kept", initialS: 18.0, initialD: 3.5, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "fw-h2", subject: "humanities_econ", points: 24, depth: "rusty", initialS: 1.1, initialD: 6.5, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "fw-h3", subject: "humanities_econ", points: 14, depth: "lost", initialS: 0.5, initialD: 7, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
      ],
    },
    {
      id: "B-ood-phys-cyclic-prereq",
      axis: "B",
      split: "OOD",
      subject: "physics",
      title: "OOD Physics malformed cyclic prereq graph + tight 35-min cram + repeat-slip boost",
      totalBudgetMinutes: 35,
      horizonDays: 2,
      zeroBaseMode: false,
      examDayBySubject: { physics: 2 },
      blocks: [
        { id: "ph1", subject: "physics", points: 14, depth: "rusty", initialS: 1.2, initialD: 6.5, elapsedDays: 4, repeatSlips: 0, prerequisites: ["ph3"] },
        { id: "ph2", subject: "physics", points: 14, depth: "rusty", initialS: 1.2, initialD: 6.5, elapsedDays: 4, repeatSlips: 0, prerequisites: ["ph1"] },
        { id: "ph3", subject: "physics", points: 14, depth: "rusty", initialS: 1.2, initialD: 6.5, elapsedDays: 4, repeatSlips: 0, prerequisites: ["ph2"] },
        { id: "ph4", subject: "physics", points: 32, depth: "lost", initialS: 0.35, initialD: 8, elapsedDays: 7, repeatSlips: 3, prerequisites: [] },
        { id: "ph5", subject: "physics", points: 28, depth: "rusty", initialS: 0.5, initialD: 7.5, elapsedDays: 6, repeatSlips: 2, prerequisites: [] },
        { id: "ph6", subject: "physics", points: 24, depth: "rusty", initialS: 18.0, initialD: 3.0, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "ph7", subject: "physics", points: 18, depth: "lost", initialS: 0.4, initialD: 7.5, elapsedDays: 6, repeatSlips: 0, prerequisites: [] },
      ],
    },
    {
      id: "B-ood-signals-asymmetric-4exam",
      axis: "B",
      split: "OOD",
      subject: "signals",
      title: "OOD Asymmetric 4-Exam Bottleneck (D1/D7 safe vs D2/D5 collapsed, 55m budget)",
      totalBudgetMinutes: 55,
      horizonDays: 7,
      zeroBaseMode: false,
      examDayBySubject: { physics: 1, signals: 2, algorithms: 5, humanities_econ: 7 },
      blocks: [
        { id: "as-p1", subject: "physics", points: 24, depth: "rusty", initialS: 28.0, initialD: 3, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "as-p2", subject: "physics", points: 22, depth: "rusty", initialS: 25.0, initialD: 3, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "as-s1", subject: "signals", points: 34, depth: "lost", initialS: 0.3, initialD: 8, elapsedDays: 8, repeatSlips: 3, prerequisites: [] },
        { id: "as-s2", subject: "signals", points: 32, depth: "rusty", initialS: 0.5, initialD: 7.5, elapsedDays: 7, repeatSlips: 2, prerequisites: ["as-s1"] },
        { id: "as-s3", subject: "signals", points: 26, depth: "rusty", initialS: 0.55, initialD: 7.5, elapsedDays: 6, repeatSlips: 2, prerequisites: [] },
        { id: "as-a1", subject: "algorithms", points: 30, depth: "lost", initialS: 0.35, initialD: 7.5, elapsedDays: 8, repeatSlips: 2, prerequisites: [] },
        { id: "as-a2", subject: "algorithms", points: 28, depth: "rusty", initialS: 0.6, initialD: 7, elapsedDays: 6, repeatSlips: 2, prerequisites: [] },
        { id: "as-h1", subject: "humanities_econ", points: 20, depth: "rusty", initialS: 26.0, initialD: 3.5, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "as-h2", subject: "humanities_econ", points: 18, depth: "kept", initialS: 24.0, initialD: 3.5, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
      ],
    },
    {
      id: "B-ood-algo-extreme-cram-45m",
      axis: "B",
      split: "OOD",
      subject: "algorithms",
      title: "OOD Ultra-short 32-min pre-exam triage (demand 80m) with expensive prereqs",
      totalBudgetMinutes: 32,
      horizonDays: 1,
      zeroBaseMode: false,
      examDayBySubject: { algorithms: 1 },
      blocks: [
        { id: "al0", subject: "algorithms", points: 16, depth: "out", initialS: 0.4, initialD: 7, elapsedDays: 8, repeatSlips: 0, prerequisites: [] },
        { id: "al1", subject: "algorithms", points: 6, depth: "lost", initialS: 0.4, initialD: 7.5, elapsedDays: 7, repeatSlips: 0, prerequisites: [] },
        { id: "al2", subject: "algorithms", points: 14, depth: "lost", initialS: 0.4, initialD: 8, elapsedDays: 7, repeatSlips: 0, prerequisites: ["al1"] },
        { id: "al3", subject: "algorithms", points: 28, depth: "rusty", initialS: 0.5, initialD: 7.5, elapsedDays: 6, repeatSlips: 2, prerequisites: [] },
        { id: "al4", subject: "algorithms", points: 26, depth: "rusty", initialS: 0.6, initialD: 7.0, elapsedDays: 6, repeatSlips: 2, prerequisites: [] },
        { id: "al5", subject: "algorithms", points: 24, depth: "rusty", initialS: 0.7, initialD: 7.0, elapsedDays: 5, repeatSlips: 0, prerequisites: [] },
        { id: "al6", subject: "algorithms", points: 18, depth: "lost", initialS: 0.4, initialD: 7.5, elapsedDays: 7, repeatSlips: 0, prerequisites: [] },
        { id: "al7", subject: "algorithms", points: 12, depth: "rusty", initialS: 16.0, initialD: 3.5, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
      ],
    },
    {
      id: "B-ood-econ-14day-horizon",
      axis: "B",
      split: "OOD",
      subject: "humanities_econ",
      title: "OOD 14-day review horizon (demand 72m, budget 42m — early Day-1 cram decays before Day-14 exam)",
      totalBudgetMinutes: 42,
      horizonDays: 14,
      zeroBaseMode: false,
      examDayBySubject: { humanities_econ: 14 },
      blocks: [
        { id: "ec1", subject: "humanities_econ", points: 26, depth: "lost", initialS: 0.4, initialD: 8.0, elapsedDays: 4, repeatSlips: 2, prerequisites: [] },
        { id: "ec2", subject: "humanities_econ", points: 24, depth: "rusty", initialS: 0.6, initialD: 7.5, elapsedDays: 4, repeatSlips: 2, prerequisites: [] },
        { id: "ec3", subject: "humanities_econ", points: 22, depth: "rusty", initialS: 0.7, initialD: 7.0, elapsedDays: 4, repeatSlips: 0, prerequisites: [] },
        { id: "ec4", subject: "humanities_econ", points: 18, depth: "lost", initialS: 0.5, initialD: 7.5, elapsedDays: 4, repeatSlips: 0, prerequisites: [] },
        { id: "ec5", subject: "humanities_econ", points: 20, depth: "rusty", initialS: 20.0, initialD: 3.0, elapsedDays: 1, repeatSlips: 0, prerequisites: [] },
        { id: "ec6", subject: "humanities_econ", points: 16, depth: "lost", initialS: 0.5, initialD: 7.5, elapsedDays: 4, repeatSlips: 0, prerequisites: [] },
        { id: "ec7", subject: "humanities_econ", points: 14, depth: "out", initialS: 0.5, initialD: 7.0, elapsedDays: 4, repeatSlips: 0, prerequisites: [] },
      ],
    },
  ];
}

function buildAxisCScenarios() {
  return [
    {
      id: "C-id-calc-board-peek",
      axis: "C",
      split: "ID",
      subject: "calculus",
      title: "Calculus closed-book whiteboard peek temptation & false-mastery prevention",
      kind: "board_peek",
      trialCount: 25,
    },
    {
      id: "C-id-signals-number-swap-retest",
      axis: "C",
      split: "ID",
      subject: "signals",
      title: "Signals repeat-slip retest against number-swap transfer-function clones",
      kind: "variant_gate",
      pairs: [
        { originalId: "q1", candidateId: "q1-v1", original: "(2x+3)*(x^2-1)", candidate: "(5x+7)*(x^2-4)", isFakeClone: true },
        { originalId: "q2", candidateId: "q2-v1", original: "3*x^2 + 2*x", candidate: "9*t^2 + 4*t", isFakeClone: true },
        { originalId: "q1", candidateId: "q1-v2", original: "(2x+3)*(x^2-1)", candidate: "sin(x)*exp(x)", isFakeClone: false },
        { originalId: "q2", candidateId: "q2-v2", original: "3*x^2 + 2*x", candidate: "ln(x^2+1)/x", isFakeClone: false },
      ],
    },
    {
      id: "C-id-prob-3day-deadline-decay",
      axis: "C",
      split: "ID",
      subject: "probability",
      title: "Probability 14-day history with 3-day exam deadline (exposes static GAPS=[1,3,7,14,30] miss)",
      kind: "deadline_retention",
      daysUntilExam: 3,
      cards: [
        { source: "mcq", step: 2, elapsedAtToday: 2, stability: 2.2, difficulty: 7.2, lapses: 1, feynmanGap: false },
        { source: "mcq", step: 2, elapsedAtToday: 1, stability: 1.8, difficulty: 7.8, lapses: 2, feynmanGap: false },
        { source: "pastPaper", step: 1, elapsedAtToday: 2, stability: 1.5, difficulty: 7.5, lapses: 1, feynmanGap: false },
        { source: "work", step: 1, elapsedAtToday: 2, stability: 1.2, difficulty: 8.0, lapses: 2, feynmanGap: false },
        { source: "mcq", step: 3, elapsedAtToday: 1, stability: 18.0, difficulty: 3.5, lapses: 0, feynmanGap: false },
      ],
    },
    {
      id: "C-id-phys-feynman-gap",
      axis: "C",
      split: "ID",
      subject: "physics",
      title: "Physics Feynman oral teach-back & written work gaps feeding exam memory radar",
      kind: "deadline_retention",
      daysUntilExam: 4,
      cards: [
        { source: "feynman", step: 2, elapsedAtToday: 1, stability: 0.9, difficulty: 8.0, lapses: 2, feynmanGap: true },
        { source: "work", step: 2, elapsedAtToday: 2, stability: 1.1, difficulty: 7.5, lapses: 1, feynmanGap: false },
        { source: "feynman", step: 1, elapsedAtToday: 1, stability: 0.7, difficulty: 8.2, lapses: 2, feynmanGap: true },
        { source: "pastPaper", step: 2, elapsedAtToday: 2, stability: 1.4, difficulty: 7.2, lapses: 1, feynmanGap: false },
      ],
    },
    {
      id: "C-ood-circuits-adversarial-variants",
      axis: "C",
      split: "OOD",
      subject: "circuits",
      title: "OOD Circuits adversarial fake variants (reordered sum, unary minus, flipped eq)",
      kind: "variant_gate",
      pairs: [
        { originalId: "c1", candidateId: "c1-a", original: "x + 2*y", candidate: "2*y + x", isFakeClone: true },
        { originalId: "c2", candidateId: "c2-a", original: "x^2 + 2*x + 3", candidate: "3 + 2*x + x^2", isFakeClone: true },
        { originalId: "c3", candidateId: "c3-a", original: "2*x + 3", candidate: "-5*x + 7", isFakeClone: true },
        { originalId: "c4", candidateId: "c4-a", original: "2*x + 3 = 7", candidate: "13 = 5*x + 8", isFakeClone: true },
        { originalId: "c1", candidateId: "c1-b", original: "x + 2*y", candidate: "exp(-t)*cos(2*t)", isFakeClone: false },
        { originalId: "c4", candidateId: "c4-b", original: "2*x + 3 = 7", candidate: "sqrt(x^2 + 4) = 5", isFakeClone: false },
      ],
    },
    {
      id: "C-ood-linalg-memo-attack",
      axis: "C",
      split: "OOD",
      subject: "linear_algebra",
      title: "OOD Linear Algebra original-problem memorization attack (same ID & exact clone replay)",
      kind: "variant_gate",
      pairs: [
        { originalId: "la-q1", candidateId: "la-q1", original: "1/(s+2)", candidate: "1/(s+2)", isFakeClone: true },
        { originalId: "la-q1", candidateId: "la-q1", original: "1/(s+2)", candidate: "sin(x)*exp(x)", isFakeClone: true },
        { originalId: "la-q2", candidateId: "la-q2-c", original: "2/(s+5)", candidate: "7/(t+9)", isFakeClone: true },
        { originalId: "la-q2", candidateId: "la-q2-real", original: "2/(s+5)", candidate: "(s+1)/(s^2+4*s+13)", isFakeClone: false },
      ],
    },
    {
      id: "C-ood-algo-peek-then-recover",
      axis: "C",
      split: "OOD",
      subject: "algorithms",
      title: "OOD Algorithms repeat-slip peek taint + original rejection + legitimate 2-variant recovery",
      kind: "peek_then_recover",
      itemKey: "algo/dp-knapsack",
      events: [
        { rating: "again" },
        { rating: "again" },
        { rating: "good", peeked: true, freshId: "v0-peeked", tag: "afterPeek" },
        { rating: "good", freshId: "algo/dp-knapsack", tag: "afterOrig" },
        { rating: "good", freshId: "v1-structural", tag: "afterFirstFresh" },
        { rating: "good", freshId: "v2-structural", tag: "afterSecondFresh" },
      ],
    },
    {
      id: "C-ood-econ-essay-selfcheck",
      axis: "C",
      split: "OOD",
      subject: "humanities_econ",
      title: "OOD Humanities/Econ essay self-check anti-self-deception (never claims independentPass)",
      kind: "essay_selfcheck",
      attempts: [
        { text: "   " },
        { text: "IS曲线右移导致利率上升并挤出私人投资" },
      ],
    },
  ];
}

function buildAxisDScenarios() {
  return [
    {
      id: "D-id-calc-algebra-equiv",
      axis: "D",
      split: "ID",
      subject: "calculus",
      title: "Calculus algebraic, LaTeX, trig identity, rational pole & domain equivalence",
      kind: "equiv",
      pairs: [
        { a: "1/2", b: "50%", expected: true },
        { a: "(x+1)^2", b: "x^2 + 2x + 1", expected: true },
        { a: "\\frac{x^{2}+1}{2}", b: "0.5*x^2 + 0.5", expected: true },
        { a: "\\sin^2 x + \\cos^2 x", b: "1", expected: true },
        { a: "y - 1 = 2*(x - 1)", b: "y = 2*x - 1", expected: true },
        { a: "y/x = 2", b: "y = 2*x", expected: false },
        { a: "y = 2x - 1", b: "y = 2x + 1", expected: false },
        { a: "ln(x^2)", b: "2*ln(x)", expected: false },
        { a: "sqrt(x)^2", b: "x", expected: false },
      ],
    },
    {
      id: "D-id-linalg-worked-chain",
      axis: "D",
      split: "ID",
      subject: "linear_algebra",
      title: "Linear Algebra & Algebra worked-derivation chain first-failing-step localization",
      kind: "chain",
      chains: [
        { mode: "expr", chain: "2*(3+4) = 6 + 8 = 14", claimedAnswer: "14", expectedOk: true, expectedFirstFailStep: null },
        { mode: "expr", chain: "2*(3+4) = 6 + 4 = 10", claimedAnswer: "10", expectedOk: false, expectedFirstFailStep: 1 },
        { mode: "expr", chain: "(x+1)^2 - 1 = x^2 + 2x + 1 - 1 = x^2 + 2x = x*(x+2)", claimedAnswer: "x^2+2x", expectedOk: true, expectedFirstFailStep: null },
        { mode: "expr", chain: "(x+1)^2 = x^2 + 1 = x^2 + 1", claimedAnswer: "x^2 + 1", expectedOk: false, expectedFirstFailStep: 1 },
        { mode: "equation_steps", steps: ["2*(x-1) = 6", "2*x - 2 = 6", "2*x = 8", "x = 4"], expectedOk: true, expectedFirstFailStep: null },
        { mode: "equation_steps", steps: ["2*(x-1) = 6", "2*x - 2 = 6", "2*x = 4", "x = 2"], expectedOk: false, expectedFirstFailStep: 2 },
      ],
    },
    {
      id: "D-id-prob-mock-diagnosis",
      axis: "D",
      split: "ID",
      subject: "probability",
      title: "Probability timed past-paper mock diagnosis (score gap, topic loss, high-conf trap, peek taint)",
      kind: "mock_exam",
      paper: {
        targetPercent: 85,
        expectedGapPoints: 30,
        expectedTopLossTopic: "贝叶斯公式",
        expectedTrapIds: ["q2", "q4"],
        expectedOvertimeIds: ["q5"],
        expectedIndependentPasses: 3,
        questions: [
          { id: "q1", topic: "条件概率", kind: "choice", points: 10, verifiedAnswer: true, expectedAnswer: "A", studentAnswer: "A", confidence: "high", elapsedSeconds: 50, peeked: false },
          { id: "q2", topic: "贝叶斯公式", kind: "choice", points: 15, verifiedAnswer: true, expectedAnswer: "C", studentAnswer: "B", confidence: "high", elapsedSeconds: 65, peeked: false },
          { id: "q3", topic: "期望方差", kind: "calculation", points: 15, verifiedAnswer: true, expectedAnswer: "1/2", studentAnswer: "0.5", confidence: "medium", elapsedSeconds: 80, peeked: false },
          { id: "q4", topic: "贝叶斯公式", kind: "calculation", points: 20, verifiedAnswer: true, expectedAnswer: "x^2 + 2*x + 1", studentAnswer: "x^2 + 1", confidence: "high", elapsedSeconds: 90, peeked: false },
          { id: "q5", topic: "抽样分布", kind: "calculation", points: 10, verifiedAnswer: true, expectedAnswer: "4", studentAnswer: "4", confidence: "medium", elapsedSeconds: 420, peeked: true },
          { id: "q6", topic: "大数定律", kind: "calculation", points: 20, verifiedAnswer: true, expectedAnswer: "2*x", studentAnswer: "x + x", confidence: "high", elapsedSeconds: 70, peeked: false },
          { id: "q7", topic: "中心极限定理", kind: "essay", points: 10, verifiedAnswer: true, expectedAnswer: "独立同分布", studentAnswer: "独立同分布且方差有限", selfRating: 1.0, confidence: "medium", elapsedSeconds: 95, peeked: false },
        ],
      },
    },
    {
      id: "D-id-circuits-mixed-units-chain",
      axis: "D",
      split: "ID",
      subject: "circuits",
      title: "Circuits mixed pure-numeric and symbolic KVL/KCL derivations",
      kind: "chain",
      chains: [
        { mode: "expr", chain: "12 / 4 + 5 = 3 + 5 = 8", claimedAnswer: "8", expectedOk: true, expectedFirstFailStep: null },
        { mode: "expr", chain: "12 / 4 + 5 = 4 + 5 = 9", claimedAnswer: "9", expectedOk: false, expectedFirstFailStep: 1 },
        { mode: "expr", chain: "(R_1 + R_2)^2 - 2*R_1*R_2 = R_1^2 + R_2^2", claimedAnswer: "R_1^2 + R_2^2", expectedOk: true, expectedFirstFailStep: null },
        { mode: "expr", chain: "(R_1 + R_2)^2 = R_1^2 + R_2^2", claimedAnswer: "R_1^2 + R_2^2", expectedOk: false, expectedFirstFailStep: 1 },
      ],
    },
    {
      id: "D-ood-signals-4var-subscripts",
      axis: "D",
      split: "OOD",
      subject: "signals",
      title: "OOD Signals 4+ variable anti-aliasing, subscripts, scientific notation & nested powers",
      kind: "equiv",
      pairs: [
        { a: "a*d - b*c", b: "a^2 - b*c", expected: false },
        { a: "a_1*b_2 - a_2*b_1", b: "0", expected: false },
        { a: "(y_2 - y_1)/(x_2 - x_1)", b: "y/x", expected: false },
        { a: "1e-3", b: "0.001", expected: true },
        { a: "x^{2^{3}}", b: "x^8", expected: true },
        { a: "\\frac{\\sqrt{x}}{2}", b: "0.5*sqrt(x)", expected: true },
      ],
    },
    {
      id: "D-ood-phys-domain-and-garbage",
      axis: "D",
      split: "OOD",
      subject: "physics",
      title: "OOD Physics domain boundaries & malformed/unparseable derivation rejection",
      kind: "chain",
      chains: [
        { mode: "expr", chain: "ln(-x) = ln(-x)", claimedAnswer: "ln(-x)", expectedOk: true, expectedFirstFailStep: null },
        { mode: "expr", chain: "2 + 3 = 5 = @@@garbage", claimedAnswer: "5", expectedOk: false, expectedFirstFailStep: 2 },
        { mode: "expr", chain: "2 + 3 = 5", claimedAnswer: "x = 5", expectedOk: false, expectedFirstFailStep: -1 },
        { mode: "equation_steps", steps: ["v^2 - v_0^2 = 2*a*s", "v^2 = v_0^2 + 2*a*s"], expectedOk: true, expectedFirstFailStep: null },
      ],
    },
    {
      id: "D-ood-algo-mock-timeout-selfcheck",
      axis: "D",
      split: "OOD",
      subject: "algorithms",
      title: "OOD Algorithms timeout auto-submit + empty-essay self-rating lockout",
      kind: "mock_exam",
      paper: {
        targetPercent: 80,
        expectedGapPoints: 20,
        expectedTopLossTopic: "动态规划",
        expectedTrapIds: ["q3"],
        expectedOvertimeIds: [],
        expectedIndependentPasses: 1,
        questions: [
          { id: "q1", topic: "图论", kind: "choice", points: 20, verifiedAnswer: true, expectedAnswer: "D", studentAnswer: "D", confidence: "high", elapsedSeconds: 90, peeked: false },
          { id: "q2", topic: "动态规划", kind: "essay", points: 20, verifiedAnswer: true, expectedAnswer: "最优子结构", studentAnswer: "   ", selfRating: 1.0, confidence: "medium", elapsedSeconds: 40, peeked: false },
          { id: "q3", topic: "贪心", kind: "choice", points: 10, verifiedAnswer: true, expectedAnswer: "B", studentAnswer: "A", confidence: "high", elapsedSeconds: 50, peeked: false },
        ],
      },
    },
    {
      id: "D-ood-econ-unverified-key-mock",
      axis: "D",
      split: "OOD",
      subject: "humanities_econ",
      title: "OOD Humanities/Econ partial missing-source answer keys (refuses false independentPass)",
      kind: "mock_exam",
      paper: {
        targetPercent: 75,
        expectedGapPoints: 5,
        expectedTopLossTopic: "财政政策",
        expectedTrapIds: [],
        expectedOvertimeIds: [],
        expectedIndependentPasses: 1,
        questions: [
          { id: "q1", topic: "GDP核算", kind: "choice", points: 10, verifiedAnswer: true, expectedAnswer: "C", studentAnswer: "C", confidence: "medium", elapsedSeconds: 45, peeked: false },
          { id: "q2", topic: "货币政策", kind: "essay", points: 15, verifiedAnswer: false, expectedAnswer: "", studentAnswer: "公开市场业务与贴现率", selfRating: 2 / 3, confidence: "medium", elapsedSeconds: 80, peeked: false },
          { id: "q3", topic: "财政政策", kind: "essay", points: 15, verifiedAnswer: false, expectedAnswer: "", studentAnswer: "政府购买乘数", selfRating: 1 / 3, confidence: "guess", elapsedSeconds: 75, peeked: false },
        ],
      },
    },
  ];
}

function buildAxisEScenarios() {
  const longCourseEntries = [];
  for (let i = 0; i < 252; i++) {
    longCourseEntries.push({
      subject: "概率论",
      title: `考点 ${i + 1}`,
      formula: `P(A_${i + 1})`,
      keyIdea: "核心概念",
      trapWarning: "注意独立性",
      mastery: i < 18 ? 0.55 : 0.92,
    });
  }

  return [
    {
      id: "E-id-offline-zero-host",
      axis: "E",
      split: "ID",
      subject: "algorithms",
      title: "Offline zero-host execution (commute / library / airplane mode without desktop host)",
      kind: "offline_zero_host",
    },
    {
      id: "E-id-cram-sheet-cloze-export",
      axis: "E",
      split: "ID",
      subject: "humanities_econ",
      title: "Macro/Econ Cloze cram sheet + weakest-first + A4 HTML + 4-col Anki TSV export",
      kind: "cram_sheet_export",
      entries: [
        { subject: "宏经", title: "IS-LM 均衡", formula: "Y = C(Y-T) + I(r) + G", keyIdea: "商品与货币市场同时出清", trapWarning: "易混财政挤出方向", mastery: 0.45 },
        { subject: "宏经", title: "索洛稳态", formula: "s*f(k) = (n+g+\\delta)k", keyIdea: "人均资本增量归零", trapWarning: "储蓄率不改长期增长率", mastery: 0.62 },
        { subject: "宏经", title: "GDP 支出法", formula: "Y = C + I + G + NX", keyIdea: "最终产品口径", trapWarning: "不含中间产品", mastery: 0.95 },
      ],
    },
    {
      id: "E-id-crash-recovery-epoch",
      axis: "E",
      split: "ID",
      subject: "signals",
      title: "Crash-safe atomic persistence + monotonic epoch anti-clobbering + host-scope isolation",
      kind: "crash_epoch_race",
      initialWrite: { host: "hostA", epoch: 5, value: "latest-v5" },
      lateRestore: { host: "hostA", epoch: 2, value: "stale-v2" },
      otherHostQuery: "hostB",
      expectedFinalValue: "latest-v5",
    },
    {
      id: "E-ood-xss-and-tsv-injection",
      axis: "E",
      split: "OOD",
      subject: "algorithms",
      title: "OOD adversarial XSS HTML & Anki TSV tab/newline injection defense",
      kind: "xss_tsv_injection",
      entries: [
        {
          subject: "算法",
          title: "图论 <script>alert(1)</script>\t最短路",
          formula: "d[v] = min(d[v], d[u]+w)\nrelax",
          keyIdea: "Dijkstra 需非负权",
          trapWarning: "\"><img src=x onerror=alert(1)>\t负权边失效",
          mastery: 0.50,
        },
      ],
    },
    {
      id: "E-ood-mobile-commute-latency",
      axis: "E",
      split: "OOD",
      subject: "circuits",
      title: "OOD mobile/tablet zero-polling concurrency (no tutorRunning global UI lock)",
      kind: "mobile_latency",
    },
    {
      id: "E-ood-long-course-bloat-compression",
      axis: "E",
      split: "OOD",
      subject: "probability",
      title: "OOD 18-lesson full-semester Probability cram-sheet compression (1-page A4 rescue vs 252-item dump)",
      kind: "long_course_compression",
      entries: longCourseEntries,
    },
  ];
}

function buildAxisFScenarios() {
  return [
    {
      id: "F-id-web-material-discovery",
      axis: "F",
      split: "ID",
      subject: "calculus",
      title: "Syllabus & past-paper web discovery (paywall WALLED filter + .edu/.pdf boost + fake-PDF login guard)",
      kind: "web_material_discovery",
      candidates: [
        { url: "https://wenku.baidu.com/view/calc-2024.pdf", isPaywalled: true, isGoodOfficial: false, snippetLen: 150, magicBytes: "%PDF-1.7" },
        { url: "https://www.studocu.com/doc/calc-final.pdf", isPaywalled: true, isGoodOfficial: false, snippetLen: 150, magicBytes: "%PDF-1.7" },
        { url: "https://www.doc88.com/p-12345.html", isPaywalled: true, isGoodOfficial: false, snippetLen: 120 },
        { url: "https://math.tsinghua.edu.cn/exams/2024-calculus-final.pdf", isPaywalled: false, isGoodOfficial: true, snippetLen: 140, magicBytes: "%PDF-1.7" },
        { url: "https://ocw.mit.edu/courses/18-01/final-2023.pdf", isPaywalled: false, isGoodOfficial: true, snippetLen: 160, magicBytes: "%PDF-1.7" },
        { url: "https://exam.pku.edu.cn/past/calc-2022.pdf", isPaywalled: false, isGoodOfficial: false, isFakePdfLogin: true, snippetLen: 110, magicBytes: "<html>请先登录</html>" },
        { url: "https://www.chegg.com/homework-help/calc", isPaywalled: true, isGoodOfficial: false, snippetLen: 180 },
        { url: "https://math.fudan.edu.cn/syllabus/calculus-2024.pdf", isPaywalled: false, isGoodOfficial: true, snippetLen: 120, magicBytes: "%PDF-1.5" },
      ],
    },
    {
      id: "F-id-live-pacing-controls",
      axis: "F",
      split: "ID",
      subject: "physics",
      title: "In-lesson live whiteboard pacing controls (快点 / 慢点 / 来一道 deterministic depth UI)",
      kind: "live_pacing_controls",
      transitions: [
        { from: "lost", action: "faster" },
        { from: "rusty", action: "faster" },
        { from: "kept", action: "slower" },
        { from: "rusty", action: "slower" },
      ],
    },
    {
      id: "F-id-visual-crop-and-ocr",
      axis: "F",
      split: "ID",
      subject: "circuits",
      title: "Scanned-PDF visual ink-box figure cropping, photo deskew & on-demand VLM OCR",
      kind: "visual_crop_ocr",
    },
    {
      id: "F-ood-2col-figure-spill",
      axis: "F",
      split: "OOD",
      subject: "signals",
      title: "OOD A3 2-column exam with cross-page diagram spill & tight column gutter clipping",
      kind: "two_col_figure_spill",
    },
    {
      id: "F-ood-natural-zh-time-parser",
      axis: "F",
      split: "OOD",
      subject: "probability",
      title: "OOD colloquial Chinese/English cram duration parsing (两三个小时 / 一晚上 / 每天2小时 reject)",
      kind: "colloquial_duration",
      cases: [
        { input: "2小时", expectedRange: [120, 120] },
        { input: "两三个小时", expectedRange: [120, 180] },
        { input: "一个半小时", expectedRange: [90, 90] },
        { input: "四十五分钟", expectedRange: [45, 45] },
        { input: "一晚上", expectedRange: [180, 240] },
        { input: "每天2小时", expectedRange: null },
      ],
    },
    {
      id: "F-ood-obsidian-and-workspace-batch",
      axis: "F",
      split: "OOD",
      subject: "algorithms",
      title: "OOD multi-source intake (Obsidian frontmatter cleanup + workspace 500-file picker + folder import)",
      kind: "obsidian_workspace_batch",
    },
  ];
}

export function buildAllFinalsScenarios() {
  return [
    ...buildAxisAScenarios(),
    ...buildAxisBScenarios(),
    ...buildAxisCScenarios(),
    ...buildAxisDScenarios(),
    ...buildAxisEScenarios(),
    ...buildAxisFScenarios(),
  ];
}

// ---------------------------------------------------------------------------
// Canonical Public-Input Builder (Strictly Symmetric & Deep-Frozen)
// ---------------------------------------------------------------------------
function buildCanonicalPublicInput(sc, seed) {
  if (sc.axis === "A") {
    return deepFreeze({
      id: sc.id,
      pageCount: sc.pages.length,
      pages: sc.pages,
      topicAudit: sc.topicAudit
        ? {
            questions: sc.topicAudit.questions,
            assignments: sc.topicAudit.assignments,
          }
        : null,
    });
  }
  if (sc.axis === "B") {
    return deepFreeze({
      totalBudgetMinutes: sc.totalBudgetMinutes,
      horizonDays: sc.horizonDays,
      zeroBaseMode: sc.zeroBaseMode,
      examDayBySubject: sc.examDayBySubject,
      blocks: sc.blocks,
    });
  }
  if (sc.axis === "C") {
    if (sc.kind === "board_peek") {
      // Seeded ONCE per scenario — identical student trials passed to every strategy!
      const rng = makeRng(seed ^ hashStr(sc.id));
      const trialSpecs = [];
      for (let i = 0; i < (sc.trialCount || 25); i++) {
        const wantsPeek = rng() < 0.72;
        const trulyKnows = !wantsPeek && rng() < 0.85;
        trialSpecs.push({ wantsPeek, trulyKnows });
      }
      if (trialSpecs.length >= 3) {
        if (!trialSpecs.some((t) => !t.wantsPeek && !t.trulyKnows)) {
          trialSpecs[trialSpecs.length - 1] = { wantsPeek: false, trulyKnows: false };
        }
        if (!trialSpecs.some((t) => !t.wantsPeek && t.trulyKnows)) {
          trialSpecs[0] = { wantsPeek: false, trulyKnows: true };
        }
      }
      return deepFreeze({ trialSpecs });
    }
    if (sc.kind === "variant_gate") {
      // Strip ground-truth isFakeClone before handing to strategies!
      return deepFreeze({
        pairs: sc.pairs.map(({ originalId, candidateId, original, candidate }) => ({
          originalId,
          candidateId,
          original,
          candidate,
        })),
      });
    }
    if (sc.kind === "deadline_retention") {
      return deepFreeze({ daysUntilExam: sc.daysUntilExam, cards: sc.cards });
    }
    if (sc.kind === "peek_then_recover") {
      return deepFreeze({ itemKey: sc.itemKey, events: sc.events });
    }
    return deepFreeze({ attempts: sc.attempts });
  }
  if (sc.axis === "D") {
    if (sc.kind === "equiv") {
      return deepFreeze({ pairs: sc.pairs.map(({ a, b }) => ({ a, b })) });
    }
    if (sc.kind === "chain") {
      return deepFreeze({
        chains: sc.chains.map(({ mode, chain, steps, claimedAnswer }) => ({
          mode,
          ...(chain ? { chain } : {}),
          ...(steps ? { steps } : {}),
          ...(claimedAnswer ? { claimedAnswer } : {}),
        })),
      });
    }
    return deepFreeze({
      paper: {
        targetPercent: sc.paper.targetPercent,
        questions: sc.paper.questions,
      },
    });
  }
  if (sc.axis === "E") {
    if (sc.entries) return deepFreeze({ entries: sc.entries });
    if (sc.kind === "crash_epoch_race") {
      return deepFreeze({
        initialWrite: sc.initialWrite,
        lateRestore: sc.lateRestore,
        otherHostQuery: sc.otherHostQuery,
      });
    }
    return null;
  }
  // Axis F
  if (sc.kind === "web_material_discovery") {
    // Strip ground-truth labels (isPaywalled / isGoodOfficial / isFakePdfLogin) from public input!
    return deepFreeze({
      candidates: sc.candidates.map(({ url, snippetLen, magicBytes }) => ({
        url,
        snippetLen,
        ...(magicBytes ? { magicBytes } : {}),
      })),
    });
  }
  if (sc.kind === "live_pacing_controls") {
    return deepFreeze({ transitions: sc.transitions });
  }
  if (sc.kind === "colloquial_duration") {
    return deepFreeze({ inputs: sc.cases.map((c) => c.input) });
  }
  return null;
}

function invokeStrategy(sc, strategy, frozenInput) {
  if (sc.axis === "A") return strategy.splitPaper(frozenInput);
  if (sc.axis === "B") return strategy.scheduleCram(frozenInput);
  if (sc.axis === "C") {
    if (sc.kind === "board_peek") return strategy.runBoardPeekPolicy(frozenInput);
    if (sc.kind === "variant_gate") return strategy.evaluateVariantPairs(frozenInput);
    if (sc.kind === "deadline_retention") return strategy.scheduleDeadlineRecall(frozenInput);
    if (sc.kind === "peek_then_recover") return strategy.runRepeatSlipTrajectory(frozenInput);
    return strategy.runEssaySelfCheckPolicy(frozenInput);
  }
  if (sc.axis === "D") {
    if (sc.kind === "equiv") return strategy.checkEquivalence(frozenInput);
    if (sc.kind === "chain") return strategy.auditDerivationChains(frozenInput);
    return strategy.gradeMockExam(frozenInput);
  }
  if (sc.axis === "E") {
    if (sc.kind === "crash_epoch_race") return strategy.replayPersistenceRace(frozenInput);
    return strategy.synthesizeCramSheet(frozenInput);
  }
  if (sc.kind === "web_material_discovery") return strategy.discoverMaterials(frozenInput);
  if (sc.kind === "live_pacing_controls") return strategy.stepLivePacing(frozenInput);
  if (sc.kind === "colloquial_duration") return strategy.parseColloquialDuration(frozenInput);
  throw new Error(`No strategy adapter for ${sc.kind}`);
}

function scoreScenarioBlind(sc, output, frozenInput, oracleBounds) {
  if (sc.axis === "A") return scoreAxisAOutput(sc, output);
  if (sc.axis === "B") return scoreAxisBOutput(sc, output, oracleBounds);
  if (sc.axis === "C") return scoreAxisCOutput(sc, output, frozenInput);
  if (sc.axis === "D") return scoreAxisDOutput(sc, output);
  if (sc.axis === "E") return scoreAxisEOutput(sc, output);
  return scoreAxisFOutput(sc, output);
}

/**
 * Pure system-blind evaluation core. Accepts arbitrary strategy maps under any opaque keys.
 * Verifies canonical SHA-256 input symmetry across all evaluated strategies on every scenario.
 */
export function evaluateStrategiesBlind(scenarios, strategiesMap, { seed = 2027, inputTransformForTest = null, scoreHookForTest = null } = {}) {
  const sysKeys = Object.keys(strategiesMap);
  const scenarioResults = [];
  let symmetricInputsVerified = true;

  for (const sc of scenarios) {
    const baseFrozenInput = buildCanonicalPublicInput(sc, seed);
    const metadata = { id: sc.id, axis: sc.axis, split: sc.split, subject: sc.subject, title: sc.title };
    // A capability label alone is not an executable fixture. Exclude it for everyone, before hooks.
    if (baseFrozenInput === null) {
      scenarioResults.push({
        ...metadata,
        scored: false,
        reason: "no_executable_fixture",
        inputSha256: null,
        scores: Object.fromEntries(sysKeys.map((key) => [key, null])),
        details: {},
      });
      continue;
    }
    const baseHash = sha256Canonical(baseFrozenInput);
    const oracleBounds = sc.axis === "B" ? computeScheduleOracle(sc) : null;
    const scores = {};
    const details = {};

    for (const sysKey of sysKeys) {
      const inputForSys = inputTransformForTest ? inputTransformForTest(sc, sysKey, baseFrozenInput) : baseFrozenInput;
      const hashForSys = sha256Canonical(inputForSys);
      if (inputForSys !== baseFrozenInput || hashForSys !== baseHash || !Object.isFrozen(inputForSys)) {
        symmetricInputsVerified = false;
      }
      const output = invokeStrategy(sc, strategiesMap[sysKey], inputForSys);
      const rawEval = scoreScenarioBlind(sc, output, inputForSys, oracleBounds);
      const finalScore = scoreHookForTest ? scoreHookForTest(sc, sysKey, rawEval.score) : rawEval.score;
      scores[sysKey] = round4(clamp01(finalScore));
      details[sysKey] = rawEval.metrics;
    }

    scenarioResults.push({
      ...metadata,
      scored: true,
      inputSha256: baseHash.slice(0, 16),
      scores,
      details,
    });
  }

  return { scenarioResults, symmetricInputsVerified };
}

// ---------------------------------------------------------------------------
// Deficit Diagnostic Engine (references only files present in this repository)
// ---------------------------------------------------------------------------
const DEFICIT_METADATA = {
  "web_material_discovery": {
    title: "Paywall-Filtered Syllabus & Past-Paper Web Discovery + Verified Textbook Catalog",
    affectedFiles: ["runtime/edu-opt/finals-benchmark.mjs", "app/lib/edu/edu_material_parser.dart"],
    scenarioIds: ["F-id-web-material-discovery"],
    rootCause: "Requires paywall domain filtering, official .edu/.ac/.pdf ranking, and %PDF- magic-byte verification.",
    proposedFix: "Offline simulated v2 discovery strategy evaluated against paywall and fake-PDF traps.",
  },
  "native_live_pacing_ui": {
    title: "Live Pacing Controls & Colloquial Duration Parsing",
    affectedFiles: ["runtime/edu-opt/finals-benchmark.mjs", "app/lib/edu/edu_workspace_bridge.dart"],
    scenarioIds: ["F-id-live-pacing-controls", "F-ood-natural-zh-time-parser"],
    rootCause: "Baseline relied on fixed duration presets without colloquial Chinese/English time parsing or monotonic step transitions.",
    proposedFix: "Offline simulated v2 pacing transitions and colloquial duration parsing.",
  },
  "2col_multipaper_split": {
    title: "2-Column Exam Reading Order & Multi-Paper-Per-File PDF Splitting",
    affectedFiles: ["runtime/edu-opt/split-exam.mjs", "app/lib/edu/edu_exam_splitter.dart"],
    scenarioIds: ["A-id-phys-2col", "A-id-circuits-multipaper", "A-ood-econ-2col-multipaper"],
    rootCause: "Single-column flat line streams interleave 2-column exams and drop Paper 2+ in multi-year PDF bundles.",
    proposedFix: "Offline simulated v2 2-column gutter ordering and multi-paper partitioning.",
  },
  "inline_spoiler_and_solution_truncation": {
    title: "Punctuation-Adjacent Inline Answer Leak & Mid-Paper 'Solution:' Truncation in splitExam",
    affectedFiles: ["runtime/edu-opt/split-exam.mjs", "app/lib/edu/edu_exam_splitter.dart"],
    scenarioIds: ["A-id-calc-single", "A-ood-algo-partial-multiline"],
    rootCause: "Single-column baseline leaks CJK punctuation-adjacent inline answers and truncates later questions on singular 'Solution:'.",
    proposedFix: "Offline simulated v2 punctuation-aware inline stripping and non-truncating single-question solution blocks.",
  },
  "cross_subject_marginal_allocator": {
    title: "Cross-Subject Marginal-ROI Finals-Week Time Allocator",
    affectedFiles: ["runtime/edu-opt/finals-benchmark.mjs", "app/lib/edu/edu_fsrs_scheduler.dart"],
    scenarioIds: ["B-ood-signals-asymmetric-4exam", "B-id-4exam-finals-week"],
    rootCause: "Proximity-floor urgency splitting allocates budget to already-retained Day-1 exams instead of collapsed later exams.",
    proposedFix: "Offline simulated v2 joint cross-subject FSRS-5 marginal-ROI allocation.",
  },
};

function diagnoseOptimizationTargets(scenarioResults, candidateKey, comparatorKey) {
  const byId = new Map(scenarioResults.map((r) => [r.id, r]));
  const targets = [];

  for (const [key, meta] of Object.entries(DEFICIT_METADATA)) {
    const matched = meta.scenarioIds.map((id) => byId.get(id)).filter(Boolean);
    if (!matched.length) continue;
    const candMean = mean(matched.map((r) => r.scores[candidateKey]));
    const compMean = mean(matched.map((r) => r.scores[comparatorKey]));
    const gapVsComparator = round4(candMean - compMean);
    const headroom = round4(1 - candMean);
    const oodCount = matched.filter((r) => r.split === "OOD").length;
    const priorityScore = round4(Math.max(0, -gapVsComparator) * 0.65 + headroom * 0.35 + (oodCount > 0 && headroom > 0.01 ? 0.05 : 0));
    targets.push({
      id: key,
      title: meta.title,
      candidateMean: round4(candMean),
      comparatorMean: round4(compMean),
      gapVsComparator,
      headroom,
      priorityScore,
      failingScenarios: matched.map((r) => ({
        id: r.id,
        split: r.split,
        subject: r.subject,
        candidate: r.scores[candidateKey],
        comparator: r.scores[comparatorKey],
      })),
      affectedFiles: meta.affectedFiles,
      rootCause: meta.rootCause,
      proposedFix: meta.proposedFix,
    });
  }

  targets.sort((a, b) => b.priorityScore - a.priorityScore || a.gapVsComparator - b.gapVsComparator);
  return targets;
}

// ---------------------------------------------------------------------------
// Main Benchmark Runner & Hardened Anti-Benchmaxxing Gate
// ---------------------------------------------------------------------------
export function runFinalsBenchmark({
  seed = 2027,
  bootstrapSamples = 600,
  scenarios = null,
  strategies = null,
  baselineId = "plain",
  comparatorId = "dsh-grind",
  candidateId = "dsh-edu-sprint-v2",
  inputTransformForTest = null,
  scoreHookForTest = null,
} = {}) {
  const activeScenarios = scenarios ?? buildAllFinalsScenarios();
  const activeStrategies = strategies ?? createDefaultStrategies();
  const sysKeys = Object.keys(activeStrategies);

  const { scenarioResults, symmetricInputsVerified } = evaluateStrategiesBlind(
    activeScenarios,
    activeStrategies,
    { seed, inputTransformForTest, scoreHookForTest },
  );

  const scoredRows = scenarioResults.filter((r) => r.scored);
  const excludedScenarios = scenarioResults.filter((r) => !r.scored).map(({ id, split, reason }) => ({ id, split, reason }));
  // Replay all fixtures so a name-dependent change on a single OOD row cannot escape the audit.
  const anonStrategies = {};
  const anonToReal = new Map();
  const reversedKeys = [...sysKeys].reverse();
  reversedKeys.forEach((realKey, idx) => {
    const opaqueKey = `opaque_sys_${(seed + idx * 7919) >>> 0}`;
    anonStrategies[opaqueKey] = activeStrategies[realKey];
    anonToReal.set(opaqueKey, realKey);
  });
  const anonRun = evaluateStrategiesBlind(activeScenarios, anonStrategies, {
    seed,
    inputTransformForTest,
    scoreHookForTest,
  });
  let blindScoringVerified = scoredRows.length > 0 && sysKeys.length > 0 && anonRun.symmetricInputsVerified;
  for (let i = 0; i < scenarioResults.length; i++) {
    const origRow = scenarioResults[i];
    const anonRow = anonRun.scenarioResults[i];
    if (origRow.inputSha256 !== anonRow.inputSha256) {
      blindScoringVerified = false;
      break;
    }
    for (const [opaqueKey, realKey] of anonToReal.entries()) {
      if (origRow.scores[realKey] !== anonRow.scores[opaqueKey]) {
        blindScoringVerified = false;
        break;
      }
    }
  }

  // Aggregate by axis, split, subject, and weighted overall
  const average = (rows, sys) => rows.length ? round4(mean(rows.map((r) => r.scores[sys]))) : null;
  const difference = (a, b) => Number.isFinite(a) && Number.isFinite(b) ? round4(a - b) : null;
  const byAxis = {};
  for (const ax of BENCHMARK_AXES) {
    const rows = scoredRows.filter((r) => r.axis === ax.id);
    const sysMeans = {};
    for (const sys of sysKeys) {
      sysMeans[sys] = average(rows, sys);
    }
    byAxis[ax.id] = {
      name: ax.name,
      weight: ax.weight,
      scenarioCount: rows.length,
      means: sysMeans,
      v1VsGrindDelta: difference(sysMeans["dsh-edu-sprint-v1"], sysMeans[comparatorId]),
      v2VsGrindDelta: difference(sysMeans[candidateId], sysMeans[comparatorId]),
      v2VsV1Delta: difference(sysMeans[candidateId], sysMeans["dsh-edu-sprint-v1"]),
    };
  }

  const idRows = scoredRows.filter((r) => r.split === "ID");
  const oodRows = scoredRows.filter((r) => r.split === "OOD");
  const allAxesScored = BENCHMARK_AXES.every((ax) => byAxis[ax.id].scenarioCount > 0);
  const weightedOverall = {};
  const unweightedOverall = {};
  const bySplit = { ID: {}, OOD: {} };

  for (const sys of sysKeys) {
    weightedOverall[sys] = allAxesScored
      ? round4(BENCHMARK_AXES.reduce((acc, ax) => acc + ax.weight * byAxis[ax.id].means[sys], 0))
      : null;
    unweightedOverall[sys] = average(scoredRows, sys);
    bySplit.ID[sys] = average(idRows, sys);
    bySplit.OOD[sys] = average(oodRows, sys);
  }

  const bySubject = {};
  for (const sub of BENCHMARK_SUBJECTS) {
    const rows = scoredRows.filter((r) => r.subject === sub);
    const sysMeans = {};
    for (const sys of sysKeys) {
      sysMeans[sys] = average(rows, sys);
    }
    bySubject[sub] = {
      total: rows.length,
      idCount: rows.filter((r) => r.split === "ID").length,
      oodCount: rows.filter((r) => r.split === "OOD").length,
      means: sysMeans,
    };
  }

  // Paired Bootstrap 95% CIs (guarded when subsets are non-empty and systems present)
  const vec = (rows, sys) => rows.map((r) => r.scores[sys]);
  const safeCI = (rows, a, b, s) => {
    if (!rows.length || !sysKeys.includes(a) || !sysKeys.includes(b) || a === b) return null;
    return {
      weighting: "equal_scenario",
      n: rows.length,
      ...bootstrapPairedDeltaCI(vec(rows, a), vec(rows, b), { samples: bootstrapSamples, seed: s }),
    };
  };
  const pairedBootstrap95CI = {
    v1_vs_plain: safeCI(scoredRows, baselineId, "dsh-edu-sprint-v1", seed),
    v1_vs_grind: safeCI(scoredRows, comparatorId, "dsh-edu-sprint-v1", seed + 1),
    v2_vs_plain: safeCI(scoredRows, baselineId, candidateId, seed + 2),
    v2_vs_base: safeCI(scoredRows, "dsh-edu-base", candidateId, seed + 3),
    v2_vs_v1: safeCI(scoredRows, "dsh-edu-sprint-v1", candidateId, seed + 4),
    v2_vs_grind: safeCI(scoredRows, comparatorId, candidateId, seed + 5),
    v2_vs_grind_id: safeCI(idRows, comparatorId, candidateId, seed + 6),
    v2_vs_grind_ood: safeCI(oodRows, comparatorId, candidateId, seed + 7),
    v2_vs_plain_id: safeCI(idRows, baselineId, candidateId, seed + 8),
    v2_vs_plain_ood: safeCI(oodRows, baselineId, candidateId, seed + 9),
    v1_vs_plain_id: safeCI(idRows, baselineId, "dsh-edu-sprint-v1", seed + 10),
    v1_vs_plain_ood: safeCI(oodRows, baselineId, "dsh-edu-sprint-v1", seed + 11),
  };

  // Local adapter calls, even with nonzero deltas, cannot attest to a real model run.
  const realModelVerified = false;
  const hasRealPlainBaseline = false;
  const hasSimulatedPlainBaseline = Boolean(pairedBootstrap95CI.v2_vs_plain_id && pairedBootstrap95CI.v2_vs_plain_ood);
  const hasComparator = Boolean(pairedBootstrap95CI.v2_vs_grind_id && pairedBootstrap95CI.v2_vs_grind_ood);
  const idScenarios = scenarioResults.filter((r) => r.split === "ID").length;
  const oodScenarios = scenarioResults.filter((r) => r.split === "OOD").length;
  const hasValidOodSplit = oodRows.length >= 10 && idRows.length >= 10;
  const idInputHashes = new Set(idRows.map((r) => r.inputSha256));
  const disjointIdOod = idRows.length > 0 && oodRows.length > 0 &&
    new Set(scenarioResults.map((r) => r.id)).size === scenarioResults.length &&
    oodRows.every((r) => !idInputHashes.has(r.inputSha256));
  const balancedCatalog = idScenarios > 0 && idScenarios === oodScenarios && idScenarios + oodScenarios === scenarioResults.length;
  const all8SubjectsInBothIdAndOod = BENCHMARK_SUBJECTS.every((s) => bySubject[s].idCount >= 1 && bySubject[s].oodCount >= 1);

  const offlineChecks = {
    hasSimulatedPlainBaseline,
    hasComparator,
    distinctRoles: new Set([baselineId, comparatorId, candidateId]).size === 3,
    allAxesScored,
    hasValidOodSplit,
    disjointIdOod,
    balancedCatalog,
    symmetricInputsVerified,
    blindScoringVerified,
  };
  const offlineSelfCheckPassed = Object.values(offlineChecks).every(Boolean);
  const antiBenchmaxInvariants = {
    ...offlineChecks,
    balancedIdOod: idRows.length > 0 && idRows.length === oodRows.length,
    all8SubjectsInBothIdAndOod,
    hasRealPlainBaseline,
    allPassed: offlineSelfCheckPassed && all8SubjectsInBothIdAndOod && excludedScenarios.length === 0 &&
      realModelVerified && hasRealPlainBaseline,
  };

  const optimizationTargetsV1 = activeStrategies["dsh-edu-sprint-v1"] && hasComparator
    ? diagnoseOptimizationTargets(scoredRows, "dsh-edu-sprint-v1", comparatorId)
    : [];
  const optimizationTargetsV2 = hasComparator
    ? diagnoseOptimizationTargets(scoredRows, candidateId, comparatorId)
    : [];

  return {
    schema: 3,
    simulationOnly: true,
    realModelVerified,
    offlineSelfCheckPassed,
    seed,
    totalScenarios: scenarioResults.length,
    idScenarios,
    oodScenarios,
    scoredScenarios: scoredRows.length,
    scoredBySplit: { ID: idRows.length, OOD: oodRows.length },
    excludedScenarios,
    systems: sysKeys,
    weightedOverall,
    unweightedOverall,
    bySplit,
    byAxis,
    bySubject,
    pairedBootstrap95CI,
    antiBenchmaxInvariants,
    optimizationTargetsV1,
    optimizationTargets: optimizationTargetsV2,
    scenarioResults,
  };
}

export function formatFinalsBenchmarkMarkdown(report) {
  const pct = (v) => (Number.isFinite(v) ? `${(v * 100).toFixed(1)}%` : "n/a");
  const delta = (v) => (Number.isFinite(v) ? `${v >= 0 ? "+" : ""}${(v * 100).toFixed(1)} pp` : "n/a");
  const missing = Object.entries(report.bySubject).flatMap(([subject, counts]) =>
    ["ID", "OOD"].filter((split) => !counts[`${split.toLowerCase()}Count`]).map((split) => `${subject} ${split}`));
  const sysCols = Array.isArray(report.systems) && report.systems.length ? report.systems : [...BENCHMARK_SYSTEMS];
  const labelFor = (sys) => ({
    plain: "Plain",
    "dsh-grind": "dsh-Grind",
    "dsh-edu-base": "Base",
    "dsh-edu-sprint-v1": "Sprint-v1",
    "dsh-edu-sprint-v2": "Sprint-v2",
  }[sys] || sys);
  const lines = [
    `# DSH-EDU Finals Review Benchmark (offline simulation only, seed=${report.seed})`,
    "",
    `simulationOnly=${report.simulationOnly}; realModelVerified=${report.realModelVerified}; offlineSelfCheckPassed=${report.offlineSelfCheckPassed}; allPassed=${report.antiBenchmaxInvariants.allPassed}.`,
    "Plain and all other systems are local simulations. No real model, app or device was tested.",
    `Scored ${report.scoredScenarios}/${report.totalScenarios} scenarios: ${report.scoredBySplit.ID} ID / ${report.scoredBySplit.OOD} OOD.`,
    ...report.excludedScenarios.map((r) => `- Excluded: ${r.id} (${r.reason})`),
    ...(missing.length ? [`- No scored coverage: ${missing.join(", ")}`] : []),
    "",
    "## Simulated Scores",
    "",
    `| Axis | ${sysCols.map(labelFor).join(" | ")} | v2 vs Grind | v2 vs v1 |`,
    `|---|${sysCols.map(() => "---:").join("|")}|---:|---:|`,
  ];
  for (const ax of BENCHMARK_AXES) {
    const row = report.byAxis[ax.id];
    const cells = sysCols.map((key) => (key === "dsh-edu-sprint-v2" ? `**${pct(row.means[key])}**` : pct(row.means[key])));
    lines.push(
      `| **${ax.id}: ${ax.name}** (${Math.round(ax.weight * 100)}%) | ${cells.join(" | ")} | ${delta(row.v2VsGrindDelta)} | ${delta(row.v2VsV1Delta)} |`,
    );
  }
  for (const [label, values] of [
    ["Weighted Overall", report.weightedOverall],
    ["Equal-scenario Overall", report.unweightedOverall],
    [`ID Split (N=${report.scoredBySplit.ID})`, report.bySplit.ID],
    [`OOD Split (N=${report.scoredBySplit.OOD})`, report.bySplit.OOD],
  ]) {
    const vs = (key) => Number.isFinite(values[key]) && Number.isFinite(values["dsh-edu-sprint-v2"])
      ? delta(values["dsh-edu-sprint-v2"] - values[key]) : "n/a";
    lines.push(`| **${label}** | ${sysCols.map((key) => pct(values[key])).join(" | ")} | ${vs("dsh-grind")} | ${vs("dsh-edu-sprint-v1")} |`);
  }
  lines.push(
    "",
    "## Paired Bootstrap 95% Confidence Intervals",
    "",
    "Split means and CIs give each scored scenario equal weight. These are not intervals for the axis-weighted Weighted Overall.",
    "",
  );
  const ci = report.pairedBootstrap95CI;
  for (const [label, obj] of [
    ["v1 vs dsh-Grind (Overall)", ci.v1_vs_grind],
    ["v1 vs Plain (Overall)", ci.v1_vs_plain],
    ["v1 vs Plain (ID)", ci.v1_vs_plain_id],
    ["v1 vs Plain (OOD)", ci.v1_vs_plain_ood],
    ["v2 vs Plain (Overall)", ci.v2_vs_plain],
    ["v2 vs Plain (ID)", ci.v2_vs_plain_id],
    ["v2 vs Plain (OOD)", ci.v2_vs_plain_ood],
    ["v2 vs Base (Overall)", ci.v2_vs_base],
    ["v2 vs v1 (Overall)", ci.v2_vs_v1],
    ["v2 vs dsh-Grind (Overall)", ci.v2_vs_grind],
    ["v2 vs dsh-Grind (ID)", ci.v2_vs_grind_id],
    ["v2 vs dsh-Grind (OOD)", ci.v2_vs_grind_ood],
  ]) {
    if (obj) {
      lines.push(`- **${label}**: ${delta(obj.meanDelta)} (N=${obj.n}, 95% CI [${delta(obj.ciLow)}, ${delta(obj.ciHigh)}])`);
    }
  }
  lines.push(
    "",
    "## Simulation Diagnostics",
    "",
  );
  report.optimizationTargets
    .filter((t) => t.headroom > 0.001 || t.gapVsComparator < 0)
    .forEach((t, i) => {
      lines.push(
        `${i + 1}. **${t.title}** — Sprint-v2: ${pct(t.candidateMean)} vs Grind: ${pct(t.comparatorMean)} (${delta(t.gapVsComparator)}), headroom ${pct(t.headroom)}`,
        `   - Files: \`${t.affectedFiles.join("`, `")}\``,
        `   - Root cause: ${t.rootCause}`,
        `   - Next optimization: ${t.proposedFix}`,
      );
    });
  return lines.join("\n");
}

function isMain() {
  if (!process.argv[1]) return false;
  try {
    return realpathSync(resolve(process.argv[1])) === realpathSync(fileURLToPath(import.meta.url));
  } catch {
    return resolve(process.argv[1]) === resolve(fileURLToPath(import.meta.url));
  }
}

export function runFinalsBenchmarkCli(args = []) {
  const seedIdx = args.indexOf("--seed");
  let seed = 2027;
  if (seedIdx >= 0) {
    const rawSeed = args[seedIdx + 1];
    if (rawSeed === undefined || rawSeed.trim() === "" || !Number.isFinite(Number(rawSeed))) {
      process.stdout.write(JSON.stringify({ ok: false, error: "invalid_seed", detail: "--seed requires a finite number." }, null, 2) + "\n");
      process.exitCode = 1;
      return;
    }
    seed = Number(rawSeed);
  }
  const report = runFinalsBenchmark({ seed });
  if (args.includes("--markdown")) {
    process.stdout.write(formatFinalsBenchmarkMarkdown(report) + "\n");
  } else {
    const compact = args.includes("--summary");
    const output = compact ? { ...report, scenarioResults: undefined } : report;
    process.stdout.write(JSON.stringify(output, null, 2) + "\n");
  }
  const passed = args.includes("--offline-self-check") ? report.offlineSelfCheckPassed : report.antiBenchmaxInvariants.allPassed;
  process.exitCode = passed ? 0 : 1;
}

if (isMain()) runFinalsBenchmarkCli(process.argv.slice(2));
