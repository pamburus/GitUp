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

### 2026-12-10 — Proportional angled tangents (uncommitted)

The own-lane fix above was committed as `5f57528`. New report: the line to `74f804f3dcf2f9ebfc5525ebc728f736cfbad889` (`trunk-003`) in `stable-wide-fan` appears to intersect neighboring lines. The user requested replacing fixed 45-degree tangents everywhere, then clarified that the angle should follow the enclosing rectangle's diagonal.

- [x] Replace the fixed direction in the shared `GICompactCurve` initializer with the normalized vector between the local bend endpoints. Rendering and clearance use this same constructor, including compound-route pieces. Preserve half-local-height handle lengths, required vertical tangents, extra rows, and local waiting segments.
- [x] Add pure mirrored rectangle tests across narrow and wide aspect ratios and all four tangent combinations; the new tests fail against the old implementation, including control points escaping narrow rectangles. Update pixel expectations and position the clearance-test obstacle on the new curve.
- [x] Search compact rendering/planning for other fixed tangent implementations. No other constructor exists. Remaining 45-degree title rotations are unrelated. Leave the conservative merge-prefix aspect-ratio eligibility heuristic unchanged: it selects routes rather than constructing tangents.
- [x] Run all 254 graph layout tests; Application builds/runs with no curve compiler warnings. Independent read-only review found no Important/Critical issue.
- [ ] Resolve the reported example's rectangle interpretation: debugger inspection shows its current incoming local bend is `(25,13)` → `(32,20)`, already 7×7, so the diagonal rule leaves its 45-degree arrival unchanged. Sampling against all neighboring routes over this span found no proper crossing in the current build. Do not claim that the specific reported crossing is fixed. The full connection includes a preceding vertical wait, which would produce a different aspect ratio if included in the tangent calculation; clarification requested.

Before image: `/tmp/gitup-layout-reproduction/stable-wide-fan-before-proportional.png`. Current sampled geometry: `/tmp/gitup-layout-reproduction/fan-proportional-curves.json`. Keep real repositories out of retained tests.

### 2026-12-10 — Final resolved rectangles (supersedes the pending interpretation above)

The user identified the intended connection as `81237f01cc0bb634cdf83b4acf265395b78d7a83` → `60d17a07d99bb732c6d3a54fd2462f967da4a2ee`, rather than the dashed archive connection inspected earlier. Its final endpoints are `(32,22)` and `(1,58)`: **31×36**. A same-lane dummy wait at row 27 previously hid the first five rows from the tangent calculation. The user requires calculating angles after all waiting sections and layout are resolved.

- [x] Resolve each bend's enclosing connection through same-lane dummy waits, stopping at neighboring real commits or the next bend. Calculate its diagonal using current layout coordinates when geometry is requested; do not cache angles before spacing finishes.
- [x] Preserve that direction when splitting a tall route into local drawing pieces. Artificial square pieces no longer reset angled handles to 45 degrees. Keep vertical joins, own-lane waits, blank rows, and half-local-height handle lengths.
- [x] Add mirrored scratch regressions for a 31×36 connection with dummy waits; verify a later height change to 44 is reflected immediately. Update all tall-route endpoint direction checks to the resolved rectangle ratio.
- [x] Run all **256** tests and build/run Application; no warnings in changed curve/planner/test files. Independent read-only review found no Important/Critical issue. `git diff --check` passes.
- [x] Verify actual connection in the debugger: arrival `dx/dy = -31/36`, angle **40.732107° from vertical**, replacing 45°. All five preserved scratch windows are reopened.

Screenshot: `/tmp/gitup-layout-reproduction/stable-wide-fan-final-rectangle.png`. This geometry batch remains uncommitted for review.

### 2026-12-10 — Adjacent bend endpoints, not commit dots (supersedes full-connection logic above)

User clarification: the rectangle is defined by the initial and final points of the resolved bend; either point can be a routing point. Commit dots do not define the rectangle unless they actually bound that bend. Extending to commits through straight waits was incorrect.

Removed the planner's commit-seeking endpoint extension and the inherited tangent direction across compound drawing pieces. Each final local cubic now normalizes its own endpoint delta for angled tangents. Vertical tangent types remain fixed, and handle lengths remain half the local vertical span. Both clearance and drawing use this same geometry.

Replaced the incorrect commit-to-commit regression with mirrored scratch coverage for a 31×25 bend starting at a dummy routing point: its angled handle ratio must be 31/25 (greater than 45 degrees from vertical), rather than the commit-to-commit 31/26. After increasing spacing, the test verifies the actual local bend endpoints exclude the resolved straight wait. All 256 tests pass, Application builds/runs, and changed curve/planner/test files have no compiler warnings. This supersedes the prior 31×36 tangent result and its interpretation; the prior debug rectangle included a straight section and was not the appropriate bend rectangle.

### 2026-12-10 — Shared control point and configurable vertical handle fraction

The user corrected the requested geometry: the angled tangent must follow the line to the vertical handle's tip, not the whole rectangle diagonal. Both control tips must coincide for a mixed vertical/angled bend. This supersedes the prior diagonal-direction implementations and their angle expectations.

- [x] Define `GICompactCurve.defaultVerticalHandleFraction = 0.5` once. Explicit initializer/route overloads accept fractions in `(0,1)` for experiments/tests and propagate the value into every compound piece.
- [x] For a mixed bend, place the vertical control tip at `fraction * localHeight`; place the other control tip at exactly that same point. Its direction and length are derived from this shared tip after local routing points are resolved. No independent normalization/half-height length remains for angled handles.
- [x] Preserve distinct vertical handles when both ends require vertical tangents. When both ends are angled, share a point on their endpoint segment (the midpoint by default). Preserve local waiting pieces, vertical joins and extra rows.
- [x] Add mirrored shared-tip tests for fractions 1/4, 1/2 and 3/4, shallow/tall bends, nested lane ordering and fraction propagation through compound routes. Update prior geometry/pixel expectations. The blocked-corridor test now checks actual clearance from the real dot rather than assuming a nearby pixel must become empty.
- [x] Verify the reported synthetic roots in the debugger, export final cubic pieces, inspect screenshots and independently sample route order. At 1/32-cell row steps with 48-step cubic inversion: **0 proper crossings among 17 root routes in stable-minimal**, **0 among 25 root routes in stable-wide-fan**, excluding their common endpoint. Reconstructing the previous fixed-45 handles on these same paths produces 120 and 276 crossing pairs respectively. These are local experimental measurements, not retained tests against filesystem repositories.
- [x] Run all **262** GraphLayoutTests; build/run Application; no warnings in changed curve/test files. `git diff --check` passes. Independent read-only review found no Important/Critical issue.

Screenshots and exported geometry: `/tmp/gitup-layout-reproduction/stable-minimal-shared-controls.png`, `stable-wide-fan-shared-controls.png`, and matching `*-shared-controls.json`. Experiment script: `check-shared-root-crossings.py` in the same local artifact directory. Scratch repositories remain preserved; production changes remain uncommitted for review. Remaining broader routing and subsequent staleness/performance stages are unchanged.

### 2026-12-10 — Coordinate neighboring bend endpoints (uncommitted)

New user report: in `stable-crossing-repro`, connections to `8d01ba74851b3824877c6df2f1f3d61ad09c6ec6` (`short-00-011`), `3a2b08eafdc99c6075ecce358762905719406aaf` (`short-03-011`), and `a13a54de112829b28c11f40a73ca5ea158d0b220` (`short-06-011`) should form parallel neighboring routes with fewer intersections. Adjust bend starts/ends, preserving the shared-control-point geometry committed as `80ec3b0`.

- [x] Reproduce the endpoint crowding in the debugger and save `/tmp/gitup-layout-reproduction/crossing-bend-alignment-before.png`.
- [x] Group same-direction, overlapping arrivals with consistent source/destination lane order and a shared arrival row. Stagger both ends of their local vertical-to-vertical bends along a common corridor. Real anchors and lane assignments remain fixed; added leading/trailing vertical pieces connect the moved bend points.
- [x] Add blank-row constraints for enough room to coordinate the whole group, rather than only each bend's individual width. Keep full 1:1 local bends and the configured control-handle rule. Same-direction groups that cannot yet fit request space through the existing finite, fixed-column row-allocation pass.
- [x] Validate proposals together against real dots and existing routes. Reject a proposal that introduces a new dot hit or curve intersection; only validated groups contribute alignment constraints. As with earlier monotone best-effort spacing, rows added on an earlier pass may remain if a later pass rejects an alignment; minimal-height optimization is deferred.
- [x] Cache alignment with every member's anchor coordinates. A later coordinate change invalidates the whole group's cached geometry, preventing stale/disconnected curves.
- [x] Add mirrored pure tests for coordinated bend starts/ends and lane order, plus mirrored scratch-history integration tests for anchor preservation, segment continuity, alignment activation, and coordinate-change invalidation. No real repositories are accessed by retained tests.
- [x] Verify actual examples: the three local bends become `(53,174)`→`(73,194)`, `(55,173)`→`(74,192)`, and `(57,172)`→`(75,190)`; each has the same corridor offset, with staggered departure/arrival rows. Multiple coordinated groups increase overall scratch graph height from 231 to 287 rows; width remains 80 columns.
- [x] Independently sample exported runtime curves: among affected pairs on the same final spaced graph, unaligned geometry has 16 proper crossing pairs and aligned geometry has 10; **six removed, zero new pairs**. This compares endpoint alignment with individual arrivals using identical final anchors/spacing, not two separately routed graph versions. Common endpoint touches are not counted as proper crossings.
- [x] Run all **266** tests; Application builds/runs; no warnings in touched Swift/test files; `git diff --check` passes. Independent read-only review found no remaining Important/Critical issue.

Final geometry export: `/tmp/gitup-layout-reproduction/crossing-alignment-curves.json`; local comparison script `check-aligned-crossings.py`; after image `crossing-bend-alignment-after.png`. Preserve all scratch repositories/windows. Remaining proper intersections and broader routing optimization remain on Batch 3; adaptive staleness and algorithm optimization are still deferred.


### 2026-12-10 — Half-height bend preview (uncommitted)

The neighboring-bend alignment was committed as `e610eac`. The user requested a denser preview: optimal local bend height should be half its horizontal width. Vertical handles must remain half the actual local height, so at the preferred ratio their length is one quarter of the horizontal width. Shared control tips and fixed vertical tangent types are preserved.

- [x] Centralize the preferred height/width ratio at `GICompactCurve.optimalBendHeightRatio = 0.5`. Apply it to final local curves, coordinated bend corridors, row padding, local relaxation, waiting-span borrowing, and one-sided tangent classification.
- [x] Keep the vertical handle formula based on actual local height times the configurable handle fraction (default 0.5). Add mirrored assertions for half-height bends and quarter-width vertical handles across all tangent combinations.
- [x] Preserve lane-noise tolerance when coalescing waits: negligible horizontal jitter must not count as a reversal. Round row requirements with the existing geometry tolerance. Update geometry and pixel expectations for the new spacing; retain scratch-only/pure tests.
- [x] Inspect all five preserved scratch graphs in the running app. Heights before → after: stable-minimal 115 → 54; stable-routing-mess 290 → 130; stable-crossing-repro 287 → 146; stable-wide-fan 57 → 42; stable-projections 79 → 79. Widths remain unchanged. Captured minimal and crossing views retain smooth local bends; remaining intersections are still a routing concern.
- [x] Measure Downloads/hl: 0e106bc9 is at (19,4), 7dc6196e at (17,5), versus the prior (19,8)/(17,10). Their separation changes from two columns/two rows to two columns/one row (30 points). No retained test accesses this real repository.
- [x] Run all 268 GraphLayoutTests and build/run Application; check touched-file compiler diagnostics. Preserve all scratch repositories/windows and leave the preview uncommitted.

Images: `/tmp/gitup-layout-reproduction/stable-minimal-half-height.png` and `stable-crossing-repro-half-height.png`. An earlier allocator-only experiment did not reduce the measured example heights; its production diff was archived outside the workspace as `interval-spacing-experiment.patch` and is not part of this preview. Adaptive staleness and algorithm optimization remain deferred until routing/layout correctness is settled.


### 2026-12-10 — Shorten angled handles (uncommitted preview)

The user requested half the angled control-handle length. This supersedes coincident control tips: preserve each angled ray toward the vertical handle tip, but place the angled control point halfway along that ray. Vertical handle length remains half the actual local bend height. `GICompactCurve.diagonalHandleScale = 0.5` applies consistently to angled ends, including compound local bends; drawing and clearance still share the geometry.

- [x] Update mirrored pure tests for both mixed tangent orientations, multiple vertical fractions and shallow/tall bends; preserve vertical handles, direction, local waiting joins and nested lane order. Update independent renderer pixel expectations and both-angled handle expectations.
- [x] Verify failures before implementation, then all 268 tests pass after implementation. Closely converging curves exposed 18-step inversion noise near a common endpoint; independent 60-step sampling confirmed positive separation. Raise shared curve inversion to 24 steps rather than accepting a false crossing.
- [x] Build and launch Application with the shortened handles for visual review; check touched-file diagnostics and whitespace. Leave all preview changes uncommitted and preserve scratch repositories.

For a preferred bend two columns wide and one row high, the vertical handle is 0.5 cells and the angled handle is sqrt(17)/4 ≈ 1.031 cells (half its previous length).


### 2026-12-10 — Both handles approach a common target (uncommitted)

The user replaced the angled-only length experiments with a common-target rule. For mixed vertical/angled bends, locate the target halfway along the vertical side of the final local bend, then put each control tip halfway from its own endpoint to that target. The rays meet at the target; the control tips do not coincide. The vertical handle now measures one quarter of actual local bend height (one eighth of width at the preferred half-height spacing). Both-vertical bends retain their separate vertical controls; both-angled bends retain their common segment target with both handles scaled halfway. The superseded 3/4 angled-only preview is not retained.

- [x] Centralize the common-target handle scale at 0.5; preserve configurable target-height fraction, final local bend endpoints, waits and tangent types.
- [x] Update mirrored pure tests for both orientations and multiple target fractions, compound propagation, nested order, vertical lengths, and independent rendering expectations. Observe failures before the geometry change, then pass all 268 tests.
- [x] Check touched Swift/test diagnostics (no warnings), build Application and launch the new preview. Preserve scratch repositories and leave changes uncommitted.


### 2026-12-10 — Restore full common-target handles (uncommitted)

The user rejected the shortened preview. Restore both handles to full distance toward the common target (`commonTargetHandleScale = 1.0`), so mixed bends have coincident control tips again. The target remains halfway along the vertical side; the vertical handle is half the actual local bend height. Keep preferred half-height bend spacing. Update geometry and rendering expectations: all 268 tests pass, touched-file diagnostics contain no warnings, Application builds and launches. This supersedes both shortened-handle experiments; changes remain uncommitted.


### 2026-12-11 — Nested closed paths reserve inner lanes first (uncommitted)

User report in this GitUp repository: the path containing 1d9115ce crosses the path containing 6ae99632 and the second-parent route from 016f5967. Debugger inspection showed the enclosing path at x=2.5, both nested paths at x=1.5, and their shared trunk at x=3.5. These crossings follow from lane order, not control handles.

- [x] Order closed feature paths by increasing layer span before reserving lanes, preserving original order on equal spans and the existing feature/integration placement categories. Short nested paths can reserve inner lanes before enclosing paths choose an outer lane or the opposite side.
- [x] Add a scratch-history placement-order regression (fails before the fix) and mirrored scratch geometry tests checking every pair of resolved curves on enclosing/nested paths for intersections. Update the one affected coordinator column snapshot. Retained tests do not access real repositories.
- [x] Verify the actual report: enclosing 1d9115ce moves to x=1.5; 6ae99632 and the second-parent branch move to x=2.5, inside the x=3.5 trunk. Independently sample exported runtime cubic pieces at 1/32-row intervals using 48-step inversion: zero proper crossings for each pair of the three reported routes. Common endpoint touches are excluded. The screenshot confirms the nested arrangement; unrelated crossings elsewhere are not claimed fixed.
- [x] All 271 tests pass; Application builds and runs; no warnings in touched grouping/test files; whitespace checks pass. Preserve all scratch repositories and keep the change uncommitted for review.

Local artifacts: `/tmp/gitup-layout-reproduction/gitup-nested-lanes-after.json` and `gitup-nested-lanes-after.png`. Continue broader routing correctness before adaptive staleness or algorithm optimization.
