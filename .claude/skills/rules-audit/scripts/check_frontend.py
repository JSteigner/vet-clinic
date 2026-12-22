#!/usr/bin/env python3
"""Flag candidates for CLAUDE.md's frontend rules that tsc, oxlint and Prettier
don't check. Every hit is a *candidate* (except spa-routes, which is exact):
the skill decides which are real violations.

Usage (from the repo root):
    python3 -I .claude/skills/rules-audit/scripts/check_frontend.py [--base REF] [FILE...]

With no FILEs: with --base, the files under frontend/src and frontend/e2e
changed since REF plus untracked ones; without it, every file there. With
--base, only hits on lines changed since REF are reported (untracked files
whole). spa-routes, css-file and generated-edit are always reported whole.

Rules checked (names match the report):
    function-decl   a `function` declaration or expression (use arrow functions)
    typed-hook      useQuery<...> / useMutation<...> / useSubscription<...> /
                    useLazyQuery<...> generics (let the generated documents infer)
    use-effect      useEffect( in src/features (no fetching; derive, don't sync)
    form-event      FormEvent (use SubmitEvent<HTMLFormElement>)
    css-file        a .css file other than src/index.css (style with Tailwind)
    test-query      getByTestId / querySelector / className in tests (query by
                    role and label); LocationDisplay's 'location' test id is allowed
    generated-edit  src/gql/ changed with no queries.ts or schema.graphql change
    spa-routes      route paths in src/App.tsx vs SpaController routes in
                    backend/lib/vet_clinic_web/router.ex (must match exactly)
"""

import argparse
import re
import subprocess
import sys
from pathlib import Path

FRONTEND = Path("frontend")
SCAN_DIRS = [FRONTEND / "src", FRONTEND / "e2e"]
GENERATED = FRONTEND / "src" / "gql"
FEATURES = FRONTEND / "src" / "features"
APP = FRONTEND / "src" / "App.tsx"
ROUTER = Path("backend/lib/vet_clinic_web/router.ex")
INDEX_CSS = FRONTEND / "src" / "index.css"
CODE_SUFFIXES = {".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs"}

FUNCTION_DECL = re.compile(r"(?<![\w.$])function\b\s*\*?\s*[\w$]*\s*(<[^>]*>)?\s*\(")
TYPED_HOOK = re.compile(r"\b(useQuery|useMutation|useSubscription|useLazyQuery|useSuspenseQuery)\s*<")
USE_EFFECT = re.compile(r"\buseEffect\s*\(")
FORM_EVENT = re.compile(r"\bFormEvent\b")
TEST_QUERY = re.compile(r"\b((?:get|query|find)(?:All)?ByTestId|querySelector(?:All)?|className)\b")
LOCATION_TEST_ID = re.compile(r"""\b(?:get|query|find)(?:All)?ByTestId\(\s*['"`]location['"`]\s*\)""")


def git(*args):
    result = subprocess.run(["git", *args], capture_output=True, text=True, check=False)
    if result.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout


def changed_files(base):
    dirs = [str(d) for d in SCAN_DIRS]
    diffed = git("diff", "--name-only", "--diff-filter=d", base, "--", *dirs).splitlines()
    untracked = git("ls-files", "--others", "--exclude-standard", "--", *dirs).splitlines()
    return sorted({Path(p) for p in diffed + untracked})


def all_files():
    return sorted(p for d in SCAN_DIRS if d.exists() for p in d.rglob("*") if p.is_file())


def changed_lines(path, base):
    """Line numbers added or changed since base, or None for untracked files (all lines)."""
    if not git("ls-files", "--", str(path)).strip():
        return None
    lines = set()
    for match in re.finditer(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", git("diff", "-U0", base, "--", str(path)), re.M):
        start, count = int(match[1]), int(match[2] if match[2] is not None else 1)
        lines.update(range(start, start + count))
    return lines


def under(path, directory):
    return directory in path.parents


def is_test(path):
    name = path.name
    return under(path, FRONTEND / "e2e") or ".test." in name or ".spec." in name


def code_lines(text):
    """Yields (line number, line) with // comments and /* */ comment lines blanked out."""
    in_block = False
    for n, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if in_block:
            if "*/" in stripped:
                in_block = False
            continue
        if stripped.startswith("/*"):
            in_block = "*/" not in stripped
            continue
        if stripped.startswith("*") or stripped.startswith("//"):
            continue
        yield n, re.sub(r"\s//\s.*$", "", line)


def check_content(path):
    if path.suffix not in CODE_SUFFIXES or path.name.endswith(".d.ts") or under(path, GENERATED):
        return []
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as error:
        print(f"skipping {path}: {error}", file=sys.stderr)
        return []

    hits = []
    for n, line in code_lines(text):
        if FUNCTION_DECL.search(line):
            hits.append(("function-decl", path, n, line.strip()))
        if match := TYPED_HOOK.search(line):
            hits.append(("typed-hook", path, n, f"{match[1]}<...> generic"))
        if under(path, FEATURES) and USE_EFFECT.search(line):
            hits.append(("use-effect", path, n, "useEffect: fetching or syncing derived state?"))
        if FORM_EVENT.search(line):
            hits.append(("form-event", path, n, "FormEvent instead of SubmitEvent<HTMLFormElement>"))
        if is_test(path):
            allowed = LOCATION_TEST_ID.sub("", line)
            for match in TEST_QUERY.finditer(allowed):
                hits.append(("test-query", path, n, f"{match[1]} instead of a role or label query"))
    return hits


def css_hits(files):
    return [
        ("css-file", p, 1, "CSS file besides src/index.css; style with Tailwind classes")
        for p in files
        if p.suffix == ".css" and p != INDEX_CSS and not under(p, GENERATED)
    ]


def generated_hits(base):
    ref = base or "HEAD"
    tracked = git("diff", "--name-only", ref, "--", str(FRONTEND)).splitlines()
    untracked = git("ls-files", "--others", "--exclude-standard", "--", str(FRONTEND)).splitlines()
    changed = [Path(p) for p in tracked + untracked]
    generated = [p for p in changed if under(p, GENERATED)]
    sources = [p for p in changed if p.name == "queries.ts" or p == FRONTEND / "schema.graphql"]
    if generated and not sources:
        return [
            ("generated-edit", p, 1, f"changed since {ref} with no queries.ts or schema.graphql change: hand edit?")
            for p in generated
        ]
    return []


# --- spa-routes -----------------------------------------------------------------


def route_tags(text):
    """Yields (kind, attributes, line) for each <Route ...> opening ('open' or
    'self') and </Route> ('close'), skipping over {...} expressions in attributes."""
    i = 0
    while True:
        open_at = text.find("<Route", i)
        close_at = text.find("</Route>", i)
        if open_at == -1 and close_at == -1:
            return
        if close_at != -1 and (open_at == -1 or close_at < open_at):
            yield "close", "", text.count("\n", 0, close_at) + 1
            i = close_at + len("</Route>")
            continue
        if not re.match(r"<Route[\s/>]", text[open_at:]):
            i = open_at + 1
            continue
        depth, quote, j = 0, None, open_at + len("<Route")
        while j < len(text):
            ch = text[j]
            if quote:
                quote = None if ch == quote else quote
            elif ch in "\"'`":
                quote = ch
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            elif ch == ">" and depth == 0:
                break
            j += 1
        attributes = text[open_at + len("<Route") : j]
        kind = "self" if attributes.rstrip().endswith("/") else "open"
        yield kind, attributes, text.count("\n", 0, open_at) + 1
        i = j + 1


def app_routes():
    """Full paths of the pages in App.tsx, mapped to their line. The '*'
    catch-all is left out: it's the 404 page, not a route to serve."""
    text = APP.read_text(encoding="utf-8")
    routes, stack = {}, []
    for kind, attributes, line in route_tags(text):
        if kind == "close":
            if stack:
                stack.pop()
            continue
        path_attr = re.search(r"""\bpath=(?:"([^"]*)"|'([^']*)'|\{\s*['"]([^'"]*)['"]\s*\})""", attributes)
        segment = next((g for g in path_attr.groups() if g is not None), None) if path_attr else None
        prefix = stack[-1] if stack else ""
        if segment is not None:
            full = segment if segment.startswith("/") else f"{prefix.rstrip('/')}/{segment}"
        else:
            full = prefix or "/"
        index = re.search(r"(?<![\w-])index(?![\w-])", attributes) is not None
        if (segment is not None or index) and "*" not in full:
            routes.setdefault(full if full == "/" else full.rstrip("/"), line)
        if kind == "open":
            stack.append(full if segment is not None else prefix)
    return routes


def router_routes():
    """SpaController GET routes in router.ex, mapped to their line. Assumes
    they sit in the `scope "/"` block, as they do today."""
    routes = {}
    for n, line in enumerate(ROUTER.read_text(encoding="utf-8").splitlines(), 1):
        if match := re.match(r"""\s*get\s+"([^"]+)",\s*SpaController\b""", line):
            routes.setdefault(match[1], n)
    return routes


def spa_route_hits():
    if not APP.exists() or not ROUTER.exists():
        return [("spa-routes", APP, 0, "App.tsx or router.ex not found; run from the repo root")]
    app, router = app_routes(), router_routes()
    hits = [
        ("spa-routes", APP, line, f"{path} has no SpaController route in {ROUTER}")
        for path, line in app.items()
        if path not in router
    ]
    hits += [
        ("spa-routes", ROUTER, line, f"SpaController route {path} has no page in {APP}")
        for path, line in router.items()
        if path not in app
    ]
    return hits


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", help="only report hits on lines changed since this ref (e.g. origin/main)")
    parser.add_argument("files", nargs="*", type=Path)
    args = parser.parse_args()

    if not FRONTEND.is_dir():
        sys.exit("run from the repo root (no frontend/ here)")

    files = args.files or (changed_files(args.base) if args.base else all_files())
    files = [p for p in files if p.exists()]

    line_hits = [hit for p in files for hit in check_content(p)]
    if args.base:
        cache = {}
        line_hits = [
            h
            for h in line_hits
            if (lines := cache.setdefault(h[1], changed_lines(h[1], args.base))) is None or h[2] in lines
        ]

    hits = line_hits + css_hits(files) + generated_hits(args.base) + spa_route_hits()
    for rule, path, line, detail in hits:
        print(f"{rule}\t{path}:{line}\t{detail}")
    print(f"{len(hits)} candidate(s) in {len(files)} file(s)", file=sys.stderr)


if __name__ == "__main__":
    main()
