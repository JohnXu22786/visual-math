const {test} = require('node:test');
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const path = require('node:path');

test('generated indexed logarithm JavaScript matches Dart across the real domain', () => {
  const script = path.join(__dirname, 'indexed_log_expressions.dart');
  const expressions = JSON.parse(execFileSync('dart', [script], {encoding: 'utf8'}));
  const inputs = [-1, 0, 0.5, 1 - 1e-12, 1, 1 + 1e-12, 2, 8, Infinity, -Infinity, NaN];
  assert.equal(expressions.length, 4);

  for (const [index, {js, dart}] of expressions.entries()) {
    const evaluate = new Function('x', 'return ' + js);
    assert.equal(dart.length, inputs.length);
    for (const [caseIndex, x] of inputs.entries()) {
      const [base, argument] = index < 2 ? [x, 8] : [2, x];
      const actual = evaluate(x);
      if (!Number.isFinite(base) || base <= 0 || base === 1 ||
          !Number.isFinite(argument) || argument <= 0) {
        assert.equal(dart[caseIndex], 'NaN');
        assert.ok(Number.isNaN(actual));
      } else {
        const expected = Math.log(argument) / Math.log(base);
        const tolerance = 1e-12 * Math.max(1, Math.abs(expected));
        assert.ok(Math.abs(Number(dart[caseIndex]) - expected) <= tolerance);
        assert.ok(Math.abs(actual - expected) <= tolerance);
      }
    }
  }
});
