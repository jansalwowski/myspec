/**
 * Tests for the failure report of the watcher tests (#913): it must tell an
 * event that came late from one that never came.
 */

const { spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('assert');
const { SERVER_PATH, freePort, serverEnv, killAndWait, waitForStarted, harness, sleep } = require('./ws-client.cjs');
const { watchReport, reportOnFailure } = require('./watch-report.cjs');

const { test, report } = harness();

async function withDir(fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bs-report-'));
  fs.mkdirSync(path.join(dir, 'content'));
  fs.mkdirSync(path.join(dir, 'state'));
  const log = entry => fs.appendFileSync(path.join(dir, 'watch.log'), JSON.stringify({ t: Date.now(), ...entry }) + '\n');
  const lines = [];
  try {
    log({ watch: 'content' });
    await fn({
      dir, log,
      write: name => fs.writeFileSync(path.join(dir, 'content', name), 'x'),
      run: async () => { await watchReport(dir, { waitMs: 400, print: l => lines.push(l) }); return lines.join('\n'); }
    });
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

async function main() {
  console.log('\n--- Watch report ---');

  await test('an event before the failure is reported as such, without a probe', () => withDir(async ({ write, log, run }) => {
    write('a.html');
    log({ event: 'rename', file: 'a.html' });
    const out = await run();
    assert(/a\.html: event after -?\d+ ms$/m.test(out), out);
    assert(!/new watcher/.test(out), out);
  }));

  await test('an event that arrives after the failure is LATE', () => withDir(async ({ write, log, run }) => {
    write('a.html');
    setTimeout(() => log({ event: 'rename', file: 'a.html' }), 150);
    const out = await run();
    assert(/a\.html: event after \d+ ms, LATE/.test(out), out);
    assert(/a new watcher got/.test(out), out);
  }));

  await test('an event that never arrives is NO EVENT, also when an earlier write had one', () => withDir(async ({ write, log, run }) => {
    write('a.html');
    log({ event: 'rename', file: 'a.html' });
    await sleep(100);
    write('a.html');
    const out = await run();
    assert(/a\.html: NO EVENT \d+ ms after the write \(all events, ms from the last write: -\d+\)/.test(out), out);
    assert(/a new watcher got/.test(out), out);
  }));

  await test('a stalled server and a written server-stopped are reported', () => withDir(async ({ dir, log, run }) => {
    log({ stall: 900 });
    fs.writeFileSync(path.join(dir, 'state', 'server-stopped'), '{"reason":"idle timeout"}\n');
    const out = await run();
    assert(/no screen was written/.test(out), out);
    assert(/stalled for 900 ms/.test(out), out);
    assert(/server-stopped: \{"reason":"idle timeout"\}/.test(out), out);
  }));

  await test('reportOnFailure throws the original error', () => withDir(async ({ dir }) => {
    const quiet = console.log;
    console.log = () => {};
    try {
      await assert.rejects(reportOnFailure(dir, async () => { throw new Error('original'); }), /original/);
    } finally { console.log = quiet; }
  }));

  await test('a real test server logs its watch and the event of a new screen', async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bs-report-'));
    const server = spawn('node', [SERVER_PATH], {
      env: serverEnv({ BRAINSTORM_PORT: await freePort(), BRAINSTORM_DIR: dir, BRAINSTORM_TOKEN: 'testtoken-report' })
    });
    try {
      await waitForStarted(server);
      fs.writeFileSync(path.join(dir, 'content', 'a.html'), 'x');
      const lines = [];
      await watchReport(dir, { waitMs: 5000, print: l => lines.push(l) });
      const out = lines.join('\n');
      assert(!/never called fs\.watch/.test(out), out);
      assert(/a\.html: event after /.test(out), out);
    } finally {
      await killAndWait(server);
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  report();
}

main();
