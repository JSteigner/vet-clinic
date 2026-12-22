---
name: split-commits
description: Split uncommitted work into a series of small, logical commits where each commit passes `mix precommit` (backend/) and `npm run check` (frontend/) on its own, including partial staging when one file's changes belong to two commits, and regenerated GraphQL types per commit. Use this whenever the user asks to divide, split, organize or group work into commits, asks "how should this be committed", or says to commit a multi-part change. Also use it to propose a commit plan when a feature step finishes with several unrelated changes in the working tree. It proposes the split and waits for the user's go-ahead before committing anything.
---

# Split commits

The goal is a history where every commit is one idea and works on its own: a reviewer can read them in order, and `git bisect` never lands on a broken commit. Getting there takes three things: a good grouping, partial staging where files cross groups, and checking each commit by itself, not just the final tree.

**This user decides when to commit.** Propose the split, then wait for an explicit go-ahead. Don't push or open a PR unless asked (`open-pr` does that).

## 1. Inventory

```bash
git status --short
git diff --stat
git diff            # read it: grouping needs the content, not just file names
```

Also note anything that shouldn't be committed at all (scratch files, local config, someone else's unrelated uncommitted work in the same folder) and say so. It stays out of every commit.

## 2. Group and order

Group by idea, not by file type. A feature's code and its tests belong together, on both sides of the stack. Order the groups so every commit passes on its own:
- **Dependency bumps go alone and first**: `backend/mix.lock`, `frontend/package-lock.json` (and `package.json` if a range changed). They're unrelated to the feature.
- **An API change goes with its re-exported `frontend/schema.graphql`**, before the frontend code that uses it. The frontend commit then brings its documents (`queries.ts`) together with the regenerated `src/gql/`.
- A module comes before anything that calls it; a schema and its migration come before the context that queries it.
- Pure refactors go in their own commit, before the feature that needed them.
- Docs (README, CLAUDE.md) usually go last, or with the commit whose behavior they describe.

**Files that cross groups** need partial staging. Common cases here: README.md or CLAUDE.md with notes for two steps; `backend/mix.exs` with aliases for two steps; `router.ex`; `schema.graphql` gaining two features; `package-lock.json` changed by two separate installs. Identify the exact lines that belong to each commit.

## 3. Propose, then wait

Show the plan as a table and stop:

```
| # | Commit message | Files | Partial staging |
|---|---|---|---|
| 1 | Update absinthe for EEF-CVE-… | backend/mix.lock | — |
| 2 | Add an ownerAppointments query | appointments.ex, schema.ex, tests, schema.graphql | clinic.ex: without the search spec lines (#3's) |
| 3 | Show an owner's visits | OwnerVisits.tsx, queries.ts, src/gql/* | src/gql: regenerated for this commit's documents |
```

Each commit message gets a subject (imperative, under ~72 characters) and a body explaining *why*, plus the attribution lines this session's instructions call for.

## 4. Commit and check each one (after the go-ahead)

For each commit in order:

1. **Stage it.**
   - Whole files: `git add <files>`.
   - **Part of a file, dropping lines** the later commit adds:
     ```bash
     python3 -I .claude/skills/split-commits/scripts/stage_without.py README.md \
       --drop '.*mix phx\.server\.built.*'
     ```
     Each `--drop` regex must match whole lines, and every pattern must match something (it refuses to stage otherwise).
   - **Part of a file where the later commit *changes* lines** (not just adds them): build the earlier version as content and stage that. Start from the committed file and apply only this commit's edits (a small script with exact `str.replace` calls, asserting each old text occurs once), then:
     ```bash
     sha=$(git hash-object -w <built file>) && git update-index --cacheinfo 100644,"$sha",<path>
     ```
     Use `100755` for an executable. The working copy stays as it is.
   - **A lockfile changed twice** (e.g. a Node upgrade, then `npm audit fix`): save a copy of `package-lock.json` after the first change, before making the second, and stage that copy for the first commit the same way.
   - **Generated GraphQL types** (`frontend/src/gql/`) must match the commit's own documents, or `graphql-codegen --check` fails on that commit. Regenerate them for the commit's state in a temporary worktree, and stage the output:
     ```bash
     git worktree add --detach "$SCRATCH/wt" HEAD
     ln -s "$PWD/frontend/node_modules" "$SCRATCH/wt/frontend/node_modules"
     # copy this commit's frontend files into the worktree, then:
     (cd "$SCRATCH/wt/frontend" && npx graphql-codegen)
     # stage $SCRATCH/wt/frontend/src/gql/{gql,graphql}.ts with hash-object + update-index
     unlink "$SCRATCH/wt/frontend/node_modules" && git worktree remove --force "$SCRATCH/wt"
     ```
     (Use the session's scratchpad for `$SCRATCH`. Unlink the symlink before removing the worktree.)
2. **Look at what's staged** with `git diff --cached --stat` and `git diff --cached`, checking for stray files or lines. Compare each partially staged file against the working copy (`diff <(git show :<path>) <path>`): the difference should be exactly the later commits' lines.
3. **Commit.**
4. **Check the commit alone.** This stashes everything uncommitted, runs `mix precommit` in `backend/` and then `npm run check` in `frontend/` on just the committed state, and restores the stash:
   ```bash
   .claude/skills/open-pr/scripts/verify_commit.sh
   ```
   (It's `open-pr`'s script, shared so the two skills check commits the same way.) Pass a command to check something narrower or different, from the repo root, e.g. for a commit that changes pages or the API:
   ```bash
   .claude/skills/open-pr/scripts/verify_commit.sh bash -c 'cd frontend && npm run e2e'
   ```
   A commit that only touches one side can skip the other's check by passing just that one (`bash -c 'cd backend && mix precommit'`).

If a check fails:
- **The cause is in the commit** (a missing file, a spec or import that belonged earlier, stale `src/gql`): unstaged work is safe in the stash, which the script already restored. Fix it with `git commit --amend` (only before pushing), then check again.
- **The failure isn't about this split** (a new `hex.audit` or audit-ci advisory, a flaky test): stop and tell the user. Don't paper over it inside a feature commit (`fix-advisory` handles advisories, in their own commit).

If the script exits 3, either the stash couldn't be restored or the check changed committed files. Read its message, run `git stash list`, and restore the stash before doing anything else.

## 5. Finish

```bash
git status --short      # should be clean, or only what you said wouldn't be committed
git log --oneline origin/main..HEAD
```

Report each commit with its check result. Run one last check on the full tip if the last commit had no check of its own (e.g. docs only, whose code matches the previous commit's).

## Notes

- Check migrations from an empty database too, once, at the end. The local test database may already have the tables, so `mix precommit` alone won't prove a fresh migrate works:
  `cd backend && MIX_ENV=test mix ecto.drop && MIX_ENV=test mix ecto.create && MIX_ENV=test mix ecto.migrate`.
- Never use `git add -p` or `git rebase -i`: interactive commands don't work here. `stage_without.py` and the build-and-stage approach replace `add -p`.
- Several sessions may share this folder. Stage only the files that belong to the split, and never commit or stash away another session's work for good: `verify_commit.sh` restores everything it sets aside.
