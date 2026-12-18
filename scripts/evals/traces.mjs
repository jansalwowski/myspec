#!/usr/bin/env node
// Keep the traces of eval runs that did not pass (#712). run.sh runs every
// `claude plugin eval` with --keep-temp, then calls this on its results:
//
//   node scripts/evals/traces.mjs keep <results-dir> [--leave-passed] [--all]
//
// For each aggregate-result.json below <results-dir>, a run that did not pass
// (runPassed, so an errored run that failed too) gets its trace copied to
// <that aggregate's dir>/traces/<case>-<arm>-<n>.jsonl, and its tracePath is
// rewritten to the copy: eval-trace-fix and summary.mjs read it from there.
// Then every kept run directory is deleted; they hold whole workspaces.
// --leave-passed (holistic mode) leaves the passed runs' directories for
// holistic.mjs, which reads their replies and deletes them itself.
// --all (MYSPEC_EVAL_KEEP_TRACES=all) copies every run's trace, so a failing
// run can be compared with a passing one (eval-trace-fix).
//
// Only directories --keep-temp makes (<tmp>/e-XXXX/out/trace.jsonl) are ever
// deleted. Safe to run twice. Report only: it warns and exits 0, so a trace
// problem never changes an eval's verdict.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { findAggregates, keptRunDir, removeTree, runPassed } from './results.mjs';

const ARMS = ['with', 'without'];

export function keep(dir, { leavePassed = false, all = false } = {}) {
  let kept = 0;
  const warnings = [];
  for (const file of findAggregates(dir)) {
    let doc;
    try { doc = JSON.parse(fs.readFileSync(file, 'utf8')); } catch (err) {
      warnings.push(`unreadable ${file}: ${err.message}`);
      continue;
    }
    const traces = path.join(path.dirname(file), 'traces');
    const remove = [];
    let changed = false;
    for (const c of doc.cases ?? []) {
      for (const arm of ARMS) {
        (c.arms?.[arm] ?? []).forEach((r, i) => {
          const run = keptRunDir(r.tracePath);
          if (!(all || !runPassed(r))) {
            if (run && !leavePassed) remove.push(run);
            return;
          }
          const dest = path.join(traces, `${c.name}-${arm}-${i + 1}.jsonl`);
          try {
            // Point at the copy only when this pass made it: in a reused --out,
            // dest can be an earlier run's trace.
            if (run && fs.existsSync(r.tracePath)) {
              fs.mkdirSync(traces, { recursive: true });
              fs.copyFileSync(r.tracePath, dest);
              r.tracePath = dest;
              changed = true;
            }
          } catch (err) {
            // Keep the run's directory: its trace is the only copy.
            warnings.push(`cannot copy ${r.tracePath}: ${err.message}`);
            return;
          }
          if (r.tracePath === dest) kept++;
          if (run) remove.push(run);
        });
      }
    }
    // Save the new tracePaths before deleting anything they replaced.
    try {
      if (changed) fs.writeFileSync(file, `${JSON.stringify(doc, null, 2)}\n`);
    } catch (err) {
      warnings.push(`cannot update ${file}: ${err.message}`);
      continue;
    }
    for (const run of remove) {
      try { removeTree(run); } catch (err) { warnings.push(`cannot delete ${run}: ${err.message}`); }
    }
  }
  return { kept, warnings };
}

function main(argv) {
  const [cmd, dir, ...rest] = argv;
  if (cmd !== 'keep' || !dir || !fs.existsSync(dir)) {
    console.error('usage: traces.mjs keep <results-dir> [--leave-passed] [--all]');
    return 2;
  }
  const { kept, warnings } = keep(dir, { leavePassed: rest.includes('--leave-passed'), all: rest.includes('--all') });
  for (const w of warnings) console.error(`traces: ${w}`);
  console.log(`traces: kept ${kept} trace(s)${rest.includes('--all') ? '' : ' of runs that did not pass'}`);
  return 0;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exit(main(process.argv.slice(2)));
}
