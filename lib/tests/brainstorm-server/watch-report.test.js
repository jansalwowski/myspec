/**
 * Tests for the failure report of the watcher tests (#913): it must tell an
 * event that came late from one that never came.
 */

const { spawn, spawnSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('assert');
const { SERVER_PATH, freePort, serverEnv, killAndWait, waitForStarted, harness, sleep } = require('./ws-client.cjs');
const { watchReport, reportOnFailure } = require('./watch-report.cjs');

const { test, report } = harness();

// A session dir with a log written by hand. `server`: 'runs' answers the
// report's ping, 'stalled' never does, 'gone' has a pid that no longer exists.
async function withDir(fn, { server = 'runs' } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bs-report-'));
  fs.mkdirSync(path.join(dir, 'content'));
  fs.mkdirSync(path.join(dir, 'state'));
  const log = entry => fs.appendFileSync(path.join(dir, 'watch.log'), JSON.stringify({ t: Date.now(), ...entry }) + '\n');
  const ping = path.join(dir, 'watch.ping');
  const answer = setInterval(() => {
    if (server === 'runs' && fs.existsSync(ping)) { fs.unlinkSync(ping); log({ pong: true }); }
  }, 10);
  try {
    log({ watch: 'content', pid: server === 'gone' ? spawnSync(process.execPath, ['-e', '']).pid : process.pid });
    await fn({
      dir, log,
      write: name => fs.writeFileSync(path.join(dir, 'content', name), 'x'),
      run: async (opts = {}) => {
        const lines = [];
        await watchReport(dir, { waitMs: 400, print: l => lines.push(l), ...opts });
        return lines.join('\n');
      }
    });
  } finally {
    clearInterval(answer);
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

async function main() {
  console.log('\n--- Watch report ---');

  await test('an event before the failure: its delay, no LATE, no probe', () => withDir(async ({ write, log, run }) => {
    write('a.html');
    log({ event: 'rename', file: 'a.html' });
    const out = await run();
    assert(/a\.html: event after \d+ ms$/m.test(out), out);
    assert(!/new watcher|STALLED|GONE/.test(out), out);
  }));

  await test('an event that arrives after the failure is LATE', () => withDir(async ({ write, log, run }) => {
    write('a.html');
    setTimeout(() => log({ event: 'rename', file: 'a.html' }), 150);
    const out = await run();
    assert(/a\.html: event after \d+ ms, LATE/.test(out), out);
    assert(/a new watcher saw/.test(out), out);
  }));

  await test('an event that never arrives is NO EVENT, also when an earlier write had one', () => withDir(async ({ write, log, run }) => {
    write('a.html');
    log({ event: 'rename', file: 'a.html' });
    await sleep(100);
    write('a.html');
    const out = await run();
    assert(/a\.html: NO EVENT \d+ ms after the write/.test(out), out);
    assert(/a new watcher saw/.test(out), out);
  }));

  await test('one event after two writes is not credited to the second write', () => withDir(async ({ write, log, run }) => {
    write('a.html');
    await sleep(100);
    write('a.html');
    await sleep(30);
    log({ event: 'rename', file: 'a.html' });
    const out = await run();
    assert(/Written twice, \d+ ms apart; first event \d{3} ms after the first write, so this event can belong to either/.test(out), out);
  }));

  await test('a server that is gone is not reported as a lost event alone', () => withDir(async ({ write, run }) => {
    write('a.html');
    assert(/THE SERVER PROCESS IS GONE/.test(await run()));
  }, { server: 'gone' }));

  await test('a server that is still stalled is named, also when no screen was written', () => withDir(async ({ run }) => {
    const out = await run();
    assert(/THE SERVER PROCESS IS STALLED/.test(out), out);
    assert(/the test wrote no screen/.test(out), out);
  }, { server: 'stalled' }));

  await test('stalls, watcher errors, events without a name and server-stopped are listed', () => withDir(async ({ dir, log, run }) => {
    log({ stall: 900 });
    log({ error: 'EMFILE' });
    log({ event: 'change', file: null });
    fs.writeFileSync(path.join(dir, 'state', 'server-stopped'), '{"reason":"idle timeout"}\n');
    const out = await run();
    assert(/did not run for 900 ms, until \d+ ms before the failure/.test(out), out);
    assert(/watcher error: EMFILE/.test(out), out);
    assert(/1 event\(s\) without a file name/.test(out), out);
    assert(/server-stopped: \{"reason":"idle timeout"\}/.test(out), out);
  }));

  await test('screens written before the test started are left out, their late events are not', () => withDir(async ({ write, log, run }) => {
    write('old.html');
    await sleep(50);
    const since = Date.now();
    await sleep(20);
    write('new.html');
    const out = await run({ since });
    assert(!/old\.html/.test(out) && /new\.html/.test(out), out);
    log({ event: 'rename', file: 'old.html' });
    assert(/events during this test for screens written before it: old\.html/.test(await run({ since })));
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
      assert(!/never called fs\.watch|STALLED|GONE/.test(out), out);
      assert(/a\.html: event after /.test(out), out);
    } finally {
      await killAndWait(server);
      fs.rmSync(dir, { recursive: true, force: true });
    }
  });

  report();
}

main();
