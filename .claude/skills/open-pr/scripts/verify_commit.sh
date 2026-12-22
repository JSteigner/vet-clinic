#!/usr/bin/env bash
# Checks the committed state on its own: stashes everything uncommitted
# (untracked files included, ignored files like _build, deps and
# node_modules excluded), runs the check, then restores the stash.
#
# Usage (from the repo root, with nothing staged):
#   .claude/skills/open-pr/scripts/verify_commit.sh             # backend + frontend checks
#   .claude/skills/open-pr/scripts/verify_commit.sh npm run e2e  # or any command, run from the repo root
#
# The default check is `mix precommit` in backend/, then `npm run check` in
# frontend/: what CI runs.
#
# Exit code: the check's exit code; 3 if the stash couldn't be restored, or
# if the check changed committed files (then run `git stash list` and
# restore it by hand before anything else).

set -uo pipefail

# The stash below can remove this very file (when .claude/ is untracked or
# changed), and bash reads scripts as it runs them. Run from a temp copy.
if [ -z "${VERIFY_COMMIT_FROM_COPY:-}" ]; then
  copy="$(mktemp -t verify-commit-script.XXXXXX)"
  cp "$0" "$copy"
  VERIFY_COMMIT_FROM_COPY=1 exec bash "$copy" "$@"
fi

if [ -n "$(git diff --cached --name-only)" ]; then
  echo "Something is staged. Commit or unstage it first, so the check sees only commits." >&2
  exit 2
fi

check=("$@")
[ ${#check[@]} -eq 0 ] && check=(bash -c 'cd backend && mix precommit && cd ../frontend && npm run check')

stashed=""
if [ -n "$(git status --porcelain)" ]; then
  git stash push --include-untracked --quiet --message "open-pr: verifying $(git rev-parse --short HEAD)"
  stashed="yes"
fi

# Not always empty: files the stashed .gitignore hid (e.g. a frontend build
# in backend/priv/static) show up as untracked once it's stashed.
before="$(git status --porcelain)"

log="$(mktemp -t verify-commit.XXXXXX)"
"${check[@]}" >"$log" 2>&1
code=$?

# mix precommit runs mix format. On committed, formatted code it changes
# nothing; if it did, restoring the stash on top could clash, so stop here.
if [ "$(git status --porcelain)" != "$before" ]; then
  echo "The check changed committed files (see 'git status')." >&2
  if [ -n "$stashed" ]; then
    echo "The stash wasn't restored: look at those changes, then run 'git stash pop'." >&2
  fi
  exit 3
fi

if [ -n "$stashed" ] && ! git stash pop --quiet; then
  echo "Couldn't restore the stash. Run 'git stash list' and restore it by hand." >&2
  exit 3
fi

echo "$(git log --oneline -1): '${check[*]}' exited $code (log: $log)"
grep -E 'found no issues|issues\.|Total errors|Result: |\[TOTAL\]|FAILED|^ +[0-9]+\) test|Advisor|security audit|Tests +[0-9]|All files|[0-9]+ (passed|failed)' "$log" | tail -12
exit $code
