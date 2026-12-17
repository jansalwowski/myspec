# Sharing a component across mockups

When the same chrome surfaces in two or more features (navbar, footer, hero, pagination), promote it once instead of re-rolling:

1. Pick the feature that conceptually owns it. Create the directory + `spec.md` stub if missing.
2. Save it as `${aiDir}/features/{feature}/mockups/_{Name}{extension}` (or under `_components/`). The `_` prefix keeps it out of preview navigation.
3. Other mockups import it via the project's mockup alias (see `mockup-design.md`).
4. When it stabilizes, graduate it to the design system via the handoff list — never directly.
