#!/usr/bin/env python3
"""Run the pinned Test262 suite against MoonJS's MoonBit JS VM (zero external deps)."""
import argparse
import collections
import concurrent.futures
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
PIN = "3bdf15a6e251c469fea90cc613486b84272785a7"
DEFAULT_SUITE = Path(os.environ.get("TEST262_DIR", str(REPO_ROOT / ".test262")))
PROBE_BIN = REPO_ROOT / "_build/native/release/build/jmorrell/moonjs_test262_probe/moonjs_test262_probe.exe"
SKIP = {
    "SharedArrayBuffer",
    "Atomics",
    "Atomics.waitAsync",
    "source-phase-imports",
    "import-defer",
}
META = re.compile(r"/\*---(.*?)---\*/", re.S)


def parse_frontmatter(text):
    """Minimal zero-dependency parser for Test262 YAML frontmatter."""
    meta = {"flags": [], "includes": [], "features": [], "negative": {}}
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            i += 1
            continue
        indent = len(line) - len(line.lstrip())
        if indent == 0 and ":" in line:
            key, rest = line.split(":", 1)
            key = key.strip()
            rest = rest.strip()
            if key in ("flags", "includes", "features"):
                if rest.startswith("["):
                    inner = rest.strip("[]")
                    items = [x.strip().strip("'\"") for x in inner.split(",") if x.strip()]
                    meta[key] = items
                    i += 1
                else:
                    items = []
                    i += 1
                    while i < len(lines):
                        l2 = lines[i]
                        s2 = l2.strip()
                        if not s2 or s2.startswith("#"):
                            i += 1
                            continue
                        if len(l2) - len(l2.lstrip()) == 0 and not s2.startswith("-"):
                            break
                        if s2.startswith("-"):
                            items.append(s2[1:].strip().strip("'\""))
                        i += 1
                    meta[key] = items
                continue
            elif key == "negative":
                neg = {}
                i += 1
                while i < len(lines):
                    l2 = lines[i]
                    s2 = l2.strip()
                    if not s2 or s2.startswith("#"):
                        i += 1
                        continue
                    if len(l2) - len(l2.lstrip()) == 0:
                        break
                    if ":" in s2:
                        nk, nv = s2.split(":", 1)
                        neg[nk.strip()] = nv.strip().strip("'\"")
                    i += 1
                meta["negative"] = neg
                continue
        i += 1
    return meta


def prepare(suite, build=True):
    if not suite.exists():
        raise SystemExit(
            f"Missing Test262 checkout at {suite}.\n"
            f"Clone it with:\n"
            f"  git clone https://github.com/tc39/test262.git {suite} && git -C {suite} checkout {PIN}"
        )
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=suite, text=True).strip()
    if head != PIN:
        raise SystemExit(f"Expected test262 {PIN}, found {head} in {suite}")
    if build:
        env = os.environ.copy()
        env["PATH"] = f"{Path.home()}/.moon/bin:/opt/homebrew/bin:{Path.home()}/.local/bin:" + env.get("PATH", "")
        subprocess.run(
            ["moon", "build", "test262_probe", "--target", "native", "--release"],
            cwd=REPO_ROOT,
            env=env,
            check=True,
        )
    if not PROBE_BIN.is_file():
        raise SystemExit(f"Missing probe binary at {PROBE_BIN}")


def variants(suite, path):
    match = META.search(path.read_text(encoding="utf-8", errors="replace"))
    if not match:
        raise ValueError(f"No metadata: {path}")
    meta = parse_frontmatter(match.group(1))
    flags = meta.get("flags", [])
    neg = meta.get("negative", {})
    why = sorted(SKIP.intersection(meta.get("features", [])))
    modes = ["sloppy", "strict"]
    if "module" in flags:
        modes = ["module"]
    elif "onlyStrict" in flags:
        modes = ["strict"]
    elif "noStrict" in flags or "raw" in flags:
        modes = ["sloppy"]
    harness = [] if "raw" in flags else ["sta.js", "assert.js"]
    if "async" in flags:
        harness.append("doneprintHandle.js")
    harness.extend(meta.get("includes", []))
    for mode in modes:
        items = [
            str(path),
            mode,
            neg.get("phase", ""),
            neg.get("type", ""),
            "async" if "async" in flags else "sync",
        ]
        items.extend(str(suite / "harness" / name) for name in harness)
        yield str(path.relative_to(suite / "test")), mode, "\t".join(items), why


def run_batch(cases):
    results = []
    with tempfile.TemporaryDirectory() as work:
        manifest = Path(work) / "cases"
        while cases:
            manifest.write_text("".join(c[2] + "\n" for c in cases), encoding="utf-8")
            try:
                proc = subprocess.run(
                    [str(PROBE_BIN), str(manifest)],
                    capture_output=True,
                    timeout=5 + len(cases) * 2,
                )
                output = proc.stdout
                failure = f"exit {proc.returncode}: " + proc.stderr.decode(errors="replace")[:240]
            except subprocess.TimeoutExpired as e:
                output = e.stdout or b""
                failure = "timeout"
            for line in output.splitlines():
                try:
                    ns, msg = line.split(b"\t", 1)
                    result = (json.loads(msg), int(ns))
                except (ValueError, UnicodeError):
                    break
                results.append((*cases[0][:2], *result))
                cases = cases[1:]
            if cases:
                results.append((*cases[0][:2], failure, 0))
                cases = cases[1:]
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="*", default=[])
    parser.add_argument("--full", action="store_true")
    parser.add_argument("--no-build", action="store_true")
    parser.add_argument("--exclude-intl", action="store_true", help="skip intl402 tree")
    parser.add_argument("--shard", default="0/1")
    parser.add_argument("--jobs", type=int, default=min(8, os.cpu_count() or 1))
    parser.add_argument("--batch", type=int, default=32)
    parser.add_argument("--suite", type=Path, default=DEFAULT_SUITE, help="Path to pinned tc39/test262 checkout")
    parser.add_argument("--report", type=Path, default=REPO_ROOT / "test262_report.json")
    args = parser.parse_args()
    suite = args.suite
    i, n = map(int, args.shard.split("/"))
    t0 = time.time()
    prepare(suite, not args.no_build)
    if not args.paths:
        args.paths = ["language", "built-ins", "annexB"] if args.exclude_intl else ["language", "built-ins"]
    files = set()
    for path in args.paths:
        p = suite / "test" / path
        if not p.exists():
            parser.error(f"no such directory or file: {path}")
        files.update(p.rglob("*.js") if p.is_dir() else [p])
    selected = sorted(p for p in files if not p.name.endswith("_FIXTURE.js"))[i::n]
    counts = collections.defaultdict(collections.Counter)
    skipped = collections.Counter()
    failures = []
    cases = []

    def record(name, state):
        for d in Path(name).parents:
            counts[str(d)][state] += 1

    for p in selected:
        for case in variants(suite, p):
            if case[3] and not args.full:
                skipped.update(case[3])
                record(case[0], "skip")
            else:
                cases.append(case)
    chunks = [cases[j : j + args.batch] for j in range(0, len(cases), args.batch)]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        for results in pool.map(run_batch, chunks):
            for name, mode, status, ns in results:
                record(name, "pass" if status == "pass" else "fail")
                if status != "pass":
                    failures.append([name, mode, status[:400], ns])
    elapsed = time.time() - t0
    report = dict(
        pin=PIN,
        full=args.full,
        shard=args.shard,
        paths=args.paths,
        elapsed_s=round(elapsed, 2),
        directories={k: dict(v) for k, v in counts.items()},
        skipped=dict(skipped),
        failures=failures,
    )
    args.report.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    root = counts["."]
    total = root["pass"] + root["fail"]
    pct = (100.0 * root["pass"] / total) if total else 0.0
    print(f"TOTAL: {root['pass']}/{total} ({pct:.2f}%) passed; {root['skip']} skipped in {elapsed:.1f}s")
    for d, c in sorted(counts.items()):
        if d != "." and (d.count("/") <= 1 or d in args.paths):
            t = c["pass"] + c["fail"]
            p_pct = (100.0 * c["pass"] / t) if t else 0.0
            print(f"  {d}: {c['pass']}/{t} ({p_pct:.1f}%) passed; {c['skip']} skipped")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
