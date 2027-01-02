// A tab's color: the tint behind the tab and its trail, and the row of
// swatches in the tab's menu that picks it. Zig owns the palette and the tabs.
#import <AppKit/AppKit.h>

// The user picked a swatch for a tab: zero for no color, else a color's place.
extern void origami_tab_color_picked(void *tab, NSInteger choice);

// Lies behind the rows it tints and takes no clicks.
@interface OrigamiTabTint : NSView
@property(strong, nonatomic) NSColor *color;
@end

@implementation OrigamiTabTint
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)wantsUpdateLayer { return YES; }
// AppKit calls this again when the appearance changes, so a system color
// keeps to the window's light or dark look.
- (void)updateLayer {
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    self.layer.backgroundColor = [self.color colorWithAlphaComponent:dark ? 0.20 : 0.16].CGColor;
}
- (void)setColor:(NSColor *)color {
    _color = color;
    self.needsDisplay = YES;
}
@end

@class OrigamiTabColorRow;

// One choice of the row: a color, or none of them.
@interface OrigamiTabColorSwatch : NSView
@property(weak) OrigamiTabColorRow *row;
@property NSInteger choice;
@property(strong) NSColor *color;
@property(copy) NSString *title;
@property(nonatomic) BOOL chosen;
@property(nonatomic) BOOL hovering;
@property(strong) NSTrackingArea *area;
@end

@interface OrigamiTabColorRow : NSView
@property(copy) NSString *tab;
@property(nonatomic) NSInteger chosen;
@property(strong) NSArray<OrigamiTabColorSwatch *> *swatches;
- (void)pick:(NSInteger)choice;
@end

static const CGFloat BRSwatchSize = 22, BRSwatchGap = 4, BRSwatchDot = 16;
// Where a menu without checkmarks starts its titles.
static const CGFloat BRRowInset = 14;

@implementation OrigamiTabColorSwatch
- (BOOL)isFlipped { return YES; }
- (void)setChosen:(BOOL)chosen {
    if (_chosen == chosen) return;
    _chosen = chosen;
    self.needsDisplay = YES;
}
- (void)setHovering:(BOOL)hovering {
    if (_hovering == hovering) return;
    _hovering = hovering;
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
    NSRect dot = NSInsetRect(self.bounds, (BRSwatchSize - BRSwatchDot) / 2, (BRSwatchSize - BRSwatchDot) / 2);
    if (self.color) {
        [self.color setFill];
        [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
        [[NSColor.blackColor colorWithAlphaComponent:0.14] setStroke];
        NSBezierPath *edge = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(dot, 0.25, 0.25)];
        edge.lineWidth = 0.5;
        [edge stroke];
    } else {
        // No color: an empty circle, struck through.
        NSRect ring = NSInsetRect(dot, 0.75, 0.75);
        NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:ring];
        CGFloat reach = ring.size.width / 2 * M_SQRT1_2;
        [path moveToPoint:NSMakePoint(NSMidX(ring) - reach, NSMidY(ring) - reach)];
        [path lineToPoint:NSMakePoint(NSMidX(ring) + reach, NSMidY(ring) + reach)];
        path.lineWidth = 1.5;
        [NSColor.secondaryLabelColor setStroke];
        [path stroke];
    }
    if (!self.chosen && !self.hovering) return;
    NSBezierPath *halo = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(self.bounds, 0.75, 0.75)];
    halo.lineWidth = 1.5;
    [(self.chosen ? NSColor.labelColor : NSColor.tertiaryLabelColor) setStroke];
    [halo stroke];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.area) [self removeTrackingArea:self.area];
    // A menu's window is never key, so the area is active always.
    self.area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:self.area];
}
- (void)mouseEntered:(NSEvent *)event { self.hovering = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovering = NO; }
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    // The menu closed under the pointer: no exit follows.
    if (!self.window) self.hovering = NO;
}
- (void)release:(NSEvent *)event {
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) [self.row pick:self.choice];
}
// A menu opened by a press takes the release as the choice, as its items do.
- (void)mouseUp:(NSEvent *)event { [self release:event]; }
- (void)rightMouseUp:(NSEvent *)event { [self release:event]; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityRadioButtonRole; }
- (NSString *)accessibilityLabel { return self.title; }
- (id)accessibilityValue { return @(self.chosen); }
- (BOOL)accessibilityPerformPress {
    [self.row pick:self.choice];
    return YES;
}
@end

@implementation OrigamiTabColorRow
- (BOOL)isFlipped { return YES; }
- (void)setChosen:(NSInteger)chosen {
    _chosen = chosen;
    for (OrigamiTabColorSwatch *swatch in self.swatches) swatch.chosen = swatch.choice == chosen;
}
- (void)pick:(NSInteger)choice {
    // Zig may rebuild the tab's views, and with them this row.
    __attribute__((objc_precise_lifetime)) OrigamiTabColorRow *keep = self;
    NSString *tab = self.tab;
    [self.enclosingMenuItem.menu cancelTracking];
    if (tab) origami_tab_color_picked((__bridge void *)tab, choice);
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityRadioGroupRole; }
- (NSString *)accessibilityLabel { return @"Tab Color"; }
@end

// The row for a tab's menu: "Tab Color" above a swatch for no color and one
// for each color, in order. Returned retained.
void *origami_tab_color_row(void *tab, void *colorsValue, void *titlesValue) {
    NSArray<NSColor *> *colors = (__bridge NSArray *)colorsValue;
    NSArray<NSString *> *titles = (__bridge NSArray *)titlesValue;
    NSUInteger count = colors.count + 1;
    CGFloat edge = BRRowInset - (BRSwatchSize - BRSwatchDot) / 2;
    CGFloat width = edge * 2 + count * BRSwatchSize + (count - 1) * BRSwatchGap;
    OrigamiTabColorRow *row = [[OrigamiTabColorRow alloc] initWithFrame:NSMakeRect(0, 0, width, 50)];
    row.tab = (__bridge NSString *)tab;
    row.autoresizingMask = NSViewWidthSizable;
    NSTextField *heading = [NSTextField labelWithString:@"Tab Color"];
    heading.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    heading.textColor = NSColor.secondaryLabelColor;
    heading.frame = NSMakeRect(BRRowInset, 4, width - BRRowInset * 2, 14);
    // The swatches speak for the row.
    heading.accessibilityElement = NO;
    [row addSubview:heading];
    NSMutableArray<OrigamiTabColorSwatch *> *swatches = [NSMutableArray new];
    for (NSUInteger index = 0; index < count; index++) {
        OrigamiTabColorSwatch *swatch = [[OrigamiTabColorSwatch alloc] initWithFrame:NSMakeRect(edge + index * (BRSwatchSize + BRSwatchGap), 22, BRSwatchSize, BRSwatchSize)];
        swatch.row = row;
        swatch.choice = index;
        swatch.color = index ? colors[index - 1] : nil;
        swatch.title = index ? titles[index - 1] : @"No Color";
        swatch.toolTip = swatch.title;
        [row addSubview:swatch];
        [swatches addObject:swatch];
    }
    row.swatches = swatches;
    row.chosen = 0;
    return (__bridge_retained void *)row;
}
