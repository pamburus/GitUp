# Compact history routing and layout work plan

**Goal:** Make compact histories readable and geometrically correct, starting with `stable-minimal`, then improve pruning and opening performance.

**Execution:** Work in substantial, reviewable batches in this session. Update this document whenever another issue or requirement is added. Check boxes only after verification. Do not commit without the user's request.

**Architecture:** Allocate enough vertical room before final curve planning; choose routes with fewer avoidable intersections and reversals. Preserve commit topology, ordering, and the established endpoint/control-handle rules. Change adaptive staleness only after layout correctness is verified.

**Tech stack:** Swift compact layout and rendering, existing Objective-C model bridge, Swift Testing scratch-repository fixtures, Xcode builds/debugger, Instruments for later profiling.

## Requirements and constraints

- Start with `/tmp/gitup-layout-reproduction/stable-minimal` (298 synthetic commits, 22 local branches), then compare all five preserved scratch repos.
- Retained tests must use pure inputs or scratch repositories. Never make tests depend on `hl`, `termframe`, `homebrew-core`, or another real repository.
- Preserve the other scratch repos and their windows for comparison.
- Do not edit `.pbxproj` files. Preserve local signing changes and unrelated working-tree edits.
- Check compiler diagnostics after every implementation batch; fix only code touched in this branch.
- Preserve vertical endpoint tangents and handle length equal to half the adjacent bend's vertical distance. Preserve the established opposite-side fan rules.
- Keep legacy layout outside the scope of these changes.

## Evidence collected

- Current row relaxation only delays side-path commits into existing spare rows, bounded by fixed external parents. It cannot introduce new room globally.
- Curve planning contracts wider bend spans when blocked, potentially leaving very shallow bends or hard knees.
- In `stable-minimal`, `bcc3e00ff6bac37ea0af4fefe25732d16509b24c` (`parallel-02-000`) is at row 24 and its parent `5caf0fac7d7a0fc41e08745f0b13b595930aab47` (`trunk-000`) is at row 25, both at column 6.5. Wide connections converge on this root.
- The stable virtual marker was measured at (1, 0), with its real commit at (21.5, 17); the final bend used only two rows for 20.5 columns.
- `9a086343ff0ce8ac0306d0a258f17e73bb12bc16` is `merge-01`; its merge connector approaches from the opposite side despite starting on the right.
- No product changes have been made for these issues yet. Scratch-only regressions for direct-parent merge routing, owned-history waits, projected-marker corridor retries, and stable placement are installed and verified. The bend-room test remains a draft outside the project.

## Batch 1: Reproduce and measure correctness failures

Files: `GitUpKit/GraphLayoutTests/GraphLayoutTests.swift`, scratch generator/notes under `/tmp/gitup-layout-reproduction/`.

- [x] Preserve the five synthetic repositories and record the reduced reproduction.
- [x] Inspect the two reported root/child commits and identify the reported merge commit.
- [x] Add a deterministic scratch topology equivalent to the crossing trunks in `stable-minimal`. The bend-room draft failed on 11–14 columns compressed into one row; it remains outside the suite until row allocation is fixed.
- [x] Add a focused regression for the `merge-01` approach reversal, including its mirrored version and dummy waits after joining owned history.
- [ ] Record baseline bend widths/heights, crossing counts, route reversals, graph dimensions, and screenshots. Count proper intersections separately from shared endpoints.

Acceptance: tests expose the reported problems without reading any real repository; measurements can be compared before and after each batch.

## Batch 2: Allocate vertical space for bends

Files: `GitUpKit/Interface/GICompactRowRelaxation.swift`, `GICompactLayout.swift`, `GICompactCurvePlanner.swift`, and the existing model bridge in `GIGraph.m` only if topology reconstruction is necessary.

- [x] Use sparse visual rows with fixed columns. Exact hit testing leaves blank space empty; nearest-layer focus now handles expanded gaps. Parent indices remain adjacent. Planner clearance and rendering use identical local curve pieces.
- [x] Allocate extra blank rows on `feature/parallel-02` between the reported root and child: the interval is 29 cells in the restored build, satisfying the widest connection there.
- [x] Apply global shared row constraints and use 1:1 local bend sections within shared wide gaps; surplus height becomes vertical waits. Runtime inspection of all five scratch fixtures found zero local bends with unequal horizontal/vertical spans.
- [x] Preserve both diagonal endpoint tangents with two local bends and a vertical middle section when extra height is shared. Pure tests cover all four endpoint tangent combinations and both directions.
- [ ] Approach optimal geometry as closely as possible when obstacles prevent the ideal; do not stop at the first blocked candidate or silently fall back to a one-row knee.
- [x] Keep columns fixed during row allocation. Integer visual gaps increase monotonically and are bounded by the maximum bend width. The existing crowded 32-merge retry test and coordinator stability tests pass.
- [x] Verify mirrored routes, fractional columns, shared forks, multi-parent merges, virtual tips, crowded corridors, shared blank gaps, handle lengths, and pixel rendering. All 240 graph layout tests pass, including the prior regressions.

Acceptance: the root interval satisfies the maximum bend requirement; feasible bends approach 1:1 geometry; topology, selection, scrolling, clipping, and parent traversal remain correct.

## Batch 3: Minimize intersections and eliminate unnecessary reversals

Files: `GICompactLaneSearch.swift`, `GICompactLanePreference.swift`, `GICompactLaneReservations.swift`, `GICompactPathAnalysis.swift`, `GICompactLayout.swift`, `GICompactCurvePlanner.swift`.

- [x] Trace why projected `stable` is displaced far from its real history: temporary connector crossing reservations forced it beyond permanent trunks. Ancestor projections now use nearby free lanes and retry with more trunk spacing before crossing another permanent trunk.
- [ ] Prefer routes with fewer proper intersections; distinguish avoidable crossings from those required by the fixed commit/lane ordering.
- [x] Keep the connector to `merge-01` on its original right-hand side when a clear route exists. Owned-source merge connectors now choose their direct second parent as the corridor endpoint. Mirrored tests pass; remote-source routing remains intact.
- [ ] Penalize unnecessary overshoot, backtracking, and approach-side reversal; retain a deterministic tie-break when candidates are equally good.
- [ ] Re-evaluate bend clearance after spacing changes, rather than preserving a poor route simply because it was selected on the compressed graph.
- [ ] Use remaining free space to soften obstructed bends as far as possible without cutting through real dots or creating avoidable intersections.
- [ ] Compare crossing counts and reversals against the baseline and inspect screenshots of all five scratch examples.

Acceptance: the reported merge has no unnecessary side switch, stable no longer makes an unjustified traversal across the graph, and proper intersections do not increase to obtain smoother curves. Document any unavoidable compromises.

## Batch 4: Validate layout correctness and usability

- [x] Run the complete `GraphLayoutTests` scheme for the retained routing batch: 224 tests pass, including prior endpoint, opposite-side fan, short merge-prefix, adjacent-bend, title, and pixel tests. Repeat after subsequent batches.
- [x] Build the Application scheme and inspect diagnostics for touched files: build passed, no touched Swift/test warnings. Repeat after subsequent batches.
- [ ] Inspect `stable-minimal` and every preserved scratch repo in GitUp; verify selection, hit testing, scrolling, graph extent, labels, and no clipped curves or excessive blank regions.
- [ ] Manually compare rendering on `hl` and the previously reported `termframe` examples; keep real repositories out of committed tests.
- [ ] Record final screenshots and quantitative changes. Present a reviewable batch before any requested commit.

Gate: do not proceed to adaptive staleness until correctness, layouts, and routing are verified.

## Batch 5: Adaptive staleness and long-lived branch priority

Files to inspect first: `GIGraph.m` stale filtering (`kStaleBranchInterval` and graph generation), `GICompactBranchRanking.swift`, `GICompactBranchSelection.swift`, `GICompactBranchOwnership.swift`.

- [ ] Measure graph size and complexity from history metadata before pruning, without depending on the already-pruned layout. Evaluate commit count, branch count, and merge/connector density.
- [ ] Process the longest first-parent histories first to identify long-lived lines such as `master`, `main`, `stable`, and `develop`; use topology and longevity rather than names alone.
- [ ] Give protected long-lived lines the highest priority and do not mark them stale, even when their latest commits are old.
- [ ] Shorten the staleness threshold for the remaining lines as graph size and complexity grow. Define a deterministic, bounded policy after measuring representative small and large graphs; record the selected metrics and thresholds here.
- [ ] Avoid doing the same expensive history walks independently for ranking and staleness; reuse computed metadata where appropriate.
- [ ] Add pure policy tests and scratch-history tests: old protected main lines survive, old short topics prune earlier in larger/more complex graphs, recent work survives, renamed main lines remain protected, and thresholds change monotonically with complexity.
- [ ] Verify the existing stale-filter toggle and legacy behavior remain intact; assess layout quality and opening cost before and after pruning.

Acceptance: long-lived lines survive independent of age; non-protected lines have a predictably shorter cutoff on larger/more complex graphs; the policy improves clutter without hiding protected history.

## Batch 6: Algorithm optimization and opening performance

Gate: start algorithm optimization only after the correctness, layout, routing, and adaptive staleness work above behaves as expected.

- [ ] Profile opening `/Users/pamburus/src/homebrew/homebrew-core` using a Release build and Time Profiler. No profile has been recorded yet.
- [ ] Separate history loading, staleness classification, graph generation, row/lane routing, curve planning, and first drawing costs.
- [ ] Measure runtime and memory scaling with commit count, reference count, merge density, and route width using progressively larger synthetic graphs.
- [ ] Prioritize algorithmic bottlenecks: repeated ancestry walks, exhaustive lane scans, all-pairs intersection tests, row-allocation retries, and curve-planning reindexing. Select changes from profile evidence rather than assumptions.
- [ ] Optimize measured bottlenecks without weakening correctness checks or changing verified layout, routing, or protected-branch behavior.
- [ ] Compare deterministic layout signatures, bend geometry, crossing counts, and branch visibility before and after each algorithm change; detect unstable output or hidden quadratic growth.
- [ ] Compare repeatable before/after measurements and inspect diagnostics/tests after each optimization batch.

## Progress and new issues

2026-12-10: Plan created at the user's request. Added global bend spacing, intersection minimization, stable placement, same-side merge approaches, adaptive staleness after correctness, and the deferred opening profile. Added the explicit final-stage algorithm optimization requirement: begin only once all functional behavior works as expected. Production implementation has not started; the preliminary test draft remains outside the project until its reproduction is verified. Extend this section and the relevant batch whenever another issue is raised.

### 2026-12-10 — First routing batch (uncommitted)

Retained production changes: `GICompactLanePreference.swift`, `GICompactPathAnalysis.swift`, and `GICompactLaneSearch.swift`. No curve/control-handle implementation changes remain.

- Direct-parent corridor selection corrects the reported wrong-side merge approach. Once a line reaches owned history, its older dummy waits follow that history rather than the connector lane.
- Projected ancestor markers no longer reject every temporary crossing at the cost of crossing permanent trunks. A crowded corridor requests more trunk spacing rather than moving the marker beyond the neighboring trunk.
- Scratch stable regression: unrelated permanent histories crossed by its projection fell from 8 to 0.
- Actual `stable-minimal`: stable marker moved from column 1 to 12; real stable is now column 17.5 (was 21.5). Merge-01 coordinates are source 3, waiting lane 10, direct parent 23.5, preserving approach side. Graph remains 29.5 columns by 25 rows.
- Screenshot: `/tmp/gitup-layout-reproduction/stable-minimal-routing.png`.
- Verification: all 224 GraphLayoutTests passed, Application launched successfully, no warnings in touched Swift/test files. Read-only independent review found no concrete Important/Critical issue in the retained routing changes.

Row allocation is **not fixed**. Sparse visual-row expansion was rejected because it breaks nearest-row focus and can reverse narrow diagonal control handles inside a large shared gap. Actual waiting-row regeneration plus repeated lane/curve replanning grew without converging in the 32-merge stress fixture. Freezing column choices removed lane widening but did not make contraction-driven row demands converge. These experiments were removed from the working tree and preserved in `/tmp/gitup-layout-reproduction/row-insertion-experiment.patch`; the draft regression is `/tmp/gitup-layout-reproduction/bend-room-regression-draft.swift`.

**Next architectural decision:** reserve bend room from stable topological constraints before collision-driven span contraction, with a finite feasible row-allocation pass; do not drive unlimited rebuilding from already-contracted spans. Preserve explicit intermediate waiting points so narrow bends can use their own local 1:1 subspans. The hard-knee and global blank-row requirements remain unchanged and unchecked. Adaptive staleness and algorithm optimization remain deferred behind correctness.

### 2026-12-10 — Restore the intermediate spaced layout (supersedes removal above)

The user confirmed that the intermediate layout with extra blank rows looked almost ideal and that smooth bends require retaining those rows. Removing the entire spacing feature to avoid a failing reconstruction experiment was the wrong tradeoff. **Preserve the expanded smooth layout as the baseline; resolve defects without collapsing it back to one-row bends.**

Restored fixed-column visual row allocation in `GICompactLayout` / `GICompactBendSpacing`. The rejected topology-reconstruction loop remains outside the project. Corrected the issues that had motivated removal:

- `GIGraphView` now returns the nearest layer for viewport focus inside a blank gap, while exact hit testing still returns no layer in blank space. Midpoint and off-midpoint scratch tests pass.
- `GICompactCurve.route` represents tall routes as 1:1 local cubic bend(s) joined by vertical waits. Each handle remains half its own local bend's vertical span, and both diagonal endpoint tangents are preserved when required. Narrow routes no longer reverse within a large shared gap.
- The planner samples those same compound segments for clearance; the renderer draws them. Regression coverage includes mirrored monotonicity, handle lengths, pixel output, and symmetric intersection checks around vertical waits and bend joins.
- Two migration snapshots were updated for the intentional extra row and resulting local span split. No tangent rule was weakened.

Verification: all **240** GraphLayoutTests pass; Application builds and runs; no warnings in touched Swift or new focus code. The existing untouched legacy C++ compatibility warnings in `GIGraphView.m` remain. Read-only review found no concrete Important/Critical issue in restored spacing or compound geometry.

All five scratch windows are open. Runtime local bend inspection found zero unequal horizontal/vertical bend spans in each fixture:

| Fixture | Columns | Visual rows (height) |
| --- | ---: | ---: |
| stable-projections | 34 | 79 |
| stable-wide-fan | 32 | 58 |
| stable-routing-mess | 80 | 235 |
| stable-crossing-repro | 80 | 231 |
| stable-minimal | 29.5 | 97 |

The reported `parallel-02-000` is at row 68 and `trunk-000` at row 97, leaving 29 cells of bend room. Latest screenshots are `/tmp/gitup-layout-reproduction/<fixture>-spaced.png`. The pre-restoration app is preserved at `/tmp/gitup-layout-reproduction/GitUp-before-restoring-spacing.app` for comparison. The validated routing and spacing batch is ready to commit; scratch artifacts remain local.

Remaining: broader intersection minimization and routing review, manual validation on the real examples, then adaptive staleness and finally measured algorithm optimization as specified above.

### 2026-12-10 — Keep one-sided bends in their own lane (uncommitted)

New user reports added to routing scope:

- `stable-wide-fan`: `cee3219e093adf0507f96164d1a389d4cac4ede7` (`parallel-23-000`).
- `stable-routing-mess`: `571c99366bc5a00f532f390c68669d7f4630d54f` (also `parallel-23-000`).

Both were caused by the vertical-track join rule applying only to exactly 45-degree spans. Added blank rows made these spans taller, enabling diagonal tangents at the real point and selecting a compound route with an unnecessary intermediate lane. The rule now covers spans with enough vertical bend room, while opposite-side fans retain their diagonal tangents. Existing intentionally shallow-curve behavior stays covered by prior tests.

- [x] Reproduce a sharp tangent and midpoint-lane detour in a scratch fixture; four tall mirrored cases fail before the fix, while exact 45-degree cases pass.
- [x] Keep the route vertical in its original lane until a single local parent bend; retain blank rows and half-height handles.
- [x] Add mirrored opposite-side fan coverage and update pixel coverage to assert the own lane is drawn and the unnecessary midpoint lane is empty.
- [x] Verify both actual synthetic examples in the debugger: column 8 stays fixed from rows 27→51 (wide-fan) and 156→228 (routing-mess), followed by one 7×7 bend to the parent at column 1. No intermediate column 4.5 remains.
- [x] Run all 248 graph layout tests and build/run Application; no warnings in touched Swift/test files. `git diff --check` passes.

Screenshots: `/tmp/gitup-layout-reproduction/stable-wide-fan-own-lane.png` and `/tmp/gitup-layout-reproduction/stable-routing-mess-own-lane.png`. Changes remain uncommitted for review.
