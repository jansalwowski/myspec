---
title: "Path Conventions"
purpose: "How to reference files in committed artifacts so they stay portable across machines and users"
paths:
  - maintainer/**
  - .claude/**
  - docs/**
updated: 2026-12-29
---

# Path Conventions

Committed artifacts (anything under `maintainer/`, `docs/`, `.claude/`, or the repo root) must use paths that are valid on every machine and user. Absolute homedir paths leak the author's filesystem layout and break for everyone else.

| Reference target | Use | Do not use |
|---|---|---|
| Framework-managed doc (during skill or blueprint authoring) | `${aiDir}/features/foo/spec.md` | Resolved value (`ai/features/...`) hardcoded into skills |
| Codebase file in a tech-spec, plan, or memory note | Repo-relative: `src/auth/login.ts` | `/Users/<name>/project/src/auth/login.ts`, `~/project/src/...` |
| Cross-doc link inside `maintainer/` | Explicitly relative: `./sub/spec.md` | Bare `sub/spec.md` (ambiguous); generated memory indexes are exempt |
| Example that must show an absolute path | Placeholder: `<repo_root>/src/...` or `<config_dir>/projects/<encoded_cwd>/...` | Real `/Users/...` or `/home/...` |

The plugin's `no-absolute-paths.sh` hook denies a Write or Edit that adds a homedir or encoded-cwd path, and says what to write instead. It reads only what the call adds, in doc files (`.md`, `.mdx`, `.txt`, …) anywhere and every file under `maintainer/`, `docs/` and `.claude/`; gitignored files, files outside the repository and app code are skipped. The Stop gate checks the lines a Bash write added. A script that must convert a captured absolute path sources the plugin's `lib/path-normalize.sh` (`normalize_path`, `encode_cwd`); the hook's message prints its path.
