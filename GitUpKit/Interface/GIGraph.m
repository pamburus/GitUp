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

typedef struct {
  CGPoint start, end;
  __unsafe_unretained GILine* line;
} GIConnectorObstacle;

// Compact lanes are separated by at least half a cell. Ignore only numerical
// noise, well below that spacing, when comparing calculated lane coordinates.
static BOOL _CompactCoordinatesEqual(CGFloat a, CGFloat b) {
  return fabs(a - b) < 0.000001;
}

static CGFloat _ConnectorOrientation(CGPoint a, CGPoint b, CGPoint c) {
  return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

// Count proper crossings, excluding shared endpoints. Straight sections through
// waiting nodes are coalesced, so long histories do not multiply the work.
static BOOL _ConnectorSegmentsCross(CGPoint a, CGPoint b, CGPoint c, CGPoint d) {
  if (MAX(a.y, b.y) < MIN(c.y, d.y) || MAX(c.y, d.y) < MIN(a.y, b.y) ||
      MAX(a.x, b.x) < MIN(c.x, d.x) || MAX(c.x, d.x) < MIN(a.x, b.x)) return NO;
  return _ConnectorOrientation(a, b, c) * _ConnectorOrientation(a, b, d) < -0.0001 &&
         _ConnectorOrientation(c, d, a) * _ConnectorOrientation(c, d, b) < -0.0001;
}

@implementation GIGraph {
  GINode* __unsafe_unretained* _mapping;
  NSMutableArray* _branches;
  NSMutableArray* _layers;
  NSMutableArray* _lines;
  NSMutableArray* _nodes;
  NSMutableArray* _nodesWithReferences;
  NSDictionary<NSNumber*, GIBranch*>* _compactCommitBranches;
  NSDictionary<NSNumber*, NSNumber*>* _compactMinimumRows;
}

- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options {
  return [self initWithHistory:history options:options tipCommits:nil];
}

- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options tipCommits:(NSArray<GCHistoryCommit*>*)tipCommits {
  if ((self = [super init])) {
    _history = history;
    _options = options;
    _tipCommits = [tipCommits copy];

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
    if (_options & kGIGraphOption_CompactLayout) [self _relaxCompactCommitRows];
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

- (void)_generateGraph {
  NSTimeInterval staleTime = [NSDate timeIntervalSinceReferenceDate] - kGIGraphStaleBranchInterval;
  GCOrderedSet* tips = [[GCOrderedSet alloc] init];
  NSMutableSet* upstreamTips = [[NSMutableSet alloc] init];
  GC_POINTER_LIST_ALLOCATE(skipList, 32);
  GC_POINTER_LIST_ALLOCATE(newSkipList, 32);
  BOOL* skipped = NULL;
  if (!_tipCommits && (_options & (kGIGraphOption_SkipStaleBranchTips | kGIGraphOption_SkipStandaloneTagTips | kGIGraphOption_SkipStandaloneRemoteBranchTips))) {
    skipped = (BOOL*)calloc(_history.nextAutoIncrementID, sizeof(BOOL));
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

  // Re-sort all tips in descending chronological order (this ensures virtual tips will be on the rightside of the tips descending from the same commits)
  if (_options & kGIGraphOption_ShowVirtualTips) {
    tipsArray = [tipsArray sortedArrayUsingSelector:@selector(reverseTimeCompare:)];
  }

  // Create initial layer made of tips
  GILayer* layer = [[GILayer alloc] initWithIndex:self.layers.count];
  @autoreleasepool {
    for (GCHistoryCommit* commit in tipsArray) {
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
      [layer addNode:node];
      [line addNode:node];
    }
  }
  [_layers addObject:layer];

  // Add next layers following commit parent hierarchy
  GILayer* previousLayer = layer;
  while (1) {
    @autoreleasepool {
      // Create a new empty layer
      layer = [[GILayer alloc] initWithIndex:self.layers.count];

      // Iterate over nodes from previous layer
      for (GINode* previousNode in previousLayer.nodes) {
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

          // Local bend relaxation can postpone real commits into waiting rows.
          ready = ready && (_compactMinimumRows[@(commit.autoIncrementID)].unsignedIntegerValue <= layer.index);

          // Create new node (dummy if the commit is not ready)
          GINode* node;
          if (ready) {
            node = [[GINode alloc] initWithLayer:layer primaryLine:line commit:commit dummy:NO alternateCommit:nil];
            MAP_COMMIT_TO_NODE(commit) = node;  // Associate node with commit
          } else {
            node = [[GINode alloc] initWithLayer:layer primaryLine:line commit:commit dummy:YES alternateCommit:alternateCommit];
            ++_numberOfDummyNodes;
          }
          [_nodes addObject:node];
          [layer addNode:node];
          [line addNode:node];

          return node;
        };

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
      }

      // If new layer is empty, we're done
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
      XLOG_DEBUG_CHECK(found || _compactMinimumRows);
#endif

      // Save new layer
      [_layers addObject:layer];
      previousLayer = layer;
    }
  }

  if (skipped) {
    free(skipped);
  }
  GC_POINTER_LIST_FREE(newSkipList);
  GC_POINTER_LIST_FREE(skipList);
}

// Delay only a side path with spare rows before its fixed parent history.
// Rebuild the dummy chains as well: hit testing and ancestor traversal rely on
// every parent link advancing exactly one layer, even across a stretched bend.
- (void)_relaxCompactCommitRows {
  NSMutableDictionary<NSNumber*, NSNumber*>* rows = [NSMutableDictionary dictionary];
  for (GINode* node in _nodes) {
    if (!node.dummy) rows[@(node.commit.autoIncrementID)] = @(node.layer.index);
  }
  BOOL changed = NO;
  for (GILine* line in _lines) {
    NSArray<GINode*>* nodes = line.nodes;
    GINode* source = nodes.firstObject;
    if (source.dummy || source.primaryLine == line || line.branchMainLine) continue;
    NSMutableArray<GINode*>* movable = [NSMutableArray array];
    NSMutableSet<NSNumber*>* members = [NSMutableSet set];
    for (NSUInteger i = 1; i < nodes.count; ++i) {
      GINode* node = nodes[i];
      if (node.dummy) continue;
      if (node.primaryLine != line) break;
      [movable addObject:node];
      [members addObject:@(node.commit.autoIncrementID)];
    }
    GINode* first = movable.firstObject;
    if (!first) continue;
    NSInteger sourceRow = rows[@(source.commit.autoIncrementID)].integerValue;
    NSInteger firstRow = rows[@(first.commit.autoIncrementID)].integerValue;
    CGFloat requiredRows = ceil(fabs(first.x - source.x));
    NSInteger shift = (NSInteger)requiredRows - (firstRow - sourceRow);
    if (shift <= 0) continue;
    // All external parents stay fixed. Their waiting rows bound how far the
    // entire adjacent sequence may move without changing any relationship.
    for (GINode* node in movable) {
      NSInteger row = rows[@(node.commit.autoIncrementID)].integerValue;
      for (GCHistoryCommit* parent in node.commit.parents) {
        NSNumber* key = @(parent.autoIncrementID);
        if (![members containsObject:key] && rows[key]) {
          shift = MIN(shift, rows[key].integerValue - row - 1);
        }
      }
    }
    if (shift <= 0) continue;
    for (GINode* node in movable) {
      NSNumber* key = @(node.commit.autoIncrementID);
      rows[key] = @(rows[key].integerValue + shift);
    }
    changed = YES;
  }
  if (!changed) return;
  _compactMinimumRows = rows;
  memset(_mapping, 0, _history.nextAutoIncrementID * sizeof(GINode*));
  _branches = [NSMutableArray array];
  _layers = [NSMutableArray array];
  _lines = [NSMutableArray array];
  _nodes = [NSMutableArray array];
  _nodesWithReferences = [NSMutableArray array];
  _numberOfDummyNodes = 0;
  [self _generateGraph];
  _compactMinimumRows = nil;
  [self _computeNodePositions];
#if DEBUG
  [self _validateTopology];
#endif
}

- (void)_computeNodePositions {
  if (_options & kGIGraphOption_CompactLayout) {
    [self _computeCompactNodePositions];
    return;
  }
  CGFloat maxX = 0.0;
  for (CFIndex i = 0, count = self.layers.count; i < count; ++i) {
    GILayer* layer = self.layers[i];

    CGFloat lastX = 0.0;
    NSUInteger index = 0;
    for (GINode* node in layer.nodes) {
      if (index) {
        CGFloat x = node.primaryLine.x;
        if (node.primaryLine.branchMainLine) {
          lastX += 2;
        }
        if (x <= lastX) {
          x = lastX + 1;
        }
        node.x = x;
        node.primaryLine.x = x;
        maxX = MAX(x, maxX);
        lastX = x;
      }
      ++index;
    }

    layer.y = layer.index;
  }
  _size = CGSizeMake(maxX, self.layers.count - 1);
}

// First-parent length describes continuity, rather than the size of merged history.
// Memoize it iteratively so large repositories don't require recursive walks.
- (void)_computeCompactNodePositions {
  NSUInteger spacing = 4;
  while (1) {
    @autoreleasepool {
      if ([self _computeCompactNodePositionsWithSpacing:spacing]) {
        return;
      }
    }
    // Release temporary ancestry and occupancy tables before retrying. Doubling
    // bounds the number of complete passes for crowded integration corridors.
    spacing *= 2;
  }
}

- (BOOL)_computeCompactNodePositionsWithSpacing:(NSUInteger)spacing {
  if (!_layers.count) {
    _size = CGSizeZero;
    return YES;
  }
  NSMutableDictionary<NSNumber*, NSNumber*>* lengths = [NSMutableDictionary dictionary];
  for (GIBranch* branch in _branches) {
    GCHistoryCommit* commit = [(GINode*)branch.mainLine.nodes.firstObject commit];
    NSMutableArray<GCHistoryCommit*>* path = [NSMutableArray array];
    while (commit && !lengths[@(commit.autoIncrementID)]) {
      [path addObject:commit];
      commit = commit.parents.firstObject;
    }
    NSUInteger length = commit ? [lengths[@(commit.autoIncrementID)] unsignedIntegerValue] : 0;
    for (GCHistoryCommit* ancestor in path.reverseObjectEnumerator) {
      lengths[@(ancestor.autoIncrementID)] = @(++length);
    }
  }
  NSString* (^identity)(GIBranch*) = ^NSString*(GIBranch* branch) {
    GCHistoryCommit* tip = [(GINode*)branch.mainLine.nodes.firstObject commit];
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (GCReference* reference in tip.localBranches) {
      [names addObject:reference.fullName];
    }
    for (GCReference* reference in tip.remoteBranches) {
      [names addObject:reference.fullName];
    }
    return [names sortedArrayUsingSelector:@selector(compare:)].firstObject ?: tip.SHA1;
  };
  NSArray<GIBranch*>* rankedBranches = [_branches sortedArrayUsingComparator:^NSComparisonResult(GIBranch* first, GIBranch* second) {
    GCHistoryCommit* a = [(GINode*)first.mainLine.nodes.firstObject commit];
    GCHistoryCommit* b = [(GINode*)second.mainLine.nodes.firstObject commit];
    NSComparisonResult result = [lengths[@(b.autoIncrementID)] compare:lengths[@(a.autoIncrementID)]];
    return result == NSOrderedSame ? [identity(first) compare:identity(second)] : result;
  }];

  // Local branches are the visible trunks. Remote-only tips sharing their
  // ancestry are side paths, not extra permanent lanes between those trunks.
  NSMutableArray<GIBranch*>* branches = [NSMutableArray array];
  NSMutableArray<GIBranch*>* satellites = [NSMutableArray array];
  NSMutableSet<NSNumber*>* trunkCommits = [NSMutableSet set];
  NSMutableDictionary<NSNumber*, GCHistoryCommit*>* satelliteAnchors = [NSMutableDictionary dictionary];
  for (GIBranch* branch in rankedBranches) {
    GCHistoryCommit* tip = [(GINode*)branch.mainLine.nodes.firstObject commit];
    if (tip.localBranches.count) {
      [branches addObject:branch];
      for (GCHistoryCommit* commit = tip; commit && ![trunkCommits containsObject:@(commit.autoIncrementID)]; commit = commit.parents.firstObject) {
        [trunkCommits addObject:@(commit.autoIncrementID)];
      }
    }
  }
  for (GIBranch* branch in rankedBranches) {
    if ([branches containsObject:branch]) {
      continue;
    }
    GCHistoryCommit* tip = [(GINode*)branch.mainLine.nodes.firstObject commit];
    GCHistoryCommit* ancestor = tip;
    while (ancestor && ![trunkCommits containsObject:@(ancestor.autoIncrementID)]) {
      ancestor = ancestor.parents.firstObject;
    }
    if (ancestor) {
      [satellites addObject:branch];
      satelliteAnchors[@(tip.autoIncrementID)] = ancestor;
    } else {
      // A remote-only repository or unrelated history still needs a trunk.
      [branches addObject:branch];
      for (GCHistoryCommit* commit = tip; commit && ![trunkCommits containsObject:@(commit.autoIncrementID)]; commit = commit.parents.firstObject) {
        [trunkCommits addObject:@(commit.autoIncrementID)];
      }
    }
  }
  [branches sortUsingComparator:^NSComparisonResult(GIBranch* a, GIBranch* b) {
    return [@([rankedBranches indexOfObject:a]) compare:@([rankedBranches indexOfObject:b])];
  }];

  // Claim first-parent ancestry from the longest trunk first. Shared ancestors
  // have one position even when several references lead to the same history.
  NSMutableDictionary<NSNumber*, NSNumber*>* owners = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSNumber*, GIBranch*>* owningBranches = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSNumber*, NSMutableIndexSet*>* occupied = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSNumber*, NSMutableIndexSet*>* crossings = [NSMutableDictionary dictionary];
  for (GIBranch* branch in branches) {
    GCHistoryCommit* commit = branch.tipNode.commit;
    while (commit && !owningBranches[@(commit.autoIncrementID)]) {
      owningBranches[@(commit.autoIncrementID)] = branch;
      commit = commit.parents.firstObject;
    }
  }
  // Pure local topic paths sharing a trunk follow their fork order. Their
  // exclusive commit count must not make a newer fork cross an older topic.
  // Keep ownership and integration paths in their existing ranked order.
  NSMutableDictionary<NSValue*, NSMutableArray<GIBranch*>*>* siblingTopics = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSValue*, GCHistoryCommit*>* topicForks = [NSMutableDictionary dictionary];
  for (GIBranch* branch in branches) {
    GCHistoryCommit* commit = branch.tipNode.commit;
    BOOL pureTopic = owningBranches[@(commit.autoIncrementID)] == branch;
    while (commit && owningBranches[@(commit.autoIncrementID)] == branch) {
      if (commit.parents.count != 1) {
        pureTopic = NO;
        break;
      }
      commit = commit.parents.firstObject;
    }
    if (pureTopic && commit) {
      NSValue* ownerKey = [NSValue valueWithNonretainedObject:owningBranches[@(commit.autoIncrementID)]];
      if (!siblingTopics[ownerKey]) {
        siblingTopics[ownerKey] = [NSMutableArray array];
      }
      [siblingTopics[ownerKey] addObject:branch];
      topicForks[[NSValue valueWithNonretainedObject:branch]] = commit;
    }
  }
  NSMutableArray<GIBranch*>* displayBranches = [branches mutableCopy];
  for (NSArray<GIBranch*>* siblings in siblingTopics.allValues) {
    NSArray<GIBranch*>* ordered = [siblings sortedArrayUsingComparator:^NSComparisonResult(GIBranch* a, GIBranch* b) {
      GCHistoryCommit* first = topicForks[[NSValue valueWithNonretainedObject:a]];
      GCHistoryCommit* second = topicForks[[NSValue valueWithNonretainedObject:b]];
      NSComparisonResult result = [lengths[@(second.autoIncrementID)] compare:lengths[@(first.autoIncrementID)]];
      return result == NSOrderedSame ? [@([branches indexOfObject:a]) compare:@([branches indexOfObject:b])] : result;
    }];
    for (NSUInteger i = 0; i < siblings.count; ++i) {
      displayBranches[[branches indexOfObject:siblings[i]]] = ordered[i];
    }
  }
  NSUInteger projectedTipCount = 0;
  for (GIBranch* branch in rankedBranches) {
    if (branch.mainLine.virtual && owningBranches[@(branch.tipNode.commit.autoIncrementID)] && (owningBranches[@(branch.tipNode.commit.autoIncrementID)] != branch)) {
      ++projectedTipCount;
    }
  }
  // Ancestor projections also share the top rows with remote tips.
  // Budget up to three cells each (tip plus multiline-label padding). The
  // final empty-column pass removes any capacity that is not actually used.
  CGFloat trunkOrigin = 1 + satellites.count + 3 * projectedTipCount;
  NSUInteger trunk = 0;
  for (GIBranch* branch in displayBranches) {
    branch.mainLine.x = trunkOrigin + trunk++ * spacing;
  }
  for (NSNumber* key in owningBranches) {
    owners[key] = @(owningBranches[key].mainLine.x);
  }
  void (^reserve)(CGFloat, NSUInteger) = ^(CGFloat lane, NSUInteger layer) {
    NSNumber* key = @(lane);
    NSMutableIndexSet* rows = occupied[key];
    if (!rows) {
      rows = [NSMutableIndexSet indexSet];
      occupied[key] = rows;
    }
    [rows addIndex:layer];
  };
  for (GINode* node in _nodes) {
    NSNumber* owner = owners[@(node.commit.autoIncrementID)];
    if (!node.dummy && owner) {
      node.x = owner.doubleValue;
      reserve(node.x, node.layer.index);
    }
  }

  // A ref whose commit already belongs to another first-parent trunk
  // only needs a nearby projected tip, not a separate far-away trunk column.
  NSMutableDictionary<NSNumber*, GCHistoryCommit*>* projectedTipAnchors = [NSMutableDictionary dictionary];
  for (GIBranch* branch in rankedBranches) {
    GCHistoryCommit* tip = branch.tipNode.commit;
    NSNumber* owner = owners[@(tip.autoIncrementID)];
    if (branch.mainLine.virtual && owner && (owningBranches[@(tip.autoIncrementID)] != branch)) {
      projectedTipAnchors[@(tip.autoIncrementID)] = tip;
    }
  }

  // Multiple distinct reference rows need one extra cell between tips.
  // A local name and its upstream share one row in compact mode.
  NSMutableSet<NSNumber*>* titlePaddingColumns = [NSMutableSet set];
  NSMutableSet<NSNumber*>* multilineTipCommits = [NSMutableSet set];
  for (GIBranch* branch in rankedBranches) {
    NSMutableSet<NSString*>* displayedUpstreams = [NSMutableSet set];
    NSUInteger rows = branch.localBranches.count + branch.tags.count;
    for (GCHistoryLocalBranch* local in branch.localBranches) {
      if (local.upstream) {
        [displayedUpstreams addObject:local.upstream.fullName];
      }
    }
    for (GCHistoryRemoteBranch* remote in branch.remoteBranches) {
      if (![displayedUpstreams containsObject:remote.fullName]) {
        ++rows;
      }
    }
    if (rows > 1) {
      [multilineTipCommits addObject:@(branch.tipNode.commit.autoIncrementID)];
      if (projectedTipAnchors[@(branch.tipNode.commit.autoIncrementID)] || ![branches containsObject:branch]) {
        continue;
      }
      reserve(branch.mainLine.x - 1, branch.tipNode.layer.index);
      [titlePaddingColumns addObject:@(branch.mainLine.x - 1)];
    }
  }

  // Keep remote paths with shared exclusive ancestry together, so their
  // sibling tips can use the two sides of that path before unrelated topics.
  NSMutableDictionary<NSNumber*, NSNumber*>* remoteFamilies = [NSMutableDictionary dictionary];
  NSMutableArray<NSMutableArray<GIBranch*>*>* satelliteGroups = [NSMutableArray array];
  for (GIBranch* branch in satellites) {
    GCHistoryCommit* commit = branch.tipNode.commit;
    NSMutableArray<NSNumber*>* path = [NSMutableArray array];
    NSNumber* family = nil;
    while (commit && !owners[@(commit.autoIncrementID)]) {
      NSNumber* key = @(commit.autoIncrementID);
      family = remoteFamilies[key];
      if (family) {
        break;
      }
      [path addObject:key];
      commit = commit.parents.firstObject;
    }
    if (!family) {
      family = @(satelliteGroups.count);
      [satelliteGroups addObject:[NSMutableArray array]];
    }
    for (NSNumber* key in path) {
      remoteFamilies[key] = family;
    }
    [satelliteGroups[family.unsignedIntegerValue] addObject:branch];
  }

  // Allocate a whole path at once. Reuse a lane when its previous path ends,
  // instead of pushing that lane and every following path farther right.
  NSMutableArray<GILine*>* lines = [NSMutableArray array];
  NSMutableArray<NSArray<GIBranch*>*>* sideGroups = [NSMutableArray array];
  NSMutableSet<GIBranch*>* relatedSatellites = [NSMutableSet set];
  for (GIBranch* branch in rankedBranches) {
    GCHistoryCommit* anchor = projectedTipAnchors[@(branch.tipNode.commit.autoIncrementID)];
    if (anchor) {
      [sideGroups addObject:@[ branch ]];
    }
  }
  for (NSArray<GIBranch*>* group in satelliteGroups) {
    if (group.count > 1) {
      [relatedSatellites addObjectsFromArray:group];
    }
    NSMutableArray<GIBranch*>* remaining = [NSMutableArray array];
    for (GIBranch* branch in group) {
      if (!projectedTipAnchors[@(branch.tipNode.commit.autoIncrementID)]) {
        [remaining addObject:branch];
      }
    }
    if (remaining.count) {
      [sideGroups addObject:remaining];
    }
  }
  BOOL (^joinsAncestorFan)(GCHistoryCommit*) = ^BOOL(GCHistoryCommit* anchor) {
    GIBranch* owner = owningBranches[@(anchor.autoIncrementID)];
    NSUInteger youngest = 0;
    NSUInteger oldest = NSUIntegerMax;
    for (GIBranch* branch in branches) {
      GCHistoryCommit* tip = projectedTipAnchors[@(branch.tipNode.commit.autoIncrementID)];
      if (tip && owningBranches[@(tip.autoIncrementID)] == owner) {
        NSUInteger length = [lengths[@(tip.autoIncrementID)] unsignedIntegerValue];
        oldest = MIN(oldest, length);
        youngest = MAX(youngest, length);
      }
    }
    NSUInteger attachment = [lengths[@(anchor.autoIncrementID)] unsignedIntegerValue];
    NSUInteger trunkTip = [lengths[@(owner.tipNode.commit.autoIncrementID)] unsignedIntegerValue];
    // A direct continuation of the trunk tip also belongs inside its older
    // virtual refs, even when only one such marker is displayed.
    return (oldest < youngest && attachment >= oldest && attachment <= youngest) ||
        (oldest != NSUIntegerMax && attachment == trunkTip);
  };
  // Order real side paths and virtual prefixes by their attachment to shared
  // history. Older projected refs must not push a newer fork to the outside.
  [sideGroups sortUsingComparator:^NSComparisonResult(NSArray<GIBranch*>* a, NSArray<GIBranch*>* b) {
    GCHistoryCommit* first = a.firstObject.tipNode.commit;
    GCHistoryCommit* second = b.firstObject.tipNode.commit;
    first = projectedTipAnchors[@(first.autoIncrementID)] ?: satelliteAnchors[@(first.autoIncrementID)];
    second = projectedTipAnchors[@(second.autoIncrementID)] ?: satelliteAnchors[@(second.autoIncrementID)];
    NSComparisonResult result = [lengths[@(second.autoIncrementID)] compare:lengths[@(first.autoIncrementID)]];
    return result == NSOrderedSame ? [@([rankedBranches indexOfObject:a.firstObject]) compare:@([rankedBranches indexOfObject:b.firstObject])] : result;
  }];
  for (GIBranch* branch in branches) {
    if (!projectedTipAnchors[@(branch.tipNode.commit.autoIncrementID)]) {
      [lines addObject:branch.mainLine];
    }
  }
  NSMutableArray<GILine*>* integrations = [NSMutableArray array];
  NSMutableArray<GILine*>* features = [NSMutableArray array];
  NSMutableArray<GILine*>* continuations = [NSMutableArray array];
  for (GILine* line in _lines) {
    if (!line.branchMainLine) {
      GINode* child = line.nodes.firstObject;
      NSNumber* source = owners[@(child.commit.autoIncrementID)];
      if (!source) {
        [continuations addObject:line];
        continue;
      }
      GINode* attachment = line.nodes.lastObject;
      NSNumber* ancestorOwner = owners[@(attachment.commit.autoIncrementID)];
      BOOL integration = ancestorOwner && ![ancestorOwner isEqualToNumber:source];
      for (GINode* node in line.nodes) {
        if ((node.primaryLine == line) && !node.dummy) {
          for (NSUInteger i = 1; i < node.commit.parents.count; ++i) {
            GCHistoryCommit* parent = node.commit.parents[i];
            NSNumber* owner = owners[@(parent.autoIncrementID)];
            if (owner && ![owner isEqualToNumber:source]) {
              integration = YES;
            }
          }
        }
      }
      [(integration ? integrations : features) addObject:line];
    }
  }
  // Reserve nearby lanes for closed spin-offs before routing longer merges.
  [lines addObjectsFromArray:features];
  [lines addObjectsFromArray:integrations];
  // Place the waiting prefixes of these integrations before optional virtual
  // markers, so the markers can remain outside the actual merge connections.
  NSMutableArray<GILine*>* laterContinuations = [NSMutableArray array];
  for (GILine* line in continuations) {
    GINode* child = line.nodes.firstObject;
    if ([integrations containsObject:child.primaryLine]) {
      [lines addObject:line];
    } else {
      [laterContinuations addObject:line];
    }
  }
  for (NSArray<GIBranch*>* group in sideGroups) {
    for (GIBranch* branch in group) {
      if (![lines containsObject:branch.mainLine]) {
        [lines addObject:branch.mainLine];
      }
    }
  }
  [lines addObjectsFromArray:laterContinuations];
  NSMutableSet<GILine*>* positionedLines = [NSMutableSet set];
  for (GILine* line in lines) {
    GINode* tipNode = line.nodes.firstObject;
    GCHistoryCommit* projectedTipAnchor = line.branchMainLine ? projectedTipAnchors[@(tipNode.commit.autoIncrementID)] : nil;
    GCHistoryCommit* satelliteAnchor = projectedTipAnchor ?: (line.branchMainLine ? satelliteAnchors[@(tipNode.commit.autoIncrementID)] : nil);
    BOOL ancestorFan = projectedTipAnchor || (satelliteAnchor && ![relatedSatellites containsObject:line.branch] && joinsAncestorFan(satelliteAnchor));
    BOOL projectedLabelPadding = line.branchMainLine && [multilineTipCommits containsObject:@(tipNode.commit.autoIncrementID)];
    if (line.branchMainLine && !satelliteAnchor) {
      // The original drawing line can belong to a different branch than its
      // real commits after shared ancestry is claimed. Keep dummy waits with
      // the preceding real commit instead of sending them back to its old lane.
      CGFloat lane = line.x;
      for (GINode* node in line.nodes) {
        if (!node.dummy) {
          lane = node.x;
        } else if (node.primaryLine == line) {
          node.x = lane;
          reserve(lane, node.layer.index);
        }
      }
      [positionedLines addObject:line];
      continue;
    }
    GINode* satelliteAttachment = satelliteAnchor ? MAP_COMMIT_TO_NODE(satelliteAnchor) : nil;
    if (satelliteAnchor) {
      // Attach to the nearest already positioned shared path, which can be
      // another remote branch rather than the original local trunk.
      for (GINode* node in line.nodes) {
        if (!node.dummy && (owners[@(node.commit.autoIncrementID)] ||
            ((node.primaryLine != line) && [positionedLines containsObject:node.primaryLine]))) {
          satelliteAttachment = node;
          break;
        }
      }
    }
    NSMutableArray<GINode*>* path = [NSMutableArray array];
    NSUInteger start = NSNotFound;
    NSUInteger end = 0;
    BOOL reachedTrunk = NO;
    CGFloat sharedLane = 0;
    for (GINode* node in line.nodes) {
      if (satelliteAnchor && !node.dummy && (reachedTrunk || (node == satelliteAttachment))) {
        reachedTrunk = YES;
        sharedLane = node.x;
      }
      if (reachedTrunk) {
        if (node.dummy && (node.primaryLine == line)) {
          node.x = sharedLane;
          reserve(sharedLane, node.layer.index);
        }
        continue;
      }
      if ((node.primaryLine == line) && (node.dummy || !owners[@(node.commit.autoIncrementID)])) {
        [path addObject:node];
        start = MIN(start, node.layer.index);
        end = MAX(end, node.layer.index);
      }
    }
    if (!path.count) {
      continue;
    }
    BOOL needsSideRoom = NO;
    NSRange sideRoomRange = NSMakeRange(0, 0);
    if (satelliteAnchor) {
      for (GINode* node in path) {
        if (!node.dummy && (node != tipNode) && satelliteAnchors[@(node.commit.autoIncrementID)] &&
            (node.commit.children.count > 1)) {
          needsSideRoom = YES;
          // Sibling tips only need space above this shared fork, not beside
          // the entire older first-parent history below it.
          sideRoomRange = NSMakeRange(tipNode.layer.index, node.layer.index - tipNode.layer.index);
          break;
        }
      }
    }
    CGFloat preferred = line.x;
    CGFloat lower = 0;
    CGFloat upper = CGFLOAT_MAX;
    BOOL spinOff = NO;
    CGFloat sourceLane = 0;
    if (satelliteAnchor) {
      CGFloat trunkLane = [owners[@(satelliteAnchor.autoIncrementID)] doubleValue];
      sourceLane = satelliteAttachment.x;
      preferred = sourceLane;
      spinOff = YES;
      if (!ancestorFan) {
        if (_CompactCoordinatesEqual(trunkLane, trunkOrigin)) {
          upper = trunkLane - 1;
        } else {
          lower = trunkLane + 1;
        }
      } else {
        // Ancestor prefixes form an ordered fan on the left of their trunk.
        // Alternating sides here would interleave older and newer tips.
        upper = sourceLane - 1;
        if (projectedLabelPadding) {
          lower = 1;
        }
      }
      // A remote merge connecting two trunks belongs in their short merge
      // corridor, not among ordinary open topics on the outside.
      NSNumber* incoming = nil;
      for (GINode* node in path) {
        if (!node.dummy) {
          for (NSUInteger i = 1; i < node.commit.parents.count; ++i) {
            NSNumber* parentLane = owners[@([node.commit.parents[i] autoIncrementID])];
            if (parentLane && !_CompactCoordinatesEqual(parentLane.doubleValue, trunkLane)) {
              incoming = parentLane;
              break;
            }
          }
        }
        if (incoming) {
          break;
        }
      }
      if (incoming) {
        spinOff = NO;
        sourceLane = trunkLane;
        preferred = floor((trunkLane + incoming.doubleValue) / 2);
        lower = MIN(trunkLane, incoming.doubleValue) + 1;
        upper = MAX(trunkLane, incoming.doubleValue) - 1;
      }
    } else if (!line.branchMainLine) {
      GINode* child = line.nodes.firstObject;
      NSNumber* sourceOwner = owners[@(child.commit.autoIncrementID)];
      CGFloat source = sourceOwner ? sourceOwner.doubleValue : child.x;
      sourceLane = source;
      preferred = source + 1;
      NSNumber* incoming = nil;
      // Preparation commits stay with the integration path that contains them.
      for (GINode* node in path) {
        if (!node.dummy && node.commit.parents.count > 1) {
          for (NSUInteger i = 1; i < node.commit.parents.count; ++i) {
            GCHistoryCommit* parent = node.commit.parents[i];
            NSNumber* owner = owners[@(parent.autoIncrementID)];
            if (owner && !_CompactCoordinatesEqual(owner.doubleValue, source)) {
              incoming = owner;
              break;
            }
          }
        }
        if (incoming) {
          break;
        }
      }
      if (!incoming && sourceOwner) {
        // A side path may reach another trunk through ordinary first-parent
        // commits, without containing an intermediate merge of its own.
        GINode* attachment = line.nodes.lastObject;
        NSNumber* ancestorOwner = owners[@(attachment.commit.autoIncrementID)];
        if (ancestorOwner && !_CompactCoordinatesEqual(ancestorOwner.doubleValue, source)) {
          incoming = ancestorOwner;
        }
      }
      if (incoming) {
        preferred = (source + incoming.doubleValue) / 2;
        preferred = floor(preferred);
        lower = MIN(source, incoming.doubleValue) + 1;
        upper = MAX(source, incoming.doubleValue) - 1;
      } else if (!sourceOwner) {
        // A connector continuing an integration path is not an independent feature.
        preferred = source + 1;
        lower = 0;
      } else {
        spinOff = YES;
        // Search left and right at equal distance from the owning trunk.
        preferred = source;
      }
    }
    CGFloat lane = preferred;
    NSRange range = NSMakeRange(start, end - start + 1);
    if (spinOff) {
      GINode* first = line.nodes.firstObject;
      GINode* last = satelliteAnchor ? satelliteAttachment : line.nodes.lastObject;
      // Endpoints occupy the trunk, not this side lane. Two consecutive
      // spin-offs can share a trunk commit and reuse the same side without
      // their curved connections overlapping.
      NSUInteger firstRow = first.layer.index + (satelliteAnchor ? 0 : 1);
      range = NSMakeRange(firstRow, last.layer.index - firstRow);
    }
    NSUInteger searchLimit = 2 * (occupied.count + trunk * spacing + 2);
    for (NSUInteger distance = 0;; ++distance) {
      if (!spinOff && (upper < CGFLOAT_MAX) && (distance > 2 * spacing * trunk)) {
        // More concurrent integrations need more room between trunks, not a
        // staircase spilling into outer feature lanes. This retry is bounded
        // by the maximum number of simultaneously active paths.
        return NO;
      }
      // Dense multi-way forks may need nested routes. Try strictly disjoint
      // routes first, then the nearest free track; never search indefinitely.
      BOOL nested = (spinOff && ancestorFan) || (spinOff && (distance >= searchLimit));
      BOOL relaxSideRoom = spinOff && (distance >= 2 * searchLimit);
      NSUInteger searchDistance = relaxSideRoom ? distance - 2 * searchLimit : ((nested && !ancestorFan) ? distance - searchLimit : distance);
      CGFloat candidate = spinOff ? sourceLane + (CGFloat)(searchDistance / 2 + 1) * (searchDistance % 2 ? 1 : -1)
                                 : preferred + (CGFloat)((distance + 1) / 2) * (distance % 2 ? 1 : -1);
      if ((candidate < lower) || (candidate > upper)) {
        continue;
      }
      NSMutableIndexSet* rows = occupied[@(candidate)];
      BOOL intersects = rows && [rows intersectsIndexesInRange:range];
      if (projectedTipAnchor && !relaxSideRoom) {
        intersects |= [crossings[@(candidate)] intersectsIndexesInRange:range];
      }
      if (projectedLabelPadding) {
        NSRange titleRow = NSMakeRange(tipNode.layer.index, 1);
        if ([occupied[@(candidate - 1)] intersectsIndexesInRange:titleRow]) {
          continue;
        }
      }
      if (needsSideRoom && spinOff && !relaxSideRoom) {
        if ((candidate - 1 < lower) || (candidate + 1 > upper) ||
            [occupied[@(candidate - 1)] intersectsIndexesInRange:sideRoomRange] ||
            [occupied[@(candidate + 1)] intersectsIndexesInRange:sideRoomRange]) {
          continue;
        }
      }
      if (spinOff && !nested) {
        intersects |= [crossings[@(candidate)] intersectsIndexesInRange:range];
        // A detour must not cross an intervening trunk or another temporary path.
        for (CGFloat between = MIN(sourceLane, candidate) + 1; between < MAX(sourceLane, candidate); ++between) {
          BOOL permanent = (between >= trunkOrigin) && _CompactCoordinatesEqual(remainder(between - trunkOrigin, spacing), 0) && (between < trunkOrigin + trunk * spacing);
          if (permanent || [occupied[@(between)] intersectsIndexesInRange:range]) {
            intersects = YES;
            break;
          }
        }
      }
      // Trunk lanes remain reserved even where they have no node on this row.
      BOOL trunkLane = (!line.branchMainLine || satelliteAnchor) && (candidate >= trunkOrigin) && _CompactCoordinatesEqual(remainder(candidate - trunkOrigin, spacing), 0) && (candidate < trunkOrigin + trunk * spacing);
      if (!trunkLane && !intersects) {
        lane = candidate;
        break;
      }
    }
    line.x = lane;
    [positionedLines addObject:line];
    for (GINode* node in path) {
      node.x = lane;
      reserve(lane, node.layer.index);
    }
    if (!line.branchMainLine || satelliteAnchor) {
      [occupied[@(lane)] addIndexesInRange:range];
    }
    if (projectedLabelPadding) {
      reserve(lane - 1, tipNode.layer.index);
      [titlePaddingColumns addObject:@(lane - 1)];
    }
    for (NSUInteger i = 1; i < line.nodes.count; ++i) {
      GINode* child = line.nodes[i - 1];
      GINode* parent = line.nodes[i];
      for (CGFloat crossed = floor(MIN(child.x, parent.x)) + 1; crossed < MAX(child.x, parent.x); ++crossed) {
        NSMutableIndexSet* rows = crossings[@(crossed)];
        if (!rows) {
          rows = [NSMutableIndexSet indexSet];
          crossings[@(crossed)] = rows;
        }
        [rows addIndexesInRange:NSMakeRange(child.layer.index, parent.layer.index - child.layer.index + 1)];
      }
    }
  }
  // Reserve a fresh column when a pure merge connector was pushed outside
  // its endpoints by full-height lane occupancy. Inserting a column preserves
  // every existing lane's order and makes room without retrying trunk spacing.
  void (^insertColumn)(CGFloat) = ^(CGFloat insertion) {
    for (GINode* node in _nodes) {
      if (node.x >= insertion) ++node.x;
    }
    for (GILine* line in _lines) {
      if (line.x >= insertion) ++line.x;
    }
    NSMutableSet<NSNumber*>* shiftedPadding = [NSMutableSet set];
    for (NSNumber* column in titlePaddingColumns) {
      [shiftedPadding addObject:@(column.doubleValue >= insertion ? column.doubleValue + 1 : column.doubleValue)];
    }
    [titlePaddingColumns setSet:shiftedPadding];
  };
  NSMutableData* obstacleData = [NSMutableData data];
  for (GILine* line in _lines) {
    NSArray<GINode*>* nodes = line.nodes;
    for (NSUInteger first = 0; first + 1 < nodes.count;) {
      NSUInteger last = first + 1;
      while (last + 1 < nodes.count && _CompactCoordinatesEqual(nodes[first].x, nodes[last].x) && _CompactCoordinatesEqual(nodes[last].x, nodes[last + 1].x)) ++last;
      GIConnectorObstacle segment = { CGPointMake(nodes[first].x, nodes[first].layer.y),
                                      CGPointMake(nodes[last].x, nodes[last].layer.y), line };
      [obstacleData appendBytes:&segment length:sizeof(segment)];
      first = last;
    }
  }
  CGFloat firstLocalTrunk = CGFLOAT_MAX, lastLocalTrunk = -CGFLOAT_MAX;
  for (GIBranch* branch in displayBranches) {
    if (branch.localBranches.count) {
      firstLocalTrunk = MIN(firstLocalTrunk, branch.mainLine.x);
      lastLocalTrunk = MAX(lastLocalTrunk, branch.mainLine.x);
    }
  }
  for (GILine* line in _lines) {
    NSArray<GINode*>* nodes = line.nodes;
    GINode* source = nodes.firstObject;
    NSUInteger connectionEnd = 1;
    while (connectionEnd < nodes.count && nodes[connectionEnd].dummy) ++connectionEnd;
    if (connectionEnd >= nodes.count) continue;
    GINode* destination = nodes[connectionEnd];
    if (line.branchMainLine || source.dummy || destination.dummy ||
        owners[@(source.commit.autoIncrementID)] || !owners[@(destination.commit.autoIncrementID)] ||
        ![source.commit.parents containsObject:destination.commit] ||
        [source.commit.parents.firstObject isEqualToCommit:destination.commit]) continue;
    CGFloat lower = MIN(source.x, destination.x), upper = MAX(source.x, destination.x);
    if (upper <= lower || connectionEnd < 2) continue;
    BOOL outside = NO, pure = YES;
    for (NSUInteger i = 1; i < connectionEnd; ++i) {
      if (!nodes[i].dummy || nodes[i].primaryLine != line) { pure = NO; break; }
      outside |= nodes[i].x < lower || nodes[i].x > upper;
    }
    if (!pure || !outside) continue;
    GIConnectorObstacle* obstacles = (GIConnectorObstacle*)obstacleData.mutableBytes;
    NSUInteger obstacleCount = obstacleData.length / sizeof(GIConnectorObstacle);
    CGFloat lane = floor((lower + upper) / 2) + 1;
    NSUInteger bestCrossings = NSUIntegerMax;
    CGFloat bestDeparture = CGFLOAT_MAX;
    // Evaluate gaps before inserting a column. Half-cell coordinates identify
    // the same lane order without mutating existing positions for each trial.
    for (CGFloat candidate = floor(lower) + 1; candidate <= upper; ++candidate) {
      CGFloat x = candidate - 0.5;
      CGFloat height = destination.layer.y - source.layer.y;
      CGPoint route[4] = { CGPointMake(source.x, source.layer.y),
                           CGPointMake(x, source.layer.y + MIN(fabs(x - source.x), height / 2)),
                           CGPointMake(x, destination.layer.y - MIN(fabs(destination.x - x), height / 2)),
                           CGPointMake(destination.x, destination.layer.y) };
      NSUInteger count = 0;
      for (NSUInteger i = 0; i < obstacleCount; ++i) {
        if (obstacles[i].line == line) continue;
        for (NSUInteger j = 0; j < 3; ++j) {
          if (_ConnectorSegmentsCross(route[j], route[j + 1], obstacles[i].start, obstacles[i].end)) ++count;
        }
      }
      CGFloat departure = fabs(x - source.x);
      if (count < bestCrossings || (count == bestCrossings && departure < bestDeparture)) {
        bestCrossings = count;
        bestDeparture = departure;
        lane = candidate;
      }
    }
    // Temporary routing must not expand the permanent trunk corridor. Its
    // existing lanes are reused; new capacity belongs outside those trunks.
    if (lane > firstLocalTrunk && lane <= lastLocalTrunk) continue;
    insertColumn(lane);
    if (firstLocalTrunk >= lane) ++firstLocalTrunk;
    if (lastLocalTrunk >= lane) ++lastLocalTrunk;
    for (NSUInteger i = 0; i < obstacleCount; ++i) {
      if (obstacles[i].start.x >= lane) ++obstacles[i].start.x;
      if (obstacles[i].end.x >= lane) ++obstacles[i].end.x;
    }
    for (NSUInteger i = 1; i < connectionEnd; ++i) nodes[i].x = lane;
    line.x = lane;
    for (NSUInteger i = 0; i < obstacleCount; ++i) {
      if (obstacles[i].line != line) continue;
      if (obstacles[i].start.y > source.layer.y && obstacles[i].start.y < destination.layer.y) obstacles[i].start.x = lane;
      if (obstacles[i].end.y > source.layer.y && obstacles[i].end.y < destination.layer.y) obstacles[i].end.x = lane;
    }
  }
  // Ancestor markers on remote paths may be allocated after nearby lanes fill.
  // Keep these short prefixes beside their actual commit, inserting a column
  // when necessary instead of crossing unrelated branches to reach an outer lane.
  for (GIBranch* branch in rankedBranches) {
    NSArray<GINode*>* nodes = branch.mainLine.nodes;
    GINode* first = nodes.firstObject;
    GINode* attachment = nodes.lastObject;
    if (!first.dummy || attachment.dummy || branch.localBranches.count ||
        owners[@(first.commit.autoIncrementID)] || fabs(first.x - attachment.x) <= 2) continue;
    BOOL prefixOnly = YES;
    for (NSUInteger i = 0; i + 1 < nodes.count; ++i) {
      if (!nodes[i].dummy || nodes[i].primaryLine != branch.mainLine) { prefixOnly = NO; break; }
    }
    if (!prefixOnly) continue;
    CGFloat insertion = attachment.x;
    insertColumn(insertion);
    for (NSUInteger i = 0; i + 1 < nodes.count; ++i) nodes[i].x = insertion;
    branch.mainLine.x = insertion;
  }
  // Fixed trunk spacing is an allocation aid, not permanent blank space.
  // Remove globally empty columns with an order-preserving mapping, retaining
  // the explicit padding needed by multiline reference labels.
  NSMutableSet<NSNumber*>* nodeColumns = [NSMutableSet set];
  for (GINode* node in _nodes) {
    [nodeColumns addObject:@(node.x)];
  }
  NSMutableSet<NSNumber*>* usedColumns = [titlePaddingColumns mutableCopy];
  [usedColumns unionSet:nodeColumns];
  NSArray<NSNumber*>* orderedColumns = [usedColumns.allObjects sortedArrayUsingSelector:@selector(compare:)];
  NSMutableDictionary<NSNumber*, NSNumber*>* compactColumns = [NSMutableDictionary dictionary];
  CGFloat column = orderedColumns.firstObject.doubleValue > 0 ? 1 : 0;
  for (NSNumber* original in orderedColumns) {
    compactColumns[original] = @(column);
    // A label-only gap needs half the width of an actual graph lane.
    column += [nodeColumns containsObject:original] ? 1.0 : 0.5;
  }
  for (GINode* node in _nodes) {
    node.x = compactColumns[@(node.x)].doubleValue;
  }
  for (GILine* line in _lines) {
    NSNumber* compact = compactColumns[@(line.x)];
    if (compact) {
      line.x = compact.doubleValue;
    }
  }

  CGFloat maxX = 0;
  for (GILayer* layer in _layers) {
    layer.y = layer.index;
    [layer sortNodesByPosition];
    for (GINode* node in layer.nodes) {
      maxX = MAX(maxX, node.x);
    }
  }
  _size = CGSizeMake(maxX, _layers.count - 1);
  _compactCommitBranches = [owningBranches copy];
  // Title rendering, like hit testing, expects left-to-right order.
  [_branches sortUsingComparator:^NSComparisonResult(GIBranch* first, GIBranch* second) {
    return [@(first.tipNode.x) compare:@(second.tipNode.x)];
  }];
  return YES;
}

#if __GI_HAS_APPKIT__

- (void)_computeNodeAndLineColors {
  NSArray* colors = [NSColor.gitUpGraphAlternatingBranchColors copy];
  NSUInteger numColors = colors.count;

  if (_options & kGIGraphOption_CompactLayout) {
    // Reference names survive ordinary commits, unlike tip SHA or line creation order.
    for (GIBranch* branch in _branches) {
      GCHistoryCommit* tip = [(GINode*)branch.mainLine.nodes.firstObject commit];
      NSMutableArray<NSString*>* names = [NSMutableArray array];
      for (GCReference* reference in tip.localBranches) {
        [names addObject:reference.fullName];
      }
      for (GCReference* reference in tip.remoteBranches) {
        [names addObject:reference.fullName];
      }
      NSString* name = [names sortedArrayUsingSelector:@selector(compare:)].firstObject ?: tip.SHA1;
      NSUInteger hash = 0;
      for (NSUInteger i = 0; i < name.length; ++i) {
        hash = hash * 33 + [name characterAtIndex:i];
      }
      branch.mainLine.color = colors[hash % numColors];
    }
    // Temporary integrations can originate on a different trunk from the
    // branch that eventually merges them. Follow first parents to determine
    // their color, memoizing paths independently of drawing-line ownership.
    NSMutableDictionary<NSNumber*, GIBranch*>* colorOwners = [_compactCommitBranches mutableCopy];
    for (GINode* node in _nodes) {
      GCHistoryCommit* ancestor = node.commit;
      NSMutableArray<NSNumber*>* path = [[NSMutableArray alloc] init];
      GIBranch* owner = nil;
      while (ancestor) {
        NSNumber* key = @(ancestor.autoIncrementID);
        owner = colorOwners[key];
        if (owner) {
          break;
        }
        [path addObject:key];
        ancestor = ancestor.parents.firstObject;
      }
      owner = owner ?: node.primaryLine.branch;
      for (NSNumber* key in path) {
        colorOwners[key] = owner;
      }
      node.color = owner.mainLine.color;
    }
    for (GILine* line in _lines) {
      if (!line.branchMainLine) {
        line.color = line.branch.mainLine.color;
        // The path into stable uses stable's color, while a develop spin-off
        // and its return retain develop's color, including preparation commits.
        for (NSUInteger i = 1; i < line.nodes.count; ++i) {
          GINode* node = line.nodes[i];
          if (!node.dummy) {
            line.color = node.color;
            break;
          }
        }
      }
    }
    return;
  }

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
