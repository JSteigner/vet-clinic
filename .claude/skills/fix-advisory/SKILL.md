---
name: fix-advisory
description: Fix a dependency security advisory or retired package reported by `mix hex.audit` (backend/) or by audit-ci / `npm audit` (frontend/), locally or in CI, by finding the patched version, working out whether it fits the current constraints or which parent dependency blocks it, updating only the lockfile where possible, assessing whether the vulnerability affects this app, and verifying with `mix precommit` or `npm run check`. Use this whenever `mix precommit` fails at `hex.audit`, `npm run check` or `npm run audit` fails at audit-ci, CI fails on either audit, the user mentions a CVE, GHSA or security advisory in a dependency, asks to update a vulnerable package, or an Auto-fix CI event points at a failed audit. Also use it for a "retired package" error from hex.audit and for stale or expired entries in `frontend/audit-ci.jsonc`.
---

# Fix a dependency advisory

Both halves of the app gate on a dependency audit: `mix precommit` starts with `mix hex.audit` (backend/), and `npm run check` starts with `npm run audit`, which is audit-ci (frontend/). CI runs both. Either fails the whole run as soon as any locked package has a published advisory. New ones appear often (a dozen packages across both halves in one week of December 2026), so most failures aren't caused by your change. Fix them in their own small commit, not mixed into feature work, and keep backend and frontend fixes in separate commits.

Which half failed decides the section: **Backend** for `hex.audit` output, **Frontend** for audit-ci / `npm audit` output. Both end with the shared **Verify**, **Commit** and **Report** steps.

## Backend (hex.audit)

All commands in this half run from `backend/`.

### 1. Read the advisory

From the failing output (local or `gh run view <id> --log-failed`):

```
Advisories:
  db_connection 2.10.2 - EEF-CVE-2026-133555 (HIGH)
    Code execution via the :log option of forged DBConnection.Stream structs
    https://osv.dev/vulnerability/EEF-CVE-2026-133555
```

Note the package, the locked version, the ID, the severity and the one-line summary. Then ask: **does this affect this app?** Check whether the app uses the vulnerable feature (`grep -rn` for the module or option named, in `lib/`). For example, an advisory in absinthe's query parsing affects this app, because every request to `/api/graphql` goes through it; one in a `Phoenix.LiveView` feature doesn't, because the app doesn't use LiveView. Say which it is when you report. Fix it either way: the audit gate fails regardless, and unused code paths can become used later.

### 2. Find the fix and what constrains it

```bash
python3 -I ../.claude/skills/fix-advisory/scripts/dep_info.py <package>
```

It prints the locked version, recent releases, the `mix.exs` requirement (if it's a direct dependency), and every locked package that depends on it, with the range each one allows. The patched release is normally the newest one, published around the advisory date. Check the advisory link if unsure.

That gives one of three cases:

| Case | Example | Do |
|---|---|---|
| **Patch or minor fix within every range** | `db_connection` 2.10.3, allowed by `~> 2.9` in `ecto_sql` and `postgrex` | `mix deps.update <package>` |
| **A parent's range blocks the fix** | a fixed `absinthe` 2.0 would be blocked by `absinthe_plug`'s `~> 1.8` | find a parent release that allows it (`mix hex.info <parent> <version>` lists its requirements), then `mix deps.update <parent> <package>` |
| **The fix needs a `mix.exs` change** | a direct dependency's `~> 1.2.0` excludes the fixed 1.3 | that's editing `mix.exs`: ask the user first (CLAUDE.md), and read the changelog for breaking changes |

Ask the user first, too, before any **major-version** bump, even one that happens inside the lock. Explain what moves and why.

### 3. Check what else moved

`mix deps.update` may move other packages that the new versions require or allow (updating absinthe, phoenix and four others here also moved bandit, dataloader, plug, telemetry, websock and websock_adapter). Read its "Upgraded:" list and `git diff mix.lock`, and **report every package that moved**, not just the ones you asked for.

For each one the fix didn't need, offer to pin it back: restore its line in `mix.lock` from `git show HEAD:backend/mix.lock` and run `mix deps.get`. If that fails, or `mix.lock` moves it again, the fix needed it after all: keep it moved and say why. Leave them moved if the user prefers fewer, larger updates; just make sure the report says so.

### 4. After an API library update, re-export the schema

When absinthe, absinthe_plug, absinthe_phoenix or phoenix moved, run from `frontend/`:

```bash
npm run schema
git diff --stat schema.graphql
```

If `schema.graphql` changed, read the diff and check that **the API didn't**: the change should be in how the library writes the schema, not in what it contains. For example, absinthe 1.14 started writing argument defaults (`includeArchived: Boolean = false`, `limit: Int = 5`): the same API, written differently. Then run `npm run codegen` and confirm `src/gql/` is unchanged. Commit the re-exported `schema.graphql` with the lockfile; `npm run check` runs `graphql-codegen --check` against it. If the API itself changed (a field, argument or type added, removed or renamed), stop and tell the user: CLAUDE.md says to evolve it additively.

### Retired packages

`hex.audit` also fails for a retired release ("retired: security" / "deprecated"). Same steps: `dep_info.py` shows the releases, and `mix hex.info <package> <version>` shows the retirement reason.

## Frontend (audit-ci)

All commands in this half run from `frontend/`, except `npm_dep_info.py`, which runs from the repo root.

`npm run audit` runs audit-ci twice: it fails on **any** advisory in runtime dependencies (shipped to browsers), and on **high or critical** ones in dev dependencies. Moderate dev-only advisories print but pass, so they need no fix.

### 1. Read the advisory

From the failing output (local or `gh run view <id> --log-failed`), note the package, the GHSA ID, the severity and the vulnerable range. `npm audit` gives the full picture, and `npm audit --omit=dev` shows whether it reaches the runtime dependencies, which is what ships to browsers.

Then ask: **does this affect this app?** Shipped to browsers or not is the first question. A dev-only package (Vite, codegen, Playwright, audit-ci itself) runs only on developers' machines and in CI, so an advisory about parsing untrusted input there usually doesn't reach users. For a runtime package, check whether the app uses the vulnerable feature (`grep -rn` in `src/`). For example, `ws` reaches the runtime tree through Apollo's `graphql-ws`, but `ws` is Node's WebSocket library and browsers use their own, so a server-side `ws` advisory doesn't affect the shipped app. Say which it is when you report. Fix it either way.

### 2. Find the fix and what constrains it

```bash
python3 -I .claude/skills/fix-advisory/scripts/npm_dep_info.py <package>
```

It prints each installed version, why each is installed (the packages that depend on it, with the range each allows, and the `package.json` entries that pull it in), and recent releases with dates, including the newest release of each major line, since fixes are often backported (`ws` 5.2.10, 6.2.9, 7.5.16 and 8.23.4 all shipped on the same day).

### 3. Fix within the current ranges

```bash
npm audit fix
git diff --stat package.json package-lock.json
```

**Never `npm audit fix --force`**: it installs whatever version clears the advisory, including major-version changes and downgrades, and rewrites `package.json`. Without `--force`, `npm audit fix` only moves packages within the ranges already allowed, so only `package-lock.json` should change. **Confirm `git diff package.json` is empty.** If it isn't, revert it (`git checkout package.json`) and treat the fix as needing a `package.json` change, below.

List every package that moved in the lockfile (`git diff package-lock.json`, the `"version"` lines under `node_modules/...` keys), not just the advisory's. Then `npm audit` again to confirm it's gone.

If `npm audit fix` can't fix it, the cases are like the backend's:

| Case | Do |
|---|---|
| **A parent's range blocks the fix** | find a parent release whose range allows it (`npm view <parent>@<version> dependencies`). If that parent release is within `package.json`'s range, `npm update <parent>` (lockfile only). |
| **The fix needs a `package.json` change** (a direct dependency's range, a new major, or an `overrides` entry) | ask the user first (CLAUDE.md), and read the changelog for breaking changes |
| **No fixed release yet** | an allowlist entry, below |

### 4. The allowlist (`audit-ci.jsonc`)

When no fixed release exists yet, propose an allowlist entry, and **ask the user before adding it**. Each entry says why it's allowed and until when:

```jsonc
"allowlist": [
  {
    "GHSA-xxxx-xxxx-xxxx": {
      "active": true,
      "notes": "<package> <range>: <one line on the vulnerability>. Dev-only, via <parent>; no fixed release yet.",
      "expiry": "<about a month from today, YYYY-MM-DD>",
    },
  },
],
```

After its `expiry`, an entry stops applying and the audit fails again, which forces another look. Don't extend one without checking whether a fix has shipped since.

Every time this skill runs, also clean up the allowlist: **remove entries that are no longer reported** (audit-ci prints allowlisted advisories it didn't find, unless `--show-not-found false` hides them; check with `npm audit` for the GHSA ID), and remove or revisit entries **past their expiry**. Mention removals in the commit message.

## Verify on its own

Run the checks with any unrelated uncommitted work set aside, so the result reflects only the dependency change. From the repo root, for the backend:

```bash
git stash push --include-untracked --quiet --message "fix-advisory: unrelated work" -- . ':!backend/mix.lock' ':!frontend/schema.graphql'
(cd backend && mix precommit); echo "exit=$?"
git stash pop --quiet
```

For the frontend:

```bash
git stash push --include-untracked --quiet --message "fix-advisory: unrelated work" -- . ':!frontend/package-lock.json' ':!frontend/audit-ci.jsonc'
(cd frontend && npm ci && npm run check); echo "exit=$?"
git stash pop --quiet
```

The audit must pass, and so must everything after it: for the backend, compile, Credo, Dialyzer and the tests; for the frontend, codegen's check, `tsc`, oxlint, Prettier and Vitest. A dependency bump can change behavior. If a stash fails to restore, check `git stash list` and restore it before anything else. After a frontend fix, `npm ci` again once the stash is restored, so `node_modules` matches the lockfile you're keeping.

If the update touched something the e2e tests exercise (the API libraries, `@apollo/client`, React, the router), also run `npm run e2e`.

## Commit (when allowed)

Only the lockfile (`backend/mix.lock` or `frontend/package-lock.json`), plus `frontend/schema.graphql` if it was re-exported, `frontend/audit-ci.jsonc` if the allowlist changed, and `mix.exs` / `package.json` only if the user approved a constraint change:

```
Update <package> to <version> for <advisory id>

<One line on the vulnerability, and whether it affects this app.> <Any
packages that moved with it.> <Allowlist changes, schema re-export.> Found
by <hex.audit / audit-ci> <locally / in CI>.
```

Add the attribution lines this session's instructions call for. Commit only when the user says so, or when an Auto-fix event authorized the fix. If you're on a feature branch and `main` is affected too, suggest putting the fix on its own branch from `main`, so it can merge without waiting for the feature.

## Report

```
**<package> <old> → <new>** (<advisory id>, <severity>)
- What it is: <one line>. Affects this app: <yes/no, because ...>
- Also moved: <packages> (<kept / offered to pin back>)
- schema.graphql: <unchanged / re-exported, API unchanged>   (backend API libraries only)
- Allowlist: <unchanged / added X until <date> / removed Y>  (frontend only)
- `mix precommit` / `npm run check` passes with only this change (<N> tests)
```
