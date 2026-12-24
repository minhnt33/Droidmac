// Overlay window + F1 hint layer (P3-OVERLAY-WINDOW, AC-27). See overlay_editor.h.
//
// ARC translation unit (CMakeLists marks it so). The only objects crossing into
// the MRC cocoa_bridge.mm are plain pointers and bools.
#include "overlay_editor.h"
#include "overlay_model.h"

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
constexpr double kMaxLoopSlider = 50;  // 0 on the slider means loop until stopped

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
    id controls = ((NSDictionary*)root)[@"controls"];
    if ([controls isKindOfClass:[NSArray class]]) {
        for (id c in (NSArray*)controls) {
            if (![c isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary* d = c;
            NSString* type = [d[@"type"] isKindOfClass:[NSString class]] ? d[@"type"] : @"";
            if ([type isEqualToString:@"joystick"]) {
                double cx = [d[@"cx"] doubleValue], cy = [d[@"cy"] doubleValue];
                for (NSString* k in @[@"up", @"down", @"left", @"right"]) {
                    NSString* cap = AndroidKeyLabel([d[k] intValue]);
                    if (!cap.length) continue;
                    double dx = [k isEqual:@"left"] ? -0.05 : [k isEqual:@"right"] ? 0.05 : 0;
                    double dy = [k isEqual:@"up"] ? -0.07 : [k isEqual:@"down"] ? 0.07 : 0;
                    [out addObject:@{@"nx": @(cx + dx), @"ny": @(cy + dy), @"label": cap}];
                }
                continue;
            }
            NSString* cap = AndroidKeyLabel([d[@"key"] intValue]);
            if (!cap.length) continue;
            // A shake has no screen point: park its chip at the top centre.
            bool shake = [type isEqualToString:@"shake"];
            [out addObject:@{@"nx": shake ? @0.5 : @([d[@"x"] doubleValue]),
                             @"ny": shake ? @0.04 : @([d[@"y"] doubleValue]),
                             @"label": shake ? [@"~ " stringByAppendingString:cap] : cap}];
        }
    }
    id bindings = ((NSDictionary*)root)[@"bindings"];
    if (![bindings isKindOfClass:[NSArray class]]) return out;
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

NSTimer* g_refresh_timer = nil;
NSString* g_shown_signature = @"";

// The active profile can switch (menu, autoselect) or be re-saved while the
// overlay is up; nothing calls into native for that, so compare a cheap
// signature (name + file mtime) while the hints are visible.
NSString* ActiveSignature() {
    char name[256] = {0};
    if (!g_provider || !g_provider(name, sizeof name) || !name[0]) return @"";
    NSString* file = [[HomeDir() stringByAppendingPathComponent:
        @"Library/Application Support/Droidmac/keybinds"]
        stringByAppendingPathComponent:
            [SanitizeProfileName([NSString stringWithUTF8String:name]) stringByAppendingString:@".json"]];
    NSDate* m = [[NSFileManager defaultManager] attributesOfItemAtPath:file error:nil].fileModificationDate;
    return [NSString stringWithFormat:@"%s|%.3f", name, m.timeIntervalSince1970];
}

void RefreshIfStale() {
    if (!g_hints_visible || !g_hint_view) return;
    NSString* sig = ActiveSignature();
    if ([sig isEqualToString:g_shown_signature]) return;
    g_shown_signature = sig;
    g_hint_view.chips = LoadActiveChips();
    g_hint_view.needsDisplay = YES;
}

void ApplyHintState() {
    if (g_hints_visible && !g_refresh_timer) {
        g_refresh_timer = [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES
                                                            block:^(NSTimer*) { RefreshIfStale(); }];
    } else if (!g_hints_visible && g_refresh_timer) {
        [g_refresh_timer invalidate];
        g_refresh_timer = nil;
    }
    if (!g_hint_view) return;
    g_hint_view.alphaValue = (CGFloat)macapk::overlay::HintOpacity();
    g_hint_view.hidden = !g_hints_visible || g_edit_mode;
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

macapk::overlay::ProfileSaver g_saver = nullptr;
macapk::overlay::MacroBridge g_macro = nullptr;

}  // namespace

// ---- edit-mode palette (Direction A: slim floating palette + anchored popover) ----

using macapk::overlay::ControlType;
using macapk::overlay::EditorControl;

namespace {

NSString* ProfilePathFor(NSString* name) {
    return [[[HomeDir() stringByAppendingPathComponent:@"Library/Application Support/Droidmac/keybinds"]
        stringByAppendingPathComponent:SanitizeProfileName(name)] stringByAppendingString:@".json"];
}

double NumOr(NSDictionary* d, NSString* k, double def) {
    id v = d[k];
    return [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : def;
}

// Android KEYCODE_* for a pressed key, or 0 when the key cannot be bound.
int AndroidKeyFromEvent(NSEvent* e) {
    switch (e.keyCode) {
        case 123: return 21;
        case 124: return 22;
        case 125: return 20;
        case 126: return 19;
        case 49: return 62;
        case 36: return 66;
        case 48: return 61;
        default: break;
    }
    NSString* ch = e.charactersIgnoringModifiers.lowercaseString;
    if (ch.length != 1) return 0;
    unichar c = [ch characterAtIndex:0];
    if (c >= 'a' && c <= 'z') return 29 + (c - 'a');
    if (c >= '0' && c <= '9') return 7 + (c - '0');
    return 0;
}

NSString* KeyText(int kc) {
    NSString* l = kc ? AndroidKeyLabel(kc) : @"";
    return l.length ? l : (kc ? [NSString stringWithFormat:@"#%d", kc] : @"unset");
}

const char* const kGamepadButtons[] = {"a", "b", "x", "y", "l1", "r1", "l2", "r2",
                                       "thumbl", "thumbr", "start", "select", "mode"};

}  // namespace

@class MacApkEditorCanvas;

@interface MacApkPopoverContent : NSView
@property(nonatomic, weak) MacApkEditorCanvas* canvas;
@end

@interface MacApkEditorCanvas : NSView {
@public
    std::vector<EditorControl> ctl;
}
@property(nonatomic) NSInteger selected;
@property(nonatomic) NSInteger armedSlot;  // -1 idle; 0 key; 1..4 joystick up/down/left/right
@property(nonatomic) NSInteger dragMode;   // 0 none, 1 move, 2 resize
@property(nonatomic) NSPoint dragOffset;
@property(nonatomic, copy) NSString* profileName;
@property(nonatomic, copy) NSString* packageName;
@property(nonatomic, copy) NSString* bindingsJson;
@property(nonatomic, copy) NSString* status;
@property(nonatomic, strong) NSPopover* popover;
@property(nonatomic) NSInteger recordingIdx;  // control a macro capture is running for; -1 none
@property(nonatomic, weak) NSTextField* macroInfo;
- (void)loadFromActiveProfile;
- (void)finishRecording;
- (void)addControlOfType:(ControlType)type;
- (BOOL)saveProfile;
- (void)handleKey:(NSEvent*)e;
- (void)closePopover;
@end

@implementation MacApkPopoverContent
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)isFlipped { return YES; }
- (void)keyDown:(NSEvent*)e { [self.canvas handleKey:e]; }
@end

@implementation MacApkEditorCanvas

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstResponder { return YES; }

- (CGFloat)shortSide { return MAX(1.0, MIN(NSWidth(self.bounds), NSHeight(self.bounds))); }

- (BOOL)isPositional:(const EditorControl&)c {
    return c.type == ControlType::Tap || c.type == ControlType::Joystick || c.type == ControlType::SkillCast;
}

- (NSPoint)centerOf:(const EditorControl&)c {
    return NSMakePoint(c.x * NSWidth(self.bounds), c.y * NSHeight(self.bounds));
}

- (CGFloat)radiusOf:(const EditorControl&)c {
    return [self isPositional:c] ? MAX(18.0, c.size * [self shortSide]) : 24.0;
}

- (NSPoint)handleOf:(const EditorControl&)c {
    NSPoint p = [self centerOf:c];
    CGFloat d = [self radiusOf:c] * 0.7071;
    return NSMakePoint(p.x + d, p.y + d);
}

- (NSString*)tagOf:(const EditorControl&)c {
    switch (c.type) {
        case ControlType::Tap: return c.turboHz > 0 ? @"Turbo" : @"Tap";
        case ControlType::Joystick: return @"WASD";
        case ControlType::SkillCast: return @"Skill";
        case ControlType::Aim: return @"Aim";
        case ControlType::Shake: return @"Shake";
        case ControlType::Macro: return @"Macro";
    }
    return @"";
}

- (void)drawRect:(NSRect)dirty {
    [[NSColor colorWithCalibratedWhite:0 alpha:0.30] setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    NSDictionary* capAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: [NSColor whiteColor]};
    NSDictionary* tagAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1 alpha:0.8]};
    for (size_t i = 0; i < ctl.size(); i++) {
        const EditorControl& c = ctl[i];
        if (!c.raw.empty()) continue;
        NSPoint p = [self centerOf:c];
        CGFloat r = [self radiusOf:c];
        NSRect box = NSMakeRect(p.x - r, p.y - r, 2 * r, 2 * r);
        bool sel = (NSInteger)i == self.selected;
        NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:box];
        [[NSColor colorWithCalibratedRed:0.2 green:0.45 blue:0.95 alpha:0.35 * c.opacity + 0.15] setFill];
        [ring fill];
        [(sel ? [NSColor colorWithCalibratedRed:0.55 green:0.8 blue:1 alpha:1]
              : [NSColor colorWithCalibratedWhite:1 alpha:0.7]) setStroke];
        ring.lineWidth = sel ? 3 : 1.5;
        [ring stroke];
        NSString* cap = c.type == ControlType::Joystick ? @"W A S D" : KeyText(c.key);
        NSSize cs = [cap sizeWithAttributes:capAttrs];
        [cap drawAtPoint:NSMakePoint(p.x - cs.width / 2, p.y - cs.height / 2 - 4) withAttributes:capAttrs];
        NSString* tag = [self tagOf:c];
        NSSize ts = [tag sizeWithAttributes:tagAttrs];
        [tag drawAtPoint:NSMakePoint(p.x - ts.width / 2, p.y + cs.height / 2 - 4) withAttributes:tagAttrs];
        if (sel && [self isPositional:c]) {
            NSPoint h = [self handleOf:c];
            [[NSColor whiteColor] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(h.x - 6, h.y - 6, 12, 12)] fill];
        }
    }
    if (self.armedSlot >= 0) {
        NSString* msg = @"Press a key to assign (Esc cancels)";
        NSDictionary* a = @{NSFontAttributeName: [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold],
                            NSForegroundColorAttributeName: [NSColor whiteColor]};
        NSSize s = [msg sizeWithAttributes:a];
        [msg drawAtPoint:NSMakePoint((NSWidth(self.bounds) - s.width) / 2, 14) withAttributes:a];
    } else if (self.status.length) {
        NSDictionary* a = @{NSFontAttributeName: [NSFont systemFontOfSize:13],
                            NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1 alpha:0.9]};
        NSSize s = [self.status sizeWithAttributes:a];
        [self.status drawAtPoint:NSMakePoint((NSWidth(self.bounds) - s.width) / 2, 14) withAttributes:a];
    }
}

// ---- model <-> profile file

- (void)loadFromActiveProfile {
    ctl.clear();
    self.selected = -1;
    self.armedSlot = -1;
    self.status = @"";
    self.packageName = @"";
    self.bindingsJson = @"[]";
    char name[256] = {0};
    bool has = g_provider && g_provider(name, sizeof name) && name[0];
    self.profileName = has ? [NSString stringWithUTF8String:name] : @"Custom";
    NSData* data = has ? [NSData dataWithContentsOfFile:ProfilePathFor(self.profileName)] : nil;
    id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![root isKindOfClass:[NSDictionary class]]) return;
    NSDictionary* r = root;
    if ([r[@"name"] isKindOfClass:[NSString class]] && [r[@"name"] length]) self.profileName = r[@"name"];
    if ([r[@"package"] isKindOfClass:[NSString class]]) self.packageName = r[@"package"];
    if ([r[@"bindings"] isKindOfClass:[NSArray class]]) {
        NSData* b = [NSJSONSerialization dataWithJSONObject:r[@"bindings"] options:0 error:nil];
        if (b) self.bindingsJson = [[NSString alloc] initWithData:b encoding:NSUTF8StringEncoding];
    }
    if ([r[@"controls"] isKindOfClass:[NSArray class]]) {
        for (id o in (NSArray*)r[@"controls"]) {
            if (![o isKindOfClass:[NSDictionary class]]) continue;
            ctl.push_back([self controlFromJson:o]);
        }
    }
    [self applyGamepadSection:r[@"gamepad"]];
    [self placeNonPositional];
}

- (EditorControl)controlFromJson:(NSDictionary*)d {
    EditorControl c;
    NSString* type = [d[@"type"] isKindOfClass:[NSString class]] ? d[@"type"] : @"";
    c.opacity = NumOr(d, @"opacity", 1.0);
    if ([type isEqualToString:@"tap"] || [type isEqualToString:@"turbo"]) {
        c.type = ControlType::Tap;
        c.x = NumOr(d, @"x", 0.5); c.y = NumOr(d, @"y", 0.5);
        c.size = NumOr(d, @"size", c.size);
        c.key = (int)NumOr(d, @"key", 0);
        if ([type isEqualToString:@"turbo"]) c.turboHz = NumOr(d, @"hz", 8);
    } else if ([type isEqualToString:@"joystick"]) {
        c.type = ControlType::Joystick;
        c.x = NumOr(d, @"cx", 0.2); c.y = NumOr(d, @"cy", 0.7);
        c.size = NumOr(d, @"radius", 0.12);
        c.up = (int)NumOr(d, @"up", 0); c.down = (int)NumOr(d, @"down", 0);
        c.left = (int)NumOr(d, @"left", 0); c.right = (int)NumOr(d, @"right", 0);
    } else if ([type isEqualToString:@"skillcast"]) {
        c.type = ControlType::SkillCast;
        c.x = NumOr(d, @"x", 0.8); c.y = NumOr(d, @"y", 0.6);
        c.size = NumOr(d, @"maxDrag", 0.2);
        c.key = (int)NumOr(d, @"key", 0);
    } else if ([type isEqualToString:@"aim"]) {
        c.type = ControlType::Aim;
        c.sensitivity = NumOr(d, @"sensitivity", 1.0);
        c.key = (int)NumOr(d, @"key", 0);
    } else if ([type isEqualToString:@"shake"] || [type isEqualToString:@"macro"]) {
        c.type = [type isEqualToString:@"shake"] ? ControlType::Shake : ControlType::Macro;
        c.key = (int)NumOr(d, @"key", 0);
        if (c.type == ControlType::Macro) {
            c.macroLoops = (int)NumOr(d, @"loops", 1);
            c.macroSpeed = NumOr(d, @"speed", 1.0);
            if ([d[@"name"] isKindOfClass:[NSString class]]) c.macroName = [d[@"name"] UTF8String];
            if ([d[@"events"] isKindOfClass:[NSArray class]]) {
                NSData* ev = [NSJSONSerialization dataWithJSONObject:d[@"events"] options:0 error:nil];
                if (ev) c.macroEvents = std::string((const char*)ev.bytes, ev.length);
            }
        }
    } else {
        NSData* raw = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
        c.raw = raw ? std::string((const char*)raw.bytes, raw.length) : "{}";
        return c;
    }
    NSData* whole = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    if (whole) {
        c.extra = macapk::overlay::ExtraMembers(std::string((const char*)whole.bytes, whole.length),
                                                macapk::overlay::ModeledKeys(c.type));
    }
    return c;
}

- (void)applyGamepadSection:(id)section {
    if (![section isKindOfClass:[NSDictionary class]]) return;
    NSDictionary* g = section;
    NSInteger n = (NSInteger)ctl.size();
    if ([g[@"buttons"] isKindOfClass:[NSDictionary class]]) {
        [(NSDictionary*)g[@"buttons"] enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL*) {
            NSInteger i = [v isKindOfClass:[NSNumber class]] ? [v integerValue] : -1;
            if (i >= 0 && i < n && [k isKindOfClass:[NSString class]]) ctl[i].gamepad = [(NSString*)k UTF8String];
        }];
    }
    NSInteger l = [g[@"leftStick"] isKindOfClass:[NSNumber class]] ? [g[@"leftStick"] integerValue] : -1;
    if (l >= 0 && l < n) ctl[l].gamepad = "left";
    NSDictionary* rs = [g[@"rightStick"] isKindOfClass:[NSDictionary class]] ? g[@"rightStick"] : nil;
    if (rs) {
        for (auto& c : ctl) if (c.type == ControlType::Aim) {
            c.gamepad = "right";
            c.aimPxPerSec = NumOr(rs, @"pxPerSec", 600);
            break;
        }
    }
}

// Aim / shake / macro have no screen point in the profile: give each a stable
// slot along the top edge so it can be grabbed. Session-only, never saved.
- (void)placeNonPositional {
    int slot = 0;
    for (auto& c : ctl) {
        if (!c.raw.empty() || [self isPositional:c]) continue;
        c.x = 0.30 + 0.09 * (slot++ % 6);
        c.y = 0.08;
    }
}

- (void)addControlOfType:(ControlType)type {
    EditorControl c;
    c.type = type;
    c.x = 0.5; c.y = 0.5;
    if (type == ControlType::Joystick) { c.size = 0.12; c.x = 0.2; c.y = 0.7; }
    if (type == ControlType::SkillCast) c.size = 0.2;
    ctl.push_back(c);
    [self placeNonPositional];
    self.selected = (NSInteger)ctl.size() - 1;
    self.status = @"";
    [self showPopover];
    self.needsDisplay = YES;
}

- (BOOL)saveProfile {
    if (!g_saver) { self.status = @"Save unavailable: no runtime bridge"; self.needsDisplay = YES; return NO; }
    std::string json = macapk::overlay::SerializeProfile(
        self.profileName.UTF8String, self.packageName.UTF8String, self.bindingsJson.UTF8String, ctl);
    bool ok = g_saver(json.c_str());
    self.status = ok ? @"Saved: the running profile has reloaded" : @"Save failed (see log)";
    if (ok) macapk::overlay::ReloadHints();
    self.needsDisplay = YES;
    return ok;
}

// ---- mouse

- (void)mouseDown:(NSEvent*)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    self.armedSlot = -1;
    if (self.selected >= 0 && self.selected < (NSInteger)ctl.size()) {
        const EditorControl& s = ctl[self.selected];
        NSPoint h = [self handleOf:s];
        if ([self isPositional:s] && hypot(p.x - h.x, p.y - h.y) <= 10) { self.dragMode = 2; [self closePopover]; return; }
    }
    for (NSInteger i = (NSInteger)ctl.size() - 1; i >= 0; i--) {
        const EditorControl& c = ctl[i];
        if (!c.raw.empty()) continue;
        NSPoint ctr = [self centerOf:c];
        if (hypot(p.x - ctr.x, p.y - ctr.y) <= [self radiusOf:c]) {
            self.selected = i;
            self.dragMode = 1;
            self.dragOffset = NSMakePoint(p.x - ctr.x, p.y - ctr.y);
            [self closePopover];
            self.needsDisplay = YES;
            return;
        }
    }
    self.selected = -1;
    self.dragMode = 0;
    [self closePopover];
    self.needsDisplay = YES;
}

- (void)mouseDragged:(NSEvent*)e {
    if (self.selected < 0 || self.dragMode == 0) return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    EditorControl& c = ctl[self.selected];
    if (self.dragMode == 1) {
        c.x = MIN(1.0, MAX(0.0, (p.x - self.dragOffset.x) / MAX(1.0, NSWidth(self.bounds))));
        c.y = MIN(1.0, MAX(0.0, (p.y - self.dragOffset.y) / MAX(1.0, NSHeight(self.bounds))));
    } else {
        NSPoint ctr = [self centerOf:c];
        c.size = MIN(0.45, MAX(0.02, hypot(p.x - ctr.x, p.y - ctr.y) / [self shortSide]));
    }
    self.needsDisplay = YES;
}

- (void)mouseUp:(NSEvent*)e {
    if (self.dragMode != 0 && self.selected >= 0) [self showPopover];
    self.dragMode = 0;
}

// ---- keys

- (void)keyDown:(NSEvent*)e { [self handleKey:e]; }

- (void)handleKey:(NSEvent*)e {
    if (e.isARepeat) return;
    if (self.armedSlot < 0 || self.selected < 0) return;
    if (e.keyCode == 53) { self.armedSlot = -1; self.needsDisplay = YES; return; }  // Esc
    int kc = AndroidKeyFromEvent(e);
    if (!kc) return;
    EditorControl& c = ctl[self.selected];
    switch (self.armedSlot) {
        case 1: c.up = kc; break;
        case 2: c.down = kc; break;
        case 3: c.left = kc; break;
        case 4: c.right = kc; break;
        default: c.key = kc; break;
    }
    self.armedSlot = -1;
    [self showPopover];
    [self.window makeFirstResponder:self];
    self.needsDisplay = YES;
}

// ---- popover (per-control settings)

- (void)closePopover {
    [self.popover close];
    self.popover = nil;
}

- (NSTextField*)labelAt:(NSRect)r text:(NSString*)t {
    NSTextField* l = [NSTextField labelWithString:t];
    l.frame = r;
    l.font = [NSFont systemFontOfSize:12];
    return l;
}

- (NSSlider*)sliderAt:(NSRect)r min:(double)lo max:(double)hi value:(double)v tag:(NSInteger)tag on:(BOOL)on {
    NSSlider* s = [NSSlider sliderWithValue:v minValue:lo maxValue:hi target:self action:@selector(sliderChanged:)];
    s.frame = r;
    s.tag = tag;
    s.enabled = on;
    return s;
}

- (NSButton*)buttonAt:(NSRect)r title:(NSString*)t tag:(NSInteger)tag action:(SEL)a {
    NSButton* b = [NSButton buttonWithTitle:t target:self action:a];
    b.frame = r;
    b.tag = tag;
    b.bezelStyle = NSBezelStyleRounded;
    return b;
}

- (void)showPopover {
    [self closePopover];
    if (self.selected < 0 || self.selected >= (NSInteger)ctl.size()) return;
    EditorControl& c = ctl[self.selected];
    const CGFloat W = 260, row = 28, pad = 12;
    MacApkPopoverContent* v = [[MacApkPopoverContent alloc] initWithFrame:NSMakeRect(0, 0, W, 10)];
    v.canvas = self;
    CGFloat y = pad;
    [v addSubview:[self labelAt:NSMakeRect(pad, y, W - 2 * pad, 18) text:[self tagOf:c]]];
    y += 24;
    NSArray* slots = c.type == ControlType::Joystick ? @[@"Up", @"Down", @"Left", @"Right"] : @[@"Key"];
    for (NSUInteger i = 0; i < slots.count; i++) {
        int kc = c.type == ControlType::Joystick ? (i == 0 ? c.up : i == 1 ? c.down : i == 2 ? c.left : c.right) : c.key;
        NSString* t = (self.armedSlot == (NSInteger)(c.type == ControlType::Joystick ? i + 1 : 0))
            ? @"Press a key..." : [NSString stringWithFormat:@"%@  (assign)", KeyText(kc)];
        [v addSubview:[self labelAt:NSMakeRect(pad, y + 3, 62, 18) text:slots[i]]];
        [v addSubview:[self buttonAt:NSMakeRect(80, y, W - 80 - pad, 24) title:t
                                 tag:(c.type == ControlType::Joystick ? (NSInteger)i + 1 : 0)
                              action:@selector(assignPressed:)]];
        y += row;
    }
    BOOL positional = [self isPositional:c];
    [v addSubview:[self labelAt:NSMakeRect(pad, y + 2, 62, 18) text:@"Size"]];
    [v addSubview:[self sliderAt:NSMakeRect(80, y, W - 80 - pad, 22) min:0.02 max:0.45 value:c.size tag:1 on:positional]];
    y += row;
    [v addSubview:[self labelAt:NSMakeRect(pad, y + 2, 62, 18) text:@"Opacity"]];
    [v addSubview:[self sliderAt:NSMakeRect(80, y, W - 80 - pad, 22) min:0.2 max:1 value:c.opacity tag:2 on:YES]];
    y += row;
    if (c.type == ControlType::Macro) {
        [v addSubview:[self labelAt:NSMakeRect(pad, y + 2, 62, 18) text:@"Loops"]];
        [v addSubview:[self sliderAt:NSMakeRect(80, y, W - 80 - pad, 22) min:0 max:kMaxLoopSlider
                               value:c.macroLoops tag:5 on:YES]];
        y += row;
        [v addSubview:[self labelAt:NSMakeRect(pad, y + 2, 62, 18) text:@"Speed"]];
        [v addSubview:[self sliderAt:NSMakeRect(80, y, W - 80 - pad, 22) min:0.25 max:4
                               value:c.macroSpeed tag:6 on:YES]];
        y += row;
        NSTextField* info = [self labelAt:NSMakeRect(pad, y + 2, W - 2 * pad, 18) text:@""];
        self.macroInfo = info;
        [self refreshMacroInfo];
        [v addSubview:info];
        y += row;
        const CGFloat bw = (W - 2 * pad - 8) / 3;
        NSString* rec = self.recordingIdx >= 0 ? @"Recording" : @"Record";
        [v addSubview:[self buttonAt:NSMakeRect(pad, y, bw, 24) title:rec tag:0 action:@selector(recordPressed:)]];
        [v addSubview:[self buttonAt:NSMakeRect(pad + bw + 4, y, bw, 24) title:@"Play" tag:0
                              action:@selector(playPressed:)]];
        [v addSubview:[self buttonAt:NSMakeRect(pad + 2 * (bw + 4), y, bw, 24) title:@"Stop" tag:0
                              action:@selector(stopPressed:)]];
        y += row;
    } else {
        [v addSubview:[self labelAt:NSMakeRect(pad, y + 2, 62, 18) text:@"Sensitivity"]];
        [v addSubview:[self sliderAt:NSMakeRect(80, y, W - 80 - pad, 22) min:0.1 max:3 value:c.sensitivity tag:3
                                  on:c.type == ControlType::Aim]];
        y += row;
        [v addSubview:[self labelAt:NSMakeRect(pad, y + 2, 62, 18) text:@"Turbo Hz"]];
        [v addSubview:[self sliderAt:NSMakeRect(80, y, W - 80 - pad, 22) min:0 max:20 value:c.turboHz tag:4
                                  on:c.type == ControlType::Tap]];
        y += row;
    }
    [v addSubview:[self labelAt:NSMakeRect(pad, y + 3, 62, 18) text:@"Gamepad"]];
    NSPopUpButton* pb = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(80, y, W - 80 - pad, 24) pullsDown:NO];
    [pb addItemWithTitle:@"None"];
    if (c.type == ControlType::Tap) {
        for (const char* b : kGamepadButtons) [pb addItemWithTitle:[NSString stringWithUTF8String:b]];
    } else if (c.type == ControlType::Joystick) {
        [pb addItemWithTitle:@"left"];
    } else if (c.type == ControlType::Aim) {
        [pb addItemWithTitle:@"right"];
    }
    pb.enabled = pb.numberOfItems > 1;
    if (!c.gamepad.empty()) [pb selectItemWithTitle:[NSString stringWithUTF8String:c.gamepad.c_str()]];
    pb.target = self;
    pb.action = @selector(gamepadChosen:);
    [v addSubview:pb];
    y += row + 4;
    [v addSubview:[self buttonAt:NSMakeRect(pad, y, W - 2 * pad, 24) title:@"Delete control" tag:0
                          action:@selector(deleteSelected:)]];
    y += 24 + pad;
    v.frame = NSMakeRect(0, 0, W, y);
    NSViewController* vc = [[NSViewController alloc] init];
    vc.view = v;
    NSPopover* po = [[NSPopover alloc] init];
    po.contentViewController = vc;
    po.behavior = NSPopoverBehaviorApplicationDefined;
    po.animates = NO;
    self.popover = po;
    NSPoint ctr = [self centerOf:c];
    CGFloat r = [self radiusOf:c];
    [po showRelativeToRect:NSMakeRect(ctr.x - r, ctr.y - r, 2 * r, 2 * r) ofView:self preferredEdge:NSRectEdgeMaxX];
}

- (void)assignPressed:(NSButton*)b {
    self.armedSlot = b.tag;
    [self showPopover];
    [self.popover.contentViewController.view.window makeFirstResponder:self.popover.contentViewController.view];
    self.needsDisplay = YES;
}

- (void)sliderChanged:(NSSlider*)s {
    if (self.selected < 0) return;
    EditorControl& c = ctl[self.selected];
    switch (s.tag) {
        case 1: c.size = s.doubleValue; break;
        case 2: c.opacity = s.doubleValue; break;
        case 3: c.sensitivity = s.doubleValue; break;
        case 5: c.macroLoops = (int)llround(s.doubleValue); [self refreshMacroInfo]; break;
        case 6: c.macroSpeed = std::round(s.doubleValue * 20) / 20; [self refreshMacroInfo]; break;
        default: c.turboHz = s.doubleValue < 0.5 ? 0 : s.doubleValue; break;
    }
    self.needsDisplay = YES;
}

- (void)refreshMacroInfo {
    if (self.selected < 0 || self.selected >= (NSInteger)ctl.size()) return;
    const EditorControl& c = ctl[self.selected];
    NSString* loops = c.macroLoops == 0 ? @"until stopped" : [NSString stringWithFormat:@"%dx", c.macroLoops];
    NSString* state = self.recordingIdx >= 0 ? @"recording... Shift+F1 to finish"
        : (c.macroEvents.size() > 2 ? @"recorded" : @"empty");
    self.macroInfo.stringValue = [NSString stringWithFormat:@"%@ at %.2fx, %@", loops, c.macroSpeed, state];
}

- (void)recordPressed:(id)sender {
    if (self.recordingIdx >= 0 || self.selected < 0) return;
    if (!g_macro || !g_macro(macapk::overlay::MacroOp::StartRecording, nullptr, nullptr)) {
        self.status = @"Cannot record: input recorder is off or a macro is busy";
        self.needsDisplay = YES;
        return;
    }
    self.recordingIdx = self.selected;
    [self closePopover];
    self.status = @"";
    macapk::overlay::SetEditMode(false);
}

- (void)finishRecording {
    if (self.recordingIdx < 0) return;
    const NSInteger idx = self.recordingIdx;
    self.recordingIdx = -1;
    std::string events;
    const bool got = g_macro && g_macro(macapk::overlay::MacroOp::StopRecording, nullptr, &events);
    if (got && idx < (NSInteger)ctl.size() && events.size() > 2) {
        ctl[idx].macroEvents = events;
        self.selected = idx;
        self.status = @"Macro recorded. Save to keep it";
    } else {
        self.status = @"Nothing was recorded";
    }
    [self showPopover];
    self.needsDisplay = YES;
}

- (void)playPressed:(id)sender {
    if (self.selected < 0 || !g_macro) return;
    std::string json = macapk::overlay::ControlJson(ctl[self.selected]);
    if (!g_macro(macapk::overlay::MacroOp::Play, json.c_str(), nullptr)) {
        self.status = @"Nothing to play (record first) or a macro is already running";
        self.needsDisplay = YES;
    }
}

- (void)stopPressed:(id)sender {
    if (g_macro) g_macro(macapk::overlay::MacroOp::Stop, nullptr, nullptr);
}

- (void)gamepadChosen:(NSPopUpButton*)pb {
    if (self.selected < 0) return;
    ctl[self.selected].gamepad = pb.indexOfSelectedItem == 0 ? "" : pb.titleOfSelectedItem.UTF8String;
}

- (void)deleteSelected:(id)sender {
    if (self.selected < 0 || self.selected >= (NSInteger)ctl.size()) return;
    ctl.erase(ctl.begin() + self.selected);
    self.selected = -1;
    [self closePopover];
    self.needsDisplay = YES;
}

- (void)tileClicked:(NSButton*)b { [self addControlOfType:(ControlType)b.tag]; }
- (void)saveClicked:(id)sender { [self saveProfile]; }
- (void)doneClicked:(id)sender { macapk::overlay::SetEditMode(false); }
@end

@interface MacApkPaletteView : NSVisualEffectView
@end
@implementation MacApkPaletteView
- (BOOL)isFlipped { return YES; }
- (void)mouseDragged:(NSEvent*)e {
    NSRect f = self.frame;
    f.origin.x += e.deltaX;
    f.origin.y += e.deltaY;
    NSRect bounds = self.superview.bounds;
    f.origin.x = MIN(MAX(f.origin.x, 0), MAX(NSWidth(bounds) - NSWidth(f), 0));
    f.origin.y = MIN(MAX(f.origin.y, 0), MAX(NSHeight(bounds) - NSHeight(f), 0));
    self.frame = f;
}
@end

namespace {

MacApkEditorCanvas* g_canvas = nil;
MacApkPaletteView* g_palette = nil;

void BuildEditorUI() {
    if (g_canvas || !g_overlay) return;
    NSView* root = g_overlay.contentView;
    g_canvas = [[MacApkEditorCanvas alloc] initWithFrame:root.bounds];
    g_canvas.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    g_canvas.selected = -1;
    g_canvas.armedSlot = -1;
    g_canvas.recordingIdx = -1;
    [root addSubview:g_canvas];
    g_palette = [[MacApkPaletteView alloc] initWithFrame:NSMakeRect(12, 48, 92, 336)];
    g_palette.material = NSVisualEffectMaterialHUDWindow;
    g_palette.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    g_palette.state = NSVisualEffectStateActive;
    g_palette.wantsLayer = YES;
    g_palette.layer.cornerRadius = 10;
    struct Tile { NSString* title; ControlType type; };
    const Tile tiles[] = {{@"Tap", ControlType::Tap}, {@"WASD", ControlType::Joystick},
                          {@"Skill", ControlType::SkillCast}, {@"Aim", ControlType::Aim},
                          {@"Shake", ControlType::Shake}, {@"Macro", ControlType::Macro}};
    NSTextField* head = [NSTextField labelWithString:@"Controls"];
    head.frame = NSMakeRect(10, 8, 72, 16);
    head.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    [g_palette addSubview:head];
    CGFloat y = 30;
    for (const Tile& t : tiles) {
        NSButton* b = [NSButton buttonWithTitle:t.title target:g_canvas action:@selector(tileClicked:)];
        b.frame = NSMakeRect(8, y, 76, 28);
        b.tag = (NSInteger)t.type;
        b.bezelStyle = NSBezelStyleRounded;
        [g_palette addSubview:b];
        y += 34;
    }
    NSButton* save = [NSButton buttonWithTitle:@"Save" target:g_canvas action:@selector(saveClicked:)];
    save.frame = NSMakeRect(8, y + 8, 76, 28);
    save.bezelStyle = NSBezelStyleRounded;
    save.keyEquivalent = @"";
    [g_palette addSubview:save];
    NSButton* done = [NSButton buttonWithTitle:@"Done" target:g_canvas action:@selector(doneClicked:)];
    done.frame = NSMakeRect(8, y + 42, 76, 28);
    done.bezelStyle = NSBezelStyleRounded;
    [g_palette addSubview:done];
    [root addSubview:g_palette];
    g_canvas.hidden = YES;
    g_palette.hidden = YES;
}

void SetEditorVisible(bool on) {
    BuildEditorUI();
    if (!g_canvas) return;
    if (on && g_canvas.recordingIdx >= 0) [g_canvas finishRecording];
    else if (on) [g_canvas loadFromActiveProfile];
    else [g_canvas closePopover];
    g_canvas.hidden = !on;
    g_palette.hidden = !on;
    g_canvas.needsDisplay = YES;
    if (on) [g_overlay makeFirstResponder:g_canvas];
}

}  // namespace

namespace macapk::overlay {

void SetProfileSaver(ProfileSaver saver) { g_saver = saver; }

void SetMacroBridge(MacroBridge bridge) { g_macro = bridge; }

bool IsEditKey(void* nsEvent) {
    NSEvent* e = (__bridge NSEvent*)nsEvent;
    if (!e) return false;
    NSEventModifierFlags m = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                                NSEventModifierFlagOption | NSEventModifierFlagShift);
    return e.keyCode == kVkF1 && m == NSEventModifierFlagShift;
}

void ToggleEdit(void* fallbackParent) {
    OnMain([fallbackParent] {
        if (!g_overlay && fallbackParent) Attach(fallbackParent);
        SetEditMode(!g_edit_mode);
    });
}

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
        SetEditorVisible(on);
        ApplyHintState();
    });
}

void* OverlayContentView() { return (__bridge void*)g_overlay.contentView; }

void ReloadHints() {
    OnMain([] {
        g_shown_signature = ActiveSignature();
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
