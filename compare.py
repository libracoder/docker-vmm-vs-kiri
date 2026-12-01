#!/usr/bin/env python3
"""Turn one run.sh results folder into the Kiri vs Docker Desktop table.

Usage: python3 compare.py results/<run>

The folder holds three matrix runs made by run.sh: kiri/, apple-vf/ and
docker-vmm/. Each test is compared on its median. For timings, lower is
better; for throughput (MB/s, Gbit/s, containers/s, requests/s), higher is
better. "Overall" is the geometric mean of the per-test ratios, so one very
large win cannot swamp the rest.
"""

import json
import math
import sys
from pathlib import Path

LEVEL = 1.10  # differences under 10% count as level (run-to-run noise)
RUNS = [("kiri", "Kiri"), ("apple-vf", "Docker Desktop, Apple Virtualization"), ("docker-vmm", "Docker Desktop, Docker VMM")]

NAMES = {
    "cli.run": "`docker run --rm alpine true`",
    "cli.exec": "`docker exec` into a running container",
    "cli.stdout": "stdout, container to host",
    "cli.stdin": "stdin, host to container",
    "cli.build": "build, 3 uncached layers",
    "cli.pull.warm": "pull, image already present",
    "cli.parallel": "parallel starts",
    "api.lifecycle": "API create, start, wait, delete",
    "api.exec": "API exec",
    "storage.bind.write": "bind-mount write (fsync)",
    "storage.bind.read": "bind-mount read",
    "storage.volume.write": "named-volume write (fsync)",
    "storage.volume.read": "named-volume read",
    "network.iperf.single": "published port, iperf3, 1 stream",
    "network.iperf.parallel": "published port, iperf3, 4 streams",
    "network.http.connections": "new HTTP connections",
    "resources.density": "start 20 containers",
}


def load(folder):
    summary = json.loads((folder / "summary.json").read_text())
    run = summary["runs"][0]["summary"]
    out = {}
    for m in run["measurements"]:
        if m.get("status") != "pass":
            run.setdefault("_failed", []).append(m["name"])
            continue
        value = m.get("value")
        out[m["name"]] = {
            "seconds": m["seconds"]["median"],
            "value": value["median"] if value else None,
            "unit": m.get("value_unit"),
        }
    return out, run


def show(m):
    if m["value"] is not None:
        v = m["value"]
        return f"{v:,.1f} {m['unit']}" if v < 100 else f"{v:,.0f} {m['unit']}"
    s = m["seconds"]
    return f"{s * 1000:.1f} ms" if s < 1 else f"{s:.2f} s"


def ratio(kiri, other):
    """How many times faster Kiri is (above 1) or slower (below 1)."""
    if kiri["value"] is not None:
        return kiri["value"] / other["value"] if other["value"] else float("inf")
    return other["seconds"] / kiri["seconds"] if kiri["seconds"] else float("inf")


def words(r):
    if 1 / LEVEL <= r <= LEVEL:
        return "level"
    if r > 1:
        return f"Kiri {r:.1f}x faster"
    return f"Kiri {1 / r:.1f}x slower"


def geo(values):
    return math.exp(sum(math.log(v) for v in values) / len(values)) if values else float("nan")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    root = Path(sys.argv[1])
    data = {key: load(root / key) for key, _ in RUNS}
    kiri = data["kiri"][0]
    tests = [t for t in NAMES if all(t in data[k][0] for k, _ in RUNS)]
    lines = ["# Kiri vs Docker Desktop: results", ""]
    env = data["kiri"][1]["environment"]
    opts = data["kiri"][1].get("options", {})
    lines.append(f"Host: {env.get('system')} {env.get('release')} {env.get('machine')}, {env.get('cpu_count')} host CPUs. "
                 f"Runs: {opts.get('runs', '?')} latency samples, {opts.get('io_runs', '?')} I/O samples, "
                 f"{opts.get('storage_mb', '?')} MiB storage writes. Medians shown.")
    lines += ["", "| Test | Kiri | Apple Virtualization | Docker VMM | Kiri vs Apple Virtualization | Kiri vs Docker VMM |",
              "|---|---:|---:|---:|---|---|"]
    r_old, r_vmm = [], []
    for t in tests:
        a = data["apple-vf"][0][t]
        v = data["docker-vmm"][0][t]
        k = kiri[t]
        r1, r2 = ratio(k, a), ratio(k, v)
        r_old.append(r1)
        r_vmm.append(r2)
        lines.append(f"| {NAMES[t]} | {show(k)} | {show(a)} | {show(v)} | {words(r1)} | **{words(r2)}** |")
    vmm_vs_old = [ratio(data["docker-vmm"][0][t], data["apple-vf"][0][t]) for t in tests]
    lines += ["", "## Overall (geometric mean of the per-test ratios)", "",
              f"- Kiri vs Docker VMM: **{geo(r_vmm):.1f}x** ({sum(r > LEVEL for r in r_vmm)} of {len(tests)} tests won by Kiri, "
              f"{sum(r < 1 / LEVEL for r in r_vmm)} by Docker VMM, the rest within 10%)",
              f"- Kiri vs Apple Virtualization: **{geo(r_old):.1f}x**",
              f"- Docker VMM vs Apple Virtualization: **{geo(vmm_vs_old):.2f}x**", ""]
    for key, label in RUNS:
        run = data[key][1]
        notes = [f"{s.get('name')}: {s.get('reason')}" for s in (run.get("skipped") or []) if isinstance(s, dict)]
        notes += [f"{name}: failed" for name in run.get("_failed", [])]
        if notes:
            lines.append(f"{label}, not compared: " + "; ".join(notes))
    report = "\n".join(lines) + "\n"
    (root / "report.md").write_text(report)
    print(report)


if __name__ == "__main__":
    main()
