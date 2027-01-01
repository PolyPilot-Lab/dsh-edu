// Wire-level checks shared by board and beat cues. The Dart renderers own
// expression evaluation, numeric lab invariants and component layout.
const isMap = (value) => value !== null && typeof value === "object" && !Array.isArray(value);
const text = (value) => typeof value === "string" ? value.trim() : "";
const list = (value) => Array.isArray(value) ? value : [];

// EduLabSpec.tryParse dispatches only these families. Some have defaults,
// while others need a payload even to create a card.
function hasLab(lab) {
  if (!isMap(lab)) return false;
  const type = text(lab.type).toLowerCase();
  switch (type) {
    case "tangent": case "integral":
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
      if (template) return /\{\{\s*[^\s}][^}]*\}\}/.test(template);
      return list(lab.segments).some((s) => isMap(s) &&
        (text(s.blank ?? s.cloze) || ((s.isBlank === true || s.is_blank === true) && text(s.text))));
    }
    default:
      return false;
  }
}

// EduBoardStep.uiJson is derived from a wire `ui` map, never from a
// `uiJson` field. A map keeps a step in the model even if its root cannot
// produce a DshUiCard. Check the v1/v2 catalog separately for visual credit.
const UI_TYPES = new Set([
  "stack", "row", "text", "metric", "chart", "compare", "steps", "callout", "options", "confirm",
  "list", "keyValue", "progress", "table", "textField", "number", "stepper", "toggle", "slider", "select",
  "segmented", "chips", "date", "time", "rating", "form", "tabs", "collapsible", "accordion", "carousel",
  "timeline", "grid", "badge", "tag", "codeBlock", "divider", "spacer", "plot", "quiz", "timer", "countdown", "checklist",
]);

function hasUiRoot(ui) {
  if (!isMap(ui) || !UI_TYPES.has(ui.type)) return false;
  if (ui.type === "stack" || ui.type === "row") return list(ui.children).some(hasUiRoot);
  if (ui.type === "plot") {
    if (list(ui.points).length || list(ui.marks).length) return true;
    const curves = ui.fn ?? ui.fns ?? ui.functions ?? text(ui.y);
    return (Array.isArray(curves) ? curves : [curves]).some(
      (curve) => text(curve) || (isMap(curve) && text(curve.fn ?? curve.y ?? curve.expr)),
    );
  }
  return true;
}

function hasStepContent(step, validLab) {
  const check = step.closedBook ?? step.closed_book ?? step.retest;
  return text(step.body ?? step.text) || text(step.formula ?? step.latex) || validLab || isMap(step.ui) ||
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
      if (!hasStepContent(step, entry.validLab)) continue;
      entry.stepId = id;
      visualsById.set(id, entry.validLab || hasUiRoot(step.ui));
      columnIds.add(columnId);
    }
  }

  const columns = list(board?.columns);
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
  const streamCards = !columns.length && !visualsById.size && Array.isArray(board?.cards) &&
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
