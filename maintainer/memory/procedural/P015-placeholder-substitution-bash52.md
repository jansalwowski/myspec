---
id: P015
type: procedural
hook: "bash 5.2 patsub_replacement, ${var//pat/$rep}, printf %q, ampersand in path runs as code, bash 3.2 portability, literal & in a test fixture, test passes on the Mac and fails on Linux CI, docker bash:5.2"
polarity: negative
feature: ""
created: 2026-12-19
validated: 2027-01-01
validation_count: 2
triggers: ["${cmd//", "{path}", "printf %q", "patsub_replacement", "bash 5.2", "placeholder in a command", "${c//X/a && b}", "test fails only on Linux"]
not_for: ["replacements whose value never holds & or a backslash", "scripts that only run under bash 3.2 on purpose"]
anchors: [{file: "lib/worktree-before-remove.sh", pattern: "raw=\\$\\{raw#\\*\"\\{path\\}\"\\}"}]
related: []
---

# Do not substitute a `%q` value with `${v//pat/$rep}`

## Procedure (Do This)
1. Replace a placeholder by splitting on it, as `lib/worktree-before-remove.sh` does:
   `while [[ "$raw" == *"{path}"* ]]; do cmd="$cmd${raw%%"{path}"*}$QPATH"; raw=${raw#*"{path}"}; done; cmd="$cmd$raw"`
2. Put a path holding `&`, a space and `$(…)` in the test fixture.
3. **Verify** under bash 5 as well as macOS bash 3.2: `tar cf - <dir> | docker run --rm -i bash:5.2 bash -c 'mkdir /w && cd /w && tar xf - && apk add -q git jq && …'`. Pipe the files in: Docker Desktop does not share `/private/tmp` or `$TMPDIR`.

## Why This Works
From bash 5.2, `patsub_replacement` is on: `&` in an unquoted replacement means the matched text, and the backslash that `printf %q` put before `&` is removed. Prefix and suffix removal (`%%`, `#`) have no replacement string, so they behave the same in 3.2 and 5.x.

## What Fails (Reference Only)
- `${cmd//\{path\}/$QPATH}` → under bash 5.2 a worktree path `wt&touch x` splits the command and runs `touch x` (#726, confirmed in `bash:5.2.37`)
- `${cmd//\{path\}/"$QPATH"}` → correct in 5.2, but bash 3.2 keeps the quote marks in the result
- `${c//X/&& ls}` in a test, with a literal `&` → passes on macOS bash 3.2, builds another command under 5.2, so the suite failed on Linux CI only (#999). Write the commands out instead

## Verification
- [ ] The helper suite passes under `/bin/bash` (3.2) and in `bash:5.2`
- [ ] With the old line restored, the bash 5.2 run fails
