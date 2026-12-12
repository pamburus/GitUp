# Compact history layout audit

Run from this directory. Generation and validation need Git and Python 3.9 or later. Export needs macOS 14 or later, Xcode and the GitUpKit dependencies for this checkout.

```sh
./generate.py /tmp/history.git --seed 347 --commits 3000 --trunks 4 --features 60 --merge-rate .3 --markers 40 --tags 25
./export /tmp/history.git /tmp/layout.json --limit 5
./validate.py /tmp/layout.json > /tmp/report.json
```

The generator creates a new standalone bare repository using fast-import. Every commit has a deterministic author, timestamp, message, and ordered parents. The same seed, parameters and generator version reproduce the refs and Git object IDs. Each trunk and feature gets its own local ref. Additional remote refs and tags can point into history. After branch creation, trunks receive most commits. The merge rate is the probability of trying a merge, so an attempt that picks the current branch produces an ordinary commit. The default clock starts at Unix timestamp 1735689600 and advances one minute per commit. Use `--epoch` to change it.

Export accepts generated archives, bare mirrors and ordinary repositories. It builds the current checkout. To use an existing matching macOS GitUpKit build, set `GITUP_FRAMEWORK_DIR` to the directory containing `GitUpKit.framework`. Set `DEVELOPER_DIR` if your active developer directory points to Command Line Tools. `GITUP_AUDIT_DERIVED_DATA` and `GITUP_AUDIT_MODULE_CACHE` optionally override the build caches. Export freezes the stale-branch clock at the newest commit by default. Pass `--as-of UNIX_SECONDS` to reproduce the app on a specific date.

The default option mask is 247. It enables compact layout (32), grouping (64), tip limits (128), virtual tips (1), stale filtering (2), standalone tag-tip filtering (4), and upstream preservation (16). Use 246 to hide virtual tips, or 245 to show stale branches. Add 8 to hide standalone remote tips. The quota applies independently to each tip category.

## JSON and checks

Version 1 records the input Git DAG, refs, timestamps, option mask, quota, eligible and exempt tips, visibility decisions, logical rows and their display heights. Nodes carry their real/dummy identity, line, column and ordered parent links. Each line records its node sequence and the actual renderer spans, widths, dash flags, color-source commits, and cubic control points from the final layout planner. Node and line IDs are zero-based array indices. Span indices are local to the line, with both endpoints included. Geometry is in grid cells (30 points per cell), while stroke widths are in points. Export writes the output atomically.

The validator checks ancestry closure, ordered Git parents through dummy waits, node and line coverage, commit placement, branch exemptions and quotas, hidden and local labels, row order, bend and alignment clearance, continuous cubics, control-handle geometry and stroke roles. The report includes totals, medians, 95th percentiles and maxima, and the constraints ending at the widest gaps. The `rowSlack` list identifies intervals that could shrink while satisfying every exported bend-height and alignment constraint with the current spans. Replanning may change those spans.

Geometry diagnostics measure crossings between edge pairs, report unrelated dots on a route, check endpoint tangent roles against straight-through drawing lines, and try a single cubic with the same endpoint roles for edges with multiple lateral pieces. An alternative is reported when it clears the dots and introduces no additional crossing partners. Diagnostics use adaptive polyline approximation (0.01 grid cell tolerance). A crossing pair counts once. Tangent classifications and simpler-route candidates are review findings. They do not establish global optimality or prove that every crossing is avoidable.

```sh
./validate.py /tmp/layout.json --inspect 9cd09743
./validate.py /tmp/layout.json --max-gap 4 --max-bends 2
./validate.py /tmp/layout.json --report-only
python3 test_tools.py
```

`--inspect` scopes geometry diagnostics to edges incident to a commit prefix and lists their pieces, neighboring crossings for rejected alternatives and dot obstructions. Structural checks remain graph-wide. By default any routing finding fails the audit. Use `--report-only` to collect geometry findings while enforcing structural rules and budgets. `--structural-only` skips the sampled geometry pass. Exit 0 means the enabled checks passed. Exit 1 means a rule or requested budget failed. Exit 2 means invalid input. Run the same export command on two GitUp revisions against a frozen mirror with identical refs, options and clock to compare reports.
