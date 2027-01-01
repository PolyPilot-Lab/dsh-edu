import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mountGate } from '../src/scripts/gate.ts';

test('the closed-book form only grants credit for a finite equivalent result', (t) => {
  let onSubmit;
  const elements = {
    gateQuiz: { addEventListener(_, callback) { onSubmit = callback; }, classList: { add() {}, remove() {} } },
    gateInput: {}, gateFb: {}, gateTag: {}, rhythmLine: { animate() {} },
  };
  globalThis.document = { getElementById: id => elements[id], querySelectorAll: () => [] };
  t.after(() => { delete globalThis.document; });
  mountGate();
  for (const answer of ['0/0', '1..2', '(0/0)^0*(x+4)', '1/0', 'x+3', 'x+']) {
    elements.gateInput.value = answer;
    onSubmit({ preventDefault() {} });
    assert.equal(elements.gateFb.className, 'fb bad', answer);
    assert.notEqual(elements.gateTag.className, 'tag green', answer);
  }
  elements.gateInput.value = '3(x+2)-2(x+1)';
  onSubmit({ preventDefault() {} });
  assert.equal(elements.gateTag.className, 'tag green');
});
