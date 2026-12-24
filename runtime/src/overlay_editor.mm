// Overlay window + F1 hint layer (P3-OVERLAY-WINDOW, AC-27). See overlay_editor.h.
//
// ARC translation unit (CMakeLists marks it so). The only objects crossing into
// the MRC cocoa_bridge.mm are plain pointers and bools.
#include "overlay_editor.h"

#import <Cocoa/Cocoa.h>
#include <CoreGraphics/CoreGraphics.h>
#include <unistd.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>

namespace {

NSString* const kHintOpacityKey = @"DroidmacHintOpacity";
constexpr double kDefaultHintOpacity = 0.6;
constexpr unsigned short kVkF1 = 122;

struct HintChip {
    CGFloat nx = 0, ny = 0;
    NSString* label = @"";
};

bool DebugOn() {
    const char* e = std::getenv("DROIDMAC_OVERLAY_DEBUG");
    return e && e[0] == '1';
}

// Android KEYCODE_* to a short cap label, for bindings saved without one.
NSString* AndroidKeyLabel(int kc) {
    if (kc >= 29 && kc <= 54) return [NSString stringWithFormat:@"%c", 'A' + (kc - 29)];
    if (kc >= 7 && kc <= 16) return [NSString stringWithFormat:@"%d", kc - 7];
    switch (kc) {
        case 19: return @"↑";
        case 20: return @"↓";
        case 21: return @"←";
        case 22: return @"→";
        case 59: case 60: return @"Shift";
        case 62: return @"Space";
        case 66: return @"Enter";
        case 111: return @"Esc";
        case 113: case 114: return @"Ctrl";
        case 57: case 58: return @"Alt";
        case 61: return @"Tab";
        default: return @"";
    }
}

// Mirrors KeyBindProfiles.sanitize: profile names double as file names.
NSString* SanitizeProfileName(NSString* name) {
    NSMutableString* sb = [NSMutableString string];
    NSCharacterSet* alnum = [NSCharacterSet alphanumericCharacterSet];
    for (NSUInteger i = 0; i < name.length && sb.length < 64; i++) {
        unichar c = [name characterAtIndex:i];
        if ([alnum characterIsMember:c] || c == '-' || c == '_' || c == ' ')
            [sb appendFormat:@"%C", c];
    }
    NSString* s = [sb stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return s.length ? s : @"profile";
}

NSString* HomeDir() {
    const char* h = std::getenv("HOME");
    return (h && h[0]) ? [NSString stringWithUTF8String:h] : NSHomeDirectory();
}

}  // namespace

// ---- hint view --------------------------------------------------------------

@interface MacApkHintView : NSView
@property(nonatomic, copy) NSArray<NSDictionary*>* chips;  // @{nx, ny, label}
@end

@implementation MacApkHintView
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (NSView*)hitTest:(NSPoint)p { return nil; }  // the hint layer never takes input

- (void)drawRect:(NSRect)dirty {
    [[NSColor colorWithCalibratedWhite:0 alpha:0.22] setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);

    NSDictionary* attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.12 alpha:1],
    };
    for (NSDictionary* c in self.chips) {
        NSString* label = c[@"label"];
        if (!label.length) continue;
        NSSize ts = [label sizeWithAttributes:attrs];
        CGFloat w = MAX(30.0, ts.width + 16.0), h = 30.0;
        CGFloat cx = [c[@"nx"] doubleValue] * NSWidth(self.bounds);
        CGFloat cy = [c[@"ny"] doubleValue] * NSHeight(self.bounds);
        // Keep the chip fully on screen even for a binding at the very edge.
        CGFloat x = MIN(MAX(cx - w / 2, 2.0), MAX(NSWidth(self.bounds) - w - 2.0, 2.0));
        CGFloat y = MIN(MAX(cy - h / 2, 2.0), MAX(NSHeight(self.bounds) - h - 2.0, 2.0));
        NSRect cap = NSMakeRect(x, y, w, h);
        NSBezierPath* base = [NSBezierPath bezierPathWithRoundedRect:NSOffsetRect(cap, 0, 2) xRadius:7 yRadius:7];
        [[NSColor colorWithCalibratedWhite:0.45 alpha:1] setFill];
        [base fill];
        NSBezierPath* top = [NSBezierPath bezierPathWithRoundedRect:cap xRadius:7 yRadius:7];
        [[NSColor colorWithCalibratedWhite:0.96 alpha:1] setFill];
        [top fill];
        [label drawAtPoint:NSMakePoint(NSMidX(cap) - ts.width / 2, NSMidY(cap) - ts.height / 2)
            withAttributes:attrs];
    }
}
@end

// ---- root view + window -----------------------------------------------------

@interface MacApkOverlayRootView : NSView
@end
@implementation MacApkOverlayRootView
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
@end

@interface MacApkOverlayWindow : NSWindow
@property(nonatomic) BOOL editMode;
@end
@implementation MacApkOverlayWindow
// Only the editor (palette text fields) may take key; the hint layer must never
// pull key focus from the game surface.
- (BOOL)canBecomeKeyWindow { return self.editMode; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

namespace {

MacApkOverlayWindow* g_overlay = nil;
MacApkHintView* g_hint_view = nil;
__weak NSWindow* g_parent = nil;
NSMutableArray* g_observers = nil;
bool g_hints_visible = false;
bool g_edit_mode = false;
macapk::overlay::ProfileNameProvider g_provider = nullptr;

template <typename F>
void OnMain(F&& f) {
    if ([NSThread isMainThread]) f();
    else dispatch_async(dispatch_get_main_queue(), ^{ f(); });
}

void Reframe() {
    NSWindow* p = g_parent;
    if (!g_overlay || !p) return;
    NSRect r = [p contentRectForFrameRect:p.frame];
    if (!NSEqualRects(r, g_overlay.frame)) [g_overlay setFrame:r display:YES];
    g_overlay.contentView.frame = NSMakeRect(0, 0, r.size.width, r.size.height);
    g_hint_view.frame = g_overlay.contentView.bounds;
    g_hint_view.needsDisplay = YES;
}

NSArray<NSDictionary*>* LoadActiveChips() {
    char name[256] = {0};
    if (!g_provider || !g_provider(name, sizeof name) || !name[0]) return @[];
    NSString* file = [[HomeDir() stringByAppendingPathComponent:
        @"Library/Application Support/Droidmac/keybinds"]
        stringByAppendingPathComponent:
            [SanitizeProfileName([NSString stringWithUTF8String:name]) stringByAppendingString:@".json"]];
    NSData* data = [NSData dataWithContentsOfFile:file];
    if (!data) return @[];
    NSError* err = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![root isKindOfClass:[NSDictionary class]]) {
        std::fprintf(stderr, "[overlay] profile %s unreadable: %s\n", name,
                     err ? err.localizedDescription.UTF8String : "not an object");
        return @[];
    }
    NSMutableArray* out = [NSMutableArray array];
    id bindings = ((NSDictionary*)root)[@"bindings"];
    if (![bindings isKindOfClass:[NSArray class]]) return @[];
    for (id b in (NSArray*)bindings) {
        if (![b isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary* d = b;
        NSString* label = [d[@"label"] isKindOfClass:[NSString class]] ? d[@"label"] : @"";
        // The cap shows the key, not the action name the editor may have given it.
        NSString* key = AndroidKeyLabel([d[@"keyCode"] intValue]);
        if (key.length) label = key;
        if (!label.length) continue;
        double nx = [d[@"x"] doubleValue], ny = [d[@"y"] doubleValue];
        [out addObject:@{@"nx": @(nx), @"ny": @(ny), @"label": label}];
    }
    return out;
}

void ApplyHintState() {
    if (!g_hint_view) return;
    g_hint_view.alphaValue = (CGFloat)macapk::overlay::HintOpacity();
    g_hint_view.hidden = !g_hints_visible;
    if (g_hints_visible) g_hint_view.needsDisplay = YES;
}

void Detach() {
    for (id o in g_observers) [[NSNotificationCenter defaultCenter] removeObserver:o];
    [g_observers removeAllObjects];
    if (g_overlay && g_overlay.parentWindow) [g_overlay.parentWindow removeChildWindow:g_overlay];
    [g_overlay orderOut:nil];
}

void BuildOverlay() {
    g_overlay = [[MacApkOverlayWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                       styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
    g_overlay.releasedWhenClosed = NO;
    g_overlay.opaque = NO;
    g_overlay.backgroundColor = [NSColor clearColor];
    g_overlay.hasShadow = NO;
    g_overlay.ignoresMouseEvents = YES;
    g_overlay.animationBehavior = NSWindowAnimationBehaviorNone;
    g_overlay.excludedFromWindowsMenu = YES;
    g_overlay.title = @"Droidmac Overlay";
    g_overlay.contentView = [[MacApkOverlayRootView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    g_hint_view = [[MacApkHintView alloc] initWithFrame:g_overlay.contentView.bounds];
    g_hint_view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [g_overlay.contentView addSubview:g_hint_view];
    g_observers = [NSMutableArray array];
}

}  // namespace

namespace macapk::overlay {

void SetProfileNameProvider(ProfileNameProvider provider) { g_provider = provider; }

void Attach(void* nsWindow) {
    NSWindow* parent = (__bridge NSWindow*)nsWindow;
    if (!parent) return;
    OnMain([parent] {
        if (g_parent == parent && g_overlay.parentWindow == parent) return;
        if (!g_overlay) BuildOverlay();
        else Detach();
        g_parent = parent;
        g_overlay.level = parent.level;
        Reframe();
        [parent addChildWindow:g_overlay ordered:NSWindowAbove];
        [g_overlay orderFront:nil];
        NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
        for (NSNotificationName n : {NSWindowDidResizeNotification, NSWindowDidMoveNotification,
                                     NSWindowDidEnterFullScreenNotification,
                                     NSWindowDidExitFullScreenNotification,
                                     NSWindowDidChangeScreenNotification}) {
            [g_observers addObject:[nc addObserverForName:n object:parent queue:nil
                                               usingBlock:^(NSNotification*) { Reframe(); }]];
        }
        ApplyHintState();
        DebugSnapshot("attach");
    });
}

bool HintsVisible() { return g_hints_visible; }

void SetHintsVisible(bool visible) {
    OnMain([visible] {
        g_hints_visible = visible;
        if (visible) ReloadHints();
        ApplyHintState();
    });
}

void ToggleHints(void* fallbackParent) {
    OnMain([fallbackParent] {
        if (!g_overlay && fallbackParent) Attach(fallbackParent);
        SetHintsVisible(!g_hints_visible);
        if (DebugOn())
            std::fprintf(stderr, "[overlay] F1 toggle: hints %s opacity=%.2f attached=%d\n",
                         g_hints_visible ? "visible" : "hidden", HintOpacity(), g_overlay != nil);
        DebugSnapshot("f1");
    });
}

double HintOpacity() {
    NSNumber* v = [[NSUserDefaults standardUserDefaults] objectForKey:kHintOpacityKey];
    double o = [v isKindOfClass:[NSNumber class]] ? v.doubleValue : kDefaultHintOpacity;
    return MIN(1.0, MAX(0.1, o));
}

void SetHintOpacity(double opacity) {
    double o = MIN(1.0, MAX(0.1, opacity));
    [[NSUserDefaults standardUserDefaults] setDouble:o forKey:kHintOpacityKey];
    OnMain([] { ApplyHintState(); });
}

bool EditMode() { return g_edit_mode; }

void SetEditMode(bool on) {
    OnMain([on] {
        g_edit_mode = on;
        if (!g_overlay) return;
        g_overlay.editMode = on;
        g_overlay.ignoresMouseEvents = !on;
        if (on) [g_overlay makeKeyAndOrderFront:nil];
        else if (g_parent) [g_parent makeKeyWindow];
    });
}

void* OverlayContentView() { return (__bridge void*)g_overlay.contentView; }

void ReloadHints() {
    OnMain([] {
        g_hint_view.chips = LoadActiveChips();
        g_hint_view.needsDisplay = YES;
    });
}

bool IsHintKey(void* nsEvent) {
    NSEvent* e = (__bridge NSEvent*)nsEvent;
    if (!e) return false;
    NSEventModifierFlags m = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                                NSEventModifierFlagOption | NSEventModifierFlagShift);
    return e.keyCode == kVkF1 && m == 0;
}

void DebugSnapshot(const char* why) {
    if (!DebugOn()) return;
    NSArray<NSWindow*>* ordered = [NSApp orderedWindows];  // front to back
    NSInteger overlayIdx = -1, parentIdx = -1;
    std::fprintf(stderr, "[overlay] window list (%s), front to back:\n", why ? why : "");
    for (NSUInteger i = 0; i < ordered.count; i++) {
        NSWindow* w = ordered[i];
        bool isOv = (w == g_overlay), isParent = (w == g_parent);
        if (isOv) overlayIdx = (NSInteger)i;
        if (isParent) parentIdx = (NSInteger)i;
        std::fprintf(stderr, "[overlay]   #%lu %s num=%ld level=%ld frame=%.0f,%.0f %.0fx%.0f child_of=%s%s\n",
                     (unsigned long)i, isOv ? "OVERLAY" : (isParent ? "APP" : "window"),
                     (long)w.windowNumber, (long)w.level,
                     w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height,
                     w.parentWindow ? "yes" : "no", w.isVisible ? "" : " (hidden)");
    }
    std::fprintf(stderr, "[overlay] child above app window: %s (overlay=#%ld app=#%ld, childWindows=%lu)\n",
                 (overlayIdx >= 0 && parentIdx >= 0 && overlayIdx < parentIdx) ? "YES" : "NO",
                 (long)overlayIdx, (long)parentIdx, (unsigned long)g_parent.childWindows.count);

    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!list) return;
    pid_t me = getpid();
    CFIndex n = CFArrayGetCount(list), pos = 0;
    for (CFIndex i = 0; i < n; i++) {
        NSDictionary* d = (__bridge NSDictionary*)CFArrayGetValueAtIndex(list, i);
        if ([d[(__bridge NSString*)kCGWindowOwnerPID] intValue] != me) continue;
        long num = [d[(__bridge NSString*)kCGWindowNumber] longValue];
        std::fprintf(stderr, "[overlay]   cg#%ld num=%ld layer=%d%s\n", (long)pos++, num,
                     [d[(__bridge NSString*)kCGWindowLayer] intValue],
                     (g_overlay && num == g_overlay.windowNumber) ? " <- overlay" : "");
    }
    CFRelease(list);
}

}  // namespace macapk::overlay
