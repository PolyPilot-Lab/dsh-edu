// Match the JSON boundary of edu_lab_stem_v3_spec.dart. Only omitted inputs
// may take defaults or be clamped by the interactive controls.
const isMap = (v) => v !== null && typeof v === "object" && !Array.isArray(v);
const text = (v) => typeof v === "string" && v.trim() ? v.trim() : null;
const lower = (v) => text(v)?.toLowerCase();

function choices(...groups) {
  const aliases = new Map(groups.flatMap((group) => group.map((key) => [key, group[0]])));
  return (v) => aliases.get(lower(v));
}

// Missing options return their fallback (possibly undefined). Explicitly
// invalid or contradictory aliases always return null.
function option(lab, keys, parse, { implied, fallback } = {}) {
  let value = implied;
  for (const key of keys) {
    if (!Object.hasOwn(lab, key)) continue;
    const next = parse(lab[key]);
    if (next == null || (value != null && value !== next)) return null;
    value = next;
  }
  return value ?? fallback;
}

function number(v) {
  if (typeof v === "string" && /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i.test(v.trim())) v = Number(v);
  return Number.isFinite(v) ? v : null;
}

function integer(v) {
  if (typeof v !== "string") return Number.isInteger(v) && v >= -(2 ** 63) && v < 2 ** 63 ? v : null;
  // Parse string aliases exactly before comparing them. Rounding to a JS
  // number first can merge distinct keys or reject Dart's largest int.
  const match = /^([+-]?)(0x[\da-f]+|\d+)$/i.exec(v.trim());
  if (!match) return null;
  const hex = /^0x/i.test(match[2]);
  const digits = match[2].slice(hex ? 2 : 0).replace(/^0+/, "") || "0";
  if (digits.length > (hex ? 16 : 19)) return null;
  let value = BigInt((hex ? "0x" : "") + digits);
  if (match[1] === "-") value = -value;
  if (hex && !match[1]) value = BigInt.asIntN(64, value);
  if (value !== BigInt.asIntN(64, value)) return null;
  return Number.isSafeInteger(Number(value)) ? Number(value) : value;
}

function range(min, max, parse = number) {
  return (v) => {
    const n = parse(v);
    return n != null && n >= min && n <= max ? n : null;
  };
}

function validRanges(lab, fields) {
  return fields.every(([keys, min, max, parse]) => option(lab, keys, range(min, max, parse)) !== null);
}

const algorithmKind = choices(
  ["bubble", "bubble_sort", "bubblesort"], ["insertion", "insertion_sort", "insertionsort"],
  ["binary", "binary_search", "binarysearch", "bsearch"], ["bfs", "bfs_grid", "bfsgrid", "shortest_path", "graph_bfs"],
);

function algorithm(lab, type) {
  const kind = option(lab, ["kind", "algorithm", "mode", "name"], algorithmKind, { implied: algorithmKind(type) });
  const array = option(lab, ["array", "initialArray", "values"], (v) => {
    if (!Array.isArray(v) || v.length < 2 || v.length > 14) return null;
    const values = Array.from(v, integer);
    return values.includes(null) ? null : values.join(",");
  });
  const rows = option(lab, ["gridRows", "rows"], range(3, 8, integer), { fallback: 5 });
  const cols = option(lab, ["gridCols", "cols"], range(3, 8, integer), { fallback: 6 });
  if ([kind, array, rows, cols, option(lab, ["target"], integer)].includes(null)) return false;

  function cell(v) {
    if (Array.isArray(v) && v.length === 2) v = { row: v[0], col: v[1] };
    if (!isMap(v)) return null;
    const row = option(v, ["row", "r"], range(0, rows - 1, integer));
    const col = option(v, ["col", "c"], range(0, cols - 1, integer));
    return row == null || col == null ? null : row * cols + col;
  }
  const start = option(lab, ["start"], cell, { fallback: 0 });
  const goal = option(lab, ["goal"], cell, { fallback: rows * cols - 1 });
  if (start === null || goal === null) return false;
  return option(lab, ["walls", "obstacles"], (v) => {
    if (!Array.isArray(v) || v.length > rows * cols) return null;
    const walls = Array.from(v, cell);
    if (walls.includes(null) || walls.includes(start) || walls.includes(goal)) return null;
    return new Set(walls).size === walls.length ? walls.join(",") : null;
  }) !== null;
}

const physicsMode = choices(
  ["inclined_plane", "inclinedplane", "incline", "force_vectors"],
  ["circuit", "dc", "rc", "rc_circuit", "dc_circuit", "dc_rc", "dc_rc_circuit", "dcrccircuit"],
);
const circuitType = choices(
  ["series", "dc_series"], ["parallel", "dc_parallel"], ["rc", "rc_charging", "rccharging", "rc_circuit"],
);

function physics(lab, type) {
  if (Object.hasOwn(lab, "components") || Object.hasOwn(lab, "connections")) return false;
  if (option(lab, ["mode"], physicsMode, { implied: physicsMode(type) }) === null) return false;
  const topology = option(lab, ["topology", "circuitType"], circuitType, {
    implied: type === "rc_circuit" ? "rc" : undefined, fallback: "rc",
  });
  const r = option(lab, ["r1Ohm", "r1"], range(10, 2000), { fallback: 100 });
  const c = option(lab, ["capacitanceUf", "cUf", "c"], range(10, 5000), { fallback: 500 });
  const t = option(lab, ["timeMs", "tMs", "t"], number, { fallback: 0 });
  if ([topology, r, c, t].includes(null) || t < 0) return false;
  // Preserve the same rounding allowance at exactly five time constants.
  const limit = 5 * (r * c / 1000);
  if (topology === "rc" ? t - limit > limit * 1e-15 : t > 5000) return false;
  return validRanges(lab, [
    [["massKg", "mass", "m"], 0.2, 20], [["angleDeg", "angle", "theta"], 5, 75],
    [["frictionMu", "mu", "friction"], 0, 1], [["gravity", "g"], 1, 25],
    [["slopeLengthM", "slopeLength", "length"], 0.5, 20], [["voltageV", "voltage", "v"], 1, 24],
    [["r2Ohm", "r2"], 10, 2000],
  ]);
}

const chemistryMode = choices(
  ["titration", "acid_base", "ph_titration"], ["equilibrium", "le_chatelier", "lechatelier", "shift"],
);
const acid = choices(["strong", "hcl", "strong_acid"], ["weak", "ch3cooh", "ch₃cooh", "weak_acid"]);

function chemistry(lab, type) {
  if (option(lab, ["mode"], chemistryMode, { implied: chemistryMode(type) }) === null ||
      option(lab, ["acidStrength", "acid"], acid) === null ||
      option(lab, ["reactionEquation", "equation"], text) === null) return false;
  // An omitted limit expands to fit the supplied titrant, up to 100 mL.
  const max = option(lab, ["maxTitrantMl"], range(20, 100), { fallback: 100 });
  return max !== null && validRanges(lab, [
    [["titrantVolumeMl", "vb"], 0, max], [["acidVolumeMl", "va"], 5, 100],
    [["acidMolarity", "ca"], 0.01, 1], [["baseMolarity", "cb"], 0.01, 1], [["acidKa", "ka"], 1e-10, 1],
    [["coeffA", "a"], 1, 6, integer], [["coeffB", "b"], 0, 6, integer],
    [["coeffC", "c"], 1, 6, integer], [["coeffD", "d"], 0, 6, integer],
    [["deltaHKj", "deltaH"], -300, 300], [["referenceTempK", "tRef"], 200, 800],
    [["referenceK", "kRef"], 1e-6, 1e6], [["temperatureK", "temperature", "tempK"], 200, 800],
    [["pressureAtm", "pressure"], 0.1, 10], [["reactantFactor", "concentrationFactor"], 0.1, 5],
  ]);
}

function geometry(lab) {
  if (Object.hasOwn(lab, "shape") && lower(lab.shape) !== "triangle") return false;
  if (Object.hasOwn(lab, "d") || Object.hasOwn(lab, "D")) return false;
  for (const key of ["showCircumcircle", "showOrthocenter", "showEulerLine", "showAltitudes"]) {
    if (!Object.hasOwn(lab, key) || typeof lab[key] === "boolean") continue;
    if (!["true", "false", "0", "1"].includes(lower(lab[key]))) return false;
  }
  for (const axis of ["x", "y"]) {
    const min = option(lab, [axis + "Min"], number, { fallback: -Infinity });
    const max = option(lab, [axis + "Max"], number, { fallback: Infinity });
    if (min === null || max === null || min >= max) return false;
  }
  const named = ["a", "A", "b", "B", "c", "C"].filter((key) => Object.hasOwn(lab, key));
  const sources = ["vertices", "points"].filter((key) => Object.hasOwn(lab, key)).map((key) => lab[key]);
  if (named.length) {
    if (named.length !== 3) return false;
    sources.push([lab.a ?? lab.A, lab.b ?? lab.B, lab.c ?? lab.C]);
  }
  if (!sources.length) return true;
  const [vertices] = sources;
  if (sources.length !== 1 || !Array.isArray(vertices) || vertices.length !== 3) return false;
  const points = Array.from(vertices, (p) => {
    if (isMap(p)) p = [p.x, p.y];
    return Array.isArray(p) && p.length === 2 ? Array.from(p, number) : null;
  });
  if (points.some((p) => p === null || p.includes(null))) return false;
  const [[x, y], [u, v], [s, t]] = points;
  const area = Math.abs((u - x) * (t - y) - (v - y) * (s - x)) / 2;
  const sides = [Math.hypot(u - x, v - y), Math.hypot(s - x, t - y), Math.hypot(u - s, v - t)];
  return Number.isFinite(area) && area >= 1e-6 && Math.min(...sides) >= 1e-6 &&
    Number.isFinite(sides[0] * sides[1] * sides[2] / (4 * area));
}

export function hasStemLab(lab) {
  if (!isMap(lab)) return false;
  const type = lower(lab.type);
  switch (type) {
    case "algorithm": case "algo": case "sorting": case "bubble_sort": case "insertion_sort":
    case "binary_search": case "bfs": case "bfs_grid": case "shortest_path":
      return algorithm(lab, type);
    case "physics_circuit": case "physics": case "inclined_plane": case "force_vectors":
    case "circuit": case "dc_circuit": case "rc_circuit":
      return physics(lab, type);
    case "chemistry": case "titration": case "acid_base": case "ph_titration": case "equilibrium": case "le_chatelier":
      return chemistry(lab, type);
    case "geometry": case "dynamic_geometry": case "triangle": case "euler_line": case "geogebra":
      return geometry(lab);
    default:
      return false;
  }
}
