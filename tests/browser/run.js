#!/usr/bin/env node
'use strict';
/**
 * Browser test runner (Playwright, Chromium only). Usage: node tests/browser/run.js [--filter=text] [--build=build/web]
 * Serves the build with scripts/serve_web.py, creates a second "deployment" for update tests and a sub-path
 * deployment for base-path tests, runs every suite in tests/browser/suites and writes build/browser_results.json
 * and build/web_metrics.json.
 */
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const h = require('./lib/harness');
const env = require('./lib/env');
const runner = require('./lib/runner');

const ROOT = h.ROOT;
const argv = process.argv.slice(2);
const buildArg = argv.find((a) => a.startsWith('--build='));
const BUILD = buildArg ? buildArg.slice(8) : 'build/web';

function stampVariant(out, extra) {
	const r = spawnSync('python3', ['-I', path.join(ROOT, 'scripts', 'web_stamp.py'), '--raw', path.join(ROOT, 'build', 'web_raw'), '--static', path.join(ROOT, 'web'), '--out', path.join(ROOT, out), '--no-compress'].concat(extra), { encoding: 'utf8' });
	if (r.status !== 0) { throw new Error('web_stamp failed for ' + out + ': ' + r.stdout + r.stderr); }
}

(async () => {
	if (!fs.existsSync(path.join(ROOT, BUILD, 'index.html'))) {
		console.error('No web build in ' + BUILD + '. Run scripts/export_web.sh first.');
		process.exit(2);
	}
	if (!fs.existsSync(path.join(ROOT, 'build', 'web_raw', 'index.html'))) {
		console.error('build/web_raw is missing (needed to build the update and base-path variants). Run scripts/export_web.sh.');
		process.exit(2);
	}
	stampVariant('build/web_v2', ['--build-suffix', 'second-deployment', '--version', '0.1.1-test']);
	stampVariant('build/web_sub', ['--base', '/origin/']);
	env.web = await h.startStatic({ dir: BUILD, altDir: 'build/web_v2' });
	env.base = await h.startStatic({ dir: 'build/web_sub', base: '/origin/' });
	env.throttled = await h.startStatic({ dir: BUILD, throttleKbps: 12000 });
	env.browser = await h.launchBrowser();
	env.buildDir = path.join(ROOT, BUILD);
	env.manifest = JSON.parse(fs.readFileSync(path.join(env.buildDir, 'build-manifest.json'), 'utf8'));

	const suiteDir = path.join(__dirname, 'suites');
	for (const f of fs.readdirSync(suiteDir).sort()) {
		if (f.endsWith('.js')) { require(path.join(suiteDir, f)); }
	}
	let summary;
	try {
		summary = await runner.run(argv);
	} finally {
		await env.browser.close().catch(() => {});
		await Promise.all([env.web.stop(), env.base.stop(), env.throttled.stop()]);
	}
	const out = { when: new Date().toISOString(), build: env.manifest.build, version: env.manifest.version, chromium: env.browser.version(), results: summary.results, notes: summary.notes };
	fs.mkdirSync(path.join(ROOT, 'build'), { recursive: true });
	fs.writeFileSync(path.join(ROOT, 'build', 'browser_results.json'), JSON.stringify(out, null, 1));
	if (Object.keys(env.metrics).length) {
		fs.writeFileSync(path.join(ROOT, 'build', 'web_metrics.json'), JSON.stringify(Object.assign({ chromium: out.chromium, note: 'Headless Chromium with software (SwiftShader) rendering on a CI-style machine; not representative of real devices.' }, env.metrics), null, 1));
	}
	process.exit(summary.failed ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(2); });
