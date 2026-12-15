# Phone-width check

`feature-mockup`, `feature-mockup-review` and `feature-implement`'s probe executor cite this file. Lint, typecheck, tests and a desktop screenshot all pass a page that is broken on a phone: responsive classes read fine in source, and the failure only shows in a narrow render. So every screen with UI is rendered at phone width and looked at, never judged from its markup.

## Width

375 px, a common phone width. When `mockup-design.md` *Responsive rules* has a `Phone width: <N> px` line, use N instead. The probe executor reads no project files, so a probe line carries its width.

## Render

Set the viewport, not the window. Chrome renders at least 500 px wide whatever the window size, headless included (`--window-size=375,…` still lays out at 500), so resizing a window or a headless `--screenshot` never reaches phone width. Use the browser tool's viewport or device emulation: Playwright `setViewportSize`, Chrome DevTools device mode. Run the assertion in the document that holds the screen, the bare frame URL for a mockup: on a preview host that wraps the screen in an iframe it measures the host page. A host's mobile viewport switcher is fine for the screenshot only. Then run the overflow assertion and take one screenshot.

Always read `width` from the assertion's output. No tool that sets the viewport and runs JS: the check did not run. Say so ("phone width not rendered: {reason}"), never pass the screen on a desktop render.

## Overflow assertion

```js
const de = document.documentElement, w = de.clientWidth;
const clips = (e) => ['hidden', 'clip', 'auto', 'scroll'].includes(getComputedStyle(e).overflowX);
const inBox = (e) => { for (let p = e.parentElement; p && p !== document.body; p = p.parentElement) if (clips(p)) return true; return false; };
const offenders = [...document.querySelectorAll('body *')]
  .filter((e) => { const r = e.getBoundingClientRect(); return r.right > w + 1 && r.left < w && !inBox(e); })
  .map((e) => `${e.tagName}.${e.getAttribute('class') ?? ''}`).slice(0, 20);
const pageClipped = [de, document.body].some((e) => ['hidden', 'clip'].includes(getComputedStyle(e).overflowX));
({ width: w, overflow: de.scrollWidth > w || (pageClipped && offenders.length > 0), offenders })
```

- `width` above the target: the viewport never reached phone width, so the check did not run, whatever `overflow` says.
- `overflow: true` fails the screen. It also catches a page whose `html` or `body` hides horizontal overflow: the scroll width then looks fine while content is cut off.
- `offenders` names where to look, the first one usually the cause. Content inside a scroller or a clipping box is left out, and so is anything parked wholly off-screen (a closed drawer). `overflow: true` with no offenders: look for an absolutely positioned element escaping a scroller that has no positioned ancestor.

## Failure classes

Look at the screenshot for each of these:

| Class | What it looks like | Usual cause |
|---|---|---|
| Page wider than the viewport | Sideways scroll, right edge cut off | A responsive grid with no base single-column rule, so nowrap or truncated text sets the column width; an absolutely positioned (visually hidden) element inside a horizontal scroller with no positioned ancestor |
| Chip row stacked | Filter chips, pills or tabs wrapping into 3+ rows, or one per line | A wrapping row of many short items; on a phone it should scroll horizontally |
| Badge split | A badge or status label broken over two lines, or overlapping the number beside it | The badge allows wrapping |
| Text column collapsed | One word per line beside a button or icon | A shrinkable text column with no minimum width next to a fixed action, so the text gives way instead of the action wrapping below |
| Breadcrumb or title broken mid-word | A path segment or heading split inside a word | Long segments that wrap instead of truncating |
| Clipped or overlapping content | Cut-off text, controls on top of each other | Fixed widths or heights sized for desktop |

Any of these on primary content or a CTA is a blocking defect; elsewhere it is still a defect, never "fine on desktop".
