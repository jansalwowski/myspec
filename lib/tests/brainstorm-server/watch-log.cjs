// Preloaded into every test server (serverEnv in ws-client.cjs, through
// NODE_OPTIONS): records what fs.watch really delivered, so a failing watcher
// test can say whether the event was late or never came (#913). server.cjs is
// not changed for this.
//
// One JSON line per fact in <BRAINSTORM_DIR>/watch.log:
//   {t, watch, pid}    this server process called fs.watch on this path
//   {t, event, file}   a raw event, before server.cjs filters or debounces it
//   {t, error}         the watcher reported an error
//   {t, stall}         the event loop did not run for this many ms
//   {t, pong}          the process saw <BRAINSTORM_DIR>/watch.ping, which the
//                      report writes to learn if the process still runs

const fs = require('fs');
const path = require('path');

const TICK_MS = 50;
const STALL_MS = 200;

// A browser launcher the server starts inherits NODE_OPTIONS; leave it alone.
if (process.env.BRAINSTORM_DIR && path.basename(process.argv[1] || '') === 'server.cjs') {
  const file = path.join(process.env.BRAINSTORM_DIR, 'watch.log');
  const ping = path.join(process.env.BRAINSTORM_DIR, 'watch.ping');
  const log = entry => {
    try { fs.appendFileSync(file, JSON.stringify({ t: Date.now(), ...entry }) + '\n'); } catch { /* dir already removed */ }
  };

  const watch = fs.watch;
  fs.watch = (target, ...args) => {
    const listener = args.pop();
    log({ watch: String(target), pid: process.pid });
    const watcher = watch(target, ...args, (event, name) => {
      log({ event, file: name });
      listener(event, name);
    });
    watcher.on('error', err => log({ error: err.message }));
    return watcher;
  };

  let last = Date.now();
  setInterval(() => {
    const now = Date.now();
    if (now - last - TICK_MS > STALL_MS) log({ stall: now - last - TICK_MS });
    last = now;
    if (fs.existsSync(ping)) {
      try { fs.unlinkSync(ping); } catch { /* dir already removed */ }
      log({ pong: true });
    }
  }, TICK_MS).unref();
}
