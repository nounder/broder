// Core Animation pieces of the window appearance: a gradient tint and film
// grain behind the chrome, and a soft shadow plus specular gradient rim around
// the web content. Zig owns the views; these functions only configure layers.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const BRTintLayer = @"BroderTint";
static NSString *const BRRimLayer = @"BroderRim";
static NSString *const BRShadowLayer = @"BroderShadow";

// Resolve both colors in the panel's drawing appearance, including when
// the window switches appearance while Find is open.
@interface BroderFindPanel : NSView
@end

@implementation BroderFindPanel
- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    self.layer.backgroundColor = NSColor.windowBackgroundColor.CGColor;
    self.layer.borderColor = [NSColor.labelColor colorWithAlphaComponent:0.16].CGColor;
    self.layer.borderWidth = 0.5;
    self.layer.cornerRadius = 12;
    self.layer.shadowOpacity = 0.16;
    self.layer.shadowOffset = CGSizeMake(0, -2);
    self.layer.shadowRadius = 6;
}
@end

// Assigning windowBackgroundColor itself makes AppKit install a full-window
// NSVisualEffectView. Resolve its solid color for the current appearance.
NSColor *broder_appearance_window_color(void) {
    static NSColor *color;
    if (!color) color = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        return [NSColor.windowBackgroundColor colorWithAlphaComponent:1];
    }];
    return color;
}

static CALayer *named(CALayer *parent, NSString *name) {
    for (CALayer *child in parent.sublayers) if ([child.name isEqualToString:name]) return child;
    return nil;
}

static CGColorRef rgba(double r, double g, double b, double a) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:a].CGColor;
}

// Gradient endpoints for an angle in degrees: 0 points up, 90 right, 135 the
// classic top-left to bottom-right sweep. Layer space here is y-down.
static void endpoints(CAGradientLayer *layer, double degrees) {
    double radians = degrees * M_PI / 180.0;
    double dx = sin(radians) / 2, dy = -cos(radians) / 2;
    BOOL flipped = layer.contentsAreFlipped;
    layer.startPoint = CGPointMake(0.5 - dx, flipped ? 0.5 - dy : 0.5 + dy);
    layer.endPoint = CGPointMake(0.5 + dx, flipped ? 0.5 + dy : 0.5 - dy);
}

void broder_appearance_tint(NSView *view, double r1, double g1, double b1, double r2, double g2, double b2, double strength, double angle) {
    view.wantsLayer = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CAGradientLayer *layer = (CAGradientLayer *)named(view.layer, BRTintLayer);
    if (!layer) {
        layer = [CAGradientLayer layer];
        layer.name = BRTintLayer;
        [view.layer addSublayer:layer];
    }
    layer.frame = view.layer.bounds;
    layer.colors = @[(__bridge id)rgba(r1, g1, b1, 1), (__bridge id)rgba(r2, g2, b2, 1)];
    endpoints(layer, angle);
    view.alphaValue = strength;
    [CATransaction commit];
}

static CGImageRef noise(void) {
    static CGImageRef image;
    if (image) return image;
    const size_t side = 128;
    uint8_t *pixels = malloc(side * side * 4);
    uint32_t state = 0x9e3779b9;
    for (size_t i = 0; i < side * side; i++) {
        state ^= state << 13; state ^= state >> 17; state ^= state << 5;
        uint8_t value = state & 0xff, alpha = (state >> 8) & 0xff;
        // Premultiplied gray speckles of varying density.
        pixels[i * 4 + 0] = pixels[i * 4 + 1] = pixels[i * 4 + 2] = (uint8_t)(value * alpha / 255);
        pixels[i * 4 + 3] = alpha;
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, side, side, 8, side * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    free(pixels);
    return image;
}

void broder_appearance_grain(NSView *view, double amount) {
    view.wantsLayer = YES;
    if (!view.layer.backgroundColor) {
        NSImage *tile = [[NSImage alloc] initWithCGImage:noise() size:NSMakeSize(64, 64)];
        view.layer.backgroundColor = [NSColor colorWithPatternImage:tile].CGColor;
    }
    view.alphaValue = amount * 0.22;
}

/// Keeps the tint gradient filling its view after the window resizes.
void broder_appearance_fill(NSView *view) {
    CALayer *layer = named(view.layer, BRTintLayer);
    if (!layer || CGRectEqualToRect(layer.frame, view.layer.bounds)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.frame = view.layer.bounds;
    [CATransaction commit];
}

/// border: 0 none, 1 subtle hairline (drawn by the content layer), 2 gradient rim.
/// The rim takes the tint colors when supplied (a < 0 means untinted).
void broder_appearance_frame(NSView *content, NSView *shadow, long border, double amount, bool visible, double r1, double g1, double b1, double r2, double g2, double b2, double tinted) {
    CAGradientLayer *rim = (CAGradientLayer *)named(content.layer, BRRimLayer);
    if (!shadow && border != 2 && !rim) return;
    const CGFloat radius = content.layer.cornerRadius;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    shadow.hidden = !visible;
    if (shadow && visible) {
        shadow.wantsLayer = YES;
        shadow.clipsToBounds = NO;
        shadow.layer.masksToBounds = NO;
        // AppKit owns the view's backing layer, so cast from a sublayer.
        CALayer *casting = named(shadow.layer, BRShadowLayer);
        if (!casting) {
            casting = [CALayer layer];
            casting.name = BRShadowLayer;
            [shadow.layer addSublayer:casting];
        }
        // The opaque fill is inset so the page's antialiased corners never
        // reveal it as a dark fringe; the shadow path still spans the page.
        const CGFloat inset = 2;
        casting.frame = CGRectInset(shadow.layer.bounds, inset, inset);
        casting.backgroundColor = rgba(0, 0, 0, 1);
        casting.cornerRadius = MAX(0, radius - inset);
        casting.cornerCurve = kCACornerCurveContinuous;
        CGRect outline = CGRectInset(casting.bounds, -inset, -inset);
        CGPathRef path = CGPathCreateWithRoundedRect(outline, MIN(radius, CGRectGetWidth(outline) / 2), MIN(radius, CGRectGetHeight(outline) / 2), NULL);
        casting.shadowPath = path;
        CGPathRelease(path);
        casting.shadowColor = rgba(0, 0, 0, 1);
        casting.shadowOpacity = (float)(0.18 + amount * 0.37);
        casting.shadowRadius = 2 + amount * 22;
        // Offsets follow layer geometry: in flipped AppKit trees +y is down.
        double drop = 1 + amount * 7;
        casting.shadowOffset = CGSizeMake(0, casting.contentsAreFlipped ? drop : -drop);
    }

    if (border != 2 || !visible) {
        [rim removeFromSuperlayer];
        [CATransaction commit];
        return;
    }
    if (!rim) {
        rim = [CAGradientLayer layer];
        rim.name = BRRimLayer;
        // Above WebKit and native page subviews; layers never take hits.
        rim.zPosition = 10000;
        CALayer *mask = [CALayer layer];
        mask.borderColor = rgba(0, 0, 0, 1);
        mask.borderWidth = 1;
        mask.cornerCurve = kCACornerCurveContinuous;
        rim.mask = mask;
        [content.layer addSublayer:rim];
    }
    // Subviews added later (a newly selected tab's web view) append their
    // layers; keep the rim last as well as above them by zPosition.
    if (content.layer.sublayers.lastObject != rim) {
        [rim removeFromSuperlayer];
        [content.layer addSublayer:rim];
    }
    rim.frame = content.layer.bounds;
    // Keep the rim's outer edge half a point inside the page's clip so the
    // two antialiased curves don't overlap and dim the rim at the corners.
    rim.mask.frame = CGRectInset(rim.bounds, 0.5, 0.5);
    rim.mask.cornerRadius = MAX(0, radius - 0.5);
    BOOL dark = [[content.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    double top = dark ? 0.55 : 0.95, middle = dark ? 0.06 : 0.25, bottom = dark ? 0.22 : 0.6;
    id start = tinted > 0 ? (__bridge id)rgba(0.5 + r1 / 2, 0.5 + g1 / 2, 0.5 + b1 / 2, top) : (__bridge id)rgba(1, 1, 1, top);
    id end = tinted > 0 ? (__bridge id)rgba(0.5 + r2 / 2, 0.5 + g2 / 2, 0.5 + b2 / 2, bottom) : (__bridge id)rgba(1, 1, 1, bottom);
    rim.colors = @[start, (__bridge id)rgba(1, 1, 1, middle), (__bridge id)rgba(1, 1, 1, middle), end];
    rim.locations = @[@0, @0.38, @0.62, @1];
    endpoints(rim, 150);
    [CATransaction commit];
}

// A tab symbol is a mask over a solid color. Resolve its tint alongside
// the title when AppKit draws the tab or switches appearance.
@interface BroderTabGlyph : NSView
@property(weak) CALayer *picture;
@property(weak) NSTextField *titleField;
@end

@implementation BroderTabGlyph
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    if (self.picture.mask) self.picture.backgroundColor = self.titleField.textColor.CGColor;
}
@end
