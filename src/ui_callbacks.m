// Ownership/event ABI only. Control construction, properties, layout and state live in Zig.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

@class OrigamiUIAction;
@interface OrigamiUIScope : NSObject
@property BOOL active;
@property(strong) NSHashTable<OrigamiUIAction *> *actions;
- (void)cancel;
@end

@interface OrigamiUIAction : NSObject
@property(strong) OrigamiUIScope *scope;
@property void *context;
@property BOOL (*invoke)(void *, void *, NSUInteger);
@property void (*destroy)(void *);
@property NSUInteger dispatchDepth;
- (void)invalidate;
- (BOOL)dispatch:(id)sender event:(NSUInteger)event;
- (void)perform:(id)sender;
@end
@implementation OrigamiUIAction
- (BOOL)dispatch:(id)sender event:(NSUInteger)event {
    // A callback may rebuild its own view tree. Keep the sender, target and payload
    // alive until it returns even if that removes the last hierarchy reference.
    __attribute__((objc_precise_lifetime)) OrigamiUIAction *keep = self;
    __attribute__((objc_precise_lifetime)) id source = sender;
    if (!keep.scope.active) return NO;
    keep.dispatchDepth += 1;
    BOOL result = keep.invoke(keep.context, (__bridge void *)source, event);
    keep.dispatchDepth -= 1;
    if (!keep.scope.active) [keep invalidate];
    return result;
}
- (void)perform:(id)sender { [self dispatch:sender event:0]; }
- (void)invalidate {
    if (_dispatchDepth || !_destroy) return;
    void (*destroy)(void *) = _destroy;
    void *context = _context;
    _destroy = NULL;
    _context = NULL;
    destroy(context);
}
- (void)dealloc { if (_destroy) _destroy(_context); }
@end

@implementation OrigamiUIScope
- (void)cancel {
    NSCAssert(NSThread.isMainThread, @"UI scopes must be cancelled on the main thread");
    self.active = NO;
    // Native field editors can retain a control after its window closes. Release
    // callback storage now, except for a handler currently on the call stack.
    for (OrigamiUIAction *action in self.actions.allObjects) [action invalidate];
}
@end

@interface OrigamiUIFieldDelegate : NSObject <NSTextFieldDelegate>
@property(strong) OrigamiUIAction *change;
@property(strong) OrigamiUIAction *command;
@end
@implementation OrigamiUIFieldDelegate
- (void)controlTextDidChange:(NSNotification *)notification {
    [self.change dispatch:notification.object event:0];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)editor doCommandBySelector:(SEL)selector {
    if (editor.hasMarkedText) return NO; // Let the input method finish composition.
    // Rapid arrow-key traversal can leave a caret just outside the single-line
    // editor. Keep AppKit's native movement and correct only a missed scroll.
    if ([control.identifier isEqualToString:@"OrigamiPaletteInput"] &&
        (selector == @selector(moveLeft:) || selector == @selector(moveRight:))) {
        if (selector == @selector(moveLeft:)) [editor moveLeft:control];
        else [editor moveRight:control];
        NSTextLayoutManager *manager = editor.textLayoutManager;
        NSTextRange *selection = manager.textSelections.firstObject.textRanges.firstObject;
        if (selection.isEmpty) {
            [manager enumerateTextSegmentsInRange:selection type:NSTextLayoutManagerSegmentTypeSelection options:0
                usingBlock:^BOOL(NSTextRange *range, CGRect frame, CGFloat baseline, NSTextContainer *container) {
                    CGFloat x = frame.origin.x + editor.textContainerOrigin.x;
                    NSRect visible = editor.visibleRect;
                    NSView *clip = editor.superview;
                    if ((x < NSMinX(visible) || x > NSMaxX(visible)) && [clip isKindOfClass:NSClipView.class]) {
                        // The borderless editor overhangs its field, so use the
                        // field width for the trailing limit.
                        CGFloat limit = NSWidth(editor.frame) - NSWidth(control.bounds);
                        CGFloat left = MAX(0, MIN(x - NSWidth(visible) / 2, limit));
                        [clip setBoundsOrigin:NSMakePoint(left, NSMinY(clip.bounds))];
                    }
                    return NO;
                }];
        }
        return YES;
    }
    NSUInteger event;
    if (selector == @selector(cancelOperation:)) event = 1;
    else if (selector == @selector(insertNewline:)) event = 2;
    else if (selector == @selector(moveUp:)) event = 3;
    else if (selector == @selector(moveDown:)) event = 4;
    else if (selector == @selector(insertTab:)) event = 5;
    else if (selector == @selector(deleteBackward:)) event = 6;
    else return NO;
    return [self.command dispatch:control event:event];
}
@end

static char actionKey, fieldDelegateKey;
void *origami_ui_scope_create(void) {
    NSCAssert(NSThread.isMainThread, @"UI scopes must be created on the main thread");
    OrigamiUIScope *scope = [OrigamiUIScope new];
    scope.active = YES;
    scope.actions = [NSHashTable weakObjectsHashTable];
    return (__bridge_retained void *)scope;
}
void origami_ui_scope_cancel(void *value) { [(__bridge OrigamiUIScope *)value cancel]; }
void origami_ui_scope_release(void *value) {
    OrigamiUIScope *scope = (__bridge_transfer OrigamiUIScope *)value;
    [scope cancel];
}
void origami_ui_bind(void *view, unsigned slot, void *scope, void *context,
                    BOOL (*invoke)(void *, void *, NSUInteger), void (*destroy)(void *)) {
    NSCAssert(NSThread.isMainThread, @"UI handlers must be bound on the main thread");
    OrigamiUIAction *action = [OrigamiUIAction new];
    action.scope = (__bridge OrigamiUIScope *)scope;
    action.context = context;
    action.invoke = invoke;
    action.destroy = destroy;
    [action.scope.actions addObject:action];
    if (!action.scope.active) [action invalidate];
    NSControl *control = (__bridge NSControl *)view;
    if (slot == 0) {
        objc_setAssociatedObject(control, &actionKey, action, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        control.target = action;
        control.action = @selector(perform:);
    } else {
        OrigamiUIFieldDelegate *delegate = objc_getAssociatedObject(control, &fieldDelegateKey);
        if (!delegate) {
            delegate = [OrigamiUIFieldDelegate new];
            objc_setAssociatedObject(control, &fieldDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((NSTextField *)control).delegate = delegate;
        }
        if (slot == 1) delegate.change = action;
        else delegate.command = action;
    }
}

// Tracking-area ownership/event routing; Zig supplies both persistent controls.
@interface OrigamiUIHoverHost : NSView
@property(weak) NSView *normal;
@property(weak) NSView *hover;
// Lies beneath everything else, and is in the view tree, only while hovered.
// A hidden glass view is still drawn into cached displays, so it is removed.
@property(strong, nonatomic) NSView *backdrop;
@property(nonatomic) BOOL hovering;
@property(strong) NSTrackingArea *area;
// Told when the pointer enters or leaves, with the host and the new state.
@property(nonatomic) void (*observer)(void *, void *, BOOL);
@property(nonatomic) void *observerContext;
@end
@implementation OrigamiUIHoverHost
- (BOOL)isFlipped { return YES; }
- (void)setHovering:(BOOL)value {
    BOOL changed = _hovering != value;
    _hovering = value;
    if (self.normal.hidden != value) self.normal.hidden = value;
    if (self.hover.hidden == value) self.hover.hidden = !value;
    [self placeBackdrop];
    if (changed && self.observer) self.observer(self.observerContext, (__bridge void *)self, value);
}
- (void)setBackdrop:(NSView *)backdrop {
    _backdrop = backdrop;
    [self placeBackdrop];
}
- (void)placeBackdrop {
    NSView *backdrop = self.backdrop;
    if (self.hovering && backdrop && backdrop.superview != self) {
        backdrop.frame = self.bounds;
        [self addSubview:backdrop positioned:NSWindowBelow relativeTo:nil];
    } else if (!self.hovering && backdrop.superview == self) [backdrop removeFromSuperview];
}
- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    if (!NSPointInRect(local, self.visibleRect)) return [super hitTest:point];
    if (self.hovering && self.hover && NSPointInRect(local, self.hover.frame)) return self.hover;
    // A click can arrive without a preceding mouseMoved (accessibility/warped
    // cursor). It lands on what was shown; hovering can move the host's controls.
    NSView *hit = [super hitTest:point];
    [self setHovering:YES];
    return hit;
}
- (void)mouseEntered:(NSEvent *)event { [self setHovering:YES]; }
- (void)mouseExited:(NSEvent *)event { [self setHovering:NO]; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.area) [self removeTrackingArea:self.area];
    self.area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect | NSTrackingEnabledDuringMouseDrag
        owner:self userInfo:nil];
    [self addTrackingArea:self.area];
    // Hidden windows cannot be hovered. Do not let the real desktop pointer
    // influence an unordered test window's icons or screenshot.
    BOOL hovering = NO;
    if (self.window.visible) {
        NSPoint point = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
        hovering = NSPointInRect(point, self.visibleRect);
    }
    [self setHovering:hovering];
}
@end
void origami_ui_hover_swap(void *parent, void *normal, void *hover) {
    OrigamiUIHoverHost *host = (__bridge OrigamiUIHoverHost *)parent;
    host.normal = (__bridge NSView *)normal;
    host.hover = (__bridge NSView *)hover;
    [host setHovering:NO];
}
// The view hidden while hovered, or none; the old one is shown again.
void origami_ui_hover_normal(void *parent, void *normal) {
    OrigamiUIHoverHost *host = (__bridge OrigamiUIHoverHost *)parent;
    NSView *view = (__bridge NSView *)normal;
    if (host.normal == view) return;
    host.normal.hidden = NO;
    host.normal = view;
    view.hidden = host.hovering;
}
void origami_ui_hover_observe(void *parent, void (*observer)(void *, void *, BOOL), void *context) {
    OrigamiUIHoverHost *host = (__bridge OrigamiUIHoverHost *)parent;
    host.observer = observer;
    host.observerContext = context;
}

// A button can reveal a decorative tab backdrop without drawing an AppKit bezel.
@interface OrigamiUIHoverButton : NSButton
@property(weak) NSView *hoverBackground;
@property(strong) NSTrackingArea *hoverArea;
@end
@implementation OrigamiUIHoverButton {
    BOOL _pointerInside;
}
- (BOOL)isFlipped { return YES; }
- (void)updateHoverBackground {
    self.hoverBackground.hidden = !_pointerInside || !self.enabled;
}
- (void)setEnabled:(BOOL)enabled {
    BOOL changed = self.enabled != enabled;
    [super setEnabled:enabled];
    if (changed) [self updateHoverBackground];
}
- (void)mouseEntered:(NSEvent *)event { _pointerInside = YES; [self updateHoverBackground]; }
- (void)mouseExited:(NSEvent *)event { _pointerInside = NO; [self updateHoverBackground]; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
    self.hoverArea=[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:self.hoverArea];
    _pointerInside = self.window.visible && NSPointInRect([self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil], self.visibleRect);
    [self updateHoverBackground];
}
@end
