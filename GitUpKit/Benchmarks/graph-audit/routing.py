"""Independent, sampled geometry diagnostics. Coordinates are in layout grid cells."""
from collections import defaultdict
import math


def flatten(cubic):
    p, a, b, q = cubic
    if p[0] == a[0] == b[0] == q[0]:
        return [(p, q)]
    points = [p]
    # Subdivide until both controls are within 0.01 cells of the chord.
    def visit(p, a, b, q, depth):
        dx, dy = q[0]-p[0], q[1]-p[1]
        tolerance = 0.01 * math.hypot(dx, dy)
        if depth == 14 or max(abs(dx*(v[1]-p[1])-dy*(v[0]-p[0])) for v in (a, b)) <= tolerance:
            points.append(q)
            return
        def mid(u, v):
            return ((u[0]+v[0])/2, (u[1]+v[1])/2)
        left, middle, right = mid(p, a), mid(a, b), mid(b, q)
        l, r = mid(left, middle), mid(middle, right)
        center = mid(l, r)
        visit(p, left, l, center, depth+1)
        visit(center, r, right, q, depth+1)
    visit(p, a, b, q, 0)
    return list(zip(points, points[1:]))


def x_at(segment, y):
    p, q = segment
    return p[0] + (q[0]-p[0])*(y-p[1])/(q[1]-p[1])


def cells(seg):
    p, q = seg
    if q[1] <= p[1]:
        return
    for row in range(math.floor(p[1]), math.ceil(q[1])):
        a = x_at(seg, max(row, p[1]))
        b = x_at(seg, min(row+1, q[1]))
        for col in range(math.floor(min(a, b)-.25), math.floor(max(a, b)+.25)+1):
            yield row, col


def crossing(a, b):
    lo, hi = max(a[0][1], b[0][1]), min(a[1][1], b[1][1])
    if hi <= lo:
        return False
    left, right = x_at(a, lo)-x_at(b, lo), x_at(a, hi)-x_at(b, hi)
    return left*right < -1e-10


def ordered_cubics(a, b):
    # Equal y control points imply the same Bezier parameter at each height.
    # If every horizontal control difference has the same sign, the curves
    # cannot cross. This also removes flattening artifacts at shared endpoints.
    if len(a) != 1 or len(b) != 1:
        return False
    if any(abs(p[1]-q[1]) > 1e-8 for p, q in zip(a[0], b[0])):
        return False
    dx = [p[0]-q[0] for p, q in zip(a[0], b[0])]
    return min(dx) >= 0 or max(dx) <= 0


def audit(d, prefix=None):
    nodes, rows = d["nodes"], d["rows"]
    edges, grid, dots = [], defaultdict(list), defaultdict(list)
    straight = defaultdict(set)
    for n in nodes:
        if not n["dummy"]:
            pos = (n["x"], rows[n["row"]])
            dots[math.floor(pos[1]), math.floor(pos[0])].append((n["sha"], pos))
    for line in d["lines"]:
        path = line["nodes"]
        anchors = [i for i, node_id in enumerate(path) if not nodes[node_id]["dummy"]]
        if path and nodes[path[0]]["dummy"]:
            anchors.insert(0, 0)
        for a, b in zip(anchors, anchors[1:]):
            x = nodes[path[a]]["x"]
            if all(abs(nodes[path[i]]["x"]-x) <= 1e-6 for i in range(a+1, b+1)):
                straight[(path[a], id(line))].add("below")
                straight[(path[b], id(line))].add("above")
        cubics = []
        first = nodes[path[0]]
        for span in line["spans"]:
            cubics.extend(span["cubics"])
            last = nodes[path[span["to"]]]
            if not last["dummy"]:
                segments = [seg for c in cubics for seg in flatten(c)]
                edge = (first["sha"], last["sha"], cubics, segments, first["dummy"])
                idx = len(edges)
                edges.append(edge)
                for j, seg in enumerate(segments):
                    for cell in cells(seg):
                        grid[cell].append((idx, j))
                first, cubics = last, []

    def conflicts(idx, segments, cubics):
        crossed, hit = set(), set()
        source, target = edges[idx][:2]
        for seg in segments:
            seen = set()
            for cell in cells(seg):
                for other, j in grid[cell]:
                    if other == idx or (other, j) in seen or other in crossed:
                        continue
                    seen.add((other, j))
                    if crossing(seg, edges[other][3][j]) and not ordered_cubics(cubics, edges[other][2]):
                        crossed.add(other)
                # Include the upper endpoint of a sampled segment at a row boundary.
                for row in (cell[0], cell[0]+1):
                    for sha, pos in dots.get((row, cell[1]), ()):
                        if sha not in (source, target) and seg[0][1] <= pos[1] <= seg[1][1] and seg[0][1] < seg[1][1]:
                            if abs(x_at(seg, pos[1])-pos[0]) < .24:
                                hit.add(sha)
        return crossed, hit

    through = {nodes[node]["sha"] for (node, _), sides in straight.items() if len(sides) == 2}
    pairs, findings, alternatives = set(), [], []
    for idx, (source, target, cubics, segments, virtual) in enumerate(edges):
        if prefix and not any(s.startswith(prefix) for s in (source, target)):
            continue
        crossed, hit = conflicts(idx, segments, cubics)
        pairs.update(tuple(sorted((idx, j))) for j in crossed)
        details = dict(child=source, parent=target, virtual=virtual)
        if hit:
            findings.append(dict(rule="route-through-unrelated-dot", commits=sorted(hit), **details))
        lateral = sum(abs(c[0][0]-c[-1][0]) > 1e-6 for c in cubics)
        if lateral and not virtual:
            for sha, end, control in [(source, cubics[0][0], cubics[0][1]), (target, cubics[-1][3], cubics[-1][2])]:
                diagonal = abs(end[0]-control[0]) > 1e-6
                if diagonal != (sha in through):
                    findings.append(dict(rule="endpoint-tangent", endpoint=sha,
                                         expected="diagonal" if sha in through else "vertical", **details))
        if lateral < 2:
            continue
        p, q = cubics[0][0], cubics[-1][-1]
        # Compare a single cubic with the same endpoint tangent roles.
        entry = abs(cubics[0][1][0]-p[0]) > 1e-6
        exit_diagonal = abs(cubics[-1][2][0]-q[0]) > 1e-6
        mid_y = (p[1]+q[1])/2
        x = (p[0]+q[0])/2 if entry and exit_diagonal else q[0] if entry else p[0]
        a = [x if entry or exit_diagonal else p[0], mid_y]
        b = [x if entry or exit_diagonal else q[0], mid_y]
        alt_cross, alt_hit = conflicts(idx, flatten([p, a, b, q]), [[p, a, b, q]])
        if prefix:
            alternatives.append(dict(**details, newCrossings=[edges[i][:2] for i in sorted(alt_cross-crossed)],
                                     dots=sorted(alt_hit)))
        if not alt_hit and alt_cross <= crossed:
            findings.append(dict(rule="simpler-route-candidate", lateralPieces=lateral,
                                 crossingsBefore=len(crossed), crossingsAfter=len(alt_cross),
                                 candidate=[p, a, b, q], **details))
    return dict(scope=prefix or "all", crossingEdgePairs=len(pairs), findings=findings, alternatives=alternatives)
