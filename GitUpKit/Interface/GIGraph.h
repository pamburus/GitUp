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

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class GCHistory, GCHistoryCommit, GILayer, GINode;

typedef NS_OPTIONS(NSUInteger, GIGraphOptions) {
  kGIGraphOption_ShowVirtualTips = (1 << 0),
  kGIGraphOption_SkipStaleBranchTips = (1 << 1),
  kGIGraphOption_SkipStandaloneTagTips = (1 << 2),
  kGIGraphOption_SkipStandaloneRemoteBranchTips = (1 << 3),
  kGIGraphOption_PreserveUpstreamRemoteBranchTips = (1 << 4),
  kGIGraphOption_CompactLayout = (1 << 5),  // Holds back merge commits to keep merge lines short, lets lines move back left and keeps branches closer
  kGIGraphOption_ShowSkippedTipsInPlace = (1 << 6),  // Instead of leaving out the tips skipped by the other options or "tipCommits" along with the commits only they lead to, shows them where their branches originate rather than at the top
  kGIGraphOption_OrderTipsByLineage = (1 << 7)  // Orders the tips from left to right by the forest of first parents rather than by date, so that they keep their places as commits are added: at each fork the side with the most commits goes first and the higher tips of a line go first, but the tips with branches in "branchOrder" keep its order
};

#define kGIGraphStaleBranchInterval (60 * 24 * 3600)  // 60 days

@interface GIGraph : NSObject
- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options;  // The history sorting order is irrelevant as the graph is generated starting from the leaves
- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options tipCommits:(NSArray<GCHistoryCommit*>*)tipCommits;  // If "tipCommits" is not nil, the graph only contains HEAD and these commits along with their ancestors, and only kGIGraphOption_ShowVirtualTips, kGIGraphOption_CompactLayout, kGIGraphOption_ShowSkippedTipsInPlace and kGIGraphOption_OrderTipsByLineage are taken into account
- (instancetype)initWithHistory:(GCHistory*)history options:(GIGraphOptions)options tipCommits:(NSArray<GCHistoryCommit*>*)tipCommits branchOrder:(NSArray<NSArray<NSString*>*>*)branchOrder;  // "branchOrder" lists groups of full branch names in the order to keep with kGIGraphOption_OrderTipsByLineage, the branches of a group being in no particular order
@property(nonatomic, readonly) GCHistory* history;
@property(nonatomic, readonly) GIGraphOptions options;
@property(nonatomic, readonly) NSArray<GCHistoryCommit*>* tipCommits;
@property(nonatomic, readonly, getter=isEmpty) BOOL empty;

@property(nonatomic, readonly) NSArray* branches;
@property(nonatomic, readonly) NSArray* layers;
@property(nonatomic, readonly) NSArray* lines;
@property(nonatomic, readonly) NSArray* nodes;

@property(nonatomic, readonly) NSUInteger numberOfDummyNodes;
@property(nonatomic, readonly) NSArray* nodesWithReferences;
@property(nonatomic, readonly) CGSize size;

- (GINode*)nodeForCommit:(GCHistoryCommit*)commit;

- (void)walkMainLineForAncestorsOfNode:(GINode*)node usingBlock:(void (^)(GINode* node, BOOL* stop))block;
- (void)walkAncestorsOfNode:(GINode*)node
            layerBeginBlock:(void (^)(GILayer* layer, BOOL* stop))beginBlock  // May be NULL
             layerNodeBlock:(void (^)(GILayer* layer, GINode* node, BOOL* stop))nodeBlock
              layerEndBlock:(void (^)(GILayer* layer, BOOL* stop))endBlock;  // May be NULL
@end
