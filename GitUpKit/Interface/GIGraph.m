//  Copyright (C) 2015-2019 Pierre-Olivier Latour <info@pol-online.net>
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.

#import "GIPrivate.h"

#if __GI_HAS_APPKIT__
#define __COLORIZE_BRANCHES__ 0
#endif

#define COMMIT_SKIPPED(c) skipped[c.autoIncrementID]
#define MAP_COMMIT_TO_NODE(c) _mapping[c.autoIncrementID]

@implementation GIGraph {
  GINode* __unsafe_unretained* _mapping;
  NSMutableArray* _branches;
  NSMutableArray* _layers;
  NSMutableArray* _lines;
  NSMutableArray* _nodes;
  NSMutableArray* _nodesWithReferences;
  NSArray* _branchOrder;
}

- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options {
  return [self initWithHistory:history options:options tipCommits:nil];
}

- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options tipCommits:(NSArray<GCHistoryCommit*>*)tipCommits {
  return [self initWithHistory:history options:options tipCommits:tipCommits branchOrder:nil];
}

- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options tipCommits:(NSArray<GCHistoryCommit*>*)tipCommits branchOrder:(NSArray<NSArray<NSString*>*>*)branchOrder {
  if ((self = [super init])) {
    _history = history;
    _options = options;
    _tipCommits = [tipCommits copy];
    _branchOrder = [branchOrder copy];

    _branches = [NSMutableArray array];
    _layers = [NSMutableArray array];
    _lines = [NSMutableArray array];
    _nodes = [NSMutableArray array];
    _nodesWithReferences = [NSMutableArray array];
    _mapping = (GINode * __unsafe_unretained*)calloc(_history.nextAutoIncrementID, sizeof(GINode*));

    [self _generateGraph];
#if DEBUG
    [self _validateTopology];
#endif

    [self _computeNodePositions];
#if __GI_HAS_APPKIT__
    [self _computeNodeAndLineColors];
#endif
#if DEBUG
    [self _validateStyle];
#endif
  }
  return self;
}

- (void)dealloc {
  free(_mapping);

  _history = nil;
}

- (BOOL)isEmpty {
  return self.layers.count == 0;
}

// Finds the tips among HEAD and the tip commits and skips all the commits that are not reachable from them
- (BOOL*)_restrictToTipCommits:(GCOrderedSet*)tips {
  BOOL* skipped = malloc(_history.nextAutoIncrementID * sizeof(BOOL));
  memset(skipped, YES, _history.nextAutoIncrementID * sizeof(BOOL));
  GCHistoryCommit* headCommit = _history.HEADCommit;
  NSArray* candidates = headCommit ? [@[ headCommit ] arrayByAddingObjectsFromArray:_tipCommits] : _tipCommits;

  // Walk ancestors
  GC_POINTER_LIST_ALLOCATE(stack, 32);
  for (GCHistoryCommit* commit in candidates) {
    if (COMMIT_SKIPPED(commit)) {
      COMMIT_SKIPPED(commit) = NO;
      GC_POINTER_LIST_APPEND(stack, (__bridge void*)(commit));
    }
  }
  while (GC_POINTER_LIST_COUNT(stack)) {
    GCHistoryCommit* commit = (__bridge GCHistoryCommit*)GC_POINTER_LIST_POP(stack);
    for (GCHistoryCommit* parent in commit.parents) {
      if (COMMIT_SKIPPED(parent)) {
        COMMIT_SKIPPED(parent) = NO;
        GC_POINTER_LIST_APPEND(stack, (__bridge void*)(parent));
      }
    }
  }
  GC_POINTER_LIST_FREE(stack);

  // A commit is a tip if all its children are skipped or if showing virtual tips (except for a detached HEAD)
  for (GCHistoryCommit* commit in candidates) {
    BOOL tip = (_options & kGIGraphOption_ShowVirtualTips) && ((commit != headCommit) || !_history.HEADDetached || [_tipCommits containsObject:commit]);
    if (!tip) {
      tip = YES;
      for (GCHistoryCommit* child in commit.children) {
        if (!COMMIT_SKIPPED(child)) {
          tip = NO;
          break;
        }
      }
    }
    if (tip) {
      [tips addObject:commit];
    }
  }
  return skipped;
}

// Returns YES if "commit" has a node, or would get one in "layer" because all its (non-skipped) children have nodes in previous layers
static BOOL _IsPlacedOrReady(GCHistoryCommit* commit, GILayer* layer, GINode* __unsafe_unretained* _mapping, BOOL* skipped) {
  if (MAP_COMMIT_TO_NODE(commit)) {
    return YES;
  }
  for (GCHistoryCommit* child in commit.children) {
    if (skipped && COMMIT_SKIPPED(child)) {
      continue;
    }
    GINode* node = MAP_COMMIT_TO_NODE(child);
    if (!node || (node.layer == layer)) {
      return NO;
    }
  }
  return YES;
}

#define kHoldBackMaxDistance 3

// Returns YES if the line waiting for "commit" in the previous layer, as the commit of a dummy node or as a parent, is at most kHoldBackMaxDistance nodes
// away from the node at "index": holding back a merge only helps if the merged branch runs right next to it, otherwise its merge lines would get long
static BOOL _IsWaitingNear(GCHistoryCommit* commit, GILayer* previousLayer, NSUInteger index) {
  NSArray* previousNodes = previousLayer.nodes;
  NSUInteger count = previousNodes.count;
  for (NSUInteger i = (index > kHoldBackMaxDistance ? index - kHoldBackMaxDistance : 0), end = MIN(index + kHoldBackMaxDistance + 1, count); i < end; ++i) {
    GINode* node = previousNodes[i];
    if (node.dummy ? (node.commit == commit) : [node.commit.parents containsObject:commit]) {
      return YES;
    }
  }
  return NO;
}

// Returns YES if placing the merge commit "commit" in "layer" would leave one of its merged parents waiting for another of its children,
// for instance when repeatedly merging a branch whose own history is still being laid out further up: each merge line would then run
// in parallel to that branch until it catches up, building a staircase. Holding the merge back keeps it right above the merged commit.
// Merged parents which are merges themselves are checked one level deeper, so that a merge of such a merge is held back too.
static BOOL _ShouldHoldBackMerge(GCHistoryCommit* commit, GILayer* layer, GILayer* previousLayer, NSUInteger index, GINode* __unsafe_unretained* _mapping, BOOL* skipped, BOOL nested) {
  NSArray* parents = commit.parents;
  for (NSUInteger i = 1, count = parents.count; i < count; ++i) {
    GCHistoryCommit* parent = parents[i];
    for (GCHistoryCommit* child in parent.children) {
      if ((child != commit) && !(skipped && COMMIT_SKIPPED(child)) && !_IsPlacedOrReady(child, layer, _mapping, skipped) && _IsWaitingNear(child, previousLayer, index)) {
        return YES;
      }
    }
    if (nested && _ShouldHoldBackMerge(parent, layer, previousLayer, index, _mapping, skipped, NO)) {
      return YES;
    }
  }
  return NO;
}

// Returns YES if the ready commit "commit" is a merge to hold back in "layer" (see _ShouldHoldBackMerge()). This is only possible if another commit
// can be placed in this layer, otherwise the graph would not progress: as merges are comparatively rare, this is checked lazily once per layer
// and cached in "canHoldBack" (-1 when unknown). A merge is decided once per layer, when the first node of the previous layer reaches it, and then
// stays held back for the other nodes reaching it (see "heldBackMerges"), so a merge candidate is only evaluated at its first index here.
static BOOL _IsMergeHeldBack(GCHistoryCommit* commit, NSUInteger index, GILayer* layer, GILayer* previousLayer, GINode* __unsafe_unretained* _mapping, BOOL* skipped, NSSet* heldBackMerges, int* canHoldBack) {
  if ((commit.parents.count < 2) || !_ShouldHoldBackMerge(commit, layer, previousLayer, index, _mapping, skipped, YES)) {
    return NO;
  }
  if (*canHoldBack < 0) {
    *canHoldBack = 0;
    NSUInteger candidateIndex = 0;
    NSMutableSet* rejectedMerges = nil;
    for (GINode* previousNode in previousLayer.nodes) {
      for (GCHistoryCommit* candidate in (previousNode.dummy ? @[ previousNode.commit ] : previousNode.commit.parents)) {
        if (!_IsPlacedOrReady(candidate, layer, _mapping, skipped)) {
          continue;
        }
        if ((candidate.parents.count >= 2) && !MAP_COMMIT_TO_NODE(candidate)) {
          if ([heldBackMerges containsObject:candidate] || [rejectedMerges containsObject:candidate]) {
            continue;
          }
          if (_ShouldHoldBackMerge(candidate, layer, previousLayer, candidateIndex, _mapping, skipped, YES)) {
            if (!rejectedMerges) {
              rejectedMerges = [[NSMutableSet alloc] init];
            }
            [rejectedMerges addObject:candidate];
            continue;
          }
        }
        *canHoldBack = 1;
        return YES;
      }
      ++candidateIndex;
    }
  }
  return *canHoldBack;
}

// Returns YES if all the children of "commit" are placed in previous layers, except for the deferred ones (see -_generateGraph)
static BOOL _IsWaitingOnlyForDeferred(GCHistoryCommit* commit, GILayer* layer, GINode* __unsafe_unretained* _mapping, BOOL* deferred) {
  for (GCHistoryCommit* child in commit.children) {
    if (deferred[child.autoIncrementID]) {
      continue;
    }
    GINode* node = MAP_COMMIT_TO_NODE(child);
    if (!node || (node.layer == layer)) {
      return NO;
    }
  }
  return YES;
}

#define kDeferredLeavesMaxCount 64

// Returns the number of layers the deferred branches originating from "commit" take once started: the longest path from one of its deferred children to
// a leaf, plus one layer for each additional leaf as their tips start one per layer. "heights" and "leaves" cache the longest path from each deferred
// commit to a leaf and the number of leaves it leads to (counted once per path, which can only overestimate).
static NSUInteger _DeferredBranchesHeight(GCHistoryCommit* commit, BOOL* deferred, NSUInteger* heights, NSUInteger* leaves) {
  BOOL found = NO;
  for (GCHistoryCommit* child in commit.children) {
    if (deferred[child.autoIncrementID]) {
      found = YES;
      break;
    }
  }
  if (!found) {
    return 0;
  }
  NSUInteger height = 0;
  NSUInteger leafCount = 0;
  GC_POINTER_LIST_ALLOCATE(stack, 32);
  for (GCHistoryCommit* child in commit.children) {
    if (!deferred[child.autoIncrementID]) {
      continue;
    }
    GC_POINTER_LIST_APPEND(stack, (__bridge void*)(child));
    while (GC_POINTER_LIST_COUNT(stack)) {
      GCHistoryCommit* descendant = (__bridge GCHistoryCommit*)GC_POINTER_LIST_GET(stack, GC_POINTER_LIST_COUNT(stack) - 1);
      if (heights[descendant.autoIncrementID]) {
        GC_POINTER_LIST_POP(stack);
        continue;
      }
      NSUInteger maxHeight = 0;
      NSUInteger sum = descendant.leaf ? 1 : 0;
      BOOL pending = NO;
      for (GCHistoryCommit* grandChild in descendant.children) {  // Children of deferred commits are deferred too
        NSUInteger childHeight = heights[grandChild.autoIncrementID];
        if (childHeight == 0) {
          GC_POINTER_LIST_APPEND(stack, (__bridge void*)(grandChild));
          pending = YES;
        } else {
          maxHeight = MAX(maxHeight, childHeight);
          sum += leaves[grandChild.autoIncrementID];
        }
      }
      if (!pending) {
        heights[descendant.autoIncrementID] = maxHeight + 1;
        leaves[descendant.autoIncrementID] = MIN(sum, kDeferredLeavesMaxCount);
        GC_POINTER_LIST_POP(stack);
      }
    }
    height = MAX(height, heights[child.autoIncrementID]);
    leafCount += leaves[child.autoIncrementID];
  }
  GC_POINTER_LIST_FREE(stack);
  return leafCount ? height + MIN(leafCount, kDeferredLeavesMaxCount) - 1 : 0;
}

// Returns YES if the deferred branches originating from "commit" only lead back to it: if one of their commits had another parent, which is neither
// "commit" nor one of these commits, its line would leave the deferred branches to reach that parent, crossing the lines next to them.
// "marks" records the commit (as its ID plus two) whose deferred branches each commit was last visited for.
static BOOL _DeferredBranchesLeadOnlyTo(GCHistoryCommit* commit, BOOL* deferred, NSUInteger* marks) {
  NSUInteger mark = commit.autoIncrementID + 2;
  GC_POINTER_LIST_ALLOCATE(visited, 32);
  GC_POINTER_LIST_ALLOCATE(stack, 32);
  for (GCHistoryCommit* child in commit.children) {
    if (deferred[child.autoIncrementID] && (marks[child.autoIncrementID] != mark)) {
      marks[child.autoIncrementID] = mark;
      GC_POINTER_LIST_APPEND(stack, (__bridge void*)(child));
    }
  }
  while (GC_POINTER_LIST_COUNT(stack)) {
    GCHistoryCommit* descendant = (__bridge GCHistoryCommit*)GC_POINTER_LIST_POP(stack);
    GC_POINTER_LIST_APPEND(visited, (__bridge void*)(descendant));
    for (GCHistoryCommit* child in descendant.children) {  // Children of deferred commits are deferred too
      if (marks[child.autoIncrementID] != mark) {
        marks[child.autoIncrementID] = mark;
        GC_POINTER_LIST_APPEND(stack, (__bridge void*)(child));
      }
    }
  }
  BOOL result = YES;
  GC_POINTER_LIST_FOR_LOOP(visited, GCHistoryCommit*, descendant) {
    for (GCHistoryCommit* parent in descendant.parents) {
      if ((parent != commit) && (marks[parent.autoIncrementID] != mark)) {
        result = NO;
        break;
      }
    }
    if (!result) {
      break;
    }
  }
  GC_POINTER_LIST_FREE(stack);
  GC_POINTER_LIST_FREE(visited);
  return result;
}

// Walks up from the non-deferred child "child" of a commit with deferred branches along the line leading to it, at most "distance" commits, and returns
// the commit reached, or nil if the line does not lead straight to the commit. The deferred branches can start next to that line from there on without
// crossing other lines, as long as no other line joins or leaves it: the walk stops at merges, at commits with other non-deferred children and at tips.
static GCHistoryCommit* _FindEarlyStartCommit(GCHistoryCommit* child, NSUInteger distance, BOOL* deferred, GCOrderedSet* tips, NSMutableSet* walked) {
  if ((child.parents.count != 1) || [tips containsObject:child]) {
    return nil;
  }
  GCHistoryCommit* commit = child;
  NSUInteger count = 1;
  [walked addObject:child];
  while (count < distance) {
    GCHistoryCommit* next = nil;
    for (GCHistoryCommit* grandChild in commit.children) {
      if (deferred[grandChild.autoIncrementID]) {
        continue;
      }
      if (next) {
        next = nil;
        break;
      }
      next = grandChild;
    }
    if (!next || (next.parents.count != 1) || [tips containsObject:next]) {
      break;
    }
    commit = next;
    [walked addObject:commit];
    ++count;
  }
  return commit;
}

// Returns YES if "child" goes before "other" among the children of their first parent in the forest of first parents: the one with the most commits
// descending from it through first parents, which is where the other lines were forked from and merged into, then the oldest one
static BOOL _IsLineageHeavier(GCHistoryCommit* __unsafe_unretained* commits, NSUInteger* sizes, NSUInteger child, NSUInteger other) {
  if (sizes[child] != sizes[other]) {
    return sizes[child] > sizes[other];
  }
  NSTimeInterval time = commits[child].timeIntervalSinceReferenceDate;
  NSTimeInterval otherTime = commits[other].timeIntervalSinceReferenceDate;
  if (time != otherTime) {
    return time < otherTime;
  }
  return [commits[child].SHA1 compare:commits[other].SHA1] == NSOrderedAscending;
}

// Walks the forest of first parents depth-first, visiting the heaviest children first, and returns the position of every commit in post-order
// i.e. above all the lines forking from below it: this keeps the tips of a line together and puts the lines with more history first, which
// only changes when a line catches up with another one at the same fork
- (NSUInteger*)_computeLineagePositions {
  NSUInteger count = _history.nextAutoIncrementID;
  GCHistoryCommit* __unsafe_unretained* commits = (GCHistoryCommit * __unsafe_unretained*)calloc(count, sizeof(GCHistoryCommit*));
  NSUInteger* parents = malloc(count * sizeof(NSUInteger));
  NSUInteger* offsets = calloc(count + 1, sizeof(NSUInteger));  // Children of each commit through first parents in "children" (the roots at the end)
  NSUInteger* pending = calloc(count, sizeof(NSUInteger));
  NSUInteger* sizes = calloc(count, sizeof(NSUInteger));
  NSUInteger* positions = malloc(count * sizeof(NSUInteger));
  NSUInteger commitCount = 0;
  NSUInteger rootCount = 0;
  for (GCHistoryCommit* commit in _history.allCommits) {
    NSUInteger index = commit.autoIncrementID;
    GCHistoryCommit* parent = commit.parents.firstObject;
    commits[index] = commit;
    parents[index] = parent ? parent.autoIncrementID : NSNotFound;
    if (parent) {
      pending[parent.autoIncrementID] += 1;
    } else {
      ++rootCount;
    }
    positions[index] = NSNotFound;
    ++commitCount;
  }

  // Count the commits descending from each commit through first parents, from the leaves down
  NSUInteger* queue = malloc(commitCount * sizeof(NSUInteger));
  NSUInteger queued = 0;
  for (NSUInteger i = 0; i < count; ++i) {
    offsets[i] = pending[i];  // Number of children for now
    if (commits[i] && (pending[i] == 0)) {
      queue[queued++] = i;
    }
  }
  for (NSUInteger i = 0; i < queued; ++i) {
    NSUInteger index = queue[i];
    sizes[index] += 1;
    NSUInteger parent = parents[index];
    if (parent != NSNotFound) {
      sizes[parent] += sizes[index];
      if (--pending[parent] == 0) {
        queue[queued++] = parent;
      }
    }
  }
  XLOG_DEBUG_CHECK(queued == commitCount);

  // List the children of each commit, heaviest first, and the roots, heaviest first too
  NSUInteger total = 0;
  for (NSUInteger i = 0; i < count; ++i) {
    NSUInteger children = offsets[i];
    offsets[i] = total;
    total += children;
  }
  offsets[count] = total;
  NSUInteger* children = malloc((total + rootCount) * sizeof(NSUInteger));
  NSUInteger* filled = pending;  // All zero again
  NSUInteger roots = total;
  for (NSUInteger i = 0; i < count; ++i) {
    if (!commits[i]) {
      continue;
    }
    NSUInteger parent = parents[i];
    NSUInteger* slot = (parent != NSNotFound) ? &children[offsets[parent] + filled[parent]++] : &children[roots++];
    *slot = i;
  }
  for (NSUInteger i = 0; i <= count; ++i) {
    NSUInteger start = i < count ? offsets[i] : total;
    NSUInteger end = i < count ? offsets[i + 1] : total + rootCount;
    for (NSUInteger j = start + 1; j < end; ++j) {  // Insertion sort as most commits have one child
      NSUInteger child = children[j];
      NSUInteger k = j;
      while ((k > start) && _IsLineageHeavier(commits, sizes, child, children[k - 1])) {
        children[k] = children[k - 1];
        --k;
      }
      children[k] = child;
    }
  }

  // Walk the forest depth-first in post-order
  NSUInteger* stack = queue;  // Commits being walked, with the next child of each to walk in "next"
  NSUInteger* next = malloc(count * sizeof(NSUInteger));
  NSUInteger position = 0;
  for (NSUInteger r = total; r < total + rootCount; ++r) {
    NSUInteger depth = 0;
    stack[depth++] = children[r];
    next[children[r]] = offsets[children[r]];
    while (depth) {
      NSUInteger index = stack[depth - 1];
      if (next[index] < offsets[index + 1]) {
        NSUInteger child = children[next[index]];
        next[index] += 1;
        next[child] = offsets[child];
        stack[depth++] = child;
      } else {
        positions[index] = position++;
        --depth;
      }
    }
  }
  XLOG_DEBUG_CHECK(position == commitCount);

  free(next);
  free(children);
  free(queue);
  free(sizes);
  free(pending);
  free(offsets);
  free(parents);
  free(commits);
  return positions;
}

// Orders tips by lineage position, then moves the tips with branches in "_branchOrder" among their own places so that they keep its order: tips
// whose branches are in the same group, which were on the same commit, keep their lineage order, and the other tips stay where they are
- (NSArray*)_orderTipsByLineage:(NSArray*)tips comparator:(NSComparator)comparator {
  NSMutableArray* sortedTips = [[tips sortedArrayUsingComparator:comparator] mutableCopy];
  if (_branchOrder.count == 0) {
    return sortedTips;
  }
  NSMutableDictionary* groupIndexes = [[NSMutableDictionary alloc] init];
  [_branchOrder enumerateObjectsUsingBlock:^(NSArray* group, NSUInteger index, BOOL* stop) {
    if ([group isKindOfClass:[NSArray class]]) {
      for (NSString* name in group) {
        if (!groupIndexes[name]) {
          groupIndexes[name] = @(index);
        }
      }
    }
  }];
  NSMutableArray* slots = [[NSMutableArray alloc] init];  // Places in "sortedTips" of the tips with remembered branches, in lineage order
  NSUInteger* tipIndexes = malloc(sortedTips.count * sizeof(NSUInteger));
  for (NSUInteger i = 0; i < sortedTips.count; ++i) {
    GCHistoryCommit* commit = sortedTips[i];
    tipIndexes[i] = NSNotFound;
    for (NSArray* branches in @[ commit.localBranches ?: @[], commit.remoteBranches ?: @[] ]) {
      for (GCBranch* branch in branches) {
        NSNumber* index = groupIndexes[branch.fullName];
        if (index) {
          tipIndexes[i] = MIN(tipIndexes[i], index.unsignedIntegerValue);
        }
      }
    }
    if (tipIndexes[i] != NSNotFound) {
      [slots addObject:@(i)];
    }
  }
  NSArray* ordered = [slots sortedArrayWithOptions:NSSortStable
                                   usingComparator:^NSComparisonResult(NSNumber* slot1, NSNumber* slot2) {
                                     NSUInteger index1 = tipIndexes[slot1.unsignedIntegerValue];
                                     NSUInteger index2 = tipIndexes[slot2.unsignedIntegerValue];
                                     return index1 < index2 ? NSOrderedAscending : (index1 > index2 ? NSOrderedDescending : NSOrderedSame);
                                   }];
  NSArray* originalTips = [sortedTips copy];
  for (NSUInteger i = 0; i < slots.count; ++i) {
    sortedTips[[slots[i] unsignedIntegerValue]] = originalTips[[ordered[i] unsignedIntegerValue]];
  }
  free(tipIndexes);
  return sortedTips;
}

- (void)_generateGraph {
  NSTimeInterval staleTime = [NSDate timeIntervalSinceReferenceDate] - kGIGraphStaleBranchInterval;
  GCOrderedSet* tips = [[GCOrderedSet alloc] init];
  NSMutableSet* upstreamTips = [[NSMutableSet alloc] init];
  GC_POINTER_LIST_ALLOCATE(skipList, 32);
  GC_POINTER_LIST_ALLOCATE(newSkipList, 32);
  BOOL* skipped = NULL;
  if (!_tipCommits && (_options & (kGIGraphOption_SkipStaleBranchTips | kGIGraphOption_SkipStandaloneTagTips | kGIGraphOption_SkipStandaloneRemoteBranchTips))) {
    skipped = calloc(_history.nextAutoIncrementID, sizeof(BOOL));
  }
  GCHistoryCommit* headCommit = _history.HEADCommit;

  if (_tipCommits) {
    skipped = [self _restrictToTipCommits:tips];
  } else {
    // Add HEAD first to tips
    if (headCommit && (((_options & kGIGraphOption_ShowVirtualTips) && !_history.HEADDetached) ||
                       (headCommit.leaf && !headCommit.localBranches && !headCommit.remoteBranches && !headCommit.tags))) {
      [tips addObject:headCommit];
    }

    // Add local branches to tips (with their upstreams first if applicable)
    for (GCHistoryLocalBranch* branch in _history.localBranches) {
      if (_options & kGIGraphOption_PreserveUpstreamRemoteBranchTips) {
        GCHistoryCommit* upstreamTip = [(GCHistoryLocalBranch*)branch.upstream tipCommit];
        if (upstreamTip && ((_options & kGIGraphOption_ShowVirtualTips) || upstreamTip.leaf)) {
          [upstreamTips addObject:upstreamTip];
          [tips addObject:upstreamTip];
        }
      }

      if (((_options & kGIGraphOption_ShowVirtualTips) || branch.tipCommit.leaf)) {
        [tips addObject:branch.tipCommit];
      }
    }

    // Add remote branches to tips
    for (GCHistoryRemoteBranch* branch in _history.remoteBranches) {
      if (((_options & kGIGraphOption_ShowVirtualTips) || branch.tipCommit.leaf)) {
        [tips addObject:branch.tipCommit];
      }
    }

    // Add leaf tags
    for (GCHistoryTag* tag in _history.tags) {
      if (tag.commit.leaf) {
        [tips addObject:tag.commit];
      }
    }

    // Verify all leaves are included in tips
    XLOG_DEBUG_CHECK([[NSSet setWithArray:_history.leafCommits] isSubsetOfSet:[NSSet setWithArray:tips.objects]]);

    // Remove stale branch tips if needed
    if (_options & kGIGraphOption_SkipStaleBranchTips) {
      for (GCHistoryLocalBranch* branch in _history.localBranches) {
        GCHistoryCommit* commit = branch.tipCommit;
        if ((commit.timeIntervalSinceReferenceDate < staleTime) && ![headCommit isEqualToCommit:commit]) {
          [tips removeObject:commit];
          if (commit.leaf && !COMMIT_SKIPPED(commit)) {
            GC_POINTER_LIST_APPEND(skipList, (__bridge void*)(commit));
            COMMIT_SKIPPED(commit) = YES;
          }
        }
      }
      for (GCHistoryLocalBranch* branch in _history.remoteBranches) {
        GCHistoryCommit* commit = branch.tipCommit;
        if ((commit.timeIntervalSinceReferenceDate < staleTime) && ![headCommit isEqualToCommit:commit]) {
          [tips removeObject:commit];
          if (commit.leaf && !COMMIT_SKIPPED(commit)) {
            GC_POINTER_LIST_APPEND(skipList, (__bridge void*)(commit));
            COMMIT_SKIPPED(commit) = YES;
          }
        }
      }
    }

    // Remove standalone tag tips if needed
    if (_options & kGIGraphOption_SkipStandaloneTagTips) {
      for (GCHistoryTag* tag in _history.tags) {
        GCHistoryCommit* commit = tag.commit;
        if (commit.leaf && !commit.localBranches && ![headCommit isEqualToCommit:commit]) {
          if (!commit.remoteBranches || (_options & kGIGraphOption_SkipStandaloneRemoteBranchTips)) {
            [tips removeObject:commit];
            if (!COMMIT_SKIPPED(commit)) {
              GC_POINTER_LIST_APPEND(skipList, (__bridge void*)(commit));
              COMMIT_SKIPPED(commit) = YES;
            }
          }
        }
      }
    }

    // Remove remote standalone remote branch tips if needed (unless upstream)
    if (_options & kGIGraphOption_SkipStandaloneRemoteBranchTips) {
      for (GCHistoryRemoteBranch* branch in _history.remoteBranches) {
        GCHistoryCommit* commit = branch.tipCommit;
        if (!commit.localBranches && ![headCommit isEqualToCommit:commit]) {
          if (!commit.tags || (_options & kGIGraphOption_SkipStandaloneTagTips)) {
            if (!(_options & kGIGraphOption_PreserveUpstreamRemoteBranchTips) || ![upstreamTips containsObject:commit]) {
              [tips removeObject:commit];
              if (commit.leaf && !COMMIT_SKIPPED(commit)) {
                GC_POINTER_LIST_APPEND(skipList, (__bridge void*)(commit));
                COMMIT_SKIPPED(commit) = YES;
              }
            }
          }
        }
      }
    }

    // Walk skipped commits ancestors
    void (^skipBlock)(BOOL) = ^(BOOL updateTips) {
      while (1) {
        // Iterate over commits from list
        GC_POINTER_LIST_FOR_LOOP(skipList, GCHistoryCommit*, commit) {
          for (GCHistoryCommit* parent in commit.parents) {
            // Check if commit was already skipped
            if (COMMIT_SKIPPED(parent)) {
              continue;
            }

            // If updating tips, make sure HEAD or references that are not leaves are not skipped
            if (updateTips) {
              XLOG_DEBUG_CHECK(!parent.leaf);
              if ([headCommit isEqualToCommit:parent]) {
                [tips addObject:parent];
                continue;
              }
              if (!(_options & kGIGraphOption_SkipStaleBranchTips) || (parent.timeIntervalSinceReferenceDate >= staleTime)) {
                if (parent.localBranches) {
                  BOOL resuscitate = YES;
                  for (GCHistoryCommit* child in parent.children) {
                    if (!COMMIT_SKIPPED(child)) {
                      resuscitate = NO;
                      break;
                    }
                  }
                  if (resuscitate) {
                    [tips addObject:parent];
                    continue;
                  }
                }
                if (parent.remoteBranches && !(_options & kGIGraphOption_SkipStandaloneRemoteBranchTips)) {
                  BOOL resuscitate = YES;
                  for (GCHistoryCommit* child in parent.children) {
                    if (!COMMIT_SKIPPED(child)) {
                      resuscitate = NO;
                      break;
                    }
                  }
                  if (resuscitate) {
                    [tips addObject:parent];
                    continue;
                  }
                }

                // Also make sure references that are upstream tips are not skipped
                if ((_options & kGIGraphOption_PreserveUpstreamRemoteBranchTips) && [upstreamTips containsObject:parent]) {
                  continue;
                }
              }
            }

            // A commit can be skipped if all its children are skipped
            BOOL skip = YES;
            for (GCHistoryCommit* child in parent.children) {
              skip = COMMIT_SKIPPED(child);
              if (!skip) {
                break;
              }
            }

            // Skip commit if applicable
            if (skip) {
              XLOG_DEBUG_CHECK(!updateTips || ![tips containsObject:parent]);
              XLOG_DEBUG_CHECK(!GC_POINTER_LIST_CONTAINS(newSkipList, (__bridge void*)(parent)));
              GC_POINTER_LIST_APPEND(newSkipList, (__bridge void*)(parent));
              COMMIT_SKIPPED(parent) = YES;
            }
          }
        }

        // If new list is empty we're done
        if (!GC_POINTER_LIST_COUNT(newSkipList)) {
          GC_POINTER_LIST_RESET(skipList);
          break;
        }

        // Replace current list with new list
        GC_POINTER_LIST_SWAP(newSkipList, skipList);
        GC_POINTER_LIST_RESET(newSkipList);
      }
    };
    if (skipped) {
      skipBlock(YES);
    }
  }

  NSArray* tipsArray = tips.objects;

  // Make sure we have some tips left
  if (tipsArray.count == 0) {
    if (skipped) {
      free(skipped);
    }
    GC_POINTER_LIST_FREE(newSkipList);
    GC_POINTER_LIST_FREE(skipList);
    upstreamTips = nil;
    tips = nil;
    return;
  }

  // Order tips by lineage if needed, or re-sort all tips in descending chronological order (this ensures virtual tips will be on the rightside of the tips descending from the same commits)
  NSUInteger* lineagePositions = NULL;
  NSComparator lineageComparator = nil;
  if (_options & kGIGraphOption_OrderTipsByLineage) {
    lineagePositions = [self _computeLineagePositions];
    lineageComparator = ^NSComparisonResult(GCHistoryCommit* commit1, GCHistoryCommit* commit2) {
      NSUInteger position1 = lineagePositions[commit1.autoIncrementID];
      NSUInteger position2 = lineagePositions[commit2.autoIncrementID];
      return position1 < position2 ? NSOrderedAscending : (position1 > position2 ? NSOrderedDescending : NSOrderedSame);
    };
    tipsArray = [self _orderTipsByLineage:tipsArray comparator:lineageComparator];
  } else if (_options & kGIGraphOption_ShowVirtualTips) {
    tipsArray = [tipsArray sortedArrayUsingSelector:@selector(reverseTimeCompare:)];
  }

  // If showing skipped tips in place, keep the skipped commits but defer them: the branches they form only start once the commit they originate from
  // would be placed (see -_startDeferredLinesAboveCommit:...), and those which never lead to a placed commit start once all other commits are placed
  BOOL* deferred = NULL;
  BOOL* started = NULL;
  if (skipped && (_options & kGIGraphOption_ShowSkippedTipsInPlace)) {
    deferred = skipped;
    skipped = NULL;
    started = calloc(_history.nextAutoIncrementID, sizeof(BOOL));
  }

  // In the compact layout, the deferred branches of a commit start early enough to end right above it instead of once the lines leading to the commit
  // reach it, so that they run next to these lines rather than below them, which would make the graph taller: they start once each of these lines
  // reaches the commit as many commits above it as the deferred branches take layers (see _FindEarlyStartCommit()), or as close as possible
  BOOL compact = (_options & kGIGraphOption_CompactLayout) != 0;
  NSMapTable* earlyStartGroups = nil;  // Commits starting the deferred branches of commits (groups) early, mapped to these groups
  NSMapTable* earlyStartCounts = nil;  // Number of lines of each group which still have to reach the commit from which its deferred branches start early
  NSMapTable* earlyStartChains = nil;  // Commits on the lines leading to each group from where its deferred branches start early
  BOOL* earlyStarts = NULL;  // Whether each commit is in earlyStartGroups, to avoid looking up every commit placed
  if (deferred && compact) {
    earlyStartGroups = [NSMapTable strongToStrongObjectsMapTable];
    earlyStartCounts = [NSMapTable strongToStrongObjectsMapTable];
    earlyStartChains = [NSMapTable strongToStrongObjectsMapTable];
    NSUInteger* heights = calloc(_history.nextAutoIncrementID, sizeof(NSUInteger));
    NSUInteger* leaves = calloc(_history.nextAutoIncrementID, sizeof(NSUInteger));
    NSUInteger* marks = calloc(_history.nextAutoIncrementID, sizeof(NSUInteger));
    NSMutableArray* startCommits = [[NSMutableArray alloc] init];
    GC_POINTER_LIST_ALLOCATE(groupList, 32);  // Commits with deferred branches, found from the deferred commits as they are comparatively few
    for (GCHistoryCommit* commit in _history.allCommits) {
      if (!deferred[commit.autoIncrementID]) {
        continue;
      }
      for (GCHistoryCommit* parent in commit.parents) {
        if (!deferred[parent.autoIncrementID] && !marks[parent.autoIncrementID]) {
          marks[parent.autoIncrementID] = 1;  // Never a valid mark of _DeferredBranchesLeadOnlyTo() for a commit with deferred children
          GC_POINTER_LIST_APPEND(groupList, (__bridge void*)(parent));
        }
      }
    }
    GC_POINTER_LIST_FOR_LOOP(groupList, GCHistoryCommit*, commit) {
      NSUInteger height = _DeferredBranchesHeight(commit, deferred, heights, leaves);
      if ((height == 0) || !_DeferredBranchesLeadOnlyTo(commit, deferred, marks)) {
        continue;
      }
      [startCommits removeAllObjects];
      NSMutableSet* walked = [[NSMutableSet alloc] init];
      for (GCHistoryCommit* child in commit.children) {
        if (deferred[child.autoIncrementID]) {
          continue;
        }
        // The other lines reaching the commit end there like the deferred branches, so they cannot cross them
        GCHistoryCommit* startCommit = _FindEarlyStartCommit(child, height, deferred, tips, walked);
        if (startCommit) {
          [startCommits addObject:startCommit];
        }
      }
      if (startCommits.count == 0) {
        continue;
      }
      for (GCHistoryCommit* startCommit in startCommits) {
        if (!earlyStarts) {
          earlyStarts = calloc(_history.nextAutoIncrementID, sizeof(BOOL));
        }
        earlyStarts[startCommit.autoIncrementID] = YES;
        NSMutableArray* groups = [earlyStartGroups objectForKey:startCommit];
        if (!groups) {
          groups = [[NSMutableArray alloc] init];
          [earlyStartGroups setObject:groups forKey:startCommit];
        }
        [groups addObject:commit];
      }
      [earlyStartCounts setObject:@(startCommits.count) forKey:commit];
      [earlyStartChains setObject:walked forKey:commit];
    }
    GC_POINTER_LIST_FREE(groupList);
    free(heights);
    free(leaves);
    free(marks);
  }

  // Adds a tip to a layer at an index (appended if NSNotFound) as the first node of the main line of a new branch
  void (^addTip)(GCHistoryCommit*, GILayer*, NSUInteger) = ^(GCHistoryCommit* commit, GILayer* layer, NSUInteger index) {
    // Create new branch
    GIBranch* branch = [[GIBranch alloc] init];
    [_branches addObject:branch];

    // Create new line
    GILine* line = [[GILine alloc] initWithBranch:branch];
    [_lines addObject:line];
    branch.mainLine = line;
    [layer addLine:line];

    // Create new node
    GINode* node;
    BOOL ready = YES;
    if (!commit.leaf) {
      // If skipping commits, a tip is ready only if all its children are skipped
      if (skipped) {
        for (GCHistoryCommit* child in commit.children) {
          if (!COMMIT_SKIPPED(child)) {
            ready = NO;
            break;
          }
        }
      }
      // Otherwise any non-leaf tip commit must be dummy
      else {
        ready = NO;
      }
    }
    if (ready) {
      node = [[GINode alloc] initWithLayer:layer primaryLine:line commit:commit dummy:NO alternateCommit:nil];
      MAP_COMMIT_TO_NODE(commit) = node;  // Associate node with commit
    } else {
      node = [[GINode alloc] initWithLayer:layer primaryLine:line commit:commit dummy:YES alternateCommit:nil];
      ++_numberOfDummyNodes;
    }
    [_nodes addObject:node];
    if (index == NSNotFound) {
      [layer addNode:node];
    } else {
      [layer insertNode:node atIndex:index];
    }
    [line addNode:node];
  };

  // Deferred tips start one per layer so that their labels don't overlap: each one is queued with the commit its branch originates from (its "group"),
  // once that commit only waits for them, so that the branches stay close to it, and starts to the right of the previous tip of the group and of the
  // lines waiting for the commit, so that they form a staircase going down to the right with the labels over free space
  NSMutableArray* pendingTips = deferred ? [[NSMutableArray alloc] init] : nil;  // Pairs of tip and group, in starting order
  NSMapTable* tipAnchors = deferred ? [NSMapTable strongToStrongObjectsMapTable] : nil;  // Line after which to start the next tip of each group
  NSMapTable* tipGroups = earlyStartChains ? [NSMapTable strongToStrongObjectsMapTable] : nil;  // Group of the line of each tip started
  NSMutableSet* earlyStartedGroups = earlyStartChains ? [[NSMutableSet alloc] init] : nil;  // Groups whose deferred branches were queued to start early
  void (^startPendingTip)(GILayer*, NSUInteger) = ^(GILayer* layer, NSUInteger index) {
    NSArray* pair = pendingTips.firstObject;
    [pendingTips removeObjectAtIndex:0];
    addTip(pair[0], layer, index);
    GILine* line = [(GINode*)layer.nodes[index] primaryLine];
    [tipAnchors setObject:line forKey:pair[1]];
    [tipGroups setObject:pair[1] forKey:line];
  };

  // Queues the tips of the deferred branches leading to "commit" (in descending chronological order) in "group", unless already started
  void (^startDeferredBranches)(GCHistoryCommit*, id) = ^(GCHistoryCommit* commit, id group) {
    NSMutableArray* leaves = [NSMutableArray array];
    GC_POINTER_LIST_ALLOCATE(stack, 32);
    started[commit.autoIncrementID] = YES;
    GC_POINTER_LIST_APPEND(stack, (__bridge void*)(commit));
    while (GC_POINTER_LIST_COUNT(stack)) {
      GCHistoryCommit* descendant = (__bridge GCHistoryCommit*)GC_POINTER_LIST_POP(stack);
      if (descendant.leaf) {
        [leaves addObject:descendant];
      }
      for (GCHistoryCommit* child in descendant.children) {
        if (!started[child.autoIncrementID]) {  // Children of deferred commits are deferred too
          started[child.autoIncrementID] = YES;
          GC_POINTER_LIST_APPEND(stack, (__bridge void*)(child));
        }
      }
    }
    GC_POINTER_LIST_FREE(stack);
    if (lineageComparator) {
      [leaves sortUsingComparator:lineageComparator];
    } else {
      [leaves sortUsingSelector:@selector(reverseTimeCompare:)];
    }
    for (GCHistoryCommit* leaf in leaves) {
      [pendingTips addObject:@[ leaf, group ]];
    }
  };

  // Create initial layer made of tips
  GILayer* layer = [[GILayer alloc] initWithIndex:self.layers.count];
  @autoreleasepool {
    for (GCHistoryCommit* commit in tipsArray) {
      addTip(commit, layer, NSNotFound);
    }
  }
  [_layers addObject:layer];

  // When starting deferred tips in the compact layout, keep where the nodes of each layer start in the list of nodes to find them quickly when lowering their branches
  NSUInteger* layerNodeOffsets = NULL;
  NSUInteger layerNodeCapacity = 0;
  if (tipGroups) {
    layerNodeCapacity = 1024;
    layerNodeOffsets = malloc(layerNodeCapacity * sizeof(NSUInteger));
    layerNodeOffsets[0] = 0;
  }

  // Add next layers following commit parent hierarchy
  GILayer* previousLayer = layer;
  while (1) {
    @autoreleasepool {
      // Create a new empty layer
      layer = [[GILayer alloc] initWithIndex:self.layers.count];
      if (layerNodeOffsets) {
        if (layer.index >= layerNodeCapacity) {
          layerNodeCapacity *= 2;
          layerNodeOffsets = realloc(layerNodeOffsets, layerNodeCapacity * sizeof(NSUInteger));
        }
        layerNodeOffsets[layer.index] = _nodes.count;
      }

      int canHoldBack = -1;  // Unknown until a merge commit needs to be held back in this layer
      int* canHoldBackPointer = &canHoldBack;
      __block NSUInteger previousIndex = 0;  // Index of the node of the previous layer being processed
      __block BOOL placed = NO;  // Whether a commit was placed in this layer (only tracked when showing deferred tips)
      __block NSMutableSet* heldBackMerges = nil;  // Merge commits held back in this layer, so that all the lines reaching them agree as it depends on their position

      GINode* (^nodeBlock)(GILine*, GCHistoryCommit*, GCHistoryCommit*) = ^(GILine* line, GCHistoryCommit* commit, GCHistoryCommit* alternateCommit) {
        XLOG_DEBUG_CHECK(!MAP_COMMIT_TO_NODE(commit));

        // Check if this commit is "ready" to be a node i.e. all its children have non-dummy nodes associated (but not on the current layer)
        BOOL ready = YES;
        for (GCHistoryCommit* child in commit.children) {
          if (skipped && COMMIT_SKIPPED(child)) {
            continue;
          }
          GINode* node = MAP_COMMIT_TO_NODE(child);
          ready = node && (node.layer != layer);
          if (!ready) {
            break;
          }
        }
        if (ready && compact && ([heldBackMerges containsObject:commit] || _IsMergeHeldBack(commit, previousIndex, layer, previousLayer, _mapping, skipped, heldBackMerges, canHoldBackPointer))) {
          ready = NO;
          if (!heldBackMerges) {
            heldBackMerges = [[NSMutableSet alloc] init];
          }
          [heldBackMerges addObject:commit];
        }

        // Create new node (dummy if the commit is not ready)
        GINode* node;
        if (ready) {
          node = [[GINode alloc] initWithLayer:layer primaryLine:line commit:commit dummy:NO alternateCommit:nil];
          MAP_COMMIT_TO_NODE(commit) = node;  // Associate node with commit
          placed = YES;
        } else {
          node = [[GINode alloc] initWithLayer:layer primaryLine:line commit:commit dummy:YES alternateCommit:alternateCommit];
          ++_numberOfDummyNodes;
        }
        [_nodes addObject:node];
        [layer addNode:node];
        [line addNode:node];

        // If the commit is the last one starting the deferred branches of a commit early to be placed, queue them to start next to its line
        if (ready && earlyStarts && earlyStarts[commit.autoIncrementID]) {
          for (GCHistoryCommit* group in [earlyStartGroups objectForKey:commit]) {
            NSUInteger count = [[earlyStartCounts objectForKey:group] unsignedIntegerValue] - 1;
            [earlyStartCounts setObject:@(count) forKey:group];
            if (count) {
              continue;
            }
            for (GCHistoryCommit* child in group.children) {
              if (deferred[child.autoIncrementID] && !started[child.autoIncrementID]) {
                startDeferredBranches(child, group);
              }
            }
            if (![tipAnchors objectForKey:group]) {
              [tipAnchors setObject:line forKey:group];
              [earlyStartedGroups addObject:group];
            }
          }
        }

        // If the commit only waits for deferred children, queue their branches to start right next to it: waiting for its other children first keeps
        // these branches short, close to the commit instead of along all the lines waiting for it
        if (!ready && deferred && _IsWaitingOnlyForDeferred(commit, layer, _mapping, deferred)) {
          for (GCHistoryCommit* child in commit.children) {
            if (deferred[child.autoIncrementID] && !started[child.autoIncrementID]) {
              startDeferredBranches(child, commit);
            }
          }
        }

        return node;
      };

      // Iterate over nodes from previous layer
      for (GINode* previousNode in previousLayer.nodes) {
        // If the previous node is a dummy one reprocess its commit
        GCHistoryCommit* commit = previousNode.commit;
        GILine* line = previousNode.primaryLine;
        if (previousNode.dummy) {
          XLOG_DEBUG_CHECK(!skipped || !COMMIT_SKIPPED(commit));
          GINode* node = MAP_COMMIT_TO_NODE(commit);  // Check if commit has already been reprocessed
          if (node) {
            XLOG_DEBUG_CHECK(node.layer == layer);
            [line addNode:node];
            [previousNode addParent:node];
          } else {
            [previousNode addParent:nodeBlock(line, commit, previousNode.alternateCommit)];
          }
          [layer addLine:line];
        }
        // Otherwise process its parent commit(s)
        else {
          NSUInteger index = 0;
          for (GCHistoryCommit* parent in commit.parents) {
            XLOG_DEBUG_CHECK(!skipped || !COMMIT_SKIPPED(parent));
            GINode* node = MAP_COMMIT_TO_NODE(parent);  // Check if commit has already been processed
            GILine* parentLine = line;
            if (index) {  // Start a new line if not the first parent
              GILine* newLine = [[GILine alloc] initWithBranch:line.branch];
              [_lines addObject:newLine];

              [newLine addNode:previousNode];
              [previousLayer addLine:newLine];
              parentLine = newLine;
            }
            if (node) {
              XLOG_DEBUG_CHECK(node.layer == layer);
              [parentLine addNode:node];
              [previousNode addParent:node];
            } else {
              [previousNode addParent:nodeBlock(parentLine, parent, commit)];
            }
            [layer addLine:parentLine];
            ++index;
          }

          // Cache node if it has references
          if (commit.hasReferences) {
            [_nodesWithReferences addObject:previousNode];
          }
        }
        ++previousIndex;
      }

      if (deferred) {
        // If new layer is empty, queue the deferred branches which never led to a placed commit if any
        if ((layer.nodes.count == 0) && (pendingTips.count == 0)) {
          for (GCHistoryCommit* leaf in _history.leafCommits) {
            if (deferred[leaf.autoIncrementID] && !started[leaf.autoIncrementID]) {
              startDeferredBranches(leaf, [NSNull null]);
            }
          }
        }
        // Start the next deferred tip right after the rightmost node of the layer on the line of the previous tip of its group or waiting for its
        // group commit, so that it crosses neither, or at the end of the layer if there is none and no commit was placed so the graph progresses
        if (pendingTips.count) {
          id group = pendingTips[0][1];
          GILine* anchor = [tipAnchors objectForKey:group];
          NSArray* nodes = layer.nodes;
          NSUInteger index = NSNotFound;
          // If the deferred branches of the group start early, other lines waiting for its commit can be further right, beyond lines which do not
          // lead to it, so they start next to their anchor if possible
          BOOL early = [earlyStartedGroups containsObject:group];
          if (early) {
            for (NSUInteger i = nodes.count; i > 0; --i) {
              if ([(GINode*)nodes[i - 1] primaryLine] == anchor) {
                index = i;
                break;
              }
            }
          }
          if (index == NSNotFound) {
            for (NSUInteger i = nodes.count; i > 0; --i) {
              GINode* node = nodes[i - 1];
              if ((node.primaryLine == anchor) || (node.dummy && (node.commit == group))) {
                index = i;
                break;
              }
            }
          }
          // If the deferred branches of the group start early, they also start to the right of the deferred branches originating from commits further up
          // the line they start next to, as these end first
          NSSet* chain = (early && (index != NSNotFound)) ? [earlyStartChains objectForKey:group] : nil;
          if (chain) {
            while (index < nodes.count) {
              id otherGroup = [tipGroups objectForKey:[(GINode*)nodes[index] primaryLine]];
              if (!otherGroup || ![chain containsObject:otherGroup]) {
                break;
              }
              ++index;
            }
          }
          if ((index != NSNotFound) || !placed) {
            startPendingTip(layer, (index != NSNotFound) ? index : nodes.count);
          }
        }
      }
      if (layer.nodes.count == 0) {
        break;
      }

#if DEBUG
      // Make sure new layer contains at least one non-dummy node
      BOOL found = NO;
      for (GINode* node in layer.nodes) {
        if (!node.dummy) {
          found = YES;
          break;
        }
      }
      XLOG_DEBUG_CHECK(found);
#endif

      // Save new layer
      [_layers addObject:layer];
      previousLayer = layer;
    }
  }

  if (layerNodeOffsets) {
    [self _lowerDeferredTipLines:tipGroups.keyEnumerator.allObjects layerNodeOffsets:layerNodeOffsets];
    free(layerNodeOffsets);
  }

  if (skipped) {
    free(skipped);
  }
  if (deferred) {
    free(deferred);
    free(started);
  }
  if (earlyStarts) {
    free(earlyStarts);
  }
  if (lineagePositions) {
    free(lineagePositions);
  }
  GC_POINTER_LIST_FREE(newSkipList);
  GC_POINTER_LIST_FREE(skipList);
}

// Returns the number of children of a commit shown in the graph
static NSUInteger _CountShownChildren(GCHistoryCommit* commit, GINode* __unsafe_unretained* _mapping) {
  NSUInteger count = 0;
  for (GCHistoryCommit* child in commit.children) {
    if (MAP_COMMIT_TO_NODE(child)) {
      ++count;
    }
  }
  return count;
}

// Deferred tips start before the commit their branch originates from is placed, and that commit may wait longer than expected, leaving the commits of the
// branch at the top of a line that waits for it: if the branch is only a chain of commits, they are moved down to the bottom of that line so that it is short
// The chain moves into the places of the line in the layers below, so the order of the nodes in all the layers is kept and there are no new crossings,
// and only the lines of the deferred tips are visited
- (void)_lowerDeferredTipLines:(NSArray*)lines layerNodeOffsets:(NSUInteger*)layerNodeOffsets {
  NSUInteger layerCount = _layers.count;
  NSMutableIndexSet* removedIndexes = nil;
  for (GILine* line in lines) {
    NSArray* nodes = line.nodes;
    NSUInteger count = nodes.count;

    // Find the chain of commits starting the line, with one parent each and no other children than the previous one
    NSUInteger chainCount = 0;
    while (chainCount < count) {
      GINode* node = nodes[chainCount];
      if (node.dummy || (node.primaryLine != line) || (node.parentCount != 1) || (_CountShownChildren(node.commit, _mapping) != (chainCount ? 1 : 0))) {
        break;
      }
      ++chainCount;
    }
    if ((chainCount == 0) || (chainCount == count)) {
      continue;
    }

    // Find the dummy nodes of the line waiting below the chain
    NSUInteger waitCount = 0;
    while (chainCount + waitCount < count) {
      GINode* node = nodes[chainCount + waitCount];
      if (!node.dummy || (node.primaryLine != line)) {
        break;
      }
      ++waitCount;
    }
    GINode* chainNode = nodes[chainCount - 1];
    if ((waitCount == 0) || (chainCount + waitCount == count) || ([chainNode parentAtIndex:0] != nodes[chainCount])) {
      continue;
    }
    GINode* lastWaitNode = nodes[chainCount + waitCount - 1];
    GINode* forkNode = nodes[chainCount + waitCount];
    if ([lastWaitNode parentAtIndex:0] != forkNode) {
      continue;
    }

    // Find the indexes of the nodes of the line in their layers and make sure no layer the line leaves becomes empty
    NSUInteger total = chainCount + waitCount;
    NSUInteger* indexes = malloc(total * sizeof(NSUInteger));
    BOOL valid = YES;
    for (NSUInteger j = 0; j < total; ++j) {
      GINode* node = nodes[j];
      NSArray* layerNodes = node.layer.nodes;
      indexes[j] = [layerNodes indexOfObjectIdenticalTo:node];
      if ((indexes[j] == NSNotFound) || ((j < waitCount) && (layerNodes.count < 2))) {
        valid = NO;
        break;
      }
    }
    if (!valid) {
      free(indexes);
      continue;
    }

    // Move the chain down into the places of the line in the layers below and remove the line from the layers above
    GILayer* __unsafe_unretained* layers = (GILayer * __unsafe_unretained*)malloc(total * sizeof(GILayer*));
    for (NSUInteger j = 0; j < total; ++j) {
      layers[j] = [(GINode*)nodes[j] layer];
    }
    for (NSUInteger j = waitCount; j < total; ++j) {
      GINode* node = nodes[j - waitCount];
      [layers[j] replaceNodeAtIndex:indexes[j] withNode:node];
      node.layer = layers[j];
    }
    for (NSUInteger j = 0; j < waitCount; ++j) {
      [layers[j] removeNodeAtIndex:indexes[j]];
      [layers[j] removeLine:line];
    }
    [chainNode replaceParentAtIndex:0 withNode:forkNode];

    // Drop the dummy nodes from the line and the list of nodes (they are in the part of the list of their original layer)
    if (!removedIndexes) {
      removedIndexes = [[NSMutableIndexSet alloc] init];
    }
    for (NSUInteger j = chainCount; j < total; ++j) {
      GINode* node = nodes[j];
      NSUInteger layerIndex = layers[j].index;
      NSUInteger start = layerNodeOffsets[layerIndex];
      NSUInteger end = (layerIndex + 1 < layerCount) ? layerNodeOffsets[layerIndex + 1] : _nodes.count;
      NSUInteger index = [_nodes indexOfObjectIdenticalTo:node inRange:NSMakeRange(start, end - start)];
      XLOG_DEBUG_CHECK(index != NSNotFound);
      if (index != NSNotFound) {
        [removedIndexes addIndex:index];
      }
    }
    [line removeNodesInRange:NSMakeRange(chainCount, waitCount)];
    _numberOfDummyNodes -= waitCount;
    free(layers);
    free(indexes);
  }

  // Remove the dropped nodes by moving the last nodes into their places, as the order of the list does not matter, going down so the last nodes are kept
  if (removedIndexes) {
    [removedIndexes enumerateIndexesWithOptions:NSEnumerationReverse
                                     usingBlock:^(NSUInteger index, BOOL* stop) {
                                       NSUInteger last = _nodes.count - 1;
                                       if (index != last) {
                                         [_nodes exchangeObjectAtIndex:index withObjectAtIndex:last];
                                       }
                                       [_nodes removeLastObject];
                                     }];
  }
}

#define kStepLookAhead 12

// Branch main lines keep a gap from the previous node for their titles, except with the compact layout where "gap" is the distance between nodes
static inline CGFloat _MinimumNodeX(BOOL compact, BOOL mainLine, CGFloat lastX, CGFloat gap) {
  return (mainLine && !compact) ? lastX + 3 : lastX + gap;
}

// Returns the distance from the previous tip for the tip node of a branch with the compact layout: compact titles are drawn at 45 degrees with their lines
// stacked upwards and only take the room left by the title to their right, so a title one column to the right starts 21 points (30 points of column spacing
// rotated) further down and must have its top line below the first line of the title to its left, as lines are about 13 points apart
static CGFloat _CompactTipGap(GINode* node) {
  GIBranch* branch = node.primaryLine.branch;
  if (branch.tipNode != node) {
    return 1.0;
  }
  // Count the lines of the title as GIGraphView shows them: local branches with their upstreams, other remote branches and tags (ignoring hidden branch names)
  NSUInteger count = branch.localBranches.count + branch.tags.count;
  NSMutableSet* upstreamNames = [NSMutableSet set];
  for (GCHistoryLocalBranch* localBranch in branch.localBranches) {
    NSString* upstreamName = localBranch.upstream.fullName;
    if (upstreamName) {
      [upstreamNames addObject:upstreamName];
    }
  }
  for (GCHistoryRemoteBranch* remoteBranch in branch.remoteBranches) {
    if (![upstreamNames containsObject:remoteBranch.fullName]) {
      ++count;
    }
  }
  return count > 1 ? ceil(((count - 1) * 13.2 + 14.0) / (30.0 * M_SQRT1_2)) : 1.0;
}

// Returns the width of a string in the bold font of the titles from the advances of its characters, which is much faster than laying out the text
// and close enough as kerning only makes text narrower (characters outside ASCII count as the widest character)
static CGFloat _TitleTextWidth(NSString* string) {
  static CGFloat advances[128];
  static CGFloat maxAdvance = 0.0;
  if (maxAdvance == 0.0) {
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem, 13.0, CFSTR("en-US"));  // Same font as the titles in GIGraphView
    UniChar characters[128];
    CGGlyph glyphs[128];
    for (NSUInteger i = 0; i < 128; ++i) {
      characters[i] = (i < 32) ? ' ' : (UniChar)i;
    }
    CTFontGetGlyphsForCharacters(font, characters, glyphs, 128);
    CGSize sizes[128];
    CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, glyphs, sizes, 128);
    for (NSUInteger i = 0; i < 128; ++i) {
      advances[i] = sizes[i].width;
      maxAdvance = MAX(maxAdvance, sizes[i].width);
    }
    CFRelease(font);
  }
  CFStringInlineBuffer buffer;
  CFIndex length = CFStringGetLength((CFStringRef)string);
  CFStringInitInlineBuffer((CFStringRef)string, &buffer, CFRangeMake(0, length));
  CGFloat width = 0.0;
  for (CFIndex i = 0; i < length; ++i) {
    UniChar character = CFStringGetCharacterFromInlineBuffer(&buffer, i);
    width += (character < 128) ? advances[character] : maxAdvance;
  }
  return width;
}

// Returns how many columns right of the tip node of a branch the next tip must be for none of the lines of the compact title of the branch to reach over it:
// as titles are drawn at 45 degrees with their lines stacked straight up, a line of the next title that is level with a line of this title starts
// about 42 points (30 points of column spacing rotated twice) further along it per column, less the line height, so only wide titles are reached
static NSInteger _CompactTitleWidthColumns(GINode* node) {
  GIBranch* branch = node.primaryLine.branch;
  if (branch.tipNode != node) {
    return 0;
  }
  CGFloat width = 0.0;
  for (GCHistoryLocalBranch* localBranch in branch.localBranches) {
    NSString* upstreamName = localBranch.upstream.name;
    width = MAX(width, _TitleTextWidth(localBranch.name) + (upstreamName ? _TitleTextWidth(@" → ") + _TitleTextWidth(upstreamName) : 0.0));
  }
  for (GCHistoryRemoteBranch* remoteBranch in branch.remoteBranches) {
    width = MAX(width, _TitleTextWidth(remoteBranch.name));
  }
  for (GCHistoryTag* tag in branch.tags) {
    width = MAX(width, _TitleTextWidth(tag.name) + _TitleTextWidth(@"[]"));
  }
  return (NSInteger)floor((width + 16.0) / (30.0 * M_SQRT2)) + 1;
}

// Returns the gap between each node of the first layer and the previous one with the compact layout: a title with several lines needs room for its lines
// below the first line of the title to its left, but only if that title is wide enough to reach over it, which is checked for the previous titles too
// as each node is at least one column right of the previous one (the gaps only depend on the order of the nodes, so all passes can use them)
static CGFloat* _CreateCompactTipGaps(NSArray* nodes) {
  NSUInteger count = nodes.count;
  CGFloat* gaps = malloc(MAX(count, 1) * sizeof(CGFloat));
  NSInteger* widths = malloc(MAX(count, 1) * sizeof(NSInteger));
  for (NSUInteger k = 0; k < count; ++k) {
    gaps[k] = 1.0;
    widths[k] = -1;  // Not measured yet
  }
  for (NSUInteger k = 1; k < count; ++k) {
    CGFloat gap = _CompactTipGap(nodes[k]);
    if (gap <= 2.0) {  // Measuring the titles could only save one column at most
      gaps[k] = gap;
      continue;
    }
    CGFloat reach = 1.0;
    for (NSUInteger j = k, distance = 0; (j > 0) && (distance < 16) && (reach < gap); --j, ++distance) {
      if (widths[j - 1] < 0) {
        widths[j - 1] = _CompactTitleWidthColumns(nodes[j - 1]);
      }
      reach = MAX(reach, (CGFloat)(widths[j - 1] - (NSInteger)distance));
    }
    gaps[k] = MIN(gap, reach);
  }
  free(widths);
  return gaps;
}

- (void)_computeNodePositions {
  BOOL compact = (_options & kGIGraphOption_CompactLayout) != 0;

  // Keep the state of each line in a C array indexed by the temporary position of the line, which is much faster than going through the line or branch objects for each node
  typedef struct {
    CGFloat x;
    uint16_t minX[kStepLookAhead];  // Ring buffer
    uint8_t position;
    uint8_t filled;
    uint16_t commitDistance;  // Distance to the closest commit below or 0 if none
    BOOL mainLine;
    BOOL hasCommit;  // Whether the line has shown one of its commits yet
  } LineState;
  NSUInteger lineCount = 0;
  for (GILine* line in _lines) {
    line.x = lineCount++;
  }
  LineState* states = calloc(lineCount, sizeof(LineState));
  for (GIBranch* branch in _branches) {
    GILine* mainLine = branch.mainLine;  // Weak reference
    if (mainLine) {
      states[(NSUInteger)mainLine.x].mainLine = YES;
    }
  }

  // Set each node position to the largest smallest position the next nodes on its line can have in their layers, so a line only steps left if it can stay there for a while,
  // or to an infinite position if the line has no commits in this layer or the next ones, so lines that only connect distant commits stay straight
  // This is done by going up the layers as going along the lines would be slow because their nodes are spread in memory
  CGFloat* tipGaps = (compact && self.layers.count) ? _CreateCompactTipGaps([(GILayer*)self.layers[0] nodes]) : NULL;  // Gaps between the nodes of the first layer for the titles
  for (GILayer* layer in (compact ? self.layers.reverseObjectEnumerator : nil)) {
    CGFloat lastX = 0.0;
    NSUInteger index = 0;
    for (GINode* node in layer.nodes) {
      LineState* state = &states[(NSUInteger)node.primaryLine.x];
      if (index) {
        lastX = _MinimumNodeX(compact, state->mainLine, lastX, (compact && !layer.index) ? tipGaps[index] : 1.0);
      }
      BOOL dummy = node.dummy;
      if (dummy && ((state->commitDistance == 0) || (state->commitDistance > kStepLookAhead))) {
        node.x = CGFLOAT_MAX;
      } else {
        uint16_t x = 0;
        for (NSUInteger k = 0; k < state->filled; ++k) {
          x = MAX(x, state->minX[k]);
        }
        node.x = x;
      }
      state->minX[state->position] = (uint16_t)MIN(lastX, UINT16_MAX);
      state->position = (state->position + 1) % kStepLookAhead;
      state->filled = MIN(state->filled + 1, kStepLookAhead);
      if (!dummy) {
        state->commitDistance = 1;
      } else if (state->commitDistance && (state->commitDistance < UINT16_MAX)) {
        state->commitDistance += 1;
      }
      ++index;
    }
  }

  // With the compact layout, the position and the line of each node are also kept in C arrays for straightening the lines below
  NSArray* layers = self.layers;
  NSUInteger layerCount = layers.count;
  NSUInteger* offsets = NULL;  // Index of the first node of each layer in the arrays
  float* positions = NULL;
  uint32_t* lineIndexes = NULL;
  NSUInteger nodeCount = 0;
  NSUInteger capacity = 0;
  if (compact) {
    offsets = malloc((layerCount + 1) * sizeof(NSUInteger));
  }

  CGFloat maxX = 0.0;
  for (NSUInteger i = 0; i < layerCount; ++i) {
    GILayer* layer = layers[i];
    NSArray* nodes = layer.nodes;
    if (compact) {
      offsets[i] = nodeCount;
      if (nodeCount + nodes.count > capacity) {
        capacity = MAX(2 * capacity, nodeCount + nodes.count + 1024);
        positions = realloc(positions, capacity * sizeof(float));
        lineIndexes = realloc(lineIndexes, capacity * sizeof(uint32_t));
      }
    }

    CGFloat lastX = 0.0;
    NSUInteger index = 0;
    for (GINode* node in nodes) {
      NSUInteger lineIndex = (NSUInteger)node.primaryLine.x;
      if (compact) {
        lineIndexes[nodeCount + index] = (uint32_t)lineIndex;
      }
      if (index) {
        LineState* state = &states[lineIndex];
        CGFloat minX = _MinimumNodeX(compact, state->mainLine, lastX, (compact && !i) ? tipGaps[index] : 1.0);
        CGFloat x = state->x;
        if (x <= minX) {
          x = minX;
        } else if (compact) {
          // Step a pushed line back left by one column (a 45 degree segment) once there is room, unless the next layers would push it right again,
          // but not before the first commit of the line, so virtual tips and lines joining distant commits keep their straight vertical and horizontal parts
          if (state->hasCommit && (node.x <= x - 1)) {
            x -= 1;
          }
        }
        node.x = x;
        state->x = x;
        if (!node.dummy) {
          state->hasCommit = YES;
        }
        maxX = MAX(x, maxX);
        lastX = x;
      } else {
        node.x = 0.0;  // Replace the look-ahead value from above
      }
      if (compact) {
        positions[nodeCount + index] = (float)node.x;
      }
      ++index;
    }
    nodeCount += index;

    layer.y = layer.index;
  }
  if (compact) {
    offsets[layerCount] = nodeCount;
  }

  // Lines start as far left as possible and are pushed right further down by the lines appearing on their left, but stepping left above that only helps
  // if the room is used, so nodes are moved right towards the position of their line in the layer below as far as the next node in their layer allows
  // This is done in two passes over the C arrays that keep the order of the nodes in their layers:
  // - going up the layers and from right to left in each layer so that the next node is already in place, the furthest each node can go is computed
  // - going down the layers and from left to right, each node moves there but at most one column right of its line in the layer above, so lines step at 45 degrees
  if (compact) {
    float* furthestPositions = malloc(MAX(nodeCount, 1) * sizeof(float));
    float* linePositions = malloc(MAX(lineCount, 1) * sizeof(float));  // Position of each line in the previous layer of the pass or -1 if none
    BOOL* changed = calloc(MAX(layerCount, 1), sizeof(BOOL));  // Whether a node of each layer moved
    BOOL* moved = calloc(MAX(nodeCount, 1), sizeof(BOOL));
    BOOL* tipLines = calloc(MAX(lineCount, 1), sizeof(BOOL));  // Whether each line starts at the tip of its branch
    int32_t* tipParentLines = malloc(MAX(lineCount, 1) * sizeof(int32_t));  // Line of the parent in the next layer of each tip that is alone on its line or -1 if none
    for (NSUInteger i = 0; i < lineCount; ++i) {
      tipParentLines[i] = -1;
    }
    NSUInteger lastTipLayer = 0;  // Last layer with a tip alone on its line
    for (GIBranch* branch in _branches) {
      GINode* tipNode = branch.tipNode;
      if (tipNode) {
        GILine* tipLine = tipNode.primaryLine;
        tipLines[(NSUInteger)tipLine.x] = YES;
        NSArray* lineNodes = tipLine.nodes;  // Ends with the node the line joins if any
        if ((lineNodes.count <= 2) && tipNode.parentCount) {
          GINode* parentNode = [tipNode parentAtIndex:0];
          NSUInteger layerIndex = tipNode.layer.index;
          if ((parentNode.layer.index == layerIndex + 1) && (parentNode.primaryLine != tipLine) && ((lineNodes.count == 1) || (lineNodes[1] == parentNode))) {
            tipParentLines[(NSUInteger)tipLine.x] = (int32_t)parentNode.primaryLine.x;
            lastTipLayer = MAX(lastTipLayer, layerIndex);
          }
        }
      }
    }
    uint8_t* raiseDistances = calloc(MAX(lineCount, 1), sizeof(uint8_t));  // Number of layers each line has been raised over to reach its position further down
    for (NSUInteger i = 0; i < lineCount; ++i) {
      linePositions[i] = -1.0f;
    }
    for (NSUInteger i = layerCount; i > 0; --i) {
      NSUInteger first = offsets[i - 1];
      NSUInteger count = offsets[i] - first;
      BOOL tipNodes = (i == 1);  // The first layer keeps the gaps for the titles
      float limit = FLT_MAX;
      for (NSUInteger k = count; k > 0; --k) {
        NSUInteger n = first + k - 1;
        uint32_t line = lineIndexes[n];
        float x = positions[n];
        if (k > 1) {
          // A line is only raised towards where it goes in the next few layers, so long lines keep stepping right where they are pushed instead of leaving a wide gap
          float raised = MIN(linePositions[line], limit);
          if ((raised > x) && (raiseDistances[line] < kStepLookAhead)) {
            x = raised;
            raiseDistances[line] += 1;
          } else {
            raiseDistances[line] = 0;
          }
          limit = x - (tipNodes ? (float)tipGaps[k - 1] : 1.0f);
        } else {
          raiseDistances[line] = 0;
        }
        furthestPositions[n] = x;
        linePositions[line] = x;
      }
    }
    free(raiseDistances);
    BOOL* lineMoved = calloc(MAX(lineCount, 1), sizeof(BOOL));  // Whether the node of each line moved in the previous layer
    NSUInteger lastChanged = NSNotFound;
    for (NSUInteger i = 0; i < lineCount; ++i) {
      linePositions[i] = -1.0f;
    }
    for (NSUInteger i = 0; i < layerCount; ++i) {
      NSUInteger first = offsets[i];
      NSUInteger count = offsets[i + 1] - first;
      BOOL tipNodes = (i == 0);
      float limit = FLT_MAX;  // Going from right to left, the furthest the node can go to stay before the next node, which is already in place
      for (NSUInteger k = count; k > 0; --k) {
        NSUInteger n = first + k - 1;
        uint32_t line = lineIndexes[n];
        float x = positions[n];
        float furthest = MIN(furthestPositions[n], limit);
        BOOL starting = (linePositions[line] < 0.0f);
        BOOL nodeMoved = NO;
        // Only lines starting at a tip are straightened, from the tip down to where they would have stepped anyway, so the steps further down the lines stay where they are
        // A line starting below a merge is not moved either as the link from the merge would not be at 45 degrees
        if ((k > 1) && (furthest > x) && (starting ? (tipNodes || tipLines[line]) : lineMoved[line])) {
          float newX = MAX(x, MIN(furthest, starting ? furthest : linePositions[line] + 1.0f));  // Never left of the original position
          if (newX != x) {
            furthestPositions[n] = x;  // Keep the original position for the pass below
            x = newX;
            positions[n] = x;
            changed[i] = YES;
            moved[n] = YES;
            nodeMoved = YES;
          }
        }
        if (k > 1) {
          limit = x - (tipNodes ? (float)tipGaps[k - 1] : 1.0f);
        }
        linePositions[line] = x;
        lineMoved[line] = nodeMoved;
      }
      if (changed[i]) {
        lastChanged = i;
      }
    }
    // The furthest positions assume that the next nodes in the layers move right as well, which they may not do, so a moved node can end up far right
    // of its line in the layer below: going up from the last layer that changed, moved nodes are brought back to at most one column right of their line below
    // A tip alone on its line has nothing below to follow, so it moves right above its parent in the next layer if there is room for a straight link
    // The tips of the first layer are spread apart for their titles, so lines would bend right below the first layer to close the gaps: going from left to right,
    // the tips move right to their line or parent below as the gaps allow, and this is kept only if it leaves fewer bends and none steeper than 45 degrees
    for (NSUInteger i = 0; i < lineCount; ++i) {
      linePositions[i] = -1.0f;
    }
    for (NSUInteger i = MIN(MAX((lastChanged != NSNotFound) ? lastChanged : 0, lastTipLayer) + 2, layerCount); i > 0; --i) {
      NSUInteger first = offsets[i - 1];
      NSUInteger count = offsets[i] - first;
      BOOL tipNodes = (i == 1);
      float* belowPositions = NULL;  // Position of the line or parent of each node of the first layer in the layer below or -1 if none
      if (tipNodes) {
        belowPositions = malloc(MAX(count, 1) * sizeof(float));
        for (NSUInteger k = 0; k < count; ++k) {
          uint32_t line = lineIndexes[first + k];
          belowPositions[k] = (linePositions[line] >= 0.0f) ? linePositions[line] : ((tipParentLines[line] >= 0) ? linePositions[tipParentLines[line]] : -1.0f);
        }
      }
      float limit = FLT_MAX;
      for (NSUInteger k = count; k > 0; --k) {
        NSUInteger n = first + k - 1;
        uint32_t line = lineIndexes[n];
        float x = positions[n];
        if (k > 1) {
          float below = linePositions[line];
          if (moved[n]) {
            float cap = MIN(limit, (below >= 0.0f) ? below + 1.0f : FLT_MAX);
            if (x > cap) {
              x = MAX(cap, furthestPositions[n]);  // Never left of the original position
              positions[n] = x;
            }
          }
          if ((below < 0.0f) && (tipParentLines[line] >= 0)) {
            float parentX = linePositions[tipParentLines[line]];
            if ((parentX > x) && (parentX <= limit)) {
              x = parentX;
              positions[n] = x;
              moved[n] = YES;
              changed[i - 1] = YES;
            }
          }
          limit = x - (tipNodes ? (float)tipGaps[k - 1] : 1.0f);
        }
        linePositions[line] = x;
      }
      if (tipNodes) {
        NSUInteger oldBends = 0;
        NSUInteger newBends = 0;
        BOOL steep = NO;
        float* candidates = malloc(MAX(count, 1) * sizeof(float));
        float lastX = positions[first];
        for (NSUInteger k = 1; k < count; ++k) {
          NSUInteger n = first + k;
          float below = belowPositions[k];
          float x = MAX(MAX(positions[n], below), lastX + (float)tipGaps[k]);
          if (below >= 0.0f) {
            oldBends += (positions[n] != below);
            newBends += (x != below);
            steep = steep || ((x > below + 1.0f) && (x > positions[n]));
          }
          candidates[k] = x;
          lastX = x;
        }
        if (!steep && (newBends < oldBends)) {
          for (NSUInteger k = 1; k < count; ++k) {
            NSUInteger n = first + k;
            if (candidates[k] != positions[n]) {
              positions[n] = candidates[k];
              moved[n] = YES;
              changed[0] = YES;
            }
          }
        }
        free(candidates);
        free(belowPositions);
      }
    }
    for (NSUInteger i = 0; i < layerCount; ++i) {
      if (changed[i]) {
        NSArray* nodes = [(GILayer*)layers[i] nodes];
        for (NSUInteger n = offsets[i], end = offsets[i + 1]; n < end; ++n) {
          if (moved[n]) {
            [(GINode*)nodes[n - offsets[i]] setX:positions[n]];
          }
        }
      }
    }
    free(lineMoved);
    free(tipParentLines);
    free(tipLines);
    free(moved);
    free(changed);
    free(linePositions);
    free(furthestPositions);
  }
  free(lineIndexes);
  free(positions);
  free(offsets);
  free(tipGaps);

  for (GILine* line in _lines) {
    line.x = states[(NSUInteger)line.x].x;
  }
  free(states);
  _size = CGSizeMake(maxX, self.layers.count - 1);
}

#if __GI_HAS_APPKIT__

- (void)_computeNodeAndLineColors {
  NSArray* colors = [NSColor.gitUpGraphAlternatingBranchColors copy];
  NSUInteger numColors = colors.count;

#if __COLORIZE_BRANCHES__
  CFMutableDictionaryRef dictionary = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
  NSUInteger index = 0;
  for (CFIndex i = 0, count = CFArrayGetCount(_branches); i < count; ++i) {
    GIBranch* branch = CFArrayGetValueAtIndex(_branches, i);
    NSColor* color = colors[index];
    index = (index + 1) % numColors;
    CFDictionarySetValue(dictionary, branch, color);
  }
  for (CFIndex i = 0, count = CFArrayGetCount(_lines); i < count; ++i) {
    GILine* line = CFArrayGetValueAtIndex(_lines, i);
    line.color = CFDictionaryGetValue(dictionary, line.branch);
  }
  CFRelease(dictionary);
#else
  NSUInteger index = 0;
  for (CFIndex i = 0, count = self.lines.count; i < count; ++i) {
    GILine* line = self.lines[i];
    NSColor* color;
    do {
      color = colors[index];
      index = (index + 1) % numColors;
    } while ((line.parentLine.color == color) || (line.childLine.color == color));
    line.color = color;
  }

  // A virtual tip that joins another line at its commit takes the color of that line, so the tip reads as part of it
  for (CFIndex i = 0, count = self.lines.count; i < count; ++i) {
    GILine* line = self.lines[i];
    if (!line.virtual) {
      continue;
    }
    GILine* joinedLine = line.parentLine;
    for (NSUInteger depth = 0; joinedLine.virtual && joinedLine.parentLine && (depth < 16); ++depth) {
      joinedLine = joinedLine.parentLine;
    }
    if (joinedLine) {
      line.color = joinedLine.color;
    }
  }
#endif

  colors = nil;
}

#endif

#if DEBUG

- (void)_validateTopology {
  // Validate nodes - TODO: Find a way to validate "alternateCommit"
  for (CFIndex i = 0, count = self.nodes.count; i < count; ++i) {
    GINode* node = self.nodes[i];
    XLOG_DEBUG_CHECK(node.layer);
    XLOG_DEBUG_CHECK(node.primaryLine);
    XLOG_DEBUG_CHECK(node.commit);
    XLOG_DEBUG_CHECK((node.dummy && (node.parentCount == 1)) || (!node.dummy && (node.parentCount == node.commit.parents.count)));
  }

  // Validate lines
  for (CFIndex i = 0, count = self.lines.count; i < count; ++i) {
    GILine* line = self.lines[i];
    XLOG_DEBUG_CHECK(line.branch);
    NSArray* nodes = line.nodes;
    XLOG_DEBUG_CHECK(nodes.count >= 1);
    XLOG_DEBUG_CHECK(![(GINode*)nodes.firstObject isDummy] || ![[(GINode*)nodes.firstObject commit] isLeaf]);
    XLOG_DEBUG_CHECK(![(GINode*)nodes.lastObject isDummy]);
    for (NSUInteger i2 = 0, count2 = nodes.count; i2 < count2; ++i2) {
      GINode* node = nodes[i2];
      if (i2 == 0) {
        XLOG_DEBUG_CHECK(node.commit.hasReferences || node.commit.leaf || (node.primaryLine == line.childLine) || [_history.HEADCommit isEqualToCommit:node.commit] || [_tipCommits containsObject:node.commit]);
      } else if (i2 == count2 - 1) {
        XLOG_DEBUG_CHECK(node.commit.root || (node.primaryLine == line.parentLine));
      } else {
        XLOG_DEBUG_CHECK(node.primaryLine == line);
      }
    }
  }

  // Validate branches
  for (CFIndex i = 0, count = self.branches.count; i < count; ++i) {
    GIBranch* branch = self.branches[i];
    XLOG_DEBUG_CHECK(branch.mainLine);
    XLOG_DEBUG_CHECK(branch.mainLine.branch == branch);
  }

  // Validate layers - TODO: Find a way to validate lines in layers
  for (CFIndex i = 0, count = self.layers.count; i < count; ++i) {
    GILayer* layer = self.layers[i];
    XLOG_DEBUG_CHECK(layer.index == (NSUInteger)i);
    XLOG_DEBUG_CHECK(layer.nodes.count >= 1);
    XLOG_DEBUG_CHECK([[NSSet setWithArray:layer.lines] count] == layer.lines.count);
  }

  // Make sure HEAD has an associated non-dummy node
  if (_history.HEADCommit) {
    GINode* node = MAP_COMMIT_TO_NODE(_history.HEADCommit);
    if (node) {
      XLOG_DEBUG_CHECK(!node.dummy);
    }
  }

  // Make sure all commits have a non-dummy node associated and that there are no orphan non-dummy nodes
  NSMutableSet* orphanNodes = [NSMutableSet setWithCapacity:self.nodes.count];
  for (CFIndex i = 0, count = self.nodes.count; i < count; ++i) {
    GINode* node = self.nodes[i];
    if (!node.dummy) {
      [orphanNodes addObject:node];
    }
  }
  for (GCHistoryCommit* commit in _history.allCommits) {
    GINode* node = MAP_COMMIT_TO_NODE(commit);
    if (node) {
      XLOG_DEBUG_CHECK(!node.dummy);
      XLOG_DEBUG_CHECK(node.commit == commit);
      [orphanNodes removeObject:node];
    }
  }
  XLOG_DEBUG_CHECK(orphanNodes.count == 0);

  // Make sure global node list matches all line nodes
  NSMutableSet* lineNodes = [NSMutableSet setWithCapacity:self.nodes.count];
  for (CFIndex i = 0, count = self.lines.count; i < count; ++i) {
    GILine* line = self.lines[i];
    [lineNodes addObjectsFromArray:line.nodes];
  }
  XLOG_DEBUG_CHECK([lineNodes isEqualToSet:[NSSet setWithArray:self.nodes]]);

  // Make sure global node list matches all layer nodes
  NSMutableSet* layerNodes = [NSMutableSet setWithCapacity:self.nodes.count];
  for (CFIndex i = 0, count = self.layers.count; i < count; ++i) {
    GILayer* layer = self.layers[i];
    [layerNodes addObjectsFromArray:layer.nodes];
  }
  XLOG_DEBUG_CHECK([layerNodes isEqualToSet:[NSSet setWithArray:self.nodes]]);

  // Make sure all lines are a hierarchy of nodes and end with a non-dummy node
  for (CFIndex i = 0, count = self.lines.count; i < count; ++i) {
    GILine* line = self.lines[i];
    NSArray* nodes = line.nodes;
    NSUInteger index = 0;
    while ([nodes[index] isDummy] && (index < nodes.count - 1)) {
      ++index;
    }
    while (index < nodes.count - 1) {
      GINode* node = nodes[index];
      GINode* nextNode;
      do {
        ++index;
        nextNode = nodes[index];
      } while (nextNode.dummy);
      XLOG_DEBUG_CHECK([node.commit.parents containsObject:nextNode.commit]);
    }
    XLOG_DEBUG_CHECK(![(GINode*)line.nodes.lastObject isDummy]);
  }
}

- (void)_validateStyle {
  // Make sure there are no duplicate node positions
  for (CFIndex i = 0, count = self.layers.count; i < count; ++i) {
    GILayer* layer = self.layers[i];
    NSMutableSet* set = [NSMutableSet set];
    for (GINode* node in layer.nodes) {
      [set addObject:@(node.x)];
    }
    XLOG_DEBUG_CHECK(set.count == layer.nodes.count);
  }

  // Make sure children nodes are above parent nodes
  for (GCHistoryCommit* commit in _history.allCommits) {
    GINode* node = MAP_COMMIT_TO_NODE(commit);
    if (node) {
      for (GCHistoryCommit* childCommit in commit.children) {
        GINode* childNode = MAP_COMMIT_TO_NODE(childCommit);
        if (childNode) {
          XLOG_DEBUG_CHECK(childNode.layer.y < node.layer.y);
        }
      }
    }
  }

  // Make sure all lines have a color and their nodes are laid out upwards
  for (CFIndex i = 0, count = self.lines.count; i < count; ++i) {
    GILine* line = self.lines[i];
#if __GI_HAS_APPKIT__
    XLOG_DEBUG_CHECK(line.color);
#endif
    CGFloat lastY = -HUGE_VAL;
    for (GINode* node in line.nodes) {
      XLOG_DEBUG_CHECK(node.layer.y > lastY);
      lastY = node.layer.y;
    }
  }
}

#endif

- (GINode*)nodeForCommit:(GCHistoryCommit*)commit {
  XLOG_DEBUG_CHECK(commit);
  return MAP_COMMIT_TO_NODE(commit);
}

- (void)walkMainLineForAncestorsOfNode:(GINode*)node usingBlock:(void (^)(GINode* node, BOOL* stop))block {
  while (1) {
    if (node.parentCount) {
      node = [node parentAtIndex:0];
      BOOL stop = NO;
      block(node, &stop);
      if (stop) {
        break;
      }
    } else {
      break;
    }
  }
}

- (void)walkAncestorsOfNode:(GINode*)node
            layerBeginBlock:(void (^)(GILayer* layer, BOOL* stop))beginBlock
             layerNodeBlock:(void (^)(GILayer* layer, GINode* node, BOOL* stop))nodeBlock
              layerEndBlock:(void (^)(GILayer* layer, BOOL* stop))endBlock {
  GC_POINTER_LIST_ALLOCATE(row, 32);
  GC_POINTER_LIST_ALLOCATE(tempRow, 32);

  __block CFIndex index = node.layer.index;
  CFIndex maxIndex = self.layers.count;
  GC_POINTER_LIST_APPEND(row, (__bridge void*)(node));
  while (1) {
    ++index;
    if (index == maxIndex) {
      break;
    }
    GILayer* layer = self.layers[index];
    if (beginBlock) {
      BOOL stop = NO;
      beginBlock(layer, &stop);
      if (stop) {
        goto cleanup;
      }
    }
    GC_POINTER_LIST_FOR_LOOP(row, GINode*, previousNode) {
      for (NSUInteger i = 0, count = previousNode.parentCount; i < count; ++i) {
        GINode* parent = [previousNode parentAtIndex:i];
        XLOG_DEBUG_CHECK(parent.layer == layer);
        if (!GC_POINTER_LIST_CONTAINS(tempRow, (__bridge void*)(parent))) {
          BOOL stop = NO;
          nodeBlock(layer, parent, &stop);
          if (stop) {
            goto cleanup;
          }
          GC_POINTER_LIST_APPEND(tempRow, (__bridge void*)(parent));
        }
      }
    }
    if (endBlock) {
      BOOL stop = NO;
      endBlock(layer, &stop);
      if (stop) {
        goto cleanup;
      }
    }
    if (!GC_POINTER_LIST_COUNT(tempRow)) {
      break;
    }
    GC_POINTER_LIST_SWAP(tempRow, row);
    GC_POINTER_LIST_RESET(tempRow);
  }

cleanup:
  GC_POINTER_LIST_FREE(tempRow);
  GC_POINTER_LIST_FREE(row);
}

- (NSString*)description {
  NSMutableString* description = [[NSMutableString alloc] initWithString:[super description]];
  for (CFIndex i = 0, count = self.layers.count; i < count; ++i) {
    GILayer* layer = self.layers[i];
    [description appendFormat:@"\nLayer %lu", (unsigned long)layer.index];
    for (GINode* node in layer.nodes) {
      [description appendFormat:@"\n [%c] %@ \"%@\" (%@)", node.dummy ? ' ' : 'X', node.commit.shortSHA1, node.commit.summary, node.alternateCommit.shortSHA1];
    }
  }
  return description;
}

@end
