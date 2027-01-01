// The tutoring skill must remain one self-contained script on the device.
// Inline the same pure math checks the offline lecture auditor imports.
import { readFileSync, writeFileSync } from "node:fs";

const read = name => readFileSync(new URL(name, import.meta.url), "utf8");
const ledger = read("./ledger.mjs");
const checks = read("./real-equivalence.mjs").trimEnd();
const marker = 'import { checkBoundaries, comparePolynomials, confirmEquation, isZeroResidual } from "./real-equivalence.mjs";';
if (!ledger.includes(marker)) throw new Error("Missing real-equivalence import in ledger.mjs");
const bundled = ledger.replace(marker, () => checks);
const asset = new URL("../../app/assets/skills/dsh-edu/ledger.mjs", import.meta.url);
if (process.argv.includes("--check")) {
  if (readFileSync(asset, "utf8") !== bundled) {
    throw new Error("Run node sdk/edu-skill/sync.mjs to regenerate the bundled study ledger.");
  }
} else {
  writeFileSync(asset, bundled);
}
