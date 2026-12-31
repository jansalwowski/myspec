// What a failing brainstorm-server test prints about file watching (#913).
// Call it before the server is killed: a late event can still arrive.

const fs = require('fs');
const os = require('os');
const path = require('path');

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const PROBE_MS = 3000;
const SLOW_ANSWER_MS = 200;
const CLOCK_SLACK_MS = 5; // file times and Date.now() are not the same clock

function readLog(dir) {
  try {
    return fs.readFileSync(path.join(dir, 'watch.log'), 'utf8').split('\n')
      .filter(Boolean).map(line => JSON.parse(line));
  } catch { return []; }
}

// The screens in content/ written since the test started, oldest write first.
function screens(dir, since) {
  const content = path.join(dir, 'content');
  if (!fs.existsSync(content)) return [];
  return fs.readdirSync(content)
    .filter(f => f.endsWith('.html') && !f.startsWith('.'))
    .map(file => {
      const st = fs.lstatSync(path.join(content, file));
      return { file, created: st.birthtimeMs, written: st.ctimeMs };
    })
    .filter(s => s.written >= since - CLOCK_SLACK_MS)
    .sort((a, b) => a.written - b.written);
}

// ms from `from` to the first event of this file at or after it, or undefined.
function delay(log, file, from) {
  const e = log.find(x => x.file === file && x.t >= from - CLOCK_SLACK_MS);
  return e && Math.max(0, Math.round(e.t - from));
}
const arrived = (log, s) => delay(log, s.file, s.written) !== undefined;

function alive(pid) {
  try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; }
}

// Does a new watcher in this process see a new file now? Resolves with ms or
// null. Only the file's own event counts: macOS also reports the new directory.
async function probe(timeoutMs) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bs-probe-'));
  let watcher;
  try {
    return await new Promise(resolve => {
      const start = Date.now();
      const timer = setTimeout(() => resolve(null), timeoutMs);
      watcher = fs.watch(dir, (event, name) => {
        if (name !== 'probe.html') return;
        clearTimeout(timer);
        resolve(Date.now() - start);
      });
      fs.writeFileSync(path.join(dir, 'probe.html'), 'x');
    });
  } finally {
    if (watcher) watcher.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function screenLine(log, s, wasPending) {
  if (!arrived(log, s)) return `${s.file}: NO EVENT ${Math.round(Date.now() - s.written)} ms after the write`;
  const line = `${s.file}: event after ${delay(log, s.file, s.written)} ms${wasPending ? ', LATE: the test had already failed' : ''}`;
  const apart = Math.round(s.written - s.created);
  if (!(s.created > 0) || apart <= CLOCK_SLACK_MS) return line;
  const first = delay(log, s.file, s.created);
  return `${line}. Written twice, ${apart} ms apart; first event ${first} ms after the first write, so this event can belong to either write`;
}

async function watchReport(dir, { since = 0, waitMs = 10000, print = console.log } = {}) {
  const say = line => print('    [watch] ' + line);
  try {
    const failedAt = Date.now();
    const recent = screens(dir, since);
    let log = readLog(dir);
    const pending = recent.filter(s => !arrived(log, s));
    const { pid } = log.find(e => e.watch) || {};
    const answer = () => log.find(e => e.pong && e.t >= failedAt);
    fs.writeFileSync(path.join(dir, 'watch.ping'), '');
    while (pid && alive(pid) && Date.now() - failedAt < waitMs && !(answer() && pending.every(s => arrived(log, s)))) {
      await sleep(50);
      log = readLog(dir);
    }
    // A process that was stalled still has its idle check to run.
    if (answer() && answer().t - failedAt > SLOW_ANSWER_MS) await sleep(500);
    log = readLog(dir);

    say(`node ${process.version}, ${os.platform()} ${os.release()}, load ${os.loadavg()[0].toFixed(1)}; server.cjs reacts 100 ms after an event`);
    if (!pid) say('the server never called fs.watch, or watch.log is missing');
    else if (!answer()) say(alive(pid) ? `THE SERVER PROCESS IS STALLED: no answer in ${Date.now() - failedAt} ms` : 'THE SERVER PROCESS IS GONE');
    else if (answer().t - failedAt > SLOW_ANSWER_MS) say(`the server process was stalled when the test failed and answered ${answer().t - failedAt} ms later`);
    for (const e of log.filter(x => x.stall && x.t >= since)) say(`the server process did not run for ${e.stall} ms, until ${Math.abs(e.t - failedAt)} ms ${e.t > failedAt ? 'after' : 'before'} the failure`);
    for (const e of log.filter(x => x.error)) say('watcher error: ' + e.error);
    const nameless = log.filter(e => e.event && !e.file && e.t >= since).length;
    if (nameless) say(`${nameless} event(s) without a file name, which server.cjs ignores`);
    if (!recent.length) say('the test wrote no screen');
    const old = log.filter(e => e.file && e.file.endsWith('.html') && e.t >= since && e.t <= failedAt && !recent.some(s => s.file === e.file));
    if (since && old.length) say('events during this test for screens written before it: ' + [...new Set(old.map(e => e.file))].join(', '));
    for (const s of recent) say(screenLine(log, s, pending.includes(s)));
    if (pending.length) {
      const ms = await probe(PROBE_MS);
      say(ms === null ? `a new watcher saw no new file in ${PROBE_MS} ms either` : `a new watcher saw a new file after ${ms} ms`);
    }
    const stopped = path.join(dir, 'state', 'server-stopped');
    if (fs.existsSync(stopped)) say('server-stopped: ' + fs.readFileSync(stopped, 'utf8').trim());
  } catch (e) {
    say('no report: ' + e.message);
  }
}

// Runs fn; when it throws, prints the report and throws the same error.
// `since` is when the test started, if that was before this call.
async function reportOnFailure(dir, fn, since = Date.now()) {
  try { return await fn(); } catch (e) {
    if (!(e && e.skip)) await watchReport(dir, { since });
    throw e;
  }
}

module.exports = { watchReport, reportOnFailure };
