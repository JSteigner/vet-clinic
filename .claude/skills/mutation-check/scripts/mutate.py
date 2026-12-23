"""Hand-written mutation testing for the backend (ExUnit) and frontend (Vitest).

Applies one mutation at a time (an exact snippet swapped for a deliberately
wrong one), runs the given test files, records which tests failed, then
restores the file (and, for the backend, recompiles). At the end it lists every
test in the mutated test files that no mutation managed to fail.

Usage (from the repository root):
    python3 -I .claude/skills/mutation-check/scripts/mutate.py MUTATIONS.json \
        [--out RESULTS.json] [--only ID ...] [--focus TEXT ...]

MUTATIONS.json is a list of objects, with repo-relative paths:
    {"id": "b1", "file": "backend/lib/...ex", "old": "exact snippet", "new": "wrong snippet",
     "tests": ["backend/test/...exs"], "why": "what behavior this breaks"}
    {"id": "f1", "file": "frontend/src/...ts", "old": "...", "new": "...",
     "tests": ["frontend/src/...test.ts"], "why": "..."}

A mutation's file and its tests must all be under the same app: backend/ runs
`mix test`, frontend/ runs `vitest run`. Each "old" snippet must appear exactly
once in its file.
"""

import argparse
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path.cwd()
BACKEND = ROOT / "backend"
FRONTEND = ROOT / "frontend"
APPS = ("backend", "frontend")

# --- backend (Mix / ExUnit) -------------------------------------------------

FAILED_TEST = re.compile(r"^\s+\d+\) test (.+?) \((\S+)\)\s*$", re.M)
# ExUnit prints "** (SomeError)" for a test that crashed; assertion failures
# print "Assertion with ...", "Expected truthy", "no matching message", etc.
CRASH = re.compile(r"^\s+\*\* \(", re.M)
TRACE_TEST = re.compile(r"^\s+\* test (.+?) \([\d.]+m?s\) \[L#\d+\]")
TRACE_MODULE = re.compile(r"^(\S+Test) \[")
COMPILE_ERROR = re.compile(r"== Compilation error|\(CompileError\)|^\s*error: ", re.M)

# Mix decides what to recompile from modification times and sizes, and can
# miss a same-length edit (`max` -> `min`). That has left a mutant compiled
# after its file was restored, and a mutant never compiled at all. So every
# write deletes the compiled .beam of each module the file defines (Mix always
# rebuilds a module whose .beam is missing) and also bumps the modification
# time past the previous write.
_last_mtime = [time.time()]
DEFMODULE = re.compile(r"^\s*defmodule\s+([\w.]+)", re.M)


def write(path, text):
    path.write_text(text)
    stamp = max(time.time(), _last_mtime[0]) + 2
    _last_mtime[0] = stamp
    os.utime(path, (stamp, stamp))
    if path.suffix in (".ex", ".exs"):
        for module in DEFMODULE.findall(text):
            for beam in BACKEND.glob(f"_build/test/lib/*/ebin/Elixir.{module}.beam"):
                beam.unlink()


def mix(*args):
    proc = subprocess.run(
        ["mix", *args],
        cwd=BACKEND,
        capture_output=True,
        text=True,
        timeout=900,
        env={**os.environ, "MIX_ENV": "test"},
    )
    return proc.returncode, proc.stdout + proc.stderr


def mix_result(tests):
    """Run the mutant's tests; the caller has already written the mutant."""
    _code, out = mix("test", *tests, "--seed", "0", "--max-failures", "1000")
    if COMPILE_ERROR.search(out):
        return {"status": "invalid", "tail": out[-1500:]}
    if "Compiling" not in out:
        return {"status": "not-recompiled"}
    failed, crashed = [], []
    for name, mod, block in failure_blocks(out):
        label = f"{mod} :: {name}"
        failed.append(label)
        if CRASH.search(block):
            crashed.append(label)
    return {"failed": failed, "crashed": crashed}


def failure_blocks(out):
    """(test name, module, failure text) for each failed test in `mix test` output."""
    matches = list(FAILED_TEST.finditer(out))
    for i, match in enumerate(matches):
        end = matches[i + 1].start() if i + 1 < len(matches) else len(out)
        yield match.group(1), match.group(2), out[match.end():end]


def mix_baseline(files):
    """Every test name in the given files, as 'Module :: describe name'."""
    code, out = mix("test", *files, "--trace", "--seed", "0")
    module, names = None, []
    for line in out.splitlines():
        if match := TRACE_MODULE.match(line):
            module = match.group(1)
        elif (match := TRACE_TEST.match(line)) and module:
            names.append(f"{module} :: {match.group(1)}")
    return code == 0 and bool(names), names, out


# --- frontend (Vitest) ------------------------------------------------------

ANSI = re.compile(r"\x1b\[[0-9;]*m")
# The first line of a failure message tells an assertion from a crash. Vitest's
# own matchers throw AssertionError; jest-dom's print "expect(element)...";
# Testing Library's queries are assertions too. getBy throws a
# TestingLibraryElementError, but a findBy that times out can throw a plain
# "Error: Unable to find ..." or "Error: Found multiple ...".
ASSERTION = re.compile(
    r"AssertionError|expect\(|TestingLibraryElementError|^Error: (Unable to find|Found multiple) "
)
# React removes the whole page when a component throws, and the queries then
# fail to find anything. An empty page in the message means a crash.
EMPTY_PAGE = re.compile(r"<body>\s*<div />\s*</body>|<body />")
# A file-level error that means the mutant isn't valid code: Vite couldn't
# transform it, or it broke an import. Other file-level errors (one thrown
# while importing the module) fail every test in the file, as crashes.
TRANSFORM_ERROR = re.compile(
    r"Transform failed|PARSE_ERROR|Failed to parse|Parse failure|SyntaxError"
    r"|Cannot find module|Failed to resolve import|does not provide an export"
)


def vitest(files):
    """The JSON report of `vitest run` on the given files, or None, plus its output."""
    with tempfile.TemporaryDirectory(prefix="mutation-vitest-") as tmp:
        report = pathlib.Path(tmp) / "report.json"
        proc = subprocess.run(
            ["npx", "vitest", "run", *files, "--reporter=json", f"--outputFile={report}"],
            cwd=FRONTEND,
            capture_output=True,
            text=True,
            timeout=900,
        )
        out = proc.stdout + proc.stderr
        data = json.loads(report.read_text()) if report.exists() else None
        return proc.returncode, data, out


def is_assertion(message):
    return bool(ASSERTION.search(message.splitlines()[0])) and not EMPTY_PAGE.search(message)


def vitest_label(file_result, test):
    rel = pathlib.Path(file_result["name"]).resolve().relative_to(ROOT.resolve())
    return f"{rel} :: {test['fullName']}"


def vitest_result(tests):
    _code, data, out = vitest(tests)
    if data is None:
        return {"status": "invalid", "tail": out[-1500:]}
    failed, crashed = [], []
    for file_result in data["testResults"]:
        message = ANSI.sub("", file_result.get("message") or "")
        if file_result["status"] == "failed" and not file_result["assertionResults"]:
            if TRANSFORM_ERROR.search(message):
                return {"status": "invalid", "tail": message[-1500:]}
            # The file threw while loading: every baseline test in it failed.
            rel = pathlib.Path(file_result["name"]).resolve().relative_to(ROOT.resolve())
            lost = [t for t in BASELINE if t.startswith(f"{rel} :: ")]
            failed += lost
            crashed += lost
            continue
        for test in file_result["assertionResults"]:
            if test["status"] != "failed":
                continue
            label = vitest_label(file_result, test)
            failed.append(label)
            messages = [ANSI.sub("", msg).strip() for msg in test["failureMessages"] if msg.strip()]
            if not any(is_assertion(msg) for msg in messages):
                crashed.append(label)
    return {"failed": failed, "crashed": crashed}


def vitest_baseline(files):
    code, data, out = vitest(files)
    if data is None:
        return False, [], out
    names, ok = [], code == 0 and data.get("success", False)
    for file_result in data["testResults"]:
        for test in file_result["assertionResults"]:
            if test["status"] == "passed":
                names.append(vitest_label(file_result, test))
            elif test["status"] == "failed":
                ok = False
    return ok and bool(names), names, out


# --- shared -----------------------------------------------------------------

BASELINE = []


def app_of(m):
    """The app a mutation belongs to, and its file and tests relative to that app."""
    paths = [m["file"], *m["tests"]]
    apps = {p.split("/", 1)[0] for p in paths}
    if len(apps) != 1 or not apps <= set(APPS):
        sys.exit(f"{m['id']}: file and tests must all start with backend/ or all with "
                 f"frontend/ (got {paths})")
    app = apps.pop()
    return app, m["file"].split("/", 1)[1], [t.split("/", 1)[1] for t in m["tests"]]


def run_mutation(m):
    app, _rel, tests = app_of(m)
    path = ROOT / m["file"]
    original = path.read_text()
    count = original.count(m["old"])
    if count != 1:
        return {"id": m["id"], "status": "bad-match", "count": count}

    write(path, original.replace(m["old"], m["new"]))
    try:
        result = mix_result(tests) if app == "backend" else vitest_result(tests)
    finally:
        write(path, original)
        if app == "backend":
            _code, restored = mix("compile")
            if "Compiling" not in restored:
                sys.exit(f"{m['id']}: restoring {m['file']} did not recompile; "
                         "stopping so later results can't run against stale code")

    if "status" in result:
        return {"id": m["id"], **result}
    return {"id": m["id"], "status": "killed" if result["failed"] else "survived", **result}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mutations")
    parser.add_argument("--out", default=None)
    parser.add_argument("--only", nargs="*", default=None)
    parser.add_argument(
        "--focus", nargs="*", default=None,
        help="only report never-failed tests whose name contains one of these strings "
             "(e.g. a describe name); other tests in the same files are ignored",
    )
    args = parser.parse_args()

    if not (BACKEND.is_dir() and FRONTEND.is_dir()):
        sys.exit("Run this from the repository root (the folder holding backend/ and frontend/).")

    mutations = json.loads(pathlib.Path(args.mutations).read_text())
    if args.only:
        mutations = [m for m in mutations if m["id"] in set(args.only)]
    by_app = {app: [m for m in mutations if app_of(m)[0] == app] for app in APPS}

    if by_app["backend"]:
        # Start from a clean build: an interrupted earlier run can leave a
        # mutant compiled even though its source file was restored.
        code, out = mix("compile", "--force")
        if code != 0:
            sys.exit("The backend doesn't compile before mutating:\n" + out[-2000:])
        files = sorted({t for m in by_app["backend"] for t in app_of(m)[2]})
        ok, names, out = mix_baseline(files)
        if not ok:
            sys.exit("The backend tests don't all pass before mutating. Fix them first:\n" + out[-2000:])
        BASELINE.extend(names)

    if by_app["frontend"]:
        files = sorted({t for m in by_app["frontend"] for t in app_of(m)[2]})
        ok, names, out = vitest_baseline(files)
        if not ok:
            sys.exit("The frontend tests don't all pass before mutating. Fix them first:\n" + out[-2000:])
        BASELINE.extend(names)

    backup = pathlib.Path(tempfile.mkdtemp(prefix="mutation-backup-"))
    for rel in sorted({m["file"] for m in mutations}):
        target = backup / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / rel, target)
    print(f"Backed up {len({m['file'] for m in mutations})} files to {backup}", flush=True)

    results = []
    for m in mutations:
        result = run_mutation(m)
        result["why"] = m.get("why", "")
        results.append(result)
        crashed = len(result.get("crashed", []))
        note = f" ({crashed} by crashing)" if crashed else ""
        print(f"{result['id']:<32} {result['status']:<14} "
              f"{len(result.get('failed', []))} failed{note}  {result['why']}", flush=True)

    in_scope = [t for t in BASELINE if not args.focus or any(f in t for f in args.focus)]
    killed = {name for r in results for name in r.get("failed", [])}
    never_failed = [t for t in in_scope if t not in killed]
    summary = {
        "mutations": len(results),
        "killed": sum(r["status"] == "killed" for r in results),
        "survived": [r["id"] for r in results if r["status"] == "survived"],
        "killed_only_by_crash": [
            r["id"] for r in results
            if r["status"] == "killed" and set(r["failed"]) == set(r["crashed"])
        ],
        "invalid": [r["id"] for r in results if r["status"] in ("invalid", "bad-match", "not-recompiled")],
        "tests_in_scope": len(in_scope),
        "tests_never_failed": never_failed,
        "backup": str(backup),
    }

    if args.out:
        pathlib.Path(args.out).write_text(json.dumps({"summary": summary, "results": results}, indent=1))

    print("\n" + json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
