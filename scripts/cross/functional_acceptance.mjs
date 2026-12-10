#!/usr/bin/env node
/**
 * Manager-only genuine browser functional driver.
 * Root must supply a fresh isolated real Rust RPC session and frozen Vite tree.
 * This script never builds, starts services, opens native apps or alters a live DB.
 *
 * node scripts/cross/functional_acceptance.mjs \
 *   --db /tmp/aexus-cross-manager-ID/browser-functional-run/qa.sqlite \
 *   --output /tmp/aexus-cross-manager-ID/functional-output \
 *   --engines chromium --include '^N'
 *
 * --include is an explicit selected subset, not a full-suite pass.
 * Requires an initially empty content DB; templates/default folders may exist.
 * Before this driver, Root must initialize the lazy Rust RPC session with a real
 * HTTP status request after checking bridge health declares the exact --db path.
 * Verify the returned databasePath, schemaVersion=7, journalMode=wal and zero
 * content counts. This driver then requires that DB file to exist and independently
 * repeats health/path/schema/WAL/attachment-root checks before any setup writes.
 * No original DB is accepted. --output must be a new or empty own directory.
 */
import { parseArgs, Harness } from './functional/runtime.mjs';
import { noteCases } from './functional/notes.mjs';
import { workspaceCases } from './functional/workspace.mjs';
import { padMapCases } from './functional/pad-map.mjs';
import { utilityCases } from './functional/utilities.mjs';

// --include '^U' selects the supplementary twelve utility cases.
// --include '^[NWPG]' selects Notes, Pages, Pad and Map; no filter selects every case.
let harness;
try {
  const args = parseArgs(process.argv.slice(2));
  if (args) {
    harness = new Harness(args, [...noteCases, ...workspaceCases, ...padMapCases, ...utilityCases]);
    await harness.prepare();
    await harness.run();
    const failed = harness.results.some(result => result.status !== 'PASSED');
    await harness.writeReport();
    process.stdout.write(JSON.stringify({
      report: harness.output + '/functional-report.json',
      selectedCases: harness.cases.length, selectedEngines: args.engineNames,
      counts: harness.results.reduce((out, result) => ({ ...out, [result.status]: (out[result.status] ?? 0) + 1 }),
        { PASSED: 0, FAILED: 0, BLOCKED: 0, NOT_IMPLEMENTED: 0 }),
      fullPlannedSuiteSelected: harness.cases.length === harness.definitions.length && args.engineNames.length === 2,
      pixelParityClaim: false, nativePerformanceClaim: false,
    }) + '\n');
    process.exitCode = failed ? 1 : 0;
  }
} catch (error) {
  if (harness) await harness.writeReport({ setupError: harness.redact(String(error.stack || error)), complete: false });
  process.stderr.write('Functional acceptance incomplete: ' + (harness ? harness.redact(String(error.message || error)) : String(error.message || error)) + '\n');
  process.exitCode = 2;
}
