'use strict';
// Minimal test runner: sequential tests, filter by substring, JSON summary. No dependencies.
const tests = [];
let current = null;
const notes = [];

function test(name, fn, opts) {
	tests.push({ name, fn, opts: opts || {} });
}

/** Records a measurement or an honest "could not verify" note that shows up in the summary. */
function note(text) {
	notes.push({ test: current ? current.name : '', text });
	console.log('      note: ' + text);
}

class AssertionError extends Error {}
const canon = (v) => JSON.stringify(v, (k, x) => (x && typeof x === 'object' && !Array.isArray(x)) ? Object.keys(x).sort().reduce((o, key) => { o[key] = x[key]; return o; }, {}) : x);
const assert = {
	ok(cond, msg) { if (!cond) { throw new AssertionError(msg || 'expected truthy'); } },
	equal(a, b, msg) { if (a !== b) { throw new AssertionError((msg || 'not equal') + ': expected ' + JSON.stringify(b) + ' got ' + JSON.stringify(a)); } },
	deepEqual(a, b, msg) { if (canon(a) !== canon(b)) { throw new AssertionError((msg || 'not deep equal') + ': expected ' + canon(b) + ' got ' + canon(a)); } },
	match(s, re, msg) { if (!re.test(String(s))) { throw new AssertionError((msg || 'no match') + ': ' + JSON.stringify(s) + ' !~ ' + re); } },
	empty(list, msg) { if (list.length) { throw new AssertionError((msg || 'expected empty') + ': ' + JSON.stringify(list.slice(0, 8))); } },
	gt(a, b, msg) { if (!(a > b)) { throw new AssertionError((msg || 'not greater') + ': ' + a + ' > ' + b); } },
	gte(a, b, msg) { if (!(a >= b)) { throw new AssertionError((msg || 'not >=') + ': ' + a + ' >= ' + b); } },
	lt(a, b, msg) { if (!(a < b)) { throw new AssertionError((msg || 'not less') + ': ' + a + ' < ' + b); } },
};

async function run(argv) {
	const filterArg = argv.find((a) => a.startsWith('--filter='));
	const filter = filterArg ? filterArg.slice(9) : '';
	const results = [];
	const selected = tests.filter((t) => !filter || t.name.includes(filter));
	console.log('running ' + selected.length + ' of ' + tests.length + ' browser tests');
	for (const t of selected) {
		current = t;
		const t0 = Date.now();
		let status = 'pass';
		let error = '';
		try {
			await Promise.race([
				t.fn(),
				new Promise((_, rej) => setTimeout(() => rej(new Error('test timeout')), t.opts.timeout || 90000)),
			]);
		} catch (e) {
			status = 'fail';
			error = (e && e.stack) ? String(e.stack).split('\n').slice(0, 6).join('\n') : String(e);
		}
		const ms = Date.now() - t0;
		results.push({ name: t.name, status, ms, error });
		console.log((status === 'pass' ? '[PASS] ' : '[FAIL] ') + t.name + ' (' + ms + ' ms)' + (error ? '\n' + error.split('\n').map((l) => '       ' + l).join('\n') : ''));
	}
	current = null;
	const failed = results.filter((r) => r.status === 'fail').length;
	console.log('== ' + results.length + ' tests, ' + (results.length - failed) + ' passed, ' + failed + ' failed ==');
	return { results, notes, failed };
}

module.exports = { test, note, assert, run };
