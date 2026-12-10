---
name: snapd-pr-triage
description: List open snapd PRs authored by or assigned to the current GitHub user that are merge candidates — not draft, approved (≥1 human approval, self- and bot-approvals ignored), and without the '⛔ Blocked' label — and report, per PR, the title, mergeable state, whether the Tests workflow ran on the latest HEAD, how many times it was run/re-run (attempt count), and whether it is pending. Use when asked to compile the snapd PR status or triage table, to monitor CI before merging approved PRs, or to check which PRs are mergeable.
---

# snapd PR triage table

Compiles a status table of open snapd PRs authored by or assigned to the current
GitHub user (`gh api user --jq .login`, typically `bboozzoo`).

## Run

Run the bundled script:

```sh
bash scripts/pr-table.sh
```

Paths are relative to this skill directory (`.agents/skills/snapd-pr-triage/`).

Only PRs that are all of the following are listed (draft PRs cannot be
merged):

1. not draft,
2. approved: at least one human `APPROVED` review, ignoring the author's own
   review and bot reviews (`bot|dependabot|renovate|codecov|reviewer`, e.g.
   copilot-pull-request-reviewer) — GitHub ignores the author's self-approval
   anyway, and
3. without the `⛔ Blocked` label.

Options (each relaxes one filter, off by default):

- `--include-drafts` — also list draft PRs.
- `--include-blocked` — also list PRs carrying the `⛔ Blocked` label.
- `--include-unapproved` — also list PRs without a human approval.
- `--owner=`, `--repo=` — override repo (defaults `canonical`/`snapd`).
- `--user=<login>` — override the GitHub login (defaults to `gh auth` user).

The script prints a TSV (header line starts with `#`). Render it as a markdown
table in the reply with these columns: `#id`, `title` (prefix `[DRAFT]` when
draft), `mergeable`, `checks` (completed/total check runs on the latest HEAD,
e.g. `101/103`, `-` when none), `tests reached` (yes/no), `tests attempts`
(run_attempt of the newest Tests run on HEAD), `tests re-runs` (attempts − 1),
`tests pending` (yes/no). The `#id` field is already a markdown link
(`[#<n>](https://github.com/canonical/snapd/pull/<n>)`) — put it in the cell
verbatim so it renders as a clickable link. `mergeable` is a shorthand derived
from GitHub's `mergeable_state`:

- `blocked` — checks are not complete (required checks pending or failing)
- `unstable/yes` — some checks failed, but the PR can still be merged
- `yes` — all checks passed (`clean`)
- `conflicts` — merge conflicts must be resolved (`dirty`)

Other raw `mergeable_state` values (`behind`, `draft`, `has_hooks`, ...)
are passed through unchanged.

Below the table the script prints the placeholder line `
<summary of what can be merged or not>`. Replace it with the summary block:

- A PR counts as mergeable when its `mergeable` column is `yes` or
  `unstable/yes`.
- If at least one listed PR is mergeable, print `The following PRs can be
  merged:` followed by one ` - https://github.com/canonical/snapd/pull/<n>`
  line per mergeable PR, in table order.
- Otherwise print exactly `No PRs can be merged`.

## API facts and gotchas (encode these in every run)

- Auth: use `gh` CLI (already logged in as the user). GitHub MCP has no
  workflow-runs or rerun tools.
- "PRs authored or assigned": two `search/issues` queries
  (`author:<login>` and `assignee:<login>`), union, sorted by number. The repo
  on GitHub is `canonical/snapd` even though distribution remotes are named
  `upstream`/`snapcore`.
- `GET /repos/{owner}/{repo}/actions/runs?head_sha=<sha>` with a
  `workflow_id` filter **does not reliably filter** — always filter the result
  with `select(.name == "Tests")` (or `.path == ".github/workflows/ci-test.yaml"`).
  Otherwise the count silently includes naming-check, cla-check, reposcan,
  labeler, and other workflows.
- Runs to report on: those whose `head_sha` equals the PR's latest HEAD
  (`pulls/{n} | .head.sha`). If the user wants branch-wide history, query with
  `?branch=<head.ref>` instead.
- "How many times Tests was run/re-run": each workflow run record has
  `run_attempt` (1 = initial run, N = N−1 re-runs). The attempts-list endpoint
  (`/actions/runs/{id}/attempts`) 404s in this environment; read `run_attempt`
  from the run record instead. Report the newest run on HEAD, and total attempts
  if asked.
- "Pending": newest Tests run on HEAD has `status != "completed"`.
- Mergeability: `pulls/{n} | .mergeable_state` may say `blocked` when the
  latest Tests run failed or is pending — a green `check_runs` view can be
  misleading because it aggregates job conclusions across runs. Prefer the
  workflow-run conclusion for the merge verdict.
- Approvals (when sorting merge candidates): exclude the author's own review
  and bot reviews (`-regex 'bot|dependabot|renovate|codecov'`); GitHub ignores
  the author's self-approval anyway.
- Never merge PRs without explicit user approval. Rerunning workflows
  (`POST /actions/runs/{id}/rerun-failed-jobs`) is allowed on explicit request.
