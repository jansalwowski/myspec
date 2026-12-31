// What a failing brainstorm-server test prints about file watching (#913).
// Call it before the server is killed: a late event can still arrive.

const fs = require('fs');
const os = require('os');
const path = require('path');

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const PROBE_MS = 3000;
const CLOCK_SLACK_MS = 5; // ctime and Date.now() are not the same clock

function readLog(dir) {
  try {
    return fs.readFileSync(path.join(dir, 'watch.log'), 'utf8').split('\n')
      .filter(Boolean).map(line => JSON.parse(line));
  } catch { return []; }
}

// The screens in content/, oldest write first.
function screens(dir) {
  const content = path.join(dir, 'content');
  if (!fs.existsSync(content)) return [];
  return fs.readdirSync(content)
    .filter(f => f.endsWith('.html') && !f.startsWith('.'))
    .map(file => ({ file, written: fs.lstatSync(path.join(content, file)).ctimeMs }))
    .sort((a, b) => a.written - b.written);
}

const offsets = (log, s) => log.filter(e => e.file === s.file).map(e => Math.round(e.t - s.written));
const delay = (log, s) => offsets(log, s).find(ms => ms >= -CLOCK_SLACK_MS);
const arrived = (log, s) => delay(log, s) !== undefined;

// Does a new watcher in this process get an event now? Resolves with ms or null.
async function probe(timeoutMs) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bs-probe-'));
  let watcher;
  try {
    return await new Promise(resolve => {
      const start = Date.now();
      const timer = setTimeout(() => resolve(null), timeoutMs);
      watcher = fs.watch(dir, () => { clearTimeout(timer); resolve(Date.now() - start); });
      fs.writeFileSync(path.join(dir, 'probe.html'), 'x');
    });
  } finally {
    if (watcher) watcher.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

async function watchReport(dir, { waitMs = 10000, recentMs = 10000, print = console.log } = {}) {
  const say = line => print('    [watch] ' + line);
  try {
    const failedAt = Date.now();
    const recent = screens(dir).filter(s => failedAt - s.written < recentMs);
    let log = readLog(dir);
    const pending = recent.filter(s => !arrived(log, s));
    while (pending.some(s => !arrived(log, s)) && Date.now() - failedAt < waitMs) {
      await sleep(50);
      log = readLog(dir);
    }

    say(`node ${process.version}, ${os.platform()} ${os.release()}, load ${os.loadavg()[0].toFixed(1)}`);
    if (!log.some(e => e.watch)) say('the server never called fs.watch, or watch.log is missing');
    if (!recent.length) say('no screen was written in the last ' + recentMs + ' ms');
    for (const s of recent) {
      const at = offsets(log, s);
      const all = at.length > 1 || !arrived(log, s) && at.length ? ` (all events, ms from the last write: ${at.join(', ')})` : '';
      if (!arrived(log, s)) say(`${s.file}: NO EVENT ${Math.round(Date.now() - s.written)} ms after the write${all}`);
      else say(`${s.file}: event after ${delay(log, s)} ms${pending.includes(s) ? ', LATE: the test had already failed' : ''}${all}`);
    }
    if (pending.length) {
      const ms = await probe(PROBE_MS);
      say(ms === null ? `a new watcher got no event in ${PROBE_MS} ms either` : `a new watcher got its event after ${ms} ms`);
    }
    for (const e of log.filter(x => x.stall)) say(`the server process stalled for ${e.stall} ms, ${failedAt - e.t} ms before the failure`);
    const stopped = path.join(dir, 'state', 'server-stopped');
    if (fs.existsSync(stopped)) say('server-stopped: ' + fs.readFileSync(stopped, 'utf8').trim());
  } catch (e) {
    say('no report: ' + e.message);
  }
}

// Runs fn; when it throws, prints the report and throws the same error.
async function reportOnFailure(dir, fn) {
  try { return await fn(); } catch (e) {
    if (!(e && e.skip)) await watchReport(dir);
    throw e;
  }
}

module.exports = { watchReport, reportOnFailure };
