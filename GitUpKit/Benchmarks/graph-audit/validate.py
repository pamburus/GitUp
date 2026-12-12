#!/usr/bin/env python3
"""Validate an exported GitUp compact graph without loading GitUp or Git."""
import argparse
from collections import Counter, defaultdict
from heapq import heappop, heappush
import json
import math
from pathlib import Path
import statistics
import sys

from routing import audit

EPS = 1e-5


def close(a, b):
    return abs(a - b) <= EPS


def same(a, b):
    return all(close(x, y) for x, y in zip(a, b))


def summary(values):
    values = sorted(values)
    if not values:
        return dict(count=0, total=0)
    return dict(count=len(values), total=sum(values), median=statistics.median(values),
                p95=values[math.ceil(.95 * len(values)) - 1], maximum=values[-1])


def protected_tips(dag, eligible, tips):
    children = Counter(c["parents"][0] for c in dag.values() if c["parents"])
    lengths = {}
    for tip in eligible:
        path, sha = [], tip
        while sha and sha not in lengths:
            path.append(sha)
            parents = dag[sha]["parents"]
            sha = parents[0] if parents else None
        size = lengths.get(sha, 0)
        for sha in reversed(path):
            size += 1
            lengths[sha] = size
    owners, counts, activity, protected = {}, Counter(), Counter(), set()
    for tip in sorted(eligible, key=lambda s: (-lengths[s], min(dag[s]["local"] + dag[s]["remote"] or [s]))):
        sha = tip
        while sha not in owners:
            owners[sha] = tip
            counts[tip] += 1
            activity[tip] += len(dag[sha]["tags"])
            parents = dag[sha]["parents"]
            if not parents:
                protected.add(tip)
                break
            sha = parents[0]
            if sha in eligible and children[sha] > 1:
                break
    pending, reached = list(eligible | tips), set()
    while pending:
        sha = pending.pop()
        if sha in reached:
            continue
        reached.add(sha)
        parents = dag[sha]["parents"]
        for parent in parents[1:]:
            activity[owners.get(sha)] += 1
            activity[owners.get(parent)] += 1
        pending.extend(parents)
    mean = max(1, len(owners)//max(1, len(eligible)))
    return protected | {s for s in eligible if counts[s] > mean and
                        (activity[s] >= 2 or counts[s] >= max(8, 2*mean))}


def validate(d, max_gap=None, max_bends=None, inspect=None):
    errors = []
    def check(condition, rule, **detail):
        if not condition:
            errors.append(dict(rule=rule, **detail))

    if d["version"] != 1:
        raise ValueError("unsupported graph version")
    rows, nodes, lines = d["rows"], d["nodes"], d["lines"]
    dag = {c["sha"]: c for c in d["commits"]}
    # Detect cycles and dangling parents before any ancestry traversal.
    from graphlib import TopologicalSorter
    for c in dag.values():
        if not set(c["parents"]) <= dag.keys():
            raise ValueError(f"unknown Git parent of {c['sha']}")
    tuple(TopologicalSorter({s: c["parents"] for s, c in dag.items()}).static_order())
    if inspect and sum(sha.startswith(inspect) for sha in dag) != 1:
        raise ValueError("inspection prefix must identify exactly one commit in this export")
    if not all(math.isfinite(v) for v in rows):
        raise ValueError("non-finite row")
    check(len(dag) == len(d["commits"]), "unique-commit-ids")

    def index(i, seq):
        if type(i) is not int or not 0 <= i < len(seq):
            raise ValueError(f"invalid array index {i!r}")
        return i

    def refs(name):
        shas = d[name]
        if len(set(shas)) != len(shas) or not set(shas) <= dag.keys():
            raise ValueError(f"invalid commit list {name}")
        return set(shas)

    eligible, virtual, permanent = map(refs, ("eligible", "virtual", "protected"))
    hidden, local = refs("hidden"), refs("localLabels")
    flags, limit = d["options"], d["limit"]
    if type(limit) is not int or limit < 0 or flags & 32 == 0:
        raise ValueError("invalid compact graph settings")
    gaps = [b-a for a, b in zip(rows, rows[1:])]
    check(not rows or rows[0] == 0, "row-zero")
    for i, gap in enumerate(gaps):
        check(gap >= 1-EPS, "row-order", row=i+1)
        if max_gap is not None:
            check(gap <= max_gap + EPS, "row-gap-budget", row=i+1, gap=gap)
    real, positions = {}, set()
    for n, node in enumerate(nodes):
        sha, row = node["sha"], index(node["row"], rows)
        if sha not in dag:
            raise ValueError(f"unknown commit at node {n}")
        index(node["line"], lines)
        if not math.isfinite(node["x"]):
            raise ValueError("non-finite column")
        if not node["dummy"]:
            check(sha not in real, "one-real-node", commit=sha)
            check((row, node["x"]) not in positions, "real-commit-overlap", commit=sha, row=row)
            positions.add((row, node["x"]))
            real[sha] = n
        for p in node["parents"]:
            check(nodes[index(p, nodes)]["row"] == row+1, "adjacent-parent-link", node=n, parent=p)
    top = set()
    tips = set()
    for t in d["tips"]:
        node = nodes[index(t, nodes)]
        tips.add(node["sha"])
        if node["row"] == 0:
            top.add(node["sha"])
    reached = set()
    pending = list(tips)
    while pending:
        sha = pending.pop()
        if sha not in reached:
            reached.add(sha)
            pending.extend(dag[sha]["parents"])
    check(reached == real.keys(), "visible-ancestry", missing=sorted(reached-real.keys()), extra=sorted(real.keys()-reached))
    check(not hidden & tips, "hidden-tip-projection", tips=sorted(hidden & tips))
    check(local <= real.keys(), "local-label-visibility")
    if flags & 128:
        check(virtual <= eligible and permanent <= eligible, "promotion-classification")
        expected_permanent = protected_tips(dag, eligible, tips)
        check(permanent == expected_permanent, "long-lived-exemptions",
              missing=sorted(expected_permanent-permanent), extra=sorted(permanent-expected_permanent))
        for category in (eligible-virtual, virtual):
            recent = sorted(category-permanent, key=lambda sha: (dag[sha]["time"], sha), reverse=True)
            overflow = set(recent[limit:])
            stale = {s for s in category-permanent if dag[s]["time"] < d["asOf"]-60*86400}
            excluded = ((overflow | stale) - {d["head"]}) if flags & 2 else set()
            expected = category - excluded - (set() if flags & 2 else overflow)
            check(category & top == expected, "top-promotion", missing=sorted(expected-top), extra=sorted((category & top)-expected))
            check(category & hidden == excluded, "hide-overflow")
            check(category & local == (set() if flags & 2 else overflow), "label-overflow")

    # Derive named first-parent trunks from the visible refs. Their stroke
    # must survive merges and drawing-line changes throughout that ancestry.
    trunk = set()
    seeds = tips | local if flags & 128 else set(real)
    for sha in seeds:
        if not (dag[sha]["local"] or dag[sha]["remote"]):
            continue
        while sha not in trunk:
            trunk.add(sha)
            parents = dag[sha]["parents"]
            if not parents:
                break
            sha = parents[0]
    for sha in trunk & real.keys():
        if dag[sha]["parents"]:
            check(nodes[real[sha]]["trunkContinuation"], "visible-first-parent-stroke", commit=sha)

    # Follow dummy waits once per node, from old rows toward the tips.
    ends = {}
    for n in sorted(range(len(nodes)), key=lambda n: -nodes[n]["row"]):
        node = nodes[n]
        if node["dummy"]:
            check(len(node["parents"]) == 1, "dummy-parent-count", node=n)
            ends[n] = ends.get(node["parents"][0]) if node["parents"] else None
            check(ends[n] == node["sha"], "dummy-destination", node=n)
        else:
            ends[n] = node["sha"]
            check([ends.get(p) for p in node["parents"]] == dag[node["sha"]]["parents"],
                  "git-parent-order", commit=node["sha"])
    links = Counter((n, p) for n, node in enumerate(nodes) for p in node["parents"])
    drawn = Counter()
    bends, travel = [], []
    constraints = defaultdict(list)
    for a, b, distance in d["alignment"]:
        index(a, rows)
        index(b, rows)
        constraints[b].append((a, distance, "aligned arrivals"))
        check(rows[b]-rows[a]+EPS >= distance, "arrival-clearance", startRow=a, endRow=b)
    matched = []
    for li, line in enumerate(lines):
        path = line["nodes"]
        if not path:
            raise ValueError(f"empty line {li}")
        for n in path:
            index(n, nodes)
        drawn.update(zip(path, path[1:]))
        cursor = 0
        first = nodes[path[0]]
        child = first
        before_real = True
        edge_bends, edge_travel, edge_pieces = 0, 0, []
        edge_width = None
        for span in line["spans"]:
            a, b = index(span["from"], path), index(span["to"], path)
            if a != cursor or b <= a:
                raise ValueError(f"discontinuous spans on line {li}")
            cursor = b
            start, end = nodes[path[a]], nodes[path[b]]
            check(not any(not nodes[n]["dummy"] for n in path[a+1:b]), "span-skips-commit", line=li)
            minimum = math.ceil(abs(start["x"]-end["x"])*0.5-.001)
            constraints[end["row"]].append((start["row"], minimum, line["tip"]))
            check(rows[end["row"]]-rows[start["row"]]+EPS >= minimum,
                  "bend-clearance", line=li, row=start["row"])
            if not start["dummy"]:
                child = start
                before_real = False
                first_parent = bool(child["parents"]) and path[a+1] == child["parents"][0]
                expected_dash = a == 0 and not first_parent and first["line"] != li
                expected_width = 8 if not expected_dash and (line["main"] or (first_parent and child["trunkContinuation"])) else 2
            elif before_real:
                expected_dash, expected_width = line["virtual"], 2 if line["virtual"] or not line["main"] else 8
            check(span["width"] == expected_width and span["dashed"] == expected_dash,
                  "stroke-role", line=li, node=path[a], expectedWidth=expected_width)
            edge_width = span["width"]
            last = [start["x"], rows[start["row"]]]
            check(span["colorCommit"] in dag, "stroke-color-source", line=li)
            check(bool(span["cubics"]), "missing-curve", line=li)
            for cubic in span["cubics"]:
                if len(cubic) != 4 or any(len(pt) != 2 or not all(math.isfinite(v) for v in pt) for pt in cubic):
                    raise ValueError(f"invalid cubic on line {li}")
                p, u, v, q = cubic
                check(same(p, last), "curve-continuity", line=li, node=path[a])
                check(q[1] >= p[1]-EPS and p[1]-EPS <= u[1] <= q[1]+EPS and p[1]-EPS <= v[1] <= q[1]+EPS,
                      "forward-curve", line=li)
                mid = (p[1]+q[1])/2
                vertical_start, vertical_end = close(u[0], p[0]), close(v[0], q[0])
                if vertical_start and vertical_end:
                    handles = close(u[1], mid) and close(v[1], mid)
                else:
                    target_x = p[0] if vertical_start else q[0] if vertical_end else (p[0]+q[0])/2
                    handles = same(u, [target_x, mid]) and same(v, [target_x, mid])
                check(handles, "bend-control-handles", line=li, node=path[a])
                dx = q[0]-p[0]
                edge_bends += abs(dx) > EPS
                edge_travel += abs(dx)
                edge_pieces.append([p, q])
                last = q
            check(same(last, [end["x"], rows[end["row"]]]), "curve-endpoint", line=li, node=path[b])
            if not end["dummy"]:
                source, target = child["sha"], end["sha"]
                if not before_real:
                    bends.append(edge_bends)
                    travel.append(edge_travel)
                    if max_bends is not None:
                        check(edge_bends <= max_bends, "bend-budget", child=source, parent=target, bends=edge_bends)
                    if inspect and any(s.startswith(inspect) for s in (source, target)):
                        matched.append(dict(child=source, parent=target, bends=edge_bends, width=edge_width,
                                            travel=edge_travel, pieces=edge_pieces))
                edge_bends, edge_travel, edge_pieces = 0, 0, []
        check(cursor == len(path)-1, "line-coverage", line=li)
    check(drawn == links, "drawn-parent-links")
    # Shrinking one row interval affects exactly those constraints whose
    # endpoints straddle it. A positive minimum slack gives a local witness.
    starts = defaultdict(list)
    for end, bounds in constraints.items():
        for start, minimum, _ in bounds:
            starts[start+1].append((rows[end]-rows[start]-minimum, end))
    active, slack_gaps = [], []
    for row, gap in enumerate(gaps, 1):
        for bound in starts[row]:
            heappush(active, bound)
        while active and active[0][1] < row:
            heappop(active)
        removable = min(gap-1, active[0][0]) if active else gap-1
        if removable > EPS:
            slack_gaps.append(dict(row=row, gap=gap, spareCells=removable))
    widest = []
    for row in sorted(range(1, len(rows)), key=lambda i: -gaps[i-1])[:10]:
        if gaps[row-1] <= 1 + EPS:
            break
        witnesses = sorted(constraints[row], key=lambda c: -(rows[c[0]]+c[1]))[:3]
        widest.append(dict(row=row, gap=gaps[row-1], endingConstraints=[
            dict(fromRow=a, requiredHeight=h, source=source) for a, h, source in witnesses]))
    return dict(valid=not errors, errors=errors, inspectedEdges=matched, widestGaps=widest, rowSlack=slack_gaps, stats=dict(
        visibleCommits=len(real), drawingNodes=len(nodes), rowGaps=summary(gaps),
        lateralPiecesPerEdge=summary(bends), horizontalTravel=summary(travel)))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("graph", type=Path)
    p.add_argument("--max-gap", type=float, help="maximum adjacent row separation in grid cells")
    p.add_argument("--max-bends", type=int, help="maximum lateral cubic pieces per real edge")
    p.add_argument("--inspect", help="include incoming and outgoing edges for a commit prefix")
    p.add_argument("--structural-only", action="store_true", help="skip sampled routing quality checks")
    p.add_argument("--report-only", action="store_true", help="include geometry findings without failing on them")
    a = p.parse_args()
    try:
        with a.graph.open() as f:
            doc = json.load(f, parse_constant=lambda v: (_ for _ in ()).throw(ValueError(v)))
        report = validate(doc, a.max_gap, a.max_bends, a.inspect)
        if report["valid"] and not a.structural_only:
            report["routing"] = audit(doc, a.inspect)
            if not a.report_only and report["routing"]["findings"]:
                report["valid"] = False
    except (ValueError, TypeError, KeyError, IndexError, OSError) as err:
        print(json.dumps(dict(valid=False, error=str(err))))
        return 2
    print(json.dumps(report, indent=2, allow_nan=False))
    return 0 if report["valid"] else 1


if __name__ == "__main__":
    sys.exit(main())
