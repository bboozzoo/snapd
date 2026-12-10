#!/usr/bin/env bash
# snapd PR triage table: PRs authored by or assigned to the current user,
# with Tests-workflow status for each PR's latest HEAD.
set -euo pipefail

# gh prints multi-line "gh event listen" hints on stderr for PR resources;
# discard stderr, failures still abort via set -e and a nonzero exit code.
gh() { command gh "$@" 2>/dev/null; }

owner='canonical'
repo='snapd'
login=''
# Default: only PRs that are not draft, approved (>=1 human approval), and
# without the '⛔ Blocked' label. Each filter can be relaxed with a flag.
include_drafts=0
include_blocked=0
include_unapproved=0

usage() {
  echo "usage: $0 [--owner=O] [--repo=R] [--user=LOGIN] [--include-drafts] [--include-blocked] [--include-unapproved]" >&2
  exit 2
}

for arg in "$@"; do
  case "$arg" in
    --owner=*) owner="${arg#--owner=}" ;;
    --repo=*) repo="${arg#--repo=}" ;;
    --user=*) login="${arg#--user=}" ;;
    --include-drafts) include_drafts=1 ;;
    --include-blocked) include_blocked=1 ;;
    --include-unapproved) include_unapproved=1 ;;
    *) usage ;;
  esac
done

if [ -z "$login" ]; then
  login="$(gh api user --jq .login)"
fi

# Union of PRs where the user is author or assignee, sorted numerically.
prs="$(
  { gh api -X GET search/issues -f q="repo:${owner}/${repo} is:pr is:open author:${login}" --jq '.items[].number'
    gh api -X GET search/issues -f q="repo:${owner}/${repo} is:pr is:open assignee:${login}" --jq '.items[].number'
  } | sort -un
)"

echo '#id	title	mergeable	checks	tests_reached	tests_attempts	tests_reruns	tests_pending'

for pr in $prs; do
  d="$(gh api "repos/${owner}/${repo}/pulls/${pr}")"
  head_sha="$(jq -r .head.sha <<<"$d")"
  title="$(jq -r .title <<<"$d")"
  draft="$(jq -r '.draft // false' <<<"$d")"
  link="[#${pr}](https://github.com/${owner}/${repo}/pull/${pr})"
  # Check runs on the HEAD commit: completed / total (GitHub shows this as
  # the "101/103 checks" label on the PR page).
  check_pages="$(gh api --paginate "repos/${owner}/${repo}/commits/${head_sha}/check-runs?per_page=100" \
    --jq '[.check_runs[]]' 2>/dev/null || echo '[]')"
  checks_total="$(jq -s 'add | length' <<<"$check_pages" 2>/dev/null || echo 0)"
  checks_done="$(jq -s 'add | map(select(.status == "completed")) | length' <<<"$check_pages" 2>/dev/null || echo 0)"
  if [ "$checks_total" -gt 0 ]; then
    checks="${checks_done}/${checks_total}"
  else
    checks='-'
  fi
  # Map GitHub's mergeable_state onto a shorthand:
  #   blocked       -> checks are not complete
  #   unstable      -> some checks failed, but the PR can still be merged
  #   clean         -> all checks passed
  #   dirty         -> merge conflicts must be resolved
  case "$(jq -r .mergeable_state <<<"$d")" in
    blocked) mergeable='blocked' ;;
    unstable) mergeable='unstable/yes' ;;
    clean) mergeable='yes' ;;
    dirty) mergeable='conflicts' ;;
    *) mergeable="$(jq -r .mergeable_state <<<"$d")" ;;
  esac

  if [ "$draft" = true ] && [ "$include_drafts" != 1 ]; then
    continue
  fi
  if [ "$include_blocked" != 1 ] && jq -e '.labels[] | select(.name == "⛔ Blocked")' <<<"$d" >/dev/null; then
    continue
  fi

  # Approval check: >=1 human APPROVED review, ignoring the author's own
  # review and bot reviews (dependabot, renovate, copilot reviewer, ...).
  if [ "$include_unapproved" != 1 ]; then
    reviewers="$(gh api "repos/${owner}/${repo}/pulls/${pr}/reviews" --paginate \
      --jq "[.[] | select(.state == \"APPROVED\") | select(.user.login != \"$login\") | select(.user.login | test(\"bot|dependabot|renovate|codecov|reviewer\"; \"i\") | not)] | length")"
    if [ "$reviewers" -eq 0 ]; then
      continue
    fi
  fi

  # Tests workflow runs for this exact HEAD commit. The workflow_id query
  # parameter is unreliable, so filter by workflow name client-side.
  runs="$(gh api --paginate "repos/${owner}/${repo}/actions/runs?head_sha=${head_sha}&per_page=100" \
    --jq '[.workflow_runs[] | select(.name == "Tests")]' 2>/dev/null || echo '[]')"

  if [ "$(jq length <<<"$runs")" -eq 0 ]; then
    printf '%s\t%s\t%s\t%s\tno\t-\t-\tno\n' "$link" "$title" "$mergeable" "$checks"
    continue
  fi

  latest="$(jq -c 'sort_by(.created_at) | last' <<<"$runs")"
  attempts="$(jq -r .run_attempt <<<"$latest")"
  status="$(jq -r .status <<<"$latest")"
  if [ "$status" = completed ]; then
    pending=no
  else
    pending=yes
  fi
  printf '%s\t%s\t%s\t%s\tyes\t%s\t%s\t%s\n' \
    "$link" "$title" "$mergeable" "$checks" "$attempts" "$((attempts - 1))" "$pending"
done

echo
echo '<summary of what can be merged or not>'
