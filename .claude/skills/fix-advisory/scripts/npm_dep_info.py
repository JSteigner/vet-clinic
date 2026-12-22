"""Everything needed to decide how to update one npm package in frontend/.

Prints: each installed version and where it sits, why each is installed (the
packages that depend on it, the range each one allows, and which entries in
package.json pull it in), and recent releases with their dates, including the
newest release of each major line. A dependent whose range excludes every
fixed release is what blocks the update.

Usage (from the repo root):
    python3 -I .claude/skills/fix-advisory/scripts/npm_dep_info.py PACKAGE
"""

import json
import pathlib
import re
import subprocess
import sys

FRONTEND = pathlib.Path("frontend")
RECENT = 10


def npm_json(*args):
    result = subprocess.run(["npm", *args, "--json"], cwd=FRONTEND, capture_output=True, text=True)
    try:
        return json.loads(result.stdout or "null")
    except json.JSONDecodeError:
        return None


def installed(tree, pkg, path=()):
    """Yields (version, chain of parents) for every copy of pkg in an `npm ls` tree."""
    for name, node in (tree.get("dependencies") or {}).items():
        here = (*path, f"{name}@{node.get('version', '?')}")
        if name == pkg:
            yield node.get("version", "?"), path
        yield from installed(node, pkg, here)


def roots(node, seen=None):
    """The package.json entries (name, type, spec) that a node in `npm explain` is reached from."""
    seen = set() if seen is None else seen
    found = set()
    for dep in node.get("dependents", []):
        source = dep.get("from", {})
        if "name" not in source:
            found.add((node["name"], dep.get("type", "?"), dep.get("spec", "?")))
        elif source.get("location") not in seen:
            seen.add(source.get("location"))
            found |= roots(source, seen)
    return found


def flags(node):
    named = [flag for flag in ("dev", "optional", "devOptional", "peer", "bundled", "overridden") if node.get(flag)]
    return f" [{', '.join(named)}]" if named else ""


def print_installed(pkg):
    print("Installed:")
    tree = npm_json("ls", pkg, "--all") or {}
    copies = {}
    for version, path in installed(tree, pkg):
        copies.setdefault(version, []).append(" > ".join(path) or "(top level)")
    if not copies:
        print("  (not installed)")
    for version, paths in sorted(copies.items()):
        shown = sorted(set(paths))
        print(f"  {pkg}@{version}: {len(shown)} place(s), e.g. {shown[0]}")


def print_why(pkg):
    print("Why (npm explain):")
    nodes = npm_json("explain", pkg)
    if not isinstance(nodes, list) or not nodes:
        print("  (npm explain found nothing)")
        return
    for node in nodes:
        print(f"  {pkg}@{node['version']} at {node['location']}{flags(node)}")
        for dep in node.get("dependents", []):
            source = dep.get("from", {})
            who = f"{source['name']}@{source.get('version', '?')}" if "name" in source else "package.json"
            print(f"    required by {who} as {dep.get('spec', '?')} ({dep.get('type', '?')})")
        entries = ", ".join(f"{name} {spec} ({kind})" for name, kind, spec in sorted(roots(node)))
        print(f"    from package.json: {entries or '(none found)'}")


def print_releases(pkg):
    print("Recent releases:")
    data = npm_json("view", pkg, "time", "dist-tags")
    data = data[0] if isinstance(data, list) and data else data
    if not isinstance(data, dict) or "time" not in data:
        print("  (couldn't read `npm view`)")
        return
    times = {v: t for v, t in data["time"].items() if v not in ("created", "modified")}
    latest = data.get("dist-tags", {}).get("latest")
    print(f"  latest tag: {latest}")
    for version, time in sorted(times.items(), key=lambda item: item[1])[-RECENT:]:
        print(f"  {version:<16} {time[:10]}")
    newest = {}
    for version, time in times.items():
        if re.fullmatch(r"\d+\.\d+\.\d+", version):
            major = version.split(".")[0]
            if major not in newest or time > newest[major][1]:
                newest[major] = (version, time)
    print("Newest release per major line:")
    for major, (version, time) in sorted(newest.items(), key=lambda item: int(item[0]))[-5:]:
        print(f"  {version:<16} {time[:10]}")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    if not (FRONTEND / "package.json").exists():
        sys.exit("Run this from the repo root (frontend/package.json not found)")
    pkg = sys.argv[1]
    print_installed(pkg)
    print_why(pkg)
    print_releases(pkg)


if __name__ == "__main__":
    main()
