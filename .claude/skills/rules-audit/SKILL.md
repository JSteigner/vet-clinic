---
name: rules-audit
description: Check changed code against this project's CLAUDE.md rules, especially the hand-checked ones no tool enforces. Backend - no nested case, the nested-calls pipe rule, defp at the bottom, the wider alias rule, alias grouping and order, `~w[]a` changeset fields, no Ecto in the web layer. Frontend - arrow functions, no hook generics, no useEffect for fetching or derived state, Tailwind only, Testing Library queries, SPA routes matching the Phoenix router. Plus the architecture, Apollo, React state and test rules. Use this whenever the user asks to check, audit or review code against CLAUDE.md or "the rules", asks whether code follows the project conventions, before proposing commits or a PR for code written this session, and after adding a new CLAUDE.md rule (to sweep existing code for it). Run it proactively when you've finished a feature step, so the user doesn't have to catch style violations in review.
---

# Rules audit

CLAUDE.md has two kinds of rules. The tools already enforce some: `mix precommit` runs Credo (pipes, `@moduledoc`, `@spec`, directive order) and Dialyzer, and `npm run check` runs `tsc`, oxlint and Prettier. This skill covers the rest: the rules a person has to check by eye. The point of the audit is to catch them before the user does in review.

**Re-read CLAUDE.md before every audit.** The rules grow, and an audit against a remembered version misses whatever was added since.

## 1. Scope

Default: code changed on the branch plus uncommitted work, minus deleted files, in `backend/lib`, `backend/test`, `frontend/src` and `frontend/e2e`:

```bash
git diff --name-only --diff-filter=d origin/main -- backend/lib backend/test frontend/src frontend/e2e   # changed, committed or not
git ls-files --others --exclude-standard -- backend/lib backend/test frontend/src frontend/e2e           # new files, one per line
```

(Don't use `git status --short` for this. It lists deleted files, and shows a brand-new folder as one line, which hides the files inside it.)

By default, report only lines that were actually changed. Existing code that predates a rule is fixed only in modules you're already changing, unless the user asks for a sweep.

`frontend/src/gql/` is generated: never audit or hand-edit it (`npm run codegen` rewrites it).

## 2. Run the scanners

**Backend** (from `backend/`):

```bash
cd backend
{ git diff --name-only --diff-filter=d --relative origin/main -- lib test; git ls-files --others --exclude-standard -- lib test; } \
  | grep -E '\.exs?$' | sort -u \
  | xargs elixir ../.claude/skills/rules-audit/scripts/check_rules.exs --base origin/main
```

**Frontend** (from the repo root; with `--base` and no files it finds the changed and untracked files itself):

```bash
python3 -I .claude/skills/rules-audit/scripts/check_frontend.py --base origin/main
```

`--base origin/main` reports only hits on lines changed since `main`, plus everything in untracked files. Drop `--base` to sweep whole files, for example after adding a new rule: for the backend, pass every file (`find lib test -name '*.ex*' | xargs elixir ../.claude/skills/rules-audit/scripts/check_rules.exs`); the frontend scanner with no arguments sweeps all of `frontend/src` and `frontend/e2e`. (Use `xargs` or a quoted array to pass files. zsh doesn't split an unquoted variable into words.)

Both scanners print `rule<TAB>file:line<TAB>detail`, one hit per line, and a count on stderr. They flag **candidates**:

| Rule | Scanner | What it flags |
|---|---|---|
| `nested-case` | backend | a `case` inside another `case`, `with`, `if` or `unless` in the same function |
| `nested-calls` | backend | `f(g(x), ...)` where a variable, field (`pet.owner_id`) or `opts[:key]` flows through each call's first argument |
| `defp-order` | backend | a public `def`/`defmacro`, or a `test`/`describe`, after a `defp` in the same module |
| `ecto-in-web` | backend | `Repo.`, `Ecto.Query`, `Ecto.Changeset` in `lib/vet_clinic_web/` |
| `unaliased-module` | backend | a multi-part module name written out in full 2+ times (calls, structs, typespecs) |
| `alias-grouping` | backend | two or more aliases with the same parent, not all in one `alias Parent.{A, B}` |
| `alias-order` | backend | an external alias after a `VetClinic`/`VetClinicWeb` one, or no blank line before the first `VetClinic` alias |
| `schema-fields` | backend | `cast`/`validate_required` given a literal list (`[:status]`, `~w[status]a`) instead of a `~w[]a` module attribute |
| `function-decl` | frontend | a `function` declaration or expression |
| `typed-hook` | frontend | `useQuery<`, `useMutation<`, `useSubscription<`, `useLazyQuery<` generics |
| `use-effect` | frontend | `useEffect(` in `src/features` |
| `form-event` | frontend | `FormEvent` |
| `css-file` | frontend | a `.css` file other than `src/index.css` |
| `test-query` | frontend | `getByTestId`, `querySelector`, `className` in unit tests and e2e specs |
| `generated-edit` | frontend | `src/gql/` changed with no `queries.ts` or `schema.graphql` change |
| `spa-routes` | frontend | a page in `src/App.tsx` with no `SpaController` GET route in `router.ex`, or the reverse |

They already skip the exceptions they can recognize:
- **`nested-calls`:** builders called on literals, calls around a call with no value argument (`DateTime.truncate(DateTime.utc_now(), :second)`), calls on the right of a pipe (their first written argument is really the second), string interpolation, `defdelegate` heads, and Absinthe and router macros.
- **`unaliased-module`:** scope-relative controller names in `router.ex`.
- **`test-query`:** `getByTestId('location')`, the test id of the `LocationDisplay` test helper (`src/test/LocationDisplay.tsx`), which is the one allowed way to assert where a page navigated.
- **`spa-routes`:** the `*` catch-all (the 404 page).

`spa-routes` is exact, not a candidate: any hit is a real violation. Fix it by adding the GET route to the `scope "/"` block in `router.ex` and a case in `spa_controller_test.exs`, as CLAUDE.md's "Changes across the stack" requires.

## 3. Judge each candidate

The scanners can't tell everything apart, so check each hit against CLAUDE.md's wording and exceptions:
- **`nested-calls`:** an inner call in another argument position is allowed, so the scanner doesn't flag it. For a hit, would the pipe start with a plain value? If the next step needs the value again, binding a variable or ending the chain with a small helper is fine. A pipe dangling off an `assert` reads badly, so bind the result first (`ids = ... |> ids()`, then assert). `errors_on/1` is never covered by the builder exception. A test helper that builds something from a counter or a literal (`failing(calls, 2)`) is close to a builder; say which way you judged it.
- **`unaliased-module`:** two mentions inside different `quote` blocks, or one module mentioned once in code and once in a doc string, aren't violations. Typespecs count (`Ecto.Queryable.t()` twice means alias it).
- **`alias-grouping`:** the rule is literal: any two aliases with the same parent (`alias Ecto.Changeset` and `alias Ecto.Multi`, `alias VetClinic.Repo` and `alias VetClinic.Search`) go in one braces line. Only an `alias ... as:` stands alone and isn't counted. The fix is one `alias Parent.{A, B}` line in alphabetical order; deeper aliases (`alias VetClinic.Owners.Owner`) are a different parent and stay separate.
- **`alias-order`:** aliases inside a function or a `quote` block aren't checked. `__MODULE__` counts as a `VetClinic` alias.
- **`defp-order`:** in tests, `setup` blocks and module attributes may sit anywhere before the tests; only a `test`/`describe` after a `defp` is flagged.
- **`ecto-in-web`:** a changeset the context returned, passed straight on to `Clinic.validation_errors/1`, is fine. Calling Ecto functions or matching `%Ecto.Changeset{}` in the web layer isn't.
- **`schema-fields`:** a changeset for a single field (`status_changeset/2`) still gets an attribute (`@status_fields ~w[status]a`).
- **`function-decl`:** generic type parameters in arrow functions (`<T,>(...) =>`) aren't hits; a `function` inside a string or comment is a false positive.
- **`use-effect`:** allowed when the effect synchronizes with something outside React (a timer, as in `useDebouncedValue`, a subscription to the DOM). Not allowed for fetching (use Apollo hooks) or for copying props or query data into state (derive it during render).
- **`generated-edit`:** `src/gql/` legitimately changes after `npm run schema` and `npm run codegen`. Check it matches a regenerated copy (`npm run codegen` then `git diff --stat -- src/gql`); a hand edit gets reverted.

## 4. Check the rules the scanners can't

Read the changed code for the rest of CLAUDE.md. The ones most often missed:
- **Architecture:** the web layer and scripts call `VetClinic.Clinic` only, never a context directly; a function lives in the context of the schema it returns; associations load through Dataloader (`Clinic.datasource/0`), not per-row queries; subscriptions trigger from mutations with Absinthe `trigger`; a query that can return archived records takes `includeArchived: Boolean = false` and `include_archived:` built with `VetClinic.Archivable`; the API evolves additively (ask before removing or renaming; deprecate first).
- **Conventions:** every public function has a precise `@spec` (including `defdelegate`s in `Clinic`), every schema has `@type t` and enum fields their own type; domain functions take `integer()` IDs and resolvers parse string IDs, turning a non-numeric one into "not found"; resolvers return `{:ok, _}`/`{:error, _}` and never raise; writes go through changesets, multi-step ones through `Ecto.Multi`.
- **Style by hand:** after the directives come module attributes, `defstruct`, then `@type`, with a blank line between each group and after the `@moduledoc`; enum values in their own attribute.
- **Tests:** files mirror `lib/` and use `VetClinic.DataCase`; data comes from `VetClinic.Fixtures` and Faker, with literals only where the exact value matters; `past_appointment_fixture/1` for history; e2e specs import `test` from `e2e/fixtures.ts`, set up data with the `e2e/helpers.ts` helpers (unique names and emails) and test the feature through the UI; a browser context a spec opens itself passes `userAgent: sandbox`.
- **Apollo:** documents use the generated `graphql()`, named in SCREAMING_CASE; object types select `id`; every querying component handles loading, error and empty states; fragments are colocated in the feature's `queries.ts`, named `ComponentName_prop`, spread by parent queries, and props typed with the generated fragment type; mutations return the changed object; after creates and deletes, plain lists update with `cache.modify`/`update`, while lists the server filters are refetched.
- **React state:** values are derived during render, not synced into state; query data isn't copied into `useState` (except to seed a form's draft); the updater form when new state depends on the old; state lives as locally as possible.
- **Testing Library:** queries by role and label text (`getByRole`, `getByLabelText`), not class names or test IDs.
- **Code style:** `const Component = () => ...` with `export default` at the bottom; no deprecated APIs (`tsc` and oxlint won't flag them); Tailwind classes only.
- **New pages:** besides the router route (`spa-routes`), a case in `spa_controller_test.exs`.

## 5. Report

```
**Rules audit: <scope>** (CLAUDE.md as of <date or commit>)
- Violations: <rule> at <file:line>: <one-line fix>
- Allowed by an exception: <file:line>: <which exception>
- Clean: <rules with no findings>
```

Ask before fixing anything outside the files the current task changed. Fix the rest yourself, then run `mix precommit` in `backend/` and `npm run check` in `frontend/` for whichever side you touched. If a fix changes behavior (it rarely should; these are style rules), it needs a failing test first, like any other change.
