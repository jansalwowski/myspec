# Rendered Stress Pass

Run after the five review groups. A text review cannot see overflow, wrapping or clipping, which is where content extremes and phone layouts fail. Two passes:

- **Phone width** — every mockup, data-driven or not, in its default state at phone width (375 px unless the project sets another), per [phone-width.md](../../_shared/phone-width.md). Report its failure classes under `D · Phone Width`.
- **Content extremes** — each data-driven mockup with `content=extremes` and `content=sparse` at phone width and 1280 px wide. Report what breaks only under these datasets under `A · Content Resilience`, with the severities in [edge-cases.md](edge-cases.md#review-checks).

## 1. Get a URL

Needs a running preview (the configured `preview` command) served from the checkout that holds the mockups: another checkout's server can 403 them under Vite `fs.allow`. If none is running there, start it in the background on a free port, record its PID or task id, and take `{port}` from its log. Stop each preview this review started once the stress pass is done, and check its port is free; leave others running. With the plugin's default preview app, a bare mockup is at:

```
http://localhost:{port}/?frame=1&content=extremes#/{feature}/{slug}
```

Add every other control at its default (`&state=success`). Other preview tooling: build the URL its docs give and append the same query. No `preview` configured → go to step 3.

## 2. Render with the first tool that works

| Available | Do |
|---|---|
| A browser tool in this session (Claude in Chrome, Playwright MCP, the desktop app's browser) | Open each URL at each width it needs, setting the viewport per [phone-width.md](../../_shared/phone-width.md#render). Run the overflow assertion from [phone-width.md](../../_shared/phone-width.md#overflow-assertion) and `[...document.querySelectorAll('*')].filter(e => e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).overflowX === 'visible').map(e => e.tagName + '.' + e.className).slice(0, 20)` for clipped boxes, then take a screenshot and look at it |
| Chrome or Chromium on disk (`Google Chrome.app` on macOS; `google-chrome`, `chromium` or `chromium-browser` on PATH) | 1280 px only: `"<chrome>" --headless=new --virtual-time-budget=5000 --hide-scrollbars --window-size=1280,1200 --screenshot="<scratch>/<slug>-extremes-1280.png" "<url>"`, one per variant, written to the session scratchpad. Without `--virtual-time-budget` the shot is taken before the mockup renders and comes back blank. Read each PNG and look for clipped text, horizontal overflow, overlapping elements and blank gaps. Headless Chrome lays out at 500 px at least, whatever `--window-size` says, so it cannot render phone width: step 3 for every phone-width render |
| Neither | Step 3 |

Look at the screenshots yourself; never report a surface as clean without one. Delete the PNGs when the review ends.

## 3. Fallback: hand it to the user

Print the URLs (or the file and control values) for each surface, variant and width, plus the edge-cases.md review checks and the phone-width failure classes as a checklist, and record one Low finding: "stress pass not rendered: {reason}". It always shows, outside the five-Low cap. Never report the pass as clean when it did not run.

## Phone-width findings

Judge them from the phone-width render and its overflow assertion only: layout classes that look responsive and a desktop or "Full" preview prove nothing. Severities under `D · Phone Width`:

| Seen | Severity |
|---|---|
| Page wider than the viewport (`overflow: true`) | High |
| Chip row stacked, badge split, text column collapsed beside an action, breadcrumb or title broken mid-word, clipped or overlapping content | High on primary content or a CTA, Medium elsewhere |
| A violated `mockup-design.md` *Responsive rules* line with no visible failure yet (a static rule check on the source, reported alongside the render, never instead of it) | Low |

A fix to a stacked chip row or a collapsed column is judgement-based: present it per item.
