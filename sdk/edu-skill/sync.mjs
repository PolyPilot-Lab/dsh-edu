// The tutoring skill runs standalone in the on-device Node engine.
import { copyFileSync, readFileSync } from "node:fs";

const source = new URL("./ledger.mjs", import.meta.url);
const asset = new URL("../../app/assets/skills/dsh-edu/ledger.mjs", import.meta.url);
if (process.argv.includes("--check")) {
  if (!readFileSync(source).equals(readFileSync(asset))) {
    throw new Error("Run node sdk/edu-skill/sync.mjs to regenerate the bundled study ledger.");
  }
} else {
  copyFileSync(source, asset);
}
