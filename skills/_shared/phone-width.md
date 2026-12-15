# Phone-width check

`feature-mockup`, `feature-mockup-review` and `feature-implement`'s probe executor cite this file. Lint, typecheck, tests and a desktop screenshot all pass a page that is broken on a phone: responsive classes read fine in source, and the failure only shows in a narrow render. So every screen with UI is rendered at phone width and looked at, never judged from its markup.

## Render

Render each screen at 375 px wide, the narrowest common phone (390 px when the project's mobile setting uses it). A preview host with a viewport switcher: pick its mobile setting, or open the bare frame URL. Otherwise resize the browser window, use device emulation, or take a headless shot (`--window-size=375,1200`; tools in [stress-pass.md](../feature-mockup-review/references/stress-pass.md#2-render-with-the-first-tool-that-works)). Then run the overflow assertion and take one screenshot. A headless shot cannot run the assertion and crops at the window edge, so there overflow shows only as content cut off on the right: prefer a browser tool.

## Overflow assertion

```js
const w = document.documentElement.clientWidth;
({ overflow: document.documentElement.scrollWidth > w,
   offenders: [...document.querySelectorAll('body *')]
     .filter((e) => e.getBoundingClientRect().right > w + 1)
     .map((e) => `${e.tagName}.${e.className}`).slice(0, 20) })
```

`overflow: true` fails the screen. The offenders list names where to look: the outermost one is usually the cause, and content inside an intended horizontal scroller is listed too, so ignore that.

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
