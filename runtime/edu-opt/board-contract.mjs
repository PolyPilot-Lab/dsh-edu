// Wire-level checks shared by board and beat cues. The Dart renderers own
// expression evaluation, numeric lab invariants and component layout.
import { hasStemLab } from "./stem-contract.mjs";

const isMap = (value) => value !== null && typeof value === "object" && !Array.isArray(value);
const text = (value) => typeof value === "string" ? value.trim() : "";
const list = (value) => Array.isArray(value) ? value : [];
const finite = (value, fallback) => Number.isFinite(value) ? value : fallback;
const INPUTS = new Set([
  "textField", "number", "stepper", "toggle", "slider", "select", "segmented", "chips", "date", "time", "rating",
]);
// Represent a numeric formula slot without executing expressions or treating
// the source as displayed text. The client owns the actual evaluation.
const FORMULA = Symbol("numeric formula");
const numericSlot = (v) => Number.isFinite(v) || v === FORMULA;

function inputPath(node) {
  if (!INPUTS.has(node.type) || typeof node.bind !== "string") return null;
  const path = node.bind.startsWith("data.") ? node.bind : "data." + node.bind;
  const keys = path.slice(5).split(".");
  if (path.length > 256 || keys.length > 16 || keys.some((key) =>
    !/^[A-Za-z_][A-Za-z0-9_-]{0,63}$/.test(key) || ["__proto__", "constructor", "prototype"].includes(key))) return null;
  return keys;
}

// Match _untouched in dsh_ui_live_model.dart. Only plain finite bounds
// contribute defaults before the binding pass.
function untouched(node) {
  if (node.type === "toggle") return false;
  const slider = node.type === "slider";
  if ((!slider && node.type !== "stepper") || node.range === true) return null;
  const lo = node.min ?? (slider ? 0 : -1e9);
  const hi = node.max ?? (slider ? 100 : 1e9);
  if (!Number.isFinite(lo) || !Number.isFinite(hi) || lo >= hi) return null;
  return slider ? lo : Math.min(hi, Math.max(0, lo));
}

function initialData(ui) {
  const data = isMap(ui.data) ? structuredClone(ui.data) : {};
  function seed(node, depth = 0) {
    if (depth > 64 || !node || typeof node !== "object" || Object.hasOwn(node, "=")) return;
    for (const [key, child] of Object.entries(node)) {
      if (key !== "data" && key !== "calc") seed(child, depth + 1);
    }
    const path = inputPath(node);
    if (!path) return;
    const explicit = isMap(node.value) ? (text(node.value["="]) ? FORMULA : null) : node.value;
    const value = explicit ?? untouched(node);
    if (value == null) return;
    let at = data;
    for (const key of path.slice(0, -1)) {
      if (!Object.hasOwn(at, key) || !isMap(at[key])) at[key] = {};
      at = at[key];
    }
    const last = path.at(-1);
    if (!Object.hasOwn(at, last) || at[last] == null) at[last] = value;
  }
  seed(ui);
  let count = 0;
  for (const [name, source] of Object.entries(isMap(ui.calc) ? ui.calc : {})) {
    if (typeof source !== "string" || !/^[A-Za-z_][A-Za-z0-9_]{0,63}$/.test(name)) continue;
    if (++count > 24) break;
    Object.defineProperty(data, name, { value: text(source) ? FORMULA : null, enumerable: true });
  }
  return data;
}

// dsh_ui_bind.dart resolves the template once. Data inserted by a binding
// is a value, not a second template, and an unused data field is not visible.
export function resolveUiTemplate(ui) {
  if (!isMap(ui)) return ui;
  const data = initialData(ui);
  function lookup(path) {
    if (!path.startsWith("data")) return null;
    const segment = /\.([^.\[\]]+)|\[(\d+)\]/y;
    let value = data;
    for (let pos = 4, count = 0; pos < path.length; count++) {
      if (count >= 16) return null;
      segment.lastIndex = pos;
      const match = segment.exec(path);
      if (!match) return null;
      pos = segment.lastIndex;
      let key = match[1] ?? String(Number(match[2]));
      if (Array.isArray(value)) {
        if (!/^\d+$/.test(key)) return null;
        key = Number(key);
      } else if (!isMap(value)) return null;
      if (!Object.hasOwn(value, key)) return null;
      value = value[key];
    }
    return value;
  }
  function visit(value, depth = 0) {
    if (depth > 64) return null;
    if (Array.isArray(value)) return value.map((v) => visit(v, depth + 1));
    if (!isMap(value)) return value;
    if (typeof value.$ === "string" && Object.keys(value).length === 1) return lookup(value.$);
    // Unwrap provider array envelopes in the template, never in data
    // returned by a binding. Preserve objects that have additional keys.
    if (Object.hasOwn(value, "item") && Object.keys(value).length === 1) {
      let inner = value.item;
      let level = depth + 1;
      while (level < 64 && isMap(inner) && Object.hasOwn(inner, "item") && Object.keys(inner).length === 1) {
        inner = inner.item;
        level++;
      }
      if (Array.isArray(inner)) return visit(inner, level);
    }
    if (Object.hasOwn(value, "=") && Object.keys(value).every((key) =>
      ["=", "digits", "prefix", "suffix"].includes(key))) {
      if (!text(value["="])) return null;
      if (Object.keys(value).length === 1) return FORMULA;
      // Formatted formulas display text. Only the affixes are literal;
      // identifiers in the expression are never shown to the student.
      const part = (s) => typeof s === "string" && s.length <= 12 ? s : "";
      return part(value.prefix) + "…" + part(value.suffix);
    }
    const path = inputPath(value);
    const resolved = Object.fromEntries(Object.entries(value)
      .filter(([key]) => depth > 0 || (key !== "data" && key !== "calc"))
      .map(([key, v]) => [key, key === "type" ? v : visit(v, depth + 1)]));
    // The live renderer also binds inputs whose template omits a value.
    if (path) resolved.value = lookup("data." + path.join("."));
    return resolved;
  }
  return visit(ui);
}

function hasClozeBlank(template) {
  let start = 0;
  while ((start = template.indexOf("{{", start)) !== -1) {
    const end = template.indexOf("}}", start + 2);
    if (end < 0) return false;
    if (template.slice(start + 2, end).trim()) return true;
    start = end + 2;
  }
  return false;
}

// EduLabSpec.tryParse dispatches only these families. Some have defaults,
// while others need a payload even to create a card.
function hasLab(lab) {
  if (!isMap(lab)) return false;
  const type = text(lab.type).toLowerCase();
  switch (type) {
    case "tangent": case "integral": {
      const coefficient = finite(lab.coefficient ?? lab.c, 1);
      if (coefficient === 0 || Math.abs(coefficient) > 99) return false;
      if (type === "tangent") return true;
      const clamp = (v) => Math.min(9, Math.max(-9, v));
      return Math.abs(clamp(finite(lab.upper ?? lab.b, 2)) - clamp(finite(lab.lower ?? lab.a, 0))) >= 1e-6;
    }
    case "signal_wave": case "fourier": case "sampling": case "convolution":
    case "probability_area": case "bayes": case "distribution": case "probability":
    case "conditional_probability": case "normal": case "binomial": case "poisson":
      return true;
    case "vector_plane": case "plane": case "vectors":
      return list(lab.vectors ?? lab.arrows).slice(0, 6).some(isMap) ||
        (list(lab.matrix).length === 4 && lab.matrix.every(Number.isFinite));
    case "expr_calculus": case "taylor": case "calculus":
      return !!text(lab.expr ?? lab.fn ?? lab.function ?? lab.f);
    case "gaussian": case "matrix_steps": case "matrix": case "gauss": case "rref": {
      // Gaussian without a matrix is a probability distribution.
      if (type === "gaussian" && ![lab.matrix, lab.rows, lab.entries, lab.data].some(Array.isArray)) return true;
      const rows = list(lab.matrix ?? lab.rows ?? lab.entries ?? lab.data);
      const width = list(rows[0]).length;
      return rows.length >= 2 && rows.length <= 3 && width >= 2 && width <= 4 &&
        rows.every((row) => Array.isArray(row) && row.length === width && row.every(Number.isFinite));
    }
    case "concept_map": case "graph": case "timeline":
      return list(lab.nodes ?? lab.items ?? lab.events).some(
        (node) => isMap(node) && text(node.label ?? node.title ?? node.name ?? node.text),
      );
    case "cloze_recall": case "cloze": case "recall": {
      const template = text(lab.text ?? lab.body ?? lab.template ?? lab.content ?? lab.passage);
      if (template) return hasClozeBlank(template);
      return list(lab.segments).some((s) => isMap(s) &&
        (text(s.blank ?? s.cloze) || ((s.isBlank === true || s.is_blank === true) && text(s.text))));
    }
    default:
      return hasStemLab(lab);
  }
}

// Only a structurally usable card can keep a UI-only step or back a cue.
// The raw-content checks in verify.mjs still inspect both fields, even
// when one is shadowed by the other or the board drops the step.
const UI_TYPES = new Set([
  "stack", "row", "text", "metric", "chart", "compare", "steps", "callout", "options", "confirm",
  "list", "keyValue", "progress", "table", "textField", "number", "stepper", "toggle", "slider", "select",
  "segmented", "chips", "date", "time", "rating", "form", "tabs", "collapsible", "accordion", "carousel",
  "timeline", "grid", "badge", "tag", "codeBlock", "divider", "spacer", "plot", "quiz", "timer", "countdown", "checklist",
]);

function hasBoardUi(step) {
  // parseEduBoardUiJson decodes at most once. An explicit invalid ui
  // must not fall through to an older uiJson.
  let ui = step.ui ?? step.uiJson;
  if (typeof ui === "string") {
    try {
      ui = JSON.parse(ui);
    } catch {
      return false;
    }
  }
  if (!isMap(ui) || Buffer.byteLength(JSON.stringify(ui)) > 16384) return false;
  return hasUiRoot(resolveUiTemplate(ui), { remaining: 80 }, 1);
}

const displayScalar = (v) => typeof v === "string" || numericSlot(v) || typeof v === "boolean";
// Match _chartValue in dsh_ui_chart_model.dart, including its decimal-only parser.
const chartNumber = (v) => {
  if (numericSlot(v)) return true;
  const value = text(v).replace(/[,_]/g, "").replace(/%$/, "").trim();
  return /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i.test(value) && Number.isFinite(Number(value));
};

function hasChartData(ui) {
  const payload = (value) => isMap(value) || list(value).length > 0;
  switch (ui.kind) {
    case "gauge": case "meter": case "dial":
      return chartNumber(ui.value ?? list(ui.values)[0]);
    case "scatter": case "bubble": case "points":
      return payload(ui.series ?? ui.points);
    case "heatmap": case "heat": case "calendar": case "matrix":
      return payload(ui.values ?? ui.data ?? ui.matrix);
    case "gantt": case "timeline": case "schedule": case "roadmap":
      return payload(ui.tasks ?? ui.items ?? ui.data ?? ui.series);
    case "funnel": case "waterfall": case "bridge":
      return payload(ui.stages ?? ui.steps ?? ui.data ?? ui.items ?? ui.values ?? ui.series);
    case "boxplot": case "box": case "boxPlot": case "whisker":
      return payload(ui.boxes ?? ui.series ?? ui.groups ?? ui.data ?? ui.values);
    case "candlestick": case "candle": case "kline": case "ohlc":
      return payload(ui.candles ?? ui.data ?? ui.ohlc ?? ui.series ?? ui.values);
    default: {
      const count = list(ui.categories).length;
      if (!count) return false;
      const series = ui.series ?? ui.values;
      const containsNumber = (values) => list(values).slice(0, count).some(chartNumber);
      if (isMap(series)) return containsNumber(series.values);
      if (list(series).every((item) => item == null || typeof item === "string" || numericSlot(item))) {
        return containsNumber(series);
      }
      return list(series).some((s) => containsNumber(isMap(s) ? s.values : s));
    }
  }
}

// Use the live renderer's upper bounds. Invalid children still consume
// slots, and a valid sibling can keep a mixed layout visible.
function hasUiRoot(ui, budget, depth) {
  if (--budget.remaining < 0 || depth > 8 || !isMap(ui) || !UI_TYPES.has(ui.type)) return false;
  if (ui.type === "text" || ui.type === "callout") return displayScalar(ui.text);
  if (ui.type === "metric") return displayScalar(ui.label) && displayScalar(ui.value);
  if (ui.type === "chart") return hasChartData(ui);
  if (["steps", "compare", "list", "keyValue"].includes(ui.type)) return list(ui.items).length > 0;
  if (ui.type === "table") return list(ui.columns).length > 0 && list(ui.rows).length > 0;
  if (ui.type === "options") return list(ui.options).length > 0;
  if (ui.type === "quiz") {
    const prompt = ui.question ?? ui.text ?? ui.title;
    return displayScalar(prompt) && String(prompt).trim().length > 0 &&
      list(ui.options).filter((o) => displayScalar(isMap(o) ? o.label : o)).length >= 2;
  }
  if (["tabs", "accordion", "carousel", "timeline"].includes(ui.type)) {
    let hasHeader = false, hasChildren = false;
    for (const item of list(ui.items).slice(0, ui.type === "timeline" ? 24 : 8)) {
      if (budget.remaining <= 0) break;
      if (typeof item?.label !== "string" || !item.label.length) continue;
      budget.remaining--;
      hasHeader = true;
      const children = item.children ?? [];
      if (!Array.isArray(children)) hasChildren = true;
      for (const child of list(children).slice(0, 24)) {
        hasChildren = true;
        if (hasUiRoot(child, budget, depth + 1)) return true;
      }
    }
    return hasHeader && !hasChildren;
  }
  if (["stack", "row", "grid", "form", "collapsible"].includes(ui.type)) {
    return list(ui.children).slice(0, 24).some((child) => hasUiRoot(child, budget, depth + 1));
  }
  if (ui.type === "plot") {
    const xy = (p) => isMap(p) && numericSlot(p.x) && numericSlot(p.y);
    if (list(ui.points).some((p) => xy(p) || (Array.isArray(p) && p.length === 2 && p.every(numericSlot))) ||
        list(ui.marks).slice(0, 8).some(xy)) return true;
    const curves = ui.fn ?? ui.fns ?? ui.functions ?? text(ui.y);
    return (Array.isArray(curves) ? curves : [curves]).some(
      (curve) => text(curve) || (isMap(curve) && text(curve.fn ?? curve.y ?? curve.expr)),
    );
  }
  return true;
}

function hasStepContent(step, hasVisual) {
  const check = step.closedBook ?? step.closed_book ?? step.retest;
  return text(step.body ?? step.text) || text(step.formula ?? step.latex) || hasVisual ||
    (isMap(check) && text(check.stem ?? check.question ?? check.prompt ?? check.problem));
}

export function collectBoardStructure(board) {
  const rawSteps = [];
  const titles = [board?.title];
  const visualsById = new Map();
  const columnIds = new Set();
  const seen = new Set();

  function scan(items, columnId, streaming = false) {
    let streamIndex = 0;
    for (const [i, step] of list(items).entries()) {
      if (!isMap(step)) continue;
      const entry = { step, stepId: null, validLab: hasLab(step.lab) };
      rawSteps.push(entry);
      const index = streaming ? streamIndex++ : i;
      if (!columnId || index >= 24) continue;

      // parseEduBoardMap reserves IDs before dropping empty cards. The last
      // collision fallback, however, uses the count of retained steps.
      let id = text(step.id) || `${columnId}_s${index + 1}`;
      if (seen.has(id)) {
        id = `${columnId}_${id}`;
        let suffix = 2;
        while (seen.has(id)) id = `${columnId}_s${visualsById.size + 1}_${suffix++}`;
      }
      seen.add(id);
      const hasVisual = entry.validLab || hasBoardUi(step);
      if (!hasStepContent(step, hasVisual)) continue;
      entry.stepId = id;
      visualsById.set(id, hasVisual);
      columnIds.add(columnId);
    }
  }

  const columns = list(board?.columns);
  // Complete documents prefer steps. Only a failed full parse uses the
  // streaming scanner, which can recover a cards array after malformed steps.
  const canRecover = columns.some((col) => isMap(col) && col.steps != null &&
    !Array.isArray(col.steps) && Array.isArray(col.cards));
  for (const [i, column] of columns.entries()) {
    if (!isMap(column)) continue;
    titles.push(column.title);
    const id = i < 12 ? text(column.id) || `c${i + 1}` : null;
    scan(column.steps, id);
    scan(column.cards, column.steps == null ? id : null);
  }
  scan(board?.steps, columns.length ? null : "c1");
  // The incremental scanner takes the last root steps/cards array, counting
  // only complete maps. It runs only when the regular document did not parse.
  if (canRecover && !visualsById.size) {
    rawSteps.length = 0;
    seen.clear();
    for (const [i, col] of columns.entries()) {
      if (!isMap(col)) continue;
      const id = i < 12 ? text(col.id) || `c${i + 1}` : null;
      scan(col.steps, id);
      scan(col.cards, Array.isArray(col.steps) ? null : id, true);
    }
    scan(board?.steps, null);
  }
  // Complete empty columns are retained. Recovery of malformed columns
  // instead drops a column unless it yielded at least one complete map.
  const hasStreamColumns = columns.some((col) => isMap(col) &&
    (Array.isArray(col.steps ?? col.cards) || list(col.cards).some(isMap)));
  const streamCards = !hasStreamColumns && !visualsById.size && Array.isArray(board?.cards) &&
    Object.keys(board).findLast((key) => key === "cards" || (key === "steps" && Array.isArray(board.steps))) === "cards";
  if (streamCards) seen.clear();
  scan(board?.cards, streamCards ? "c1" : null, true);
  return { rawSteps, titles, visualsById, columnIds };
}

export function normalizeCueList(raw) {
  if (Array.isArray(raw)) return raw.filter(isMap);
  if (!isMap(raw)) return [];
  if (Array.isArray(raw.cues)) return raw.cues.filter(isMap);
  if (Array.isArray(raw.actions)) return raw.actions.filter(isMap);
  return [raw];
}

// EduBoardCue.tryParseOne -> _parseStepCuesWithPhrases -> resolveStep.
// An inline numeric reference sets only stepOrder, so the injected owner ID
// wins. A beat has no inline binding and can address the ordinal directly.
export function resolveCueSource(cue, { owner, beatStepId, orderedIds, validStepIds }) {
  const raw = cue.stepId ?? cue.step ?? cue.id;
  let id = text(raw);
  let order = Number.isFinite(raw) ? Math.round(raw) : null;
  if (/^[+-]?(?:\d+|0x[\da-f]+)$/i.test(id)) {
    order = Number.parseInt(id);
    id = "";
  }
  if (Number.isFinite(cue.stepOrder)) order = Math.round(cue.stepOrder);
  id ||= owner?.stepId || (order == null ? text(beatStepId) : "");
  if (id) {
    if (validStepIds.has(id)) return { ref: id, exists: true };
    const suffix = orderedIds.find((candidate) => candidate.endsWith(`_${id}`));
    if (suffix) return { ref: suffix, exists: true };
    const alias = /^(?:s|step)[_-]?(\d+)$/i.exec(id);
    const match = alias && orderedIds[Number(alias[1]) - 1];
    if (match) return { ref: match, exists: true };
  }
  if (order != null && orderedIds[order - 1]) return { ref: orderedIds[order - 1], exists: true };
  if (id || order != null) return { ref: id || String(order), exists: false };
  return { ref: null, exists: true };
}
