---
name: mutation-check
description: Prove that tests can actually fail, by planting deliberate bugs (hand-written mutation testing) in the code they cover and checking each test fails on its assertion. Covers the backend (ExUnit) and the frontend (Vitest). Use this whenever the user asks to prove, check or verify that tests can fail, asks for mutation testing, asks whether tests are strong/weak/meaningful or "would catch a bug", or after writing tests that passed on their first run (characterization tests, backfilled tests, refactor safety nets): those must be shown failing. Also use it before calling a TDD feature done when some of its tests never went red against real code, and when reviewing a branch's new tests for vacuous assertions.
---

# Mutation check

A test that has only ever failed because its module didn't exist hasn't shown it can catch a wrong answer. This skill plants one small, deliberate bug at a time in the code under test, runs the related tests, and checks that some test fails *on an assertion*. Tests that no bug can fail are weak: they pass for the wrong reason, or test nothing. Each one gets strengthened, or explained as unfixable.

The runner (`scripts/mutate.py`) does the mechanical part, for both apps. Your job is choosing good mutations and acting on the results.

## 1. Pick the scope

Default scope: tests added or changed on the current branch, plus uncommitted work.

```bash
git diff --name-only origin/main...HEAD -- backend/lib backend/test frontend/src
git status --short -- backend/lib backend/test frontend/src
```

If the user names files, a feature or "all tests", use that instead. Out of scope unless asked for:
- Generated code the project didn't write: Phoenix generator boilerplate, and `frontend/src/gql/` (GraphQL Codegen output).
- Code that only runs at compile time: `backend/lib/vet_clinic_web.ex`'s `quote` helpers can't be mutated without breaking compilation (they're excluded from coverage for the same reason).
- Test helpers: `backend/test/support/` and `frontend/src/test/`. Mutating them tests nothing; mutate `backend/lib/` and `frontend/src/` only.
- Playwright E2E (`frontend/e2e/`): far too slow to run once per mutation. Use the Vitest and ExUnit tests; if only an E2E test covers a behavior, say so in the report.

Read each in-scope test and the code it exercises before writing any mutation.

## 2. Write the mutations

Write a JSON list to a scratch file (the session's scratchpad, not the repo). Paths are relative to the **repository root**, and a mutation's file and its tests must be in the same app:

```json
[
  {"id": "like-escape", "file": "backend/lib/vet_clinic/search.ex",
   "old": "[\"\\\\\", \"%\", \"_\"]",
   "new": "[\"\\\\\", \"%\"]",
   "tests": ["backend/test/vet_clinic/search_test.exs"],
   "why": "an underscore in a search term must match literally, not any character"},
  {"id": "booking-pet", "file": "frontend/src/features/appointments/bookingHref.ts",
   "old": "params.set('petId', pet.params.id)",
   "new": "params.set('ownerId', pet.params.id)",
   "tests": ["frontend/src/features/appointments/BookingLink.test.tsx"],
   "why": "booking from a pet's page must preselect that pet"}
]
```

- `old` must appear **exactly once** in the file. Include enough surrounding text to make it unique. A JSON string needs `\n` for line breaks, `\"` for quotes and `\\` for each backslash (so Elixir's `"\\"` is `\"\\\\\"`).
- `tests` lists the test files to run. Include every file whose tests might catch the bug, not just the obvious one. A broader run costs seconds and gives better attribution. A frontend helper used by several pages is worth running against each page's test.
- `why` says which behavior the bug breaks. It shows up in the report.

**Aim for at least one mutation per test**, targeting the specific behavior that test claims. The question for each test is "what's the most plausible bug this test exists to catch?" Good mutation types, with examples from this project:

| Type | Example |
|---|---|
| Boundary flip | `byte_size(digits) >= 3` → `> 3` in `Search.digits/1`; `rest.length >= 2` → `> 2` in `parseSearch` |
| Off by one / wrong value | `+ 1) * QUARTER_HOUR_MS` → `+ 0)` in `nextQuarterHour` (rounds down instead of up); `Keyword.get(opts, :attempts, @db_attempts)` → `… + 1` in `Release.with_db_retries/2` (one attempt too many) |
| Dropped escaping | remove `"_"` from `Search.like_pattern/1`'s list, so `_` matches any character |
| Wrong branch | `archived_or_active(query, true = _archived, _include_archived), do: archived(query)` → `do: query` in `Archivable` |
| Removed validation | delete `\|> validate_owner_active()` from `Pet.restore_changeset/1`, so `restore_pet` restores a pet whose owner is archived |
| Wrong parameter | `params.set('petId', …)` → `params.set('ownerId', …)` in `bookingHref`; drop the `vet` from `(pathname === '/' \|\| vet)` |
| Lost keyword | remove `pets: 'PET'` from `TYPE_KEYWORDS`, so "archived pets" searches for the word "pets" |
| Wrong query | drop a `where`, `asc` ↔ `desc`, drop a `preload`; send `status` for "All visits" (`filter ? { vetId, status: filter } : { vetId }` → `{ vetId, status: filter }`) |
| UI | the `VisitList` filter: change an option's `status` (`'CANCELLED'` → `'COMPLETED'`); hide the empty state; drop a link's `to` |

Avoid **equivalent mutants**: changes that can't alter behavior, like reordering independent assignments or changing a value that's always overwritten. A surviving equivalent mutant says nothing about the tests. Each mutation must still compile (backend) or parse (frontend). The runner marks those errors `invalid` and ignores them, but they waste a run. A frontend mutation that only breaks TypeScript types still runs (Vitest doesn't type-check), so it's valid as long as the behavior it changes is real.

## 3. Run it

From the repository root (Postgres running, for backend mutations):

```bash
python3 -I .claude/skills/mutation-check/scripts/mutate.py MUTATIONS.json --out RESULTS.json \
  --focus "like_pattern/1" "bookingHref"
```

`--focus` limits the "never failed" list to tests whose full name contains one of the given strings. Backend names are `Module :: describe test`; frontend names are `frontend/src/…test.tsx :: describe test`. Use it whenever the in-scope tests share files with tests you aren't checking, which is almost always. Without it, every other test in those files shows up as "never failed".

It runs mutations one at a time, never in parallel: they share source files and `_build`. It also:
- refuses to start if the in-scope tests don't all pass first (`mix test --trace` for the backend, a Vitest JSON report for the frontend),
- backs up every file it touches and prints the backup path,
- restores each file in a `finally`; for the backend it then recompiles before the next mutation (Vite transforms the frontend fresh on each run, so it needs none),
- deletes each mutated module's `.beam` and bumps the file's mtime on every write, and marks a backend mutation `not-recompiled` if Mix didn't rebuild it, so a stale build never counts as a result.

Expect about 5–20 seconds per backend mutation and 3–10 per frontend one (component tests with Apollo mocks are the slow end). For more than ~20 mutations, run it in the background and wait for the completion notice rather than polling.

**Never run two mutation runs, or a mutation run and any other `mix` or `npm` command, at the same time in one checkout** (that includes `mix precommit`, `npm run check`, a dev server's test watcher, and other sessions working in the same folder). They'd compile or test each other's half-edited files. Ask first if anything else might be running.

If a run is interrupted, compare the source with the printed backup path and restore from it before doing anything else:

```bash
diff -rq backend/lib <backup>/backend/lib
diff -rq frontend/src <backup>/frontend/src
```

Afterwards, `git diff -- backend/lib frontend/src` must show nothing the run left behind.

## 4. Read the results

The summary lists:
- **`survived`**: mutations no test caught.
- **`tests_never_failed`**: in-scope tests that no mutation failed.
- **`invalid`**: mutations that didn't compile or parse, broke an import, or whose snippet didn't match. Fix and rerun those IDs with `--only`.
- **`killed_only_by_crash`**: mutations caught only because a test raised, not because an assertion failed. Backend: an ExUnit `** (SomeError)`. Frontend: a failure whose message isn't an `AssertionError`, an `expect(…)` matcher error or a Testing Library "Unable to find" error, such as a `TypeError`, or a file that threw while loading. An "Unable to find" on an empty page also counts as a crash: React removes the whole page when a component throws while rendering. Look at each one. A crash counts when it *is* the behavior that would break in production: a resolver that raises instead of returning `{:error, _}` crashes the request, so a test hitting that still catches the bug. It doesn't count when the crash comes from the test's own setup or an unrelated code path. Then the test never got to check anything, so treat it as weak.

For each survivor, decide which it is:
1. **A weak test**: the bug is real and plausible, but the test passes anyway. Common causes: an assertion on something the bug doesn't change (checking the list has rows, not which rows), a fixture that accidentally satisfies the broken code (a search term with no `_` or `%` can't tell escaping from not), an Apollo mock that matches regardless of variables, or a `refute_receive` timeout too short to see the effect.
2. **An equivalent mutant**: explain why the behavior can't change, and drop it.
3. **Untested behavior**: no test claims this at all. Say so; it may need a new test.

For each test in `tests_never_failed`, write a targeted mutation for it if you hadn't, or treat it as weak.

## 5. Fix weak tests, then prove the fix

Strengthen a weak test so the bug makes it fail. Then rerun just those mutations (`--only ID ...`) and confirm they're now caught. Don't change production code to make a mutation fail. The goal is better tests, not different code. Tell the user about each test you changed and why it was weak. A test that passed under a real bug is a finding worth knowing.

## 6. Report

Keep it short:

```
**Mutation check: <scope>**
- <N> mutations, <K> caught, <S> survived, <I> invalid (fixed and rerun / dropped)
- <T> tests in scope, all failed under at least one mutation   ← or list the ones that didn't
- Weak tests found and fixed: <test name>: <why it was weak> → <what changed>
- Equivalent mutants dropped: <id>: <why>
```

Finish by running the full checks for each app you touched (`mix precommit` in `backend/`, `npm run check` in `frontend/`) so the strengthened tests still pass on the real code and coverage still holds.

## Project notes

- **Subscription tests** (`VetClinicWeb.SubscriptionCase`) are `async: false` and share the sandbox. A mutation that breaks a trigger can leave a test waiting on `assert_push` until it times out; expect those runs to be slower, and read a timeout as an assertion failure, not a crash.
- **`Release.with_db_retries/2`**: its tests pass `delay_ms: 0` and count calls, so a mutation to the attempt count fails on the count. Don't mutate the `retry(fun, 1, _delay_ms)` stop clause into one that never matches: a failing call would then retry forever and hang the run.
- **The `restore_pet` refusal** lives in `Pet.restore_changeset/1` (`validate_owner_active/1`); mutate it there and run both `backend/test/vet_clinic/pets/` files and `backend/test/vet_clinic_web/schema/pet_types_test.exs`.
- **Never mutate** `backend/test/support/`, `frontend/src/test/` or `backend/lib/vet_clinic_web.ex`'s compile-time `quote` helpers.
- **No Playwright** in mutation runs, and no `--coverage` (the runner doesn't pass it, so coverage thresholds can't fail a run).
- **One thing at a time per checkout**: never run a mutation run alongside other `mix` or `npm` commands in this folder, including another session's checks.
