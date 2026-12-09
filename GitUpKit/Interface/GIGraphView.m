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

#if __has_feature(objc_arc)
#error This file requires MRC
#endif

#import <objc/runtime.h>

#import "GIPrivate.h"
#import "GIBranchTitleLayout.h"

#define __SHIFT_CORNERS__ 0

#define __DEBUG_DRAWING__ 0
#define __DEBUG_BOXES__ 0
#define __DEBUG_TITLE_CORNERS__ 0
#define __DEBUG_MAIN_LINE__ 0
#define __DEBUG_DESCENDANTS__ 0
#define __DEBUG_ANCESTORS__ 0

#define kSpacingX 30
#define kSpacingY 30

#define kMainLineWidth 8
#define kMainLineNodeSmallDiameter 6
#define kMainLineNodeLargeDiameter 10

#define kSubLineWidth 2
#define kSubNodeDiameter 8

#define kEpsilon 0.001
#define kLineCornerSize 6
#define kOverdrawMargin (kSpacingY / 2)
#if __SHIFT_CORNERS__
#define kFocusBranchCornerSize 0.5  // Must be <= 0.5
#endif

#define kTitleSpacing 200
#define kTitleOffsetX 7
#define kTitleOffsetY 7

#define kLabelOffsetX 18
#define kLabelOffsetY 10

#define kSelectedOffsetX 28
#define kSelectedCornerRadius 5.0
#define kSelectedTipHeight 8.0
#define kSelectedBorderWidth 2.0

#define kContextualMenuOffsetX 10
#define kContextualMenuOffsetY -10

#define kSelectedLabelMaxWidth 400
#define kSelectedLabelMaxHeight 80

#define kNodeLabelMaxWidth 200
#define kNodeLabelMaxHeight 50

#define kMaxBranchTitleWidth 250

#define kScrollingInset kSpacingY

#define CONVERT_X(x) (_horizontalInset + (x) * kSpacingX)
#define CONVERT_Y(y) (kSpacingY + (y) * kSpacingY)
#define SQUARE(x) ((x) * (x))
#define SELECTED_NODE_BOUNDS(x, y) NSMakeRect(x - kSpacingX / 2, y - (kSelectedLabelMaxHeight / 2) - kSelectedBorderWidth, kSelectedLabelMaxWidth + kSpacingX / 2 + 40, kSelectedLabelMaxHeight + (kSelectedBorderWidth * 2))
#define NODE_LABEL_BOUNDS(x, y) NSMakeRect(x - kSpacingX / 2, y - kSpacingY / 2, kNodeLabelMaxWidth + kSpacingX / 2 + 30, kNodeLabelMaxHeight + kSpacingY / 2)
#define HEAD_BOUNDS(x, y) NSMakeRect(x - 20, y - 10, 40, 20)

@interface GIGraphView (Private)
- (void)_scrollToTop;
- (void)_scrollToBottom;
- (void)_scrollToLeft;
- (void)_scrollToRight;
@end

static CGSize _CompactTitleSize(GIGraph* graph);

static const void* _associatedObjectDataKey = &_associatedObjectDataKey;
static const void* _associatedTitleLayoutKey = &_associatedTitleLayoutKey;

@implementation GIGraphView {
  NSDateFormatter* _dateFormatter;
  NSUInteger _titleLayoutGeneration;  // Incremented to invalidate cached branch title layouts
  CGFloat _horizontalInset;
  NSDictionary<NSValue*, NSArray<NSValue*>*>* _compactSpans;
}

#pragma mark Initialization

- (void)_initialize {
  _horizontalInset = kSpacingX;
  _dateFormatter = [[NSDateFormatter alloc] init];
  _dateFormatter.dateStyle = NSDateFormatterShortStyle;
  _dateFormatter.timeStyle = NSDateFormatterShortStyle;

  self.graph = nil;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
  if ((self = [super initWithFrame:frameRect])) {
    [self _initialize];
  }
  return self;
}

- (instancetype)initWithCoder:(NSCoder*)coder {
  if ((self = [super initWithCoder:coder])) {
    [self _initialize];
  }
  return self;
}

- (void)dealloc {
  [self _setSelectedNode:nil display:NO scroll:NO notify:NO];

  [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidResignKeyNotification object:nil];
  [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidBecomeKeyNotification object:nil];

  [_hiddenBranchNames release];
  [_graph release];
  [_dateFormatter release];
  [_compactSpans release];

  [super dealloc];
}

#pragma mark - Subclassing

- (BOOL)acceptsFirstResponder {
  return YES;
}

- (BOOL)becomeFirstResponder {
  if (_selectedNode) {
    NSPoint point = [self positionForNode:_selectedNode];
    [self setNeedsDisplayInRect:SELECTED_NODE_BOUNDS(point.x, point.y)];
  }
  return YES;
}

- (BOOL)resignFirstResponder {
  if (_selectedNode) {
    NSPoint point = [self positionForNode:_selectedNode];
    [self setNeedsDisplayInRect:SELECTED_NODE_BOUNDS(point.x, point.y)];
  }
  return YES;
}

- (void)_windowKeyDidChange:(NSNotification*)notification {
  if (_selectedNode) {
    NSPoint point = [self positionForNode:_selectedNode];
    [self setNeedsDisplayInRect:SELECTED_NODE_BOUNDS(point.x, point.y)];
  }
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];

  if (self.window) {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_windowKeyDidChange:) name:NSWindowDidBecomeKeyNotification object:self.window];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_windowKeyDidChange:) name:NSWindowDidResignKeyNotification object:self.window];
  } else {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidResignKeyNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidBecomeKeyNotification object:nil];
  }
}

- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
  NSRect bounds = self.superview.bounds;
  if (_graph) {
    self.frame = NSMakeRect(0, 0, MAX(_minSize.width, bounds.size.width), MAX(_minSize.height, bounds.size.height));
  } else {
    self.frame = NSMakeRect(0, 0, bounds.size.width, bounds.size.height);
  }
}

#pragma mark - Actions

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item {
  if (item.action == @selector(copy:)) {
    return _selectedNode ? YES : NO;
  }

  return NO;
}

- (void)copy:(id)sender {
  [[NSPasteboard generalPasteboard] declareTypes:@[ NSPasteboardTypeString ] owner:nil];
  [[NSPasteboard generalPasteboard] setString:_selectedNode.commit.SHA1 forType:NSPasteboardTypeString];
}

#pragma mark - Properties

- (void)_updateView {
  [_compactSpans release];
  _compactSpans = nil;
  CGFloat titleSpacing = kTitleSpacing + kSpacingY;
  CGFloat titleWidth = 0;
  _horizontalInset = kSpacingX;
  if (_graph.options & kGIGraphOption_CompactLayout) {
    CGFloat leftmost = CGFLOAT_MAX;
    for (GINode* node in _graph.nodes) {
      leftmost = MIN(leftmost, node.x);
    }
    _horizontalInset = 24 - (_graph.nodes.count ? leftmost * kSpacingX : 0);
    [self _updateCompactSpans];
    CGSize titleSize = _CompactTitleSize(_graph);
    titleSpacing = titleSize.height + 12;
    titleWidth = titleSize.width;
  }
  _minSize = NSMakeSize(MAX(CONVERT_X(_graph.size.width + 1) + kSelectedLabelMaxWidth, _horizontalInset + titleWidth + 12), CONVERT_Y(_graph.size.height) + titleSpacing);
  [self resizeWithOldSuperviewSize:NSZeroSize];
  [self setNeedsDisplay:YES];
}

- (void)setGraph:(GIGraph*)graph {
  if (graph != _graph) {
    _selectedNode = nil;
    [_graph autorelease];
    _graph = [graph retain];

    [self _updateView];

    [self _setSelectedNode:nil display:NO scroll:NO notify:YES];
  }
}

- (void)setShowsTagLabels:(BOOL)flag {
  _showsTagLabels = flag;

  [self setNeedsDisplay:YES];
}

- (void)setShowsBranchLabels:(BOOL)flag {
  _showsBranchLabels = flag;

  [self setNeedsDisplay:YES];
}

- (void)setHiddenBranchNames:(NSSet<NSString*>*)names {
  if (names != _hiddenBranchNames) {
    [_hiddenBranchNames release];
    _hiddenBranchNames = [names copy];

    ++_titleLayoutGeneration;  // Hidden names are left out of titles when laid out
    [self setNeedsDisplay:YES];
  }
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];

  ++_titleLayoutGeneration;  // Title colors are resolved for the appearance when laid out
  [self setNeedsDisplay:YES];
}

#pragma mark - Utilities

- (GILayer*)_findLayerAtPosition:(CGFloat)position closest:(BOOL)closest {
  NSArray* layers = _graph.layers;
  if (layers.count) {
    CGFloat offset = _graph.size.height;

    GILayer* firstLayer = layers.firstObject;
    if (position > CONVERT_Y(offset - firstLayer.y) + kSpacingY / 2) {
      return closest ? firstLayer : nil;
    }

    GILayer* lastLayer = layers.lastObject;
    if (position < CONVERT_Y(offset - lastLayer.y) - kSpacingY / 2) {
      return closest ? lastLayer : nil;
    }

    NSRange range = NSMakeRange(0, layers.count);
    while (range.length) {
      NSUInteger index = range.location + range.length / 2;
      GILayer* layer = layers[index];
      CGFloat y = CONVERT_Y(offset - layer.y);
      if (position > y + kSpacingY / 2) {
        range = NSMakeRange(range.location, index - range.location);
      } else if (position < y - kSpacingY / 2) {
        if (range.length == 1) {
          break;
        }
        range = NSMakeRange(index, range.location + range.length - index);
      } else {
        return layer;
      }
    }
  }
  return nil;
}

- (GILayer*)findLayerAtPosition:(CGFloat)position {
  return [self _findLayerAtPosition:position closest:NO];
}

- (CGFloat)positionForLayer:(GILayer*)layer {
  return CONVERT_Y(_graph.size.height - layer.y);
}

- (GINode*)_findNodeAtPosition:(NSPoint)position closest:(BOOL)closest {
  GILayer* layer = [self _findLayerAtPosition:position.y closest:closest];
  if (layer) {
    NSArray* nodes = layer.nodes;

    GINode* firstNode = nodes.firstObject;
    if (position.x < CONVERT_X(firstNode.x) - kSpacingX / 2) {
      return closest ? firstNode : nil;
    }

    GINode* lastNode = nodes.lastObject;
    if (position.x > CONVERT_X(lastNode.x) + kSpacingX / 2) {
      return closest ? lastNode : nil;
    }

    for (GINode* node in nodes) {
      CGFloat x = CONVERT_X(node.x);
      if ((position.x >= x - kSpacingX / 2) && (position.x <= x + kSpacingX / 2)) {
        return node;
      }
    }
  }
  return nil;
}

- (GINode*)findNodeAtPosition:(NSPoint)position {
  return [self _findNodeAtPosition:position closest:NO];
}

- (NSPoint)positionForNode:(GINode*)node {
  CGFloat x = CONVERT_X(node.x);
  CGFloat y = CONVERT_Y(_graph.size.height - node.layer.y);
  return CGPointMake(x, y);
}

- (void)showContextualMenuForSelectedNode {
  if (_selectedNode) {
    [self _showContextualMenuForNode:_selectedNode];
  } else {
    XLOG_DEBUG_UNREACHABLE();
  }
}

#pragma mark - Selection

- (void)setSelectedCommit:(GCHistoryCommit*)commit {
  [self setSelectedNode:(commit ? [_graph nodeForCommit:commit] : nil)];
}

- (GCHistoryCommit*)selectedCommit {
  return _selectedNode.commit;
}

- (void)setSelectedNode:(GINode*)node {
  [self _setSelectedNode:node display:YES scroll:NO notify:YES];
}

// We need to retain the underlying commit for later as GINode doesn't retain its commit
- (void)_setSelectedNode:(GINode*)node display:(BOOL)display scroll:(BOOL)scroll notify:(BOOL)notify {
  XLOG_DEBUG_CHECK(!node.dummy);
  if (display && _lastSelectedNode) {
    NSPoint point = [self positionForNode:_lastSelectedNode];
    [self setNeedsDisplayInRect:SELECTED_NODE_BOUNDS(point.x, point.y)];
  }
  _lastSelectedNode = nil;
  if (node != _selectedNode) {
    if (display && _selectedNode) {
      NSPoint point = [self positionForNode:_selectedNode];
      [self setNeedsDisplayInRect:SELECTED_NODE_BOUNDS(point.x, point.y)];
    }
    _selectedNode = node;
    if (display && _selectedNode) {
      NSPoint point = [self positionForNode:_selectedNode];
      [self setNeedsDisplayInRect:SELECTED_NODE_BOUNDS(point.x, point.y)];
    }
#if __DEBUG_MAIN_LINE__ || __DEBUG_DESCENDANTS__ || __DEBUG_ANCESTORS__
    [self setNeedsDisplay:YES];
#endif
    if (scroll) {
      XLOG_DEBUG_CHECK(_selectedNode);
      [self scrollToSelection];
    }
    if (notify) {
      [_delegate graphViewDidChangeSelection:self];
    }
  }
}

- (void)_selectParentNode {
  NSArray* nodes = _selectedNode.primaryLine.nodes;
  NSUInteger index = [nodes indexOfObject:_selectedNode];
  while (index < nodes.count - 1) {
    GINode* node = nodes[++index];
    if (!node.dummy) {
      [self _setSelectedNode:node display:YES scroll:YES notify:YES];
      break;
    }
  }
}

- (void)_selectChildNode {
  NSArray* nodes = _selectedNode.primaryLine.nodes;
  NSUInteger index = [nodes indexOfObject:_selectedNode];
  while (index > 0) {
    GINode* node = nodes[--index];
    if (!node.dummy) {
      [self _setSelectedNode:node display:YES scroll:YES notify:YES];
      break;
    }
  }
}

- (void)_selectSideNodeAtPosition:(NSPoint)point {
  GILayer* layer = [self findLayerAtPosition:point.y];
  if (layer == nil) {
    return;
  }
  NSUInteger index = [layer.nodes indexOfObjectPassingTest:^BOOL(GINode* _Nonnull obj, NSUInteger idx, BOOL* _Nonnull stop) {
    return obj != _selectedNode && !obj.dummy;
  }];
  if (index != NSNotFound) {
    [self _setSelectedNode:layer.nodes[index] display:YES scroll:YES notify:YES];
  }
}

- (void)_selectUncleNode {
  NSPoint position = [self positionForNode:_selectedNode];
  NSPoint targetPosition = NSMakePoint(position.x + kSpacingX, position.y - kSpacingY);
  [self _selectSideNodeAtPosition:targetPosition];
}

- (void)_selectNephewNode {
  NSPoint position = [self positionForNode:_selectedNode];
  NSPoint targetPosition = NSMakePoint(position.x + kSpacingX, position.y + kSpacingY);
  [self _selectSideNodeAtPosition:targetPosition];
}

- (void)_selectPreviousSiblingNode {
  NSArray* nodes = _selectedNode.layer.nodes;
  NSInteger index = [nodes indexOfObject:_selectedNode];
  while (index > 0) {
    GINode* node = nodes[--index];
    if (!node.dummy) {
      [self _setSelectedNode:node display:YES scroll:YES notify:YES];
      break;
    }
  }
}

- (void)_selectNextSiblingNode {
  NSArray* nodes = _selectedNode.layer.nodes;
  NSInteger index = [nodes indexOfObject:_selectedNode];
  while (index < (NSInteger)nodes.count - 1) {
    GINode* node = nodes[++index];
    if (!node.dummy) {
      [self _setSelectedNode:node display:YES scroll:YES notify:YES];
      break;
    }
  }
}

- (void)_selectDefaultNode {
  GCHistoryCommit* headCommit = _graph.history.HEADCommit;
  [self _setSelectedNode:(headCommit ? [_graph nodeForCommit:headCommit] : nil) display:YES scroll:YES notify:YES];
}

- (void)_showContextualMenuForNode:(GINode*)node {
  [self _setSelectedNode:node display:YES scroll:NO notify:YES];
  NSMenu* menu = [_delegate graphView:self willShowContextualMenuForNode:node];
  if (menu) {
    NSPoint point = [self positionForNode:node];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(point.x + kContextualMenuOffsetX, point.y + kContextualMenuOffsetY) inView:self];
  }
}

#pragma mark - Events

- (void)mouseDown:(NSEvent*)event {
  GINode* node = [self findNodeAtPosition:[self convertPoint:event.locationInWindow fromView:nil]];
  if (event.clickCount > 1) {
    if (node) {
      if (node.layer.index == 0) {
        node = [_graph nodeForCommit:node.commit];  // Convert virtual node from top layer to real one
        XLOG_DEBUG_CHECK(node);
      }
      [_delegate graphView:self didDoubleClickOnNode:node];
    }
  } else if (event.modifierFlags & NSEventModifierFlagControl) {
    if (node && !node.dummy) {
      [self _showContextualMenuForNode:node];
    }
  } else {
    BOOL scroll = NO;
    if (node.dummy) {
      if (node.layer.index == 0) {
        node = [_graph nodeForCommit:node.commit];  // Convert virtual node from top layer to real one
        XLOG_DEBUG_CHECK(node);
        scroll = YES;
      } else {
        node = nil;
      }
    }

    GINode* selectedNode = _selectedNode;
    GINode* lastSelectedNode = _lastSelectedNode;
    [self _setSelectedNode:node display:YES scroll:NO notify:YES];
    if (event.modifierFlags & NSEventModifierFlagCommand) {
      if (lastSelectedNode == nil) {
        _lastSelectedNode = selectedNode;
      } else {
        _lastSelectedNode = lastSelectedNode;
      }
    }

    if (scroll) {
      [self scrollToSelection];
    }
  }
}

- (void)rightMouseDown:(NSEvent*)event {
  GINode* node = [self findNodeAtPosition:[self convertPoint:event.locationInWindow fromView:nil]];
  if (node && !node.dummy) {
    [self _showContextualMenuForNode:node];
  }
}

- (void)keyDown:(NSEvent*)event {
  switch (event.keyCode) {
    case kGIKeyCode_Tab:
      if (event.modifierFlags & NSEventModifierFlagShift) {
        [self.window selectPreviousKeyView:nil];
      } else {
        [self.window selectNextKeyView:nil];
      }
      return;

    case kGIKeyCode_Esc:
      [self _setSelectedNode:nil display:YES scroll:NO notify:YES];
      return;

    case kGIKeyCode_Left:
      if (event.modifierFlags & NSEventModifierFlagCommand) {
        [self _scrollToLeft];
      } else if (_selectedNode) {
        [self _selectPreviousSiblingNode];
      } else {
        [self _selectDefaultNode];
      }
      return;

    case kGIKeyCode_Right:
      if (event.modifierFlags & NSEventModifierFlagCommand) {
        [self _scrollToRight];
      } else if (_selectedNode) {
        [self _selectNextSiblingNode];
      } else {
        [self _selectDefaultNode];
      }
      return;

    case kGIKeyCode_Down:
      if (event.modifierFlags & NSEventModifierFlagOption) {
        [self _selectUncleNode];
      } else if (event.modifierFlags & NSEventModifierFlagCommand) {
        [self _scrollToBottom];
      } else if (_selectedNode) {
        [self _selectParentNode];
      } else {
        [self _selectDefaultNode];
      }
      return;

    case kGIKeyCode_Up:
      if (event.modifierFlags & NSEventModifierFlagOption) {
        [self _selectNephewNode];
      } else if (event.modifierFlags & NSEventModifierFlagCommand) {
        [self _scrollToTop];
      } else if (_selectedNode) {
        [self _selectChildNode];
      } else {
        [self _selectDefaultNode];
      }
      return;

    case kGIKeyCode_Home:
      [self _scrollToTop];
      return;

    case kGIKeyCode_End:
      [self _scrollToBottom];
      return;
  }
  [self.nextResponder tryToPerform:@selector(keyDown:) with:event];
}

#pragma mark - Drawing

static GINode* _FirstRealNode(GILine* line) {
  for (GINode* node in line.nodes) {
    if (!node.dummy) {
      return node;
    }
  }
  return nil;
}

static void _DrawNode(GINode* node, CGContextRef context, CGFloat x, CGFloat y) {
  BOOL onBranchMainLine = node.primaryLine.branchMainLine;
  NSUInteger childrenCount = node.commit.children.count;
  NSUInteger parentCount = node.commit.parents.count;
  BOOL terminatesVirtualTip = node.primaryLine.virtual && (node == _FirstRealNode(node.primaryLine));
  if ((childrenCount > 1) || (parentCount > 1) || terminatesVirtualTip) {
    CGColorRef color = onBranchMainLine ? node.color.CGColor : [[NSColor darkGrayColor] CGColor];
    CGFloat diameter = onBranchMainLine ? kMainLineNodeLargeDiameter : kSubNodeDiameter;
    diameter -= 1;  // TODO: Why is this needed?
    CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
    CGContextFillEllipseInRect(context, CGRectMake(x - diameter / 2, y - diameter / 2, diameter, diameter));
    CGContextSetStrokeColorWithColor(context, color);
    CGContextStrokeEllipseInRect(context, CGRectMake(x - diameter / 2, y - diameter / 2, diameter, diameter));
  } else if (onBranchMainLine) {
    CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
    CGContextFillEllipseInRect(context, CGRectMake(x - kMainLineNodeSmallDiameter / 2, y - kMainLineNodeSmallDiameter / 2, kMainLineNodeSmallDiameter, kMainLineNodeSmallDiameter));
  } else {
    CGContextSetFillColorWithColor(context, node.color.CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(x - kSubNodeDiameter / 2, y - kSubNodeDiameter / 2, kSubNodeDiameter, kSubNodeDiameter));
  }
}

static void _DrawTipNode(GINode* node, CGContextRef context, CGFloat x, CGFloat y) {
  BOOL onBranchMainLine = node.primaryLine.branchMainLine;
  XLOG_DEBUG_CHECK(onBranchMainLine);
  CGColorRef color = onBranchMainLine ? node.color.CGColor : [[NSColor darkGrayColor] CGColor];
  CGFloat diameter = onBranchMainLine ? kMainLineNodeLargeDiameter : kSubNodeDiameter;
  if (node.dummy) {
    diameter -= 4;
    CGContextSetFillColorWithColor(context, color);
    CGContextFillEllipseInRect(context, CGRectMake(x - diameter / 2, y - diameter / 2, diameter, diameter));
    CGContextFillPath(context);
  } else {
    diameter -= 1;  // TODO: Why is this needed?
    CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
    CGContextFillEllipseInRect(context, CGRectMake(x - diameter / 2, y - diameter / 2, diameter, diameter));
    CGContextSetStrokeColorWithColor(context, color);
    CGContextStrokeEllipseInRect(context, CGRectMake(x - diameter / 2, y - diameter / 2, diameter, diameter));
  }
}

static void _DrawRootNode(GINode* node, CGContextRef context, CGFloat x, CGFloat y) {
  BOOL onBranchMainLine = node.primaryLine.branchMainLine;
  CGColorRef color = onBranchMainLine ? node.color.CGColor : [[NSColor darkGrayColor] CGColor];
  CGFloat diameter = onBranchMainLine ? kMainLineNodeLargeDiameter : kSubNodeDiameter;
  diameter -= 1;  // TODO: Why is this needed?
  CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
  CGContextFillEllipseInRect(context, CGRectMake(x - diameter / 2, y - diameter / 2, diameter, diameter));
  CGContextSetStrokeColorWithColor(context, color);
  CGContextStrokeEllipseInRect(context, CGRectMake(x - diameter / 2, y - diameter / 2, diameter, diameter));
}

// Return square distance from P1 to (P0, P2) line
static inline CGFloat _SquareDistanceFromPointToLine(CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2) {
  return SQUARE(x1 * (y2 - y0) - y1 * (x2 - x0) + x2 * y0 - y2 * x0) / (SQUARE(y2 - y0) + SQUARE(x2 - x0));
}

#define kDashLength 4
#define kDashGap 2

// Returns the index of the node starting the first segment of the line which is not entirely above "maxY", or of its last
// segment if there is none. Node points are at indices 0, 3, 6, ..., pointCount - 1 with 2 corner points in between, and
// their Y coordinates decrease along the line, so a binary search avoids scanning lines spanning a large part of the history.
static size_t _FindFirstVisibleNodeIndex(const CGPoint* pointList, size_t pointCount, CGFloat maxY) {
  size_t low = 0;
  size_t high = (pointCount - 1) / 3 - 1;
  while (low < high) {
    size_t middle = low + (high - low) / 2;
    if (pointList[3 * middle + 3].y > maxY) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return 3 * low;
}

// Adds the part of the straight segment from (x0, y0) to (x1, y1) which lies between "minY" and "maxY" (plus a margin)
// as a subpath. As aligned nodes are merged, a segment can span a large part of the history, and stroking it dashed
// takes time proportional to its whole length even if clipped. The start is only moved by whole dash periods so that
// dashes stay at the same positions across redraws.
static void _AddClippedLineSegment(CGContextRef context, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat minY, CGFloat maxY) {
  minY -= kSpacingY;
  maxY += kSpacingY;
  CGFloat startParameter = 0;
  CGFloat endParameter = 1;
  CGFloat dy = y1 - y0;
  if (fabs(dy) > kEpsilon) {
    startParameter = MAX(0, MIN((maxY - y0) / dy, (minY - y0) / dy));
    endParameter = MIN(1, MAX((maxY - y0) / dy, (minY - y0) / dy));
  } else if ((y0 < minY) || (y0 > maxY)) {
    return;
  }
  if (startParameter >= endParameter) {
    return;
  }
  if (startParameter > 0) {
    CGFloat period = kDashLength + kDashGap;
    CGFloat length = sqrt(SQUARE(x1 - x0) + SQUARE(dy));
    startParameter = floor(startParameter * length / period) * period / length;
  }
  CGContextMoveToPoint(context, x0 + (x1 - x0) * startParameter, y0 + dy * startParameter);
  CGContextAddLineToPoint(context, x0 + (x1 - x0) * endParameter, y0 + dy * endParameter);
}

static void _StrokeLinePath(GILine* line, CGContextRef context, CGPathRef path, CGFloat width, BOOL dashed, NSColor* color) {
  CGContextSaveGState(context);
  if (path) {
    CGContextAddPath(context, path);
  }
  CGContextSetLineWidth(context, width);
  CGContextSetLineJoin(context, kCGLineJoinRound);
  if (dashed) {
    const CGFloat dashPattern[] = {kDashLength, kDashGap};
    CGContextSetLineDash(context, 0, dashPattern, 2);
  } else {
    CGContextSetLineDash(context, 0, NULL, 0);
  }
  CGContextSetStrokeColorWithColor(context, color.CGColor);
  CGContextStrokePath(context);
  CGContextRestoreGState(context);
}

static CGPoint _InterpolatePoint(CGPoint start, CGPoint end, CGFloat parameter) {
  return CGPointMake(start.x + (end.x - start.x) * parameter, start.y + (end.y - start.y) * parameter);
}

static void _AddLineSegmentToPath(CGMutablePathRef path, CGPoint start, CGPoint end) {
  CGPathMoveToPoint(path, NULL, start.x, start.y);
  CGPathAddLineToPoint(path, NULL, end.x, end.y);
}

static void _AddQuadraticCurveSegmentToPath(CGMutablePathRef path, CGPoint start, CGPoint control, CGPoint end) {
  CGPathMoveToPoint(path, NULL, start.x, start.y);
  CGPathAddQuadCurveToPoint(path, NULL, control.x, control.y, end.x, end.y);
}

static CGFloat _QuadraticCurveParameterForY(CGPoint start, CGPoint control, CGPoint end, CGFloat y) {
  XLOG_DEBUG_CHECK((start.y < y && y < end.y) || (end.y < y && y < start.y));
  CGFloat lowerBound = 0;
  CGFloat upperBound = 1;
  BOOL increasingY = start.y < end.y;
  for (NSUInteger i = 0; i < 32; ++i) {
    CGFloat parameter = (lowerBound + upperBound) / 2;
    CGFloat complement = 1 - parameter;
    CGFloat curveY = complement * complement * start.y + 2 * complement * parameter * control.y + parameter * parameter * end.y;
    if ((curveY < y) == increasingY) {
      lowerBound = parameter;
    } else {
      upperBound = parameter;
    }
  }
  return (lowerBound + upperBound) / 2;
}

static void _SplitLinePath(CGPathRef sourcePath, CGFloat transitionY, CGMutablePathRef solidPath, CGMutablePathRef dashedPath) {
  __block CGPoint currentPoint = CGPointZero;
  CGPathApplyWithBlock(sourcePath, ^(const CGPathElement* element) {
    if (element->type == kCGPathElementMoveToPoint) {
      currentPoint = element->points[0];
      return;
    }

    CGPoint start = currentPoint;
    CGPoint end;
    if (element->type == kCGPathElementAddLineToPoint) {
      end = element->points[0];
      if ((start.y <= transitionY) && (end.y <= transitionY)) {
        _AddLineSegmentToPath(solidPath, start, end);
      } else if ((start.y >= transitionY) && (end.y >= transitionY)) {
        _AddLineSegmentToPath(dashedPath, start, end);
      } else {
        CGFloat parameter = (transitionY - start.y) / (end.y - start.y);
        CGPoint intersection = _InterpolatePoint(start, end, parameter);
        if (start.y > transitionY) {
          _AddLineSegmentToPath(dashedPath, start, intersection);
          _AddLineSegmentToPath(solidPath, intersection, end);
        } else {
          _AddLineSegmentToPath(solidPath, start, intersection);
          _AddLineSegmentToPath(dashedPath, intersection, end);
        }
      }
    } else if (element->type == kCGPathElementAddQuadCurveToPoint) {
      CGPoint control = element->points[0];
      end = element->points[1];
      if ((start.y <= transitionY) && (end.y <= transitionY)) {
        _AddQuadraticCurveSegmentToPath(solidPath, start, control, end);
      } else if ((start.y >= transitionY) && (end.y >= transitionY)) {
        _AddQuadraticCurveSegmentToPath(dashedPath, start, control, end);
      } else {
        CGFloat parameter = _QuadraticCurveParameterForY(start, control, end, transitionY);
        CGPoint startControl = _InterpolatePoint(start, control, parameter);
        CGPoint endControl = _InterpolatePoint(control, end, parameter);
        CGPoint intersection = _InterpolatePoint(startControl, endControl, parameter);
        if (start.y > transitionY) {
          _AddQuadraticCurveSegmentToPath(dashedPath, start, startControl, intersection);
          _AddQuadraticCurveSegmentToPath(solidPath, intersection, endControl, end);
        } else {
          _AddQuadraticCurveSegmentToPath(solidPath, start, startControl, intersection);
          _AddQuadraticCurveSegmentToPath(dashedPath, intersection, endControl, end);
        }
      }
    } else {
      XLOG_DEBUG_CHECK(NO);
      return;
    }
    currentPoint = end;
  });
}

- (void)drawLine:(GILine*)line inContext:(CGContextRef)context clampedToRect:(CGRect)dirtyRect {
  if (_graph.options & kGIGraphOption_CompactLayout) {
    [self _drawCompactLine:line inContext:context clampedToRect:dirtyRect];
    return;
  }
  CGFloat offset = _graph.size.height;
  NSArray* nodes = line.nodes;
  NSUInteger count = nodes.count;
  CGFloat minY = CGRectGetMinY(dirtyRect);
  CGFloat maxY = CGRectGetMaxY(dirtyRect);
  BOOL recompute = YES;

  // Generate list of node coordinates aka points
  size_t pointCount;
  CGPoint* pointList;
  NSData* data = objc_getAssociatedObject(line, _associatedObjectDataKey);
  if (data) {
    XLOG_DEBUG_CHECK(data.length % sizeof(CGPoint) == 0);
    pointCount = data.length / sizeof(CGPoint);
    pointList = (CGPoint*)data.bytes;
    recompute = NO;
  } else {
    pointCount = 0;
    pointList = malloc(count * sizeof(CGPoint));
  }
  if (recompute) {
    if (count > 2) {
      GINode* node = nodes[0];
      pointList[pointCount].x = CONVERT_X(node.x);
      pointList[pointCount].y = CONVERT_Y(offset - node.layer.y);
      ++pointCount;
      for (NSUInteger i = 1; i < count; ++i) {
        node = nodes[i];
        CGFloat x = CONVERT_X(node.x);
        CGFloat y = CONVERT_Y(offset - node.layer.y);

        pointList[pointCount].x = x;
        pointList[pointCount].y = y;
        ++pointCount;
      }
      XLOG_DEBUG_CHECK(pointCount == count);
    } else if (count == 2) {
      GINode* node0 = nodes[0];
      pointList[pointCount].x = CONVERT_X(node0.x);
      pointList[pointCount].y = CONVERT_Y(offset - node0.layer.y);
      ++pointCount;
      GINode* node1 = nodes[1];
      pointList[pointCount].x = CONVERT_X(node1.x);
      pointList[pointCount].y = CONVERT_Y(offset - node1.layer.y);
      ++pointCount;
      XLOG_DEBUG_CHECK(pointCount == count);
    } else {
      XLOG_DEBUG_CHECK(count == 1);
      XLOG_DEBUG_CHECK(pointCount == 0);
    }
  }
  if (pointCount == 0) {
    free(pointList);
    return;
  }

  // Shift corner point positions
  if (recompute) {
    CGPoint* newPointList = malloc(pointCount * sizeof(CGPoint));
    size_t newPointCount = 0;
    newPointList[newPointCount].x = pointList[0].x;
    newPointList[newPointCount].y = pointList[0].y;
    ++newPointCount;
    CGFloat x0 = pointList[0].x;
    CGFloat y0 = pointList[0].y;
    CGFloat x1 = pointList[0].x;
    CGFloat y1 = pointList[0].y;
    for (size_t i = 1; i < pointCount - 1; ++i) {
#if __SHIFT_CORNERS__
      CGFloat previousX = pointList[i - 1].x;
#endif
      CGFloat x2 = pointList[i].x;
      CGFloat y2 = pointList[i].y;
#if __SHIFT_CORNERS__
      CGFloat nextX = pointList[i + 1].x;
#endif

#if __SHIFT_CORNERS__
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wfloat-equal"
      if ((x2 > previousX) && (nextX < x2)) {
        x2 += 2;
      } else if ((x2 > previousX) && (nextX == x2)) {
        y2 += 4;
      } else if ((x2 == previousX) && (nextX != x2)) {
        y2 -= 4;
      }
#pragma clang diagnostic pop
#endif

      if (newPointCount >= 2) {
        if (_SquareDistanceFromPointToLine(x0, y0, x2, y2, x1, y1) < kEpsilon * kEpsilon) {  // If P2 is very close to the line from P0 to P1, then they are aligned and we can remove P1
          --newPointCount;
          x1 = x0;
          y1 = y0;
        }
      }

      newPointList[newPointCount].x = x2;
      newPointList[newPointCount].y = y2;
      ++newPointCount;

      x0 = x1;
      y0 = y1;
      x1 = x2;
      y1 = y2;
    }
    newPointList[newPointCount].x = pointList[pointCount - 1].x;
    newPointList[newPointCount].y = pointList[pointCount - 1].y;
    ++newPointCount;
    XLOG_DEBUG_CHECK(newPointCount <= pointCount);
    free(pointList);
    pointList = newPointList;
    pointCount = newPointCount;
  }

  // Add intermediary points to line for corners
  if (recompute) {
    size_t newMaxPoints = 2 * (pointCount - 1) + pointCount;
    size_t newPointCount = 0;
    CGPoint* newPointList = malloc(newMaxPoints * sizeof(CGPoint));
    CGFloat x0 = pointList[0].x;
    CGFloat y0 = pointList[0].y;
    newPointList[newPointCount].x = x0;
    newPointList[newPointCount].y = y0;
    ++newPointCount;
    for (size_t i = 1; i < pointCount; ++i) {
      CGFloat x1 = pointList[i].x;
      CGFloat y1 = pointList[i].y;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wfloat-equal"
      CGFloat D = kLineCornerSize;

      XLOG_DEBUG_CHECK(y1 != y0);
      CGFloat X0;
      CGFloat Y0;
      CGFloat X1;
      CGFloat Y1;
      if (x1 == x0) {
        X0 = x0;
        Y0 = y0 - D;

        X1 = x1;
        Y1 = y1 + D;
      } else {
        CGFloat A = (y0 - y1) / (x0 - x1);
        CGFloat B = y1 - A * x1;

        CGFloat K0 = sqrt(A * A * D * D - A * A * x0 * x0 - 2 * A * B * x0 + 2 * A * x0 * y0 - B * B + 2 * B * y0 + D * D - y0 * y0);
        X0 = (K0 - A * B + A * y0 + x0) / (A * A + 1);
        Y0 = A * X0 + B;
        if (Y0 >= y0) {
          X0 = (-K0 - A * B + A * y0 + x0) / (A * A + 1);
          Y0 = A * X0 + B;
          XLOG_DEBUG_CHECK(Y0 < y0);
        }

        CGFloat K1 = sqrt(A * A * D * D - A * A * x1 * x1 - 2 * A * B * x1 + 2 * A * x1 * y1 - B * B + 2 * B * y1 + D * D - y1 * y1);
        X1 = (K1 - A * B + A * y1 + x1) / (A * A + 1);
        Y1 = A * X1 + B;
        if (Y1 <= y1) {
          X1 = (-K1 - A * B + A * y1 + x1) / (A * A + 1);
          Y1 = A * X1 + B;
          XLOG_DEBUG_CHECK(Y1 > y1);
        }
      }
      XLOG_DEBUG_CHECK(Y1 < Y0);
#pragma clang diagnostic pop

      newPointList[newPointCount].x = X0;
      newPointList[newPointCount].y = Y0;
      ++newPointCount;
      newPointList[newPointCount].x = X1;
      newPointList[newPointCount].y = Y1;
      ++newPointCount;
      newPointList[newPointCount].x = x1;
      newPointList[newPointCount].y = y1;
      ++newPointCount;

      x0 = x1;
      y0 = y1;
    }
    XLOG_DEBUG_CHECK(newPointCount == newMaxPoints);
    free(pointList);
    pointList = newPointList;
    pointCount = newPointCount;
  }

  // Draw line
  CGContextBeginPath(context);
  BOOL visible = NO;
  size_t i = _FindFirstVisibleNodeIndex(pointList, pointCount, maxY);
  while (1) {
    // Skip points until entering visible area
    if (!visible) {
      CGFloat y = pointList[i + 3].y;
      if (y > maxY) {
        i += 3;
        if (i == pointCount - 1) {
          break;  // TODO: Why is this happening?
        }
        continue;
      }
    }

    CGFloat x0 = pointList[i].x;
    CGFloat y0 = pointList[i].y;
    CGFloat x1 = pointList[i + 1].x;
    CGFloat y1 = pointList[i + 1].y;

    // Draw line start
    if (!visible) {
      _AddClippedLineSegment(context, x0, y0, x1, y1, minY, maxY);

      x0 = x1;
      y0 = y1;
      x1 = pointList[i + 2].x;
      y1 = pointList[i + 2].y;
      i += 1;
    }

    // Draw line segment
    _AddClippedLineSegment(context, x0, y0, x1, y1, minY, maxY);

    // Check if exiting visible area
    if (y0 < minY) {
      i = pointCount - 3;
    }

    // Draw line end
    if (i == pointCount - 3) {
      x0 = x1;
      y0 = y1;
      x1 = pointList[i + 2].x;
      y1 = pointList[i + 2].y;
      _AddClippedLineSegment(context, x0, y0, x1, y1, minY, maxY);

      visible = YES;
      break;  // We're done
    }

    // Draw line corner
    x0 = x1;
    y0 = y1;
    x1 = pointList[i + 2].x;
    y1 = pointList[i + 2].y;
    CGFloat x2 = pointList[i + 3].x;
    CGFloat y2 = pointList[i + 3].y;
    CGContextMoveToPoint(context, x0, y0);
    CGContextAddQuadCurveToPoint(context, x1, y1, x2, y2);

    i += 3;
    visible = YES;
  }

  BOOL shouldDraw = visible && [self needsToDrawRect:CGRectInset(CGContextGetPathBoundingBox(context), -kMainLineWidth, -kMainLineWidth)];
  if (shouldDraw) {
    XLOG_DEBUG_CHECK(!line.virtual || [[(GINode*)line.nodes[0] layer] index] == 0);
    if (line.virtual) {
      // A virtual line can be the tip of a real branch; only its dummy prefix is dashed
      GINode* firstRealNode = _FirstRealNode(line);
      XLOG_DEBUG_CHECK(firstRealNode);

      CGPathRef path = CGContextCopyPath(context);
      CGContextBeginPath(context);
      CGMutablePathRef solidPath = CGPathCreateMutable();
      CGMutablePathRef dashedPath = CGPathCreateMutable();
      CGFloat transitionY = CONVERT_Y(offset - firstRealNode.layer.y);
      _SplitLinePath(path, transitionY, solidPath, dashedPath);
      if (!CGPathIsEmpty(solidPath)) {
        _StrokeLinePath(line, context, solidPath, line.branchMainLine ? kMainLineWidth : kSubLineWidth, NO, line.color);
      }
      if (!CGPathIsEmpty(dashedPath)) {
        _StrokeLinePath(line, context, dashedPath, kSubLineWidth, YES, line.color);
      }
      CGPathRelease(solidPath);
      CGPathRelease(dashedPath);
      CGPathRelease(path);
    } else {
      _StrokeLinePath(line, context, NULL, line.branchMainLine ? kMainLineWidth : kSubLineWidth, NO, line.color);
    }
  }

  if (recompute) {
    data = [[NSData alloc] initWithBytesNoCopy:pointList length:(pointCount * sizeof(CGPoint)) freeWhenDone:YES];
    objc_setAssociatedObject(line, _associatedObjectDataKey, data, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [data release];
  }
}

// At a branch endpoint the connector continues vertically through the dot,
// even when its drawing line also contains older commits on the branch.
static char _compactEndpointKey;
static char _compactConnectionSidesKey;

typedef struct {
  CGPoint start, firstControl, secondControl, end;
} GICompactCurve;

static CGPoint _CompactGridPoint(GINode* node) {
  return CGPointMake(node.x, node.layer.y);
}

static GICompactCurve _CompactCurve(NSArray<GINode*>* nodes, NSRange span) {
  NSUInteger last = NSMaxRange(span);
  CGPoint start = _CompactGridPoint(nodes[span.location]);
  CGPoint end = _CompactGridPoint(nodes[last]);
  CGFloat drop = end.y - start.y;
  CGFloat direction = fabs(end.x - start.x) > kEpsilon ? copysign(1, end.x - start.x) : 0;
  BOOL startSplits = [objc_getAssociatedObject(nodes[span.location], &_compactConnectionSidesKey) unsignedIntegerValue] == 3;
  BOOL endSplits = [objc_getAssociatedObject(nodes[last], &_compactConnectionSidesKey) unsignedIntegerValue] == 3;
  CGFloat entrySlope = (!nodes[span.location].dummy &&
                        ![objc_getAssociatedObject(nodes[span.location], &_compactEndpointKey) boolValue]) ? direction : 0;
  CGFloat exitSlope = (!nodes[last].dummy &&
                       ![objc_getAssociatedObject(nodes[last], &_compactEndpointKey) boolValue]) ? direction : 0;
  // At a 45-degree lane change, diagonal handles are collinear with the
  // endpoints and collapse the curve to a straight stroke. Match adjacent
  // vertical segments so their joins remain smooth through the commit dots.
  if (fabs(fabs(end.x - start.x) - drop) < kEpsilon) {
    if (!startSplits && span.location && fabs(nodes[span.location - 1].x - start.x) < kEpsilon) entrySlope = 0;
    if (!endSplits && last + 1 < nodes.count && fabs(nodes[last + 1].x - end.x) < kEpsilon) exitSlope = 0;
  }
  CGFloat entry = drop / 2 / hypot(entrySlope, 1);
  CGFloat exit = drop / 2 / hypot(exitSlope, 1);
  return (GICompactCurve){ start, CGPointMake(start.x + entrySlope * entry, start.y + entry),
                          CGPointMake(end.x - exitSlope * exit, end.y - exit), end };
}

static CGFloat _CompactCurveX(GICompactCurve curve, CGFloat row) {
  if (fabs(curve.start.x - curve.end.x) < kEpsilon || row <= curve.start.y) return curve.start.x;
  if (row >= curve.end.y) return curve.end.x;
  CGFloat lower = 0, upper = 1;
  for (NSUInteger iteration = 0; iteration < 18; ++iteration) {
    CGFloat t = (lower + upper) / 2, u = 1 - t;
    CGFloat y = u*u*u*curve.start.y + 3*u*u*t*curve.firstControl.y +
                3*u*t*t*curve.secondControl.y + t*t*t*curve.end.y;
    if (y < row) lower = t; else upper = t;
  }
  CGFloat t = (lower + upper) / 2, u = 1 - t;
  return u*u*u*curve.start.x + 3*u*u*t*curve.firstControl.x +
         3*u*t*t*curve.secondControl.x + t*t*t*curve.end.x;
}

static BOOL _CompactCurvesIntersect(GICompactCurve curve, GICompactCurve other) {
  if (MAX(curve.start.x, curve.end.x) < MIN(other.start.x, other.end.x) - 0.1 ||
      MAX(other.start.x, other.end.x) < MIN(curve.start.x, curve.end.x) - 0.1) return NO;
  CGFloat top = MAX(curve.start.y, other.start.y), bottom = MIN(curve.end.y, other.end.y);
  CGFloat previous = 0;
  for (CGFloat row = top; row <= bottom + kEpsilon; row += 0.125) {
    CGFloat gap = _CompactCurveX(curve, row) - _CompactCurveX(other, row);
    if (fabs(gap) < 0.1 || (row > top && previous * gap < 0)) return YES;
    previous = gap;
  }
  return NO;
}

// A wider bend may relocate a crossing already present in its original edge.
// Do not force that unavoidable crossing back into a single crowded row.
static BOOL _CompactExistingCrossing(NSArray<GINode*>* nodes, NSUInteger edge, NSArray<GINode*>* otherNodes) {
  GICompactCurve original = _CompactCurve(nodes, NSMakeRange(edge - 1, 1));
  NSUInteger lower = 0, upper = otherNodes.count - 1;
  while (lower < upper) {
    NSUInteger middle = (lower + upper) / 2;
    if (otherNodes[middle].layer.y < original.start.y) lower = middle + 1; else upper = middle;
  }
  NSUInteger first = lower ? lower - 1 : 0;
  for (NSUInteger i = first; i + 1 < otherNodes.count && otherNodes[i].layer.y < original.end.y; ++i) {
    if (nodes[edge - 1] == otherNodes[i] || nodes[edge - 1] == otherNodes[i + 1] ||
        nodes[edge] == otherNodes[i] || nodes[edge] == otherNodes[i + 1]) continue;
    GICompactCurve other = _CompactCurve(otherNodes, NSMakeRange(i, 1));
    if (_CompactCurvesIntersect(original, other)) return YES;
  }
  return NO;
}

static NSArray<NSValue*>* _CompactSpans(GILine* line, NSDictionary<NSNumber*, NSValue*>* arrivals) {
  NSArray<GINode*>* nodes = line.nodes;
  NSMutableDictionary<NSNumber*, NSNumber*>* ends = [NSMutableDictionary dictionary];
  for (NSValue* value in arrivals.allValues) {
    NSRange span = value.rangeValue;
    ends[@(span.location)] = @(NSMaxRange(span));
  }
  NSMutableArray<NSValue*>* spans = [NSMutableArray array];
  for (NSUInteger first = 0; first + 1 < nodes.count;) {
    NSUInteger last = ends[@(first)] ? ends[@(first)].unsignedIntegerValue : first + 1;
    while (nodes[last].dummy && last + 1 < nodes.count && !ends[@(last)]) {
      CGPoint a = _CompactGridPoint(nodes[first]), b = _CompactGridPoint(nodes[last]), c = _CompactGridPoint(nodes[last + 1]);
      if (fabs((b.x-a.x)*(c.y-b.y) - (b.y-a.y)*(c.x-b.x)) > kEpsilon || (b.x-a.x)*(c.x-b.x) < 0) break;
      ++last;
    }
    [spans addObject:[NSValue valueWithRange:NSMakeRange(first, last - first)]];
    first = last;
  }
  return spans;
}

- (void)_updateCompactSpans {
  for (GINode* node in _graph.nodes) {
    objc_setAssociatedObject(node, &_compactEndpointKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(node, &_compactConnectionSidesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  for (GILine* line in _graph.lines) {
    GINode* first = nil;
    GINode* last = nil;
    for (GINode* node in line.nodes) {
      if (!node.dummy && node.primaryLine == line) {
        if (!first) first = node;
        last = node;
      }
    }
    if (first) objc_setAssociatedObject(first, &_compactEndpointKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // The oldest commit on a side branch is its other endpoint. Its next
    // connection joins history owned by another line, possibly after waiting.
    if (last && last != line.nodes.lastObject) {
      objc_setAssociatedObject(last, &_compactEndpointKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  }
  // Interior commits with connections on both sides fan out diagonally.
  // Branch endpoints retain their vertical, half-gap handles.
  for (GILine* line in _graph.lines) {
    for (NSUInteger i = 1; i < line.nodes.count; ++i) {
      GINode* child = line.nodes[i - 1];
      GINode* parent = line.nodes[i];
      CGFloat delta = parent.x - child.x;
      if (fabs(delta) < kEpsilon) continue;
      NSUInteger childSide = delta < 0 ? 1 : 2;
      NSUInteger parentSide = delta < 0 ? 2 : 1;
      NSUInteger childSides = [objc_getAssociatedObject(child, &_compactConnectionSidesKey) unsignedIntegerValue];
      NSUInteger parentSides = [objc_getAssociatedObject(parent, &_compactConnectionSidesKey) unsignedIntegerValue];
      objc_setAssociatedObject(child, &_compactConnectionSidesKey, @(childSides | childSide), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      objc_setAssociatedObject(parent, &_compactConnectionSidesKey, @(parentSides | parentSide), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  }
  NSMutableDictionary<NSValue*, NSMutableDictionary<NSNumber*, NSValue*>*>* plans = [NSMutableDictionary dictionary];
  for (GILine* line in _graph.lines) {
    NSValue* key = [NSValue valueWithNonretainedObject:line];
    NSMutableDictionary<NSNumber*, NSValue*>* arrivals = [NSMutableDictionary dictionary];
    NSArray<GINode*>* nodes = line.nodes;
    for (NSUInteger end = 1; end < nodes.count; ++end) {
      GINode* waiting = nodes[end - 1];
      CGFloat width = fabs(nodes[end].x - waiting.x);
      if (!waiting.dummy || width <= 1) continue;
      NSUInteger first = end - 1;
      while (first && nodes[first - 1].dummy && fabs(nodes[first - 1].x - waiting.x) < kEpsilon &&
             nodes[end].layer.y - nodes[first - 1].layer.y <= ceil(width)) --first;
      if (first + 1 < end) arrivals[@(end)] = [NSValue valueWithRange:NSMakeRange(first, end - first)];
    }
    for (NSUInteger first = 0; first + 1 < nodes.count; ++first) {
      GINode* waiting = nodes[first + 1];
      CGFloat width = fabs(waiting.x - nodes[first].x);
      if (nodes[first].dummy || !waiting.dummy || width <= 1) continue;
      NSUInteger runEnd = first + 1;
      while (runEnd + 1 < nodes.count && nodes[runEnd].dummy && fabs(nodes[runEnd].x - waiting.x) < kEpsilon) ++runEnd;
      NSUInteger last = first + 1;
      while (last + 1 <= runEnd && fabs(nodes[last + 1].x - waiting.x) < kEpsilon &&
             nodes[last + 1].layer.y - nodes[first].layer.y <= ceil(width)) ++last;
      NSValue* arrival = arrivals[@(runEnd)];
      if (arrival && arrival.rangeValue.location < last) {
        // If both bends compete for a short waiting track, share its height
        // in proportion to their horizontal spans, without overlapping them.
        CGFloat otherWidth = fabs(nodes[runEnd].x - waiting.x);
        CGFloat splitOffset = floor((runEnd - first) * width / (width + otherWidth));
        NSUInteger split = first + (NSUInteger)splitOffset;
        split = MAX(first + 1, MIN(runEnd - 1, split));
        last = MIN(last, split);
        NSUInteger arrivalStart = MAX(arrival.rangeValue.location, split);
        if (arrivalStart + 1 < runEnd) arrivals[@(runEnd)] = [NSValue valueWithRange:NSMakeRange(arrivalStart, runEnd - arrivalStart)];
        else [arrivals removeObjectForKey:@(runEnd)];
      }
      if (first + 1 < last) arrivals[@(first + 1)] = [NSValue valueWithRange:NSMakeRange(first, last - first)];
    }
    // Short merge connectors need no intermediate waiting track when one
    // cubic fits between their endpoints without reversing its x direction.
    NSUInteger mergeEnd = 1;
    while (mergeEnd < nodes.count && nodes[mergeEnd].dummy) ++mergeEnd;
    if (mergeEnd > 1 && mergeEnd < nodes.count && !nodes[0].dummy &&
        nodes[0].commit.parents.count > 1 &&
        [nodes[0].commit.parents containsObject:nodes[mergeEnd].commit] &&
        ![nodes[0].commit.parents.firstObject isEqualToCommit:nodes[mergeEnd].commit]) {
      GICompactCurve curve = _CompactCurve(nodes, NSMakeRange(0, mergeEnd));
      CGFloat width = fabs(curve.end.x - curve.start.x), height = curve.end.y - curve.start.y;
      CGFloat direction = curve.end.x >= curve.start.x ? 1 : -1;
      BOOL monotone = direction * (curve.firstControl.x - curve.start.x) >= 0 &&
                      direction * (curve.secondControl.x - curve.firstControl.x) >= 0 &&
                      direction * (curve.end.x - curve.secondControl.x) >= 0;
      // A shortcut must preserve the routed bend points. A detour that goes
      // past its destination and turns back needs separate local cubics;
      // shortening a whole-connector curve would give those bends wrong spans.
      for (NSUInteger i = 1; i <= mergeEnd && monotone; ++i) {
        if (direction * (nodes[i].x - nodes[i - 1].x) < -kEpsilon) monotone = NO;
      }
      if (width > kEpsilon && height <= 2 * sqrt(2) * width && monotone) {
        // This replaces only the merge prefix. Older real commits on the
        // same drawing line may have their own later departure/arrival bends.
        for (NSNumber* plannedEnd in arrivals.allKeys) {
          if (arrivals[plannedEnd].rangeValue.location < mergeEnd) {
            [arrivals removeObjectForKey:plannedEnd];
          }
        }
        arrivals[@(mergeEnd)] = [NSValue valueWithRange:NSMakeRange(0, mergeEnd)];
      }
    }
    plans[key] = arrivals;
  }
  // Plan neighbours together. Their proposed curves, rather than their old
  // vertical dummy tracks, determine whether a waiting row is actually free.
  NSMutableDictionary<NSNumber*, NSMutableDictionary<NSNumber*, NSMutableArray<NSArray*>*>*>* rows = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSValue*, NSArray<NSArray*>*>* recordsByLine = [NSMutableDictionary dictionary];
  // Keep the spatial index across retries. Only a line whose proposed bend
  // changed needs new records; rebuilding the whole graph per row is quadratic.
  void (^indexLine)(GILine*) = ^(GILine* line) {
    NSValue* key = [NSValue valueWithNonretainedObject:line];
    for (NSArray* record in recordsByLine[key]) {
      GICompactCurve curve;
      [record[2] getValue:&curve size:sizeof(curve)];
      for (NSInteger row = floor(curve.start.y); row < ceil(curve.end.y); ++row) {
        CGFloat a = _CompactCurveX(curve, row), b = _CompactCurveX(curve, row + 1);
        for (NSInteger column = floor(MIN(a, b) - 0.1); column <= floor(MAX(a, b) + 0.1); ++column) {
          [rows[@(row)][@(column)] removeObjectIdenticalTo:record];
        }
      }
    }
    NSMutableArray<NSArray*>* records = [NSMutableArray array];
    for (NSValue* value in _CompactSpans(line, plans[key])) {
      GICompactCurve curve = _CompactCurve(line.nodes, value.rangeValue);
      NSArray* record = @[ line, value, [NSValue valueWithBytes:&curve objCType:@encode(GICompactCurve)] ];
      [records addObject:record];
      for (NSInteger row = floor(curve.start.y); row < ceil(curve.end.y); ++row) {
        if (!rows[@(row)]) rows[@(row)] = [NSMutableDictionary dictionary];
        CGFloat a = _CompactCurveX(curve, row), b = _CompactCurveX(curve, row + 1);
        for (NSInteger column = floor(MIN(a, b) - 0.1); column <= floor(MAX(a, b) + 0.1); ++column) {
          if (!rows[@(row)][@(column)]) rows[@(row)][@(column)] = [NSMutableArray array];
          [rows[@(row)][@(column)] addObject:record];
        }
      }
    }
    recordsByLine[key] = records;
  };
  for (GILine* line in _graph.lines) {
    @autoreleasepool { indexLine(line); }
  }
  NSMutableDictionary<NSValue*, NSMutableArray<GILine*>*>* branchLines = [NSMutableDictionary dictionary];
  for (GILine* line in _graph.lines) {
    NSValue* key = [NSValue valueWithNonretainedObject:line.branch ?: (id)line];
    if (!branchLines[key]) branchLines[key] = [NSMutableArray array];
    [branchLines[key] addObject:line];
  }
  NSMutableDictionary<NSString*, NSNumber*>* existingCrossings = [NSMutableDictionary dictionary];
  BOOL changed;
  do {
    changed = NO;
    @autoreleasepool {
      for (GILine* line in _graph.lines) {
        BOOL lineChanged = NO;
        NSMutableDictionary<NSNumber*, NSValue*>* arrivals = plans[[NSValue valueWithNonretainedObject:line]];
        for (NSNumber* endValue in [arrivals.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
          while (arrivals[endValue]) {
            NSRange proposed = arrivals[endValue].rangeValue;
            NSUInteger first = proposed.location, end = NSMaxRange(proposed);
            BOOL departure = endValue.unsignedIntegerValue == first + 1;
            GICompactCurve curve = _CompactCurve(line.nodes, NSMakeRange(first, end - first));
            // Records describe segments by identity. NSArray hashes collide for
            // equal-length records, making a value-based set quadratic here.
            NSHashTable<NSArray*>* neighbours = [NSHashTable hashTableWithOptions:(NSPointerFunctionsOptions)(NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality)];
            // Query only cells swept by this curve, rather than every segment
            // sharing its vertical span (thousands in a repository with many refs).
            for (NSInteger row = floor(curve.start.y); row < ceil(curve.end.y); ++row) {
              CGFloat a = _CompactCurveX(curve, row), b = _CompactCurveX(curve, row + 1);
              for (NSInteger column = floor(MIN(a, b) - 0.1); column <= floor(MAX(a, b) + 0.1); ++column) {
                for (NSArray* record in rows[@(row)][@(column)]) [neighbours addObject:record];
              }
            }
            BOOL blocked = NO;
            // Existing branch crossings may move, but real commit dots must
            // remain unambiguous even when their branch is already crossed.
            for (NSUInteger row = ((GINode*)line.nodes[first]).layer.index + 1; row < ((GINode*)line.nodes[end]).layer.index; ++row) {
              CGFloat x = _CompactCurveX(curve, ((GILayer*)_graph.layers[row]).y);
              for (GINode* node in ((GILayer*)_graph.layers[row]).nodes) {
                if (!node.dummy && fabs(node.x - x) < 0.25) { blocked = YES; break; }
              }
              if (blocked) break;
            }
            for (NSArray* record in neighbours) {
              if (blocked) break;
              GILine* otherLine = record[0];
              if (otherLine == line) continue;
              NSRange otherSpan = [record[1] rangeValue];
              // Connections can converge at a shared commit without a collision.
              if (line.nodes[first] == otherLine.nodes[otherSpan.location] || line.nodes[first] == otherLine.nodes[NSMaxRange(otherSpan)] ||
                  line.nodes[end] == otherLine.nodes[otherSpan.location] || line.nodes[end] == otherLine.nodes[NSMaxRange(otherSpan)]) continue;
              GICompactCurve other;
              [record[2] getValue:&other size:sizeof(other)];
              if (_CompactCurvesIntersect(curve, other)) {
                id crossedBranch = otherLine.branch ?: (id)otherLine;
                NSString* crossingKey = [NSString stringWithFormat:@"%p-%lu-%p", line, (unsigned long)endValue.unsignedIntegerValue, crossedBranch];
                NSNumber* existing = existingCrossings[crossingKey];
                if (!existing) {
                  BOOL crossesBranch = NO;
                  for (GILine* originalLine in branchLines[[NSValue valueWithNonretainedObject:crossedBranch]]) {
                    if (originalLine != line && _CompactExistingCrossing(line.nodes, endValue.unsignedIntegerValue, originalLine.nodes)) {
                      crossesBranch = YES;
                      break;
                    }
                  }
                  existing = @(crossesBranch);
                  existingCrossings[crossingKey] = existing;
                }
                blocked = !existing.boolValue;
              }
              if (blocked) break;
            }
            if (blocked) {
              if (first + 2 < end) {
                NSRange shorter = departure ? NSMakeRange(first, end - first - 1) : NSMakeRange(first + 1, end - first - 1);
                arrivals[endValue] = [NSValue valueWithRange:shorter];
              } else {
                [arrivals removeObjectForKey:endValue];
              }
              changed = YES;
              lineChanged = YES;
            } else {
              break;
            }
          }
        }
        if (lineChanged) indexLine(line);
      }
    }
  } while (changed);
  NSMutableDictionary<NSValue*, NSArray<NSValue*>*>* spans = [NSMutableDictionary dictionary];
  for (GILine* line in _graph.lines) {
    NSValue* key = [NSValue valueWithNonretainedObject:line];
    spans[key] = _CompactSpans(line, plans[key]);
  }
  _compactSpans = [spans copy];
}

- (void)_drawCompactLine:(GILine*)line inContext:(CGContextRef)context clampedToRect:(CGRect)dirtyRect {
  NSArray* nodes = line.nodes;
  GINode* firstReal = _FirstRealNode(line);
  GINode* first = nodes.firstObject;
  GINode* incoming = nil;
  if (line.childLine) {
    for (NSUInteger i = 1; i < nodes.count; ++i) {
      GINode* node = nodes[i];
      if (!node.dummy) {
        incoming = node;
        break;
      }
    }
  }
  BOOL merge = incoming && first.commit.parents.count > 1 &&
               ![first.commit.parents.firstObject isEqualToCommit:incoming.commit];
  BOOL prefix = YES;
  BOOL mergePrefix = merge;
  NSColor* firstParentColor = firstReal.color;
  for (NSValue* spanValue in _compactSpans[[NSValue valueWithNonretainedObject:line]]) {
    NSRange span = spanValue.rangeValue;
    NSUInteger childIndex = span.location;
    NSUInteger i = NSMaxRange(span);
    GINode* child = nodes[childIndex];
    GINode* parent = nodes[i];
    if (!child.dummy) {
      firstParentColor = child.color;
    }
    if (child == firstReal) {
      prefix = NO;
    }
    if (incoming && (child.layer.index >= incoming.layer.index)) {
      mergePrefix = NO;
    }
    CGPoint start = [self positionForNode:child];
    CGPoint end = [self positionForNode:parent];
    CGRect bounds = CGRectInset(CGRectMake(MIN(start.x, end.x), MIN(start.y, end.y),
                                          fabs(start.x - end.x), fabs(start.y - end.y)), -(fabs(start.y - end.y) / 2 + kMainLineWidth), -(fabs(start.y - end.y) / 2 + kMainLineWidth));
    if (!CGRectIntersectsRect(bounds, dirtyRect)) {
      continue;
    }
    BOOL dashed = (line.virtual && prefix) || mergePrefix;
    // Use the same geometry for clearance planning and actual rendering.
    GICompactCurve curve = _CompactCurve(nodes, span);
    CGContextBeginPath(context);
    CGContextMoveToPoint(context, start.x, start.y);
    CGContextAddCurveToPoint(context, CONVERT_X(curve.firstControl.x), CONVERT_Y(_graph.size.height - curve.firstControl.y),
                            CONVERT_X(curve.secondControl.x), CONVERT_Y(_graph.size.height - curve.secondControl.y), end.x, end.y);
    // A drawing line can continue into ancestry owned by another trunk.
    // Keep the most recent real child's color across dummy waiting rows;
    // their commit points ahead to the ancestor we have not reached yet.
    NSColor* color = mergePrefix ? incoming.color : firstParentColor;
    _StrokeLinePath(line, context, NULL, line.branchMainLine && !dashed ? kMainLineWidth : kSubLineWidth, dashed, color);
    if (parent == incoming) {
      mergePrefix = NO;
    }
  }
}

// Builds the title of the branch without the hidden branch names and returns it retained
static NSMutableAttributedString* _CreateBranchTitle(GIBranch* branch, NSColor* color, GIGraphOptions options, NSSet* hiddenBranchNames, NSDictionary** attributes) {
  // Cache common format for multiline string
  static NSMutableDictionary* multilineTitleAttributes = nil;
  if (multilineTitleAttributes == nil) {
    multilineTitleAttributes = [[NSMutableDictionary alloc] init];

    CTFontRef titleFont = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 13.0, CFSTR("en-US"));
    multilineTitleAttributes[NSFontAttributeName] = (id)titleFont;
    CFRelease(titleFont);

    NSMutableParagraphStyle* style = [[NSMutableParagraphStyle alloc] init];
    style.lineHeightMultiple = 0.85;
    multilineTitleAttributes[NSParagraphStyleAttributeName] = style;
    [style release];
  }
  multilineTitleAttributes[NSForegroundColorAttributeName] = [color shadowWithLevel:0.2];
  // Cache bold font and calculate darker color for building multiline string
  static CTFontRef boldFont = NULL;
  if (boldFont == NULL) {
    boldFont = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem, 13.0, CFSTR("en-US"));
  }
  NSColor* darkColor = NSColor.labelColor;

  // Start new attributed string for the branch title
  NSMutableAttributedString* multilineTitle = [[NSMutableAttributedString alloc] initWithString:@""];
  [multilineTitle beginEditing];

  NSMutableSet* displayedUpstreams = [NSMutableSet set];
  for (GCHistoryLocalBranch* localBranch in branch.localBranches) {
    if ([hiddenBranchNames containsObject:localBranch.fullName]) {
      continue;
    }
    NSString* branchName = localBranch.name;
    GCBranch* upstream = localBranch.upstream;
    BOOL inlineUpstream = (options & kGIGraphOption_CompactLayout) && upstream;
    NSRange branchNameRange = NSMakeRange(multilineTitle.length, branchName.length);
    _AppendAttributedString((CFMutableAttributedStringRef)multilineTitle, [NSString stringWithFormat:(inlineUpstream ? @"%@ → " : @"%@\n"), branchName], multilineTitleAttributes);
    [multilineTitle addAttribute:NSFontAttributeName value:(id)boldFont range:branchNameRange];
    [multilineTitle addAttribute:NSForegroundColorAttributeName value:darkColor range:branchNameRange];

    if (upstream) {
      [displayedUpstreams addObject:upstream.fullName];
      _AppendAttributedString((CFMutableAttributedStringRef)multilineTitle, [NSString stringWithFormat:(inlineUpstream ? @"%@\n" : @"⬅ %@\n"), upstream.name], multilineTitleAttributes);

      NSString* upstreamName = [upstream isKindOfClass:GCRemoteBranch.class] ? [(GCRemoteBranch*)upstream branchName] : upstream.name;
      NSRange upstreamNameRange = NSMakeRange(multilineTitle.length - upstreamName.length - 1, upstreamName.length);  // -1 to exclude '\n'
      [multilineTitle addAttribute:NSForegroundColorAttributeName value:darkColor range:upstreamNameRange];
    }

    if (!(options & kGIGraphOption_CompactLayout)) {
      _AppendAttributedString((CFMutableAttributedStringRef)multilineTitle, @"\n", nil);
    }
  }

  NSUInteger additionalRemotes = 0;
  for (GCHistoryRemoteBranch* remoteBranch in branch.remoteBranches) {
    if ([hiddenBranchNames containsObject:remoteBranch.fullName]) {
      continue;
    }
    if ((options & kGIGraphOption_CompactLayout) && [displayedUpstreams containsObject:remoteBranch.fullName]) {
      continue;
    }
    ++additionalRemotes;
    NSString* branchName = remoteBranch.branchName;
    _AppendAttributedString((CFMutableAttributedStringRef)multilineTitle, [NSString stringWithFormat:@"%@\n", remoteBranch.name], multilineTitleAttributes);
    NSRange branchNameRange = NSMakeRange(multilineTitle.length - branchName.length - 1, branchName.length);  // -1 to exclude '\n'
    [multilineTitle addAttribute:NSFontAttributeName value:(id)boldFont range:branchNameRange];
    [multilineTitle addAttribute:NSForegroundColorAttributeName value:darkColor range:branchNameRange];
  }

  if (additionalRemotes) {
    if (!(options & kGIGraphOption_CompactLayout)) {
      _AppendAttributedString((CFMutableAttributedStringRef)multilineTitle, @"\n", nil);
    }
  }

  for (GCHistoryTag* tag in branch.tags) {
    NSString* tagName = tag.name;
    _AppendAttributedString((CFMutableAttributedStringRef)multilineTitle, [NSString stringWithFormat:@"[%@]\n", tagName], multilineTitleAttributes);
    NSRange tagNameRange = NSMakeRange(multilineTitle.length - tagName.length - 2, tagName.length);  // -2 to exclude char ']' plus '\n'
    [multilineTitle addAttribute:NSFontAttributeName value:(id)boldFont range:tagNameRange];
    [multilineTitle addAttribute:NSForegroundColorAttributeName value:darkColor range:tagNameRange];
  }

  if (branch.tags.count) {
    if (!(options & kGIGraphOption_CompactLayout)) {
      _AppendAttributedString((CFMutableAttributedStringRef)multilineTitle, @"\n", nil);
    }
  }

  [multilineTitle endEditing];
  if (attributes) {
    *attributes = multilineTitleAttributes;
  }
  return multilineTitle;
}

static CGSize _CompactTitleSize(GIGraph* graph) {
  CGFloat height = 0;
  CGFloat width = 0;
  for (GIBranch* branch in graph.branches) {
    // Hidden branch names are not passed, as they only shorten titles and the size must not depend on the filter
    NSMutableAttributedString* title = _CreateBranchTitle(branch, NSColor.labelColor, graph.options, nil, NULL);
    if (title.length) {
      CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)title);
      CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRangeMake(0, title.length), NULL, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NULL);
      CGPathRef path = CGPathCreateWithRect(CGRectMake(kTitleOffsetX, kTitleOffsetY, ceil(size.width), ceil(size.height)), NULL);
      CTFrameRef frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, title.length), path, NULL);
      CFArrayRef lines = CTFrameGetLines(frame);
      for (CFIndex i = 0; i < CFArrayGetCount(lines); ++i) {
        CTLineRef line = (CTLineRef)CFArrayGetValueAtIndex(lines, i);
        CGPoint origin;
        CTFrameGetLineOrigins(frame, CFRangeMake(i, 1), &origin);
        origin.x += kTitleOffsetX + origin.y;
        origin.y += kTitleOffsetY;
        CGRect bounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
        CGFloat top = (origin.x + origin.y + CGRectGetMaxX(bounds) + CGRectGetMaxY(bounds)) * M_SQRT1_2;
        height = MAX(height, top - branch.tipNode.layer.y * kSpacingY);
        CGFloat right = (origin.x - origin.y + CGRectGetMaxX(bounds) - CGRectGetMinY(bounds)) * M_SQRT1_2;
        width = MAX(width, branch.tipNode.x * kSpacingX + right);
      }
      CFRelease(frame);
      CGPathRelease(path);
      CFRelease(framesetter);
    }
    [title release];
  }
  return CGSizeMake(ceil(width), ceil(height));
}

// Lays out the title of the branch without the hidden branch names and returns it retained, with a NULL frame if the title is empty
static GIBranchTitleLayout* _CreateBranchTitleLayout(GIBranch* branch, NSColor* color, GIGraphOptions options, NSSet* hiddenBranchNames) {
  NSDictionary* multilineTitleAttributes = nil;
  NSMutableAttributedString* multilineTitle = _CreateBranchTitle(branch, color, options, hiddenBranchNames, &multilineTitleAttributes);
  if (multilineTitle.length == 0) {
    [multilineTitle release];
    return [[GIBranchTitleLayout alloc] init];  // This should only happen if we have a detached HEAD with no other references pointing to the commit
  }

  // Prepare CoreText string from the rich attributed title
  CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)multilineTitle);
  CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRangeMake(0, multilineTitle.length), NULL, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NULL);
  CGRect textRect = CGRectMake(kTitleOffsetX, kTitleOffsetY, ceil(size.width), ceil(size.height));
  CGPathRef path = CGPathCreateWithRect(textRect, NULL);
  CTFrameRef frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, multilineTitle.length), path, NULL);
  CFAttributedStringRef ellipsis = CFAttributedStringCreate(kCFAllocatorDefault, CFSTR("\u2026"), (CFDictionaryRef)multilineTitleAttributes);
  CTLineRef ellipsisToken = CTLineCreateWithAttributedString(ellipsis);

  GIBranchTitleLayout* layout = [[GIBranchTitleLayout alloc] initWithFrame:frame ellipsisToken:ellipsisToken size:size textRect:textRect];

  // Clean up
  [multilineTitle release];
  CGPathRelease(path);
  CFRelease(ellipsisToken);
  CFRelease(ellipsis);
  CFRelease(frame);
  CFRelease(framesetter);
  return layout;
}

// Returns the layout of the title of the branch, cached until the generation changes
static GIBranchTitleLayout* _BranchTitleLayout(GIBranch* branch, NSColor* color, GIGraphOptions options, NSSet* hiddenBranchNames, NSUInteger generation) {
  GIBranchTitleLayout* layout = objc_getAssociatedObject(branch, _associatedTitleLayoutKey);
  if (!layout || (layout.generation != generation)) {
    layout = _CreateBranchTitleLayout(branch, color, options, hiddenBranchNames);
    layout.generation = generation;
    objc_setAssociatedObject(branch, _associatedTitleLayoutKey, layout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [layout release];
  }
  return layout;
}

// Returns whether a title drawn at (x, y) with the given text rect may intersect the rect, accounting for its rotation and line offsets
// Uses the full text width since a line may be drawn wider than kMaxBranchTitleWidth when the next title is far enough
static BOOL _BranchTitleIntersectsRect(CGFloat x, CGFloat y, CGRect textRect, CGRect rect) {
  CGAffineTransform transform = CGAffineTransformRotate(CGAffineTransformMakeTranslation(x, y), 45.0 / 180.0 * M_PI);
  CGRect bounds = CGRectMake(0, 0, textRect.origin.x + textRect.size.height + textRect.size.width + 20, textRect.origin.y + textRect.size.height);
  return CGRectIntersectsRect(CGRectInset(CGRectApplyAffineTransform(bounds, transform), -8, -8), rect);
}

// Returns the top-left corner of a title drawn at (x, y) with the given size
static CGPoint _BranchTitleCorner(CGFloat x, CGFloat y, CGSize size) {
  return CGPointMake(x - kTitleOffsetX, y + (size.height + kTitleOffsetY) * sqrt(2.0));
}

static void _DrawBranchTitle(CGContextRef context, CGFloat x, CGFloat y, CGPoint* previousBranchCorner, NSMutableArray<NSValue*>* titleRowBounds, GIBranchTitleLayout* layout, NSColor* color, CGRect dirtyRect) {
  CTFrameRef frame = layout.frame;
  CTLineRef ellipsisToken = layout.ellipsisToken;
  CGSize size = layout.size;
  CGRect textRect = layout.textRect;
  if (frame == NULL) {
    return;
  }
  // Rows of every title limit the width of the titles drawn after them in the compact layout, so titles outside the
  // drawing area can only be skipped in the classic layout, where they are only limited by the corner of the previous one
  if (!titleRowBounds && !_BranchTitleIntersectsRect(x, y, textRect, dirtyRect)) {
    if (previousBranchCorner) {
      *previousBranchCorner = _BranchTitleCorner(x, y, size);  // Still limits the width of the title next to it
    }
    return;
  }

  // Rotate context to draw labels with angle
  CGContextSaveGState(context);
  CGContextTranslateCTM(context, x, y);
  CGFloat radians = 45.0 / 180.0 * M_PI;
  CGContextRotateCTM(context, radians);

  // Make a transform copy to calculate rotated corner coordinates
  CGAffineTransform transform = CGAffineTransformRotate(CGAffineTransformTranslate(CGAffineTransformIdentity, x, y), radians);

  // All titles have the same rotation. Compare individual glyph rows in a
  // common unrotated space instead of treating a multiline block as one corner.
  CGPoint titleOrigin = CGPointApplyAffineTransform(CGPointMake(x, y), CGAffineTransformMakeRotation(-radians));
  NSUInteger previousRowCount = titleRowBounds.count;
  // Draw text and separators
  NSColor* separatorColor = [color colorWithAlphaComponent:0.6];
  CGFloat lastLineWidth = 0.0;
  CFArrayRef lines = CTFrameGetLines(frame);
  for (CFIndex i = 0, count = CFArrayGetCount(lines); i < count; ++i) {
    CTLineRef line = CFArrayGetValueAtIndex(lines, i);
    CGPoint origin;
    CTFrameGetLineOrigins(frame, CFRangeMake(i, 1), &origin);

    origin.x += textRect.origin.x + origin.y;
    origin.y += textRect.origin.y;

    CGFloat ascent;
    CGFloat descent;
    CGFloat lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, NULL);

    // Draw separator in case of new line which is guaranteed by the building algorithm
    CFRange stringRange = CTLineGetStringRange(line);
    if (stringRange.length == 1) {
      CGRect underlineRect = CGRectMake(floor(origin.x - 1.0), floor(origin.y - 1.0), ceil(lastLineWidth + ascent - descent), ceil(ascent - descent - 1.0));
      CGContextMoveToPoint(context, underlineRect.origin.x + 0.5, underlineRect.origin.y);
      CGContextAddLineToPoint(context, underlineRect.origin.x + underlineRect.size.height + 0.5, underlineRect.origin.y + underlineRect.size.height);
      CGContextAddLineToPoint(context, underlineRect.origin.x + underlineRect.size.width, underlineRect.origin.y + underlineRect.size.height);
      CGContextSetStrokeColorWithColor(context, separatorColor.CGColor);
      CGContextStrokePath(context);
      continue;
    }

#if __DEBUG_BOXES__
    CGRect labelRect = CGRectMake(origin.x, origin.y - descent, lineWidth, ascent + descent);
    CGContextSetRGBFillColor(context, 1.0, 0.0, 0.0, 0.333);
    CGContextFillRect(context, labelRect);
#endif

    // Max width will be reduced if it crosses titles of the next branch
    CGFloat maxBranchTitleWidth = titleRowBounds ? CGFLOAT_MAX : kMaxBranchTitleWidth;
    CGRect glyphBounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGRect rowBounds = CGRectOffset(glyphBounds, titleOrigin.x + origin.x, titleOrigin.y + origin.y);
    if (titleRowBounds) {
      for (NSUInteger row = 0; row < previousRowCount; ++row) {
        CGRect neighbour = [titleRowBounds[row] rectValue];
        if ((CGRectGetMaxY(rowBounds) + 1 > CGRectGetMinY(neighbour)) &&
            (CGRectGetMinY(rowBounds) - 1 < CGRectGetMaxY(neighbour)) &&
            (CGRectGetMaxX(neighbour) > CGRectGetMinX(rowBounds))) {
          maxBranchTitleWidth = MIN(maxBranchTitleWidth, MAX(0, CGRectGetMinX(neighbour) - titleOrigin.x - origin.x - 2));
        }
      }
    } else if (previousBranchCorner) {
      // Calculate the bottom-right coordinates for current line in rotated context
      CGPoint currentTitleCorner = CGPointMake(origin.x + lineWidth, origin.y - descent);
      CGPoint rotatedTitleCorner = CGPointApplyAffineTransform(currentTitleCorner, transform);

      // Calculate angle between bottom-right corner of the current line and top-left corner of the first title in the next branch
      CGFloat angleInRadians = atan2(rotatedTitleCorner.y - previousBranchCorner->y, rotatedTitleCorner.x - previousBranchCorner->x);
      if ((angleInRadians < M_PI / 4.0) && (angleInRadians > -M_PI / 2.0)) {
        // Reduce allowed width to avoid overlapping
        maxBranchTitleWidth = (previousBranchCorner->x - x - kTitleOffsetX) * sqrt(2.0);

#if __DEBUG_TITLE_CORNERS__
        // Draw a red point where the tail would be
        CGRect dotRect = CGRectMake(currentBranchCorner.x - 1.0, currentBranchCorner.y - 1.0, 2.0, 2.0);
        CGContextSetRGBFillColor(context, 1.0, 0.0, 0.0, 1.0);
        CGContextFillRect(context, dotRect);
#endif
      }
    }

    // Draw line with ellipsis in the end if needed
    CGContextSetTextPosition(context, origin.x, origin.y);
    if (lineWidth <= maxBranchTitleWidth) {
      CTLineDraw(line, context);
    } else {
      CTLineRef drawLine = CTLineCreateTruncatedLine(line, maxBranchTitleWidth, kCTLineTruncationEnd, ellipsisToken);
      if (drawLine) {
        CTLineDraw(drawLine, context);
        CFRelease(drawLine);
      }
    }

    if (titleRowBounds && maxBranchTitleWidth > 0) {
      rowBounds.size.width = MIN(rowBounds.size.width, maxBranchTitleWidth);
      [titleRowBounds addObject:[NSValue valueWithRect:rowBounds]];
    }
    // Remember last line width for the next separator below
    lastLineWidth = MIN(lineWidth, maxBranchTitleWidth);
  }

  // Reset context
  CGContextRestoreGState(context);

  if (previousBranchCorner) {
#if __DEBUG_TITLE_CORNERS__
    // Draw previous corner using semi-transparent red dot for debugging needs
    CGRect dotRect = CGRectMake(previousBranchCorner->x - 1.0, previousBranchCorner->y - 1.0, 2.0, 2.0);
    CGContextSetRGBFillColor(context, 1.0, 0.0, 0.0, 0.333);
    CGContextFillRect(context, dotRect);
#endif

    // Remember top-left title coordinates to limit drawing area for the left branch
    *previousBranchCorner = _BranchTitleCorner(x, y, size);
  }
}

static void _DrawNodeLabels(CGContextRef context, CGFloat x, CGFloat y, GINode* node, NSDictionary* tagAttributes, NSDictionary* branchAttributes, NSSet* hiddenBranchNames) {
  GCHistoryCommit* commit = node.commit;

  // Generate text
  NSMutableString* label = [[NSMutableString alloc] init];
  NSUInteger separator = NSNotFound;
  if (tagAttributes) {
    NSUInteger index = 0;
    for (GCHistoryTag* tag in commit.tags) {
      if (index) {
        [label appendString:@", "];
      }
      [label appendString:tag.name];
      if (tag.annotation) {
        [label appendString:@"*"];
      }
      ++index;
    }
  }
  if (branchAttributes) {
    NSUInteger index = 0;
    for (GCHistoryLocalBranch* branch in commit.localBranches) {
      if ([hiddenBranchNames containsObject:branch.fullName]) {
        continue;
      }
      if (separator == NSNotFound) {
        separator = label.length;
        if (separator) {
          [label appendString:@"\n"];
        }
      }
      if (index) {
        [label appendString:@", "];
      }
      [label appendString:branch.name];
      ++index;
    }
    for (GCHistoryRemoteBranch* branch in commit.remoteBranches) {
      if ([hiddenBranchNames containsObject:branch.fullName]) {
        continue;
      }
      if (separator == NSNotFound) {
        separator = label.length;
        if (separator) {
          [label appendString:@"\n"];
        }
      }
      if (index) {
        [label appendString:@", "];
      }
      [label appendString:branch.name];
      ++index;
    }
  }

  if (label.length) {
    // Prepare text

    CFMutableAttributedStringRef string = CFAttributedStringCreateMutable(kCFAllocatorDefault, label.length);
    CFAttributedStringBeginEditing(string);
    CFAttributedStringReplaceString(string, CFRangeMake(0, 0), (CFStringRef)label);
    if (separator != NSNotFound) {
      CFAttributedStringSetAttributes(string, CFRangeMake(0, separator), (CFDictionaryRef)tagAttributes, true);
      CFAttributedStringSetAttributes(string, CFRangeMake(separator, label.length - separator), (CFDictionaryRef)branchAttributes, true);
    } else {
      CFAttributedStringSetAttributes(string, CFRangeMake(0, label.length), (CFDictionaryRef)tagAttributes, true);
    }
    CFAttributedStringEndEditing(string);

    CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(string);
    CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRangeMake(0, CFAttributedStringGetLength(string)), NULL, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NULL);
    XLOG_DEBUG_CHECK(size.height <= kNodeLabelMaxHeight);
    CGRect textRect = CGRectMake(kLabelOffsetX, kLabelOffsetY, ceil(size.width), ceil(size.height));
    CGPathRef path = CGPathCreateWithRect(textRect, NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, CFAttributedStringGetLength(string)), path, NULL);
    CFAttributedStringRef tagCharacter = CFAttributedStringCreate(kCFAllocatorDefault, CFSTR("\u2026"), (CFDictionaryRef)tagAttributes);
    CTLineRef tagToken = CTLineCreateWithAttributedString(tagCharacter);
    CFAttributedStringRef branchCharacter = CFAttributedStringCreate(kCFAllocatorDefault, CFSTR("\u2026"), (CFDictionaryRef)branchAttributes);
    CTLineRef branchToken = CTLineCreateWithAttributedString(branchCharacter);

    // Prepare context

    CGContextSaveGState(context);
    CGContextTranslateCTM(context, x, y);

    // Draw label

    CGRect labelRect = CGRectInset(CGRectMake(textRect.origin.x, textRect.origin.y, MIN(textRect.size.width, kNodeLabelMaxWidth), textRect.size.height), -3.5, -2.5);
    CGContextSetFillColorWithColor(context, [NSColor.textBackgroundColor colorWithAlphaComponent:0.85].CGColor);
    GICGContextAddRoundedRect(context, labelRect, 4.0);
    CGContextFillPath(context);
    CGContextSetStrokeColorWithColor(context, NSColor.secondaryLabelColor.CGColor);
    GICGContextAddRoundedRect(context, labelRect, 4.0);
    CGContextStrokePath(context);

    CGContextMoveToPoint(context, 0, 0);
    CGContextAddLineToPoint(context, labelRect.origin.x + 1, labelRect.origin.y + 1);
    CGContextStrokePath(context);

    CGContextSetFillColorWithColor(context, NSColor.secondaryLabelColor.CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(-2, -2, 4, 4));

    // Draw text

    CGContextSetFillColorWithColor(context, NSColor.secondaryLabelColor.CGColor);
    CFArrayRef lines = CTFrameGetLines(frame);
    for (CFIndex i = 0, count = CFArrayGetCount(lines); i < count; ++i) {
      CTLineRef line = CFArrayGetValueAtIndex(lines, i);
      CGPoint origin;
      CTFrameGetLineOrigins(frame, CFRangeMake(i, 1), &origin);
      CGContextSetTextPosition(context, textRect.origin.x + origin.x, textRect.origin.y + origin.y);
      if (size.width <= kNodeLabelMaxWidth) {
        CTLineDraw(line, context);
      } else {
        CFRange range = CTLineGetStringRange(line);
        CTLineRef drawLine = CTLineCreateTruncatedLine(line, kNodeLabelMaxWidth, kCTLineTruncationEnd, range.location >= (CFIndex)separator ? branchToken : tagToken);
        CTLineDraw(drawLine, context);
        CFRelease(drawLine);
      }
    }

    // Reset context

    CGContextRestoreGState(context);

    // Clean up

    CFRelease(branchToken);
    CFRelease(branchCharacter);
    CFRelease(tagToken);
    CFRelease(tagCharacter);
    CFRelease(frame);
    CGPathRelease(path);
    CFRelease(framesetter);
    CFRelease(string);
  }

  // Clean up
  [label release];
}

static void _DrawHead(CGContextRef context, CGFloat x, CGFloat y, BOOL isDetached, CGColorRef color, NSDictionary* attributes) {
  CGRect rect = CGRectMake(-18, -9, 36, 18);

  // Prepare context

  CGContextSaveGState(context);
  CGContextTranslateCTM(context, x, y);

  // Draw label

  if (isDetached) {
    // This looks bad if transparent (e.g. secondary label colour). Looks a bit odd if light in dark mode too, so just use fixed colour for now.
    CGContextSetRGBFillColor(context, 0.4, 0.4, 0.4, 1.0);
  } else {
    CGContextSetFillColorWithColor(context, color);
  }
  GICGContextAddRoundedRect(context, rect, 4.0);
  CGContextFillPath(context);

  if (!isDetached) {
    // This looks bad if transparent (e.g. secondary label colour). Looks a bit odd if light in dark mode too, so just use fixed colour for now.
    CGContextSetRGBStrokeColor(context, 0.4, 0.4, 0.4, 1.0);
    CGContextSetLineWidth(context, 2);
    GICGContextAddRoundedRect(context, rect, 4.0);
    CGContextStrokePath(context);
  }

  // Draw text

  CFAttributedStringRef string = CFAttributedStringCreate(kCFAllocatorDefault, CFSTR("HEAD"), (CFDictionaryRef)attributes);
  CTLineRef line = CTLineCreateWithAttributedString(string);
  CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
  CGContextSetTextPosition(context, -15, -4);
  CTLineDraw(line, context);
  CFRelease(line);
  CFRelease(string);

  // Reset context

  CGContextRestoreGState(context);
}

static inline void _AppendAttributedString(CFMutableAttributedStringRef string, NSString* text, NSDictionary* attributes) {
  CFIndex length = CFAttributedStringGetLength(string);
  CFAttributedStringReplaceString(string, CFRangeMake(length, 0), (CFStringRef)text);
  if (attributes) {
    CFAttributedStringSetAttributes(string, CFRangeMake(length, text.length), (CFDictionaryRef)attributes, true);
  }
}

static void _DrawSelectedNode(CGContextRef context, CGFloat x, CGFloat y, GINode* node, NSDictionary* attributes1, NSDictionary* attributes2, NSDateFormatter* dateFormatter, BOOL isFirstResponder) {
  GCHistoryCommit* commit = node.commit;

  // Generate text

  CFMutableAttributedStringRef string = CFAttributedStringCreateMutable(kCFAllocatorDefault, 0);
  CFAttributedStringBeginEditing(string);
#if DEBUG
  _AppendAttributedString(string, [NSString stringWithFormat:@"{%lu} ", node.layer.index], attributes2);
#endif
  _AppendAttributedString(string, [NSString stringWithFormat:@"%@: ", commit.shortSHA1], attributes2);
  _AppendAttributedString(string, commit.summary, attributes1);
  _AppendAttributedString(string, @"\nAuthor: ", attributes2);
  _AppendAttributedString(string, commit.author, attributes1);
  _AppendAttributedString(string, @"\nDate: ", attributes2);
  _AppendAttributedString(string, [NSString stringWithFormat:@"%@ (%@)", [dateFormatter stringFromDate:commit.date], GIFormatDateRelativelyFromNow(commit.date, NO)], attributes1);
  if (commit.hasReferences) {
    if (commit.localBranches.count) {
      _AppendAttributedString(string, @"\nLocal Branches: ", attributes2);
      NSUInteger index = 0;
      for (GCHistoryTag* branch in commit.localBranches) {
        if (index > 0) {
          _AppendAttributedString(string, @", ", attributes1);
        }
        _AppendAttributedString(string, branch.name, attributes1);
        ++index;
      }
    }
    if (commit.remoteBranches.count) {
      _AppendAttributedString(string, @"\nRemote Branches: ", attributes2);
      NSUInteger index = 0;
      for (GCHistoryTag* branch in commit.remoteBranches) {
        if (index > 0) {
          _AppendAttributedString(string, @", ", attributes1);
        }
        _AppendAttributedString(string, branch.name, attributes1);
        ++index;
      }
    }
    if (commit.tags.count) {
      _AppendAttributedString(string, @"\nTags: ", attributes2);
      NSUInteger index = 0;
      for (GCHistoryTag* tag in commit.tags) {
        if (index > 0) {
          _AppendAttributedString(string, @", ", attributes1);
        }
        _AppendAttributedString(string, tag.name, attributes1);
        ++index;
      }
    }
  }
  CFAttributedStringEndEditing(string);

  // Prepare text

  CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(string);
  CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRangeMake(0, CFAttributedStringGetLength(string)), NULL, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NULL);
  XLOG_DEBUG_CHECK(size.height <= kSelectedLabelMaxHeight);
  CGRect textRect = CGRectMake(kSelectedOffsetX, -ceil(size.height) / 2, ceil(size.width), ceil(size.height));
  CGPathRef path = CGPathCreateWithRect(textRect, NULL);
  CTFrameRef frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, CFAttributedStringGetLength(string)), path, NULL);
  CFAttributedStringRef character = CFAttributedStringCreate(kCFAllocatorDefault, CFSTR("\u2026"), (CFDictionaryRef)attributes1);
  CTLineRef token = CTLineCreateWithAttributedString(character);

  // Prepare label

  CGRect labelRect = CGRectMake(textRect.origin.x, textRect.origin.y, MIN(textRect.size.width, kSelectedLabelMaxWidth), textRect.size.height);
  labelRect.origin.x -= 1;
  labelRect.size.width += 5;
  labelRect.origin.y -= 4;
  labelRect.size.height += 8;

  CGMutablePathRef labelPath = CGPathCreateMutable();

  CGPathMoveToPoint(labelPath, NULL, labelRect.origin.x + kSelectedCornerRadius, labelRect.origin.y);
  CGPathAddLineToPoint(labelPath, NULL, labelRect.origin.x + labelRect.size.width - kSelectedCornerRadius, labelRect.origin.y);
  CGPathAddQuadCurveToPoint(labelPath, NULL, labelRect.origin.x + labelRect.size.width, labelRect.origin.y, labelRect.origin.x + labelRect.size.width, labelRect.origin.y + kSelectedCornerRadius);
  CGPathAddLineToPoint(labelPath, NULL, labelRect.origin.x + labelRect.size.width, labelRect.origin.y + labelRect.size.height - kSelectedCornerRadius);
  CGPathAddQuadCurveToPoint(labelPath, NULL, labelRect.origin.x + labelRect.size.width, labelRect.origin.y + labelRect.size.height, labelRect.origin.x + labelRect.size.width - kSelectedCornerRadius, labelRect.origin.y + labelRect.size.height);
  CGPathAddLineToPoint(labelPath, NULL, labelRect.origin.x + kSelectedCornerRadius, labelRect.origin.y + labelRect.size.height);

  CGPathAddCurveToPoint(labelPath, NULL, 14, labelRect.origin.y + labelRect.size.height, labelRect.origin.x + kSelectedCornerRadius, kSelectedTipHeight, 5, kSelectedTipHeight);
  CGPathAddLineToPoint(labelPath, NULL, 0, kSelectedTipHeight);
  CGPathAddArc(labelPath, NULL, 0, 0, kSelectedTipHeight, M_PI_2, -M_PI_2, false);
  CGPathAddLineToPoint(labelPath, NULL, 5, -kSelectedTipHeight);
  CGPathAddCurveToPoint(labelPath, NULL, labelRect.origin.x + kSelectedCornerRadius, -kSelectedTipHeight, 14, labelRect.origin.y, labelRect.origin.x + kSelectedCornerRadius, labelRect.origin.y);

  // Prepare context

  CGContextSaveGState(context);
  CGContextTranslateCTM(context, x, y);

  // Draw label

  if (isFirstResponder) {
    CGContextSetFillColorWithColor(context, NSColor.selectedContentBackgroundColor.CGColor);  // NSTableView focused highlight color
  } else {
    CGContextSetFillColorWithColor(context, NSColor.unemphasizedSelectedContentBackgroundColor.CGColor);  // NSTableView unfocused highlight color
  }
  CGContextAddPath(context, labelPath);
  CGContextFillPath(context);

  CGContextSetStrokeColorWithColor(context, NSColor.textBackgroundColor.CGColor);
  CGContextSetLineWidth(context, kSelectedBorderWidth);
  CGContextAddPath(context, labelPath);
  CGContextStrokePath(context);

  // Draw node

  CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
  CGContextFillEllipseInRect(context, CGRectMake(-4, -4, 8, 8));

  // Draw text

  if (isFirstResponder) {
    CGContextSetFillColorWithColor(context, [[NSColor alternateSelectedControlTextColor] CGColor]);
  } else {
    CGContextSetFillColorWithColor(context, NSColor.secondaryLabelColor.CGColor);
  }
  CFArrayRef lines = CTFrameGetLines(frame);
  for (CFIndex i = 0, count = CFArrayGetCount(lines); i < count; ++i) {
    CTLineRef line = CFArrayGetValueAtIndex(lines, i);
    CGPoint origin;
    CTFrameGetLineOrigins(frame, CFRangeMake(i, 1), &origin);
    CGContextSetTextPosition(context, textRect.origin.x + origin.x, textRect.origin.y + origin.y);
    if (size.width <= kSelectedLabelMaxWidth) {
      CTLineDraw(line, context);
    } else {
      CTLineRef drawLine = CTLineCreateTruncatedLine(line, kSelectedLabelMaxWidth, kCTLineTruncationEnd, token);
      if (drawLine) {
        CTLineDraw(drawLine, context);
        CFRelease(drawLine);
      }
    }
  }

  // Reset context

  CGContextRestoreGState(context);

  // Clean up

  CGPathRelease(labelPath);
  CFRelease(token);
  CFRelease(character);
  CFRelease(frame);
  CGPathRelease(path);
  CFRelease(framesetter);
  CFRelease(string);
}

- (NSUInteger)_indexOfLayerContainingPosition:(CGFloat)position {
  XLOG_DEBUG_CHECK(_graph.layers.count);
  NSArray* layers = _graph.layers;
  CGFloat offset = _graph.size.height;

  GILayer* firstLayer = layers.firstObject;
  if (position > CONVERT_Y(offset - firstLayer.y)) {
    return firstLayer.index;
  }

  GILayer* lastLayer = layers.lastObject;
  if (position < CONVERT_Y(offset - lastLayer.y)) {
    return lastLayer.index;
  }

  NSRange range = NSMakeRange(0, layers.count);
  while (1) {
    NSUInteger index = range.location + range.length / 2;
    GILayer* layer = layers[index];
    CGFloat y = CONVERT_Y(offset - layer.y);
    if (position > y) {
      range = NSMakeRange(range.location, index - range.location);
    } else {
      range = NSMakeRange(index, range.location + range.length - index);
    }
    if (range.length == 1) {
      return range.location;
    }
  }
}

- (void)drawRect:(NSRect)dirtyRect {
  NSArray* layers = _graph.layers;
  NSUInteger layerCount = layers.count;
  NSUInteger startIndex = layerCount ? [self _indexOfLayerContainingPosition:(dirtyRect.origin.y + dirtyRect.size.height + kOverdrawMargin)] : NSNotFound;
  NSUInteger endIndex = layerCount ? [self _indexOfLayerContainingPosition:dirtyRect.origin.y - kOverdrawMargin] : 0;
  NSIndexSet* indexes = layerCount ? [[NSIndexSet alloc] initWithIndexesInRange:NSMakeRange(startIndex, MIN(endIndex + 1, layerCount) - startIndex)] : [[NSIndexSet alloc] init];
  CGFloat offset = _graph.size.height;
  NSMutableSet* lines = [[NSMutableSet alloc] init];

  // Cache attributes
  static NSDictionary* tagAttributes = nil;
  if (tagAttributes == nil) {
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 11.0, CFSTR("en-US"));
    tagAttributes = [@{(id)kCTForegroundColorFromContextAttributeName : (id)kCFBooleanTrue,
                       (id)kCTFontAttributeName : (id)font} retain];
    CFRelease(font);
  }
  static NSDictionary* branchAttributes = nil;
  if (branchAttributes == nil) {
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem, 11.0, CFSTR("en-US"));
    branchAttributes = [@{(id)kCTForegroundColorFromContextAttributeName : (id)kCFBooleanTrue,
                          (id)kCTFontAttributeName : (id)font} retain];
    CFRelease(font);
  }
  static NSDictionary* selectedAttributes1 = nil;
  if (selectedAttributes1 == nil) {
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 10.0, CFSTR("en-US"));
    selectedAttributes1 = [@{(id)kCTForegroundColorFromContextAttributeName : (id)kCFBooleanTrue,
                             (id)kCTFontAttributeName : (id)font} retain];
    CFRelease(font);
  }
  static NSDictionary* selectedAttributes2 = nil;
  if (selectedAttributes2 == nil) {
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem, 10.0, CFSTR("en-US"));
    selectedAttributes2 = [@{(id)kCTForegroundColorFromContextAttributeName : (id)kCFBooleanTrue,
                             (id)kCTFontAttributeName : (id)font} retain];
    CFRelease(font);
  }

  // Set up graphics context
  CGContextRef context = [[NSGraphicsContext currentContext] CGContext];
  CGContextSaveGState(context);
  CGContextSetTextDrawingMode(context, kCGTextFill);
  CGContextSetTextMatrix(context, CGAffineTransformIdentity);

#if __DEBUG_DRAWING__
  // Draw background
  CGContextSetFillColorWithColor(context, [[NSColor colorWithDeviceHue:(CGFloat)(random() % 1000) / 1000.0 saturation:0.25 brightness:0.75 alpha:1.0] CGColor]);
  CGContextFillRect(context, dirtyRect);

  // Draw grid
  CGContextSetLineWidth(context, 1);
  CGContextSetRGBStrokeColor(context, 1.0, 1.0, 1.0, 0.25);
  [layers enumerateObjectsAtIndexes:indexes
                            options:0
                         usingBlock:^(GILayer* layer, NSUInteger index, BOOL* stop) {
                           CGFloat y = CONVERT_Y(offset - layer.y);
                           CGContextMoveToPoint(context, dirtyRect.origin.x, y);
                           CGContextAddLineToPoint(context, dirtyRect.origin.x + dirtyRect.size.width, y);
                           CGContextStrokePath(context);
                         }];
  for (NSUInteger i = 0; i < 100; ++i) {
    CGFloat x = CONVERT_X(i);
    CGContextMoveToPoint(context, x, dirtyRect.origin.y);
    CGContextAddLineToPoint(context, x, dirtyRect.origin.y + dirtyRect.size.height);
    CGContextStrokePath(context);
  }
#endif

  // Draw all lines in the drawing area
  {
    if (@available(macOS 26, *)) {
      CGContextSetBlendMode(context, self.effectiveAppearance.matchesDarkAppearance ? kCGBlendModeLighten : kCGBlendModeMultiply);
    } else {
      // See issue #1042 for more context: I think this was just a macOS 15.2 bug though, so the condition could be made more specific
      CGContextSetBlendMode(context, kCGBlendModeMultiply);
    }

    [layers enumerateObjectsAtIndexes:indexes
                              options:0
                           usingBlock:^(GILayer* layer, NSUInteger index, BOOL* stop) {
                             for (GILine* line in layer.lines) {
                               if ([lines containsObject:line]) {
                                 continue;
                               }
                               [self drawLine:line inContext:context clampedToRect:dirtyRect];
                               [lines addObject:line];
                             }
                           }];

    CGContextSetBlendMode(context, kCGBlendModeNormal);
  }

  // Draw nodes
  CGContextSetLineWidth(context, 1);
  [layers enumerateObjectsAtIndexes:indexes
                            options:0
                         usingBlock:^(GILayer* layer, NSUInteger index, BOOL* stop) {
                           CGFloat y = CONVERT_Y(offset - layer.y);
                           for (GINode* node in layer.nodes) {
                             CGFloat x = CONVERT_X(node.x);

                             if (layer.index == 0) {
                               _DrawTipNode(node, context, x, y);
                               continue;
                             }

                             if (node.dummy) {
#if __DEBUG_DRAWING__
                               CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 1.0);
                               CGContextFillRect(context, CGRectMake(x - 2, y - 2, 4, 4));
                               CGContextSetRGBFillColor(context, 0.0, 0.0, 0.0, 1.0);
                               CGContextFillRect(context, CGRectMake(x - 1, y - 1, 2, 2));
#endif
                               continue;
                             }

                             if (node.commit.root) {
                               _DrawRootNode(node, context, x, y);
                               continue;
                             }

                             _DrawNode(node, context, x, y);
                           }
                         }];

#if __DEBUG_MAIN_LINE__ || __DEBUG_DESCENDANTS__ || __DEBUG_ANCESTORS__
  // Draw highlighted debug nodes
  if (_selectedNode) {
    CGContextSetLineWidth(context, 3);
    CGContextSetRGBStrokeColor(context, 0.0, 0.0, 0.0, 1.0);
#if __DEBUG_MAIN_LINE__
    [_graph walkMainLineForAncestorsOfNode:_selectedNode
                                usingBlock:^(GINode* node, BOOL* stop) {
                                  CGFloat x = CONVERT_X(node.x);
                                  CGFloat y = CONVERT_Y(offset - node.layer.y);
                                  if (y < dirtyRect.origin.y + dirtyRect.size.height + kSpacingY / 2) {
                                    CGContextStrokeEllipseInRect(context, CGRectMake(x - 5, y - 5, 10, 10));
                                    if (y < dirtyRect.origin.y - kSpacingY / 2) {
                                      *stop = YES;
                                    }
                                  }
                                }];
#elif __DEBUG_DESCENDANTS__ || __DEBUG_ANCESTORS__
    __block NSUInteger count = 1;
    void (^commitBlock)(GCHistoryCommit*, BOOL*) = ^(GCHistoryCommit* commit, BOOL* stop) {
      GINode* node = [_graph nodeForCommit:commit];
      if (node) {
        CGFloat x = CONVERT_X(node.x);
        CGFloat y = CONVERT_Y(offset - node.layer.y);
        if ((y < dirtyRect.origin.y + dirtyRect.size.height + kSpacingY / 2) && (y > dirtyRect.origin.y - kSpacingY / 2)) {
          CGContextStrokeEllipseInRect(context, CGRectMake(x - 5, y - 5, 10, 10));
          CFAttributedStringRef string = CFAttributedStringCreate(kCFAllocatorDefault, (CFStringRef)[NSString stringWithFormat:@"%lu", count], NULL);
          CTLineRef line = CTLineCreateWithAttributedString(string);
          CGContextSetTextPosition(context, x + 8, y);
          CTLineDraw(line, context);
          CFRelease(line);
          CFRelease(string);
        }
        ++count;
      }
    };
#if __DEBUG_DESCENDANTS__
    [_graph.history walkDescendantsOfCommits:@[ _selectedNode.commit ]
                                  usingBlock:commitBlock];
#elif __DEBUG_ANCESTORS__
    [_graph.history walkAncestorsOfCommits:@[ _selectedNode.commit ]
                                usingBlock:commitBlock];
#else
#error
#endif
#else
#error
#endif
  }
#endif

  // Draw node labels
  if (_showsTagLabels || _showsBranchLabels) {
    CGContextSetLineWidth(context, 1);
    for (GINode* node in _graph.nodesWithReferences) {
      if (node == _selectedNode) {
        continue;
      }
      CGFloat x = CONVERT_X(node.x);
      CGFloat y = CONVERT_Y(offset - node.layer.y);
      if (NSIntersectsRect(NODE_LABEL_BOUNDS(x, y), dirtyRect)) {
#if __DEBUG_BOXES__
        CGContextSetRGBFillColor(context, 1.0, 0.0, 0.0, 0.666);
        CGContextFillRect(context, NODE_LABEL_BOUNDS(x, y));
#endif
        _DrawNodeLabels(context, x, y, node,
                        _showsTagLabels && (node.layer.index > 0) ? tagAttributes : nil,
                        _showsBranchLabels && (node.layer.index > 0) ? branchAttributes : nil,
                        _hiddenBranchNames);
      }
    }
  }

  // Draw HEAD
  GCHistoryCommit* headCommit = _graph.history.HEADCommit;
  if (headCommit) {
    GINode* headNode = nil;
    if (!_graph.history.HEADDetached && layers.count) {
      for (GINode* node in [(GILayer*)layers[0] nodes]) {
        if ([node.commit isEqualToCommit:headCommit]) {
          headNode = node;
        }
      }
    }
    if (headNode == nil) {
      headNode = [_graph nodeForCommit:headCommit];
    }
    if (headNode) {
      CGFloat x = CONVERT_X(headNode.x);
      CGFloat y = CONVERT_Y(offset - headNode.layer.y);
      if (NSIntersectsRect(HEAD_BOUNDS(x, y), dirtyRect)) {
#if __DEBUG_BOXES__
        CGContextSetRGBFillColor(context, 1.0, 0.0, 0.0, 0.666);
        CGContextFillRect(context, HEAD_BOUNDS(x, y));
#endif
        _DrawHead(context, x, y, !_graph.history.HEADBranch, headNode.color.CGColor, tagAttributes);
      }
    }
  }

  // Draw branch titles in reverse order
  if (startIndex == 0) {
    // Avoid overlapping by remembering coordinates of the previous title corner
    CGPoint previousBranchCorner = CGPointMake(CGFLOAT_MAX, 0.0);
    NSMutableArray<NSValue*>* titleRowBounds = (_graph.options & kGIGraphOption_CompactLayout) ? [NSMutableArray array] : nil;
    for (GIBranch* branch in _graph.branches.reverseObjectEnumerator) {
      GINode* node = branch.tipNode;
      CGFloat x = CONVERT_X(node.x);
      CGFloat y = CONVERT_Y(offset - node.layer.y);
      GIBranchTitleLayout* titleLayout = _BranchTitleLayout(branch, node.color, _graph.options, _hiddenBranchNames, _titleLayoutGeneration);
      _DrawBranchTitle(context, x, y, &previousBranchCorner, titleRowBounds, titleLayout, node.color, dirtyRect);
    }
  }

  // Draw selected node if any
  if (_selectedNode) {
    CGFloat x = CONVERT_X(_selectedNode.x);
    CGFloat y = CONVERT_Y(offset - _selectedNode.layer.y);
    if (NSIntersectsRect(SELECTED_NODE_BOUNDS(x, y), dirtyRect)) {
#if __DEBUG_BOXES__
      CGContextSetRGBFillColor(context, 1.0, 0.0, 0.0, 0.666);
      CGContextFillRect(context, SELECTED_NODE_BOUNDS(x, y));
#endif
      _DrawSelectedNode(context, x, y, _selectedNode, selectedAttributes1, selectedAttributes2, _dateFormatter, self.window.keyWindow && (self.window.firstResponder == self));
    }
  }

  // Draw selected node if any
  if (_lastSelectedNode) {
    CGFloat x = CONVERT_X(_lastSelectedNode.x);
    CGFloat y = CONVERT_Y(offset - _lastSelectedNode.layer.y);
    if (NSIntersectsRect(SELECTED_NODE_BOUNDS(x, y), dirtyRect)) {
#if __DEBUG_BOXES__
      CGContextSetRGBFillColor(context, 1.0, 0.0, 0.0, 0.666);
      CGContextFillRect(context, SELECTED_NODE_BOUNDS(x, y));
#endif
      _DrawSelectedNode(context, x, y, _lastSelectedNode, selectedAttributes1, selectedAttributes2, _dateFormatter, self.window.keyWindow && (self.window.firstResponder == self));
    }
  }

  // Restore graphics context
  CGContextRestoreGState(context);

  // Clean up
  [lines release];
}

@end

@implementation GIGraphView (NSScrollView)

- (GINode*)focusedNode {
  NSScrollView* scrollView = self.enclosingScrollView;
  NSRect rect = scrollView.documentVisibleRect;
  return [self _findNodeAtPosition:NSMakePoint(rect.origin.x + rect.size.width / 2, rect.origin.y + rect.size.height / 2) closest:YES];
}

- (void)_scrollToRect:(NSRect)rect {
  NSScrollView* scrollView = self.enclosingScrollView;
  if (!NSContainsRect(scrollView.documentVisibleRect, NSInsetRect(rect, 0, -kScrollingInset))) {
    [scrollView scrollToVisibleRect:rect];
    [scrollView flashScrollers];
  }
}

- (void)scrollToNode:(GINode*)node {
  NSPoint position = [self positionForNode:node];
  [self _scrollToRect:NSMakeRect(position.x - kSpacingX / 2, position.y - kSpacingY / 2, kSpacingX, kSpacingY)];
}

- (void)scrollToSelection {
  if (_selectedNode) {
    NSPoint position = [self positionForNode:_selectedNode];
    [self _scrollToRect:SELECTED_NODE_BOUNDS(position.x, position.y)];
  }
}

- (void)_scrollToTop {
  NSScrollView* scrollView = self.enclosingScrollView;
  NSRect bounds = scrollView.contentView.bounds;
  [scrollView scrollToPoint:NSMakePoint(bounds.origin.x, _minSize.height - bounds.size.height)];
  [scrollView flashScrollers];
}

- (void)_scrollToBottom {
  NSScrollView* scrollView = self.enclosingScrollView;
  NSRect bounds = scrollView.contentView.bounds;
  [scrollView scrollToPoint:NSMakePoint(bounds.origin.x, 0)];
  [scrollView flashScrollers];
}

- (void)_scrollToLeft {
  NSScrollView* scrollView = self.enclosingScrollView;
  NSRect bounds = scrollView.contentView.bounds;
  [scrollView scrollToPoint:NSMakePoint(0, bounds.origin.y)];
  [scrollView flashScrollers];
}

- (void)_scrollToRight {
  NSScrollView* scrollView = self.enclosingScrollView;
  NSRect bounds = scrollView.contentView.bounds;
  [scrollView scrollToPoint:NSMakePoint(_minSize.width - bounds.size.width, bounds.origin.y)];
  [scrollView flashScrollers];
}

- (void)scrollToTip {
  [self _scrollToTop];
}

@end
