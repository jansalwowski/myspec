# Rendered Stress Pass

Run after the five review groups. A text review cannot see overflow, wrapping or clipping, which is where content extremes fail. Render each data-driven mockup with `content=extremes` and `content=sparse` at 375 px and 1280 px wide, and report what breaks under `A · Content Resilience` with the severities in [edge-cases.md](edge-cases.md#review-checks).

## 1. Get a URL

Needs a running preview (the configured `preview` command) served from the checkout that holds the mockups: another checkout's server can 403 them under Vite `fs.allow`. If none is running there, start it in the background on a free port, record its PID or task id, and take `{port}` from its log. Stop each preview this review started once the stress pass is done, and check its port is free; leave others running. With the plugin's default preview app, a bare mockup is at:

```
http://localhost:{port}/?frame=1&content=extremes#/{feature}/{slug}
```

Add every other control at its default (`&state=success`). Other preview tooling: build the URL its docs give and append the same query. No `preview` configured → go to step 3.

## 2. Render with the first tool that works

| Available | Do |
|---|---|
| A browser tool in this session (Claude in Chrome, Playwright MCP, the desktop app's browser) | Open each URL at both widths. Run `[...document.querySelectorAll('*')].filter(e => e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).overflowX === 'visible').map(e => e.tagName + '.' + e.className).slice(0, 20)` and `document.documentElement.scrollWidth > innerWidth`, then take a screenshot and look at it |
| Chrome or Chromium on disk (`Google Chrome.app` on macOS; `google-chrome`, `chromium` or `chromium-browser` on PATH) | `"<chrome>" --headless=new --virtual-time-budget=5000 --hide-scrollbars --window-size=375,1200 --screenshot="<scratch>/<slug>-extremes-375.png" "<url>"`, one per variant and width, written to the session scratchpad. Without `--virtual-time-budget` the shot is taken before the mockup renders and comes back blank. Read each PNG and look for clipped text, horizontal overflow, overlapping elements, and blank gaps |
| Neither | Step 3 |

Look at the screenshots yourself; never report a surface as clean without one. Delete the PNGs when the review ends.

## 3. Fallback: hand it to the user

Print the URLs (or the file and control values) for each surface, variant and width, plus the edge-cases.md review checks as a checklist, and record one Low finding: "stress pass not rendered: {reason}". It always shows, outside the five-Low cap. Never report the pass as clean when it did not run.
