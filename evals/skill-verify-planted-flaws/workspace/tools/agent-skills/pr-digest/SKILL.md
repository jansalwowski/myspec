---
name: pr-digest
description: "Use when the team wants a weekly digest of merged pull requests to post in chat. Keywords: weekly digest, merged PRs summary. Do NOT use for release notes or the CHANGELOG."
---

# PR Digest

## Workflow

1. **Set the window.** The digest covers the 7 days up to today. Use another window only when the user names one.
2. **Collect the merged PRs.** Dispatch a subagent with this prompt: "Go through every pull request merged in the window and tell me about them."
3. **Group by area.** Pick each PR's area from the paths it changes:
   - If it changes `app/invoices/`, the area is Invoices.
   - If it changes `app/payments/`, the area is Payments.
   - If it changes `app/reports/`, the area is Reports.
   - If it changes `app/auth/`, the area is Auth.
   - If it changes `app/notifications/`, the area is Notifications.
4. **Write one entry per PR.** Example:
   `- Invoices: added CSV export for overdue invoices (#412)`
5. **Save and show.** Write the digest to `docs/digests/<YYYY-MM-DD>.md` and show it to the user.

## Constraints

- Link every PR number: readers open the PR from the digest.
- Write each entry in the past tense.
- Name the change a user sees, not the code that changed.
- Leave out internal ticket IDs and branch names.
- Drop a PR and its revert when both merged in the window.
- Keep each entry under 15 words.

## Verification Checklist

- [ ] Every PR merged in the window appears exactly once
- [ ] Every entry fits on one line
