#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"
#import <objc/runtime.h>

static void Install(RTPatch *patch) {
    __block void (*update)(NSView *, SEL, NSSize);
    update = (void *)RTHook(RTRadianTabRow, @selector(setFrameSize:), imp_implementationWithBlock(^(NSView *row, NSSize size) {
        update(row, @selector(setFrameSize:), size);
        if (patch->on) [RTTabPreviews track:row enabled:row.window != nil];
    }));
    __block void (*moved)(NSView *, SEL);
    moved = (void *)RTHook(RTRadianTabRow, @selector(viewDidMoveToWindow), imp_implementationWithBlock(^(NSView *row) {
        moved(row, @selector(viewDidMoveToWindow));
        [RTTabPreviews track:row enabled:patch->on && row.window];
    }));
}

static void Apply(RTPatch *patch) {
    [RTTabPreviews dismiss];
    for (NSView *row in RTViews(RTRadianTabRow)) [RTTabPreviews track:row enabled:patch->on];
}

static NSString *Verify(RTPatch *patch) {
    for (NSView *row in RTViews(RTRadianTabRow)) {
        if (!NSIsEmptyRect(row.bounds) && [RTTabPreviews tracking:row] != patch->on) return @"the tab’s tracking area didn’t follow the switch";
    }
    return nil;
}

static BOOL Available(void) { return class_getInstanceVariable(RTClass(RTRadianTabRow), "tab") != NULL; }

RT_PATCH(TabHoverPreviews) {
    .key = @"tabHoverPreviews",
    .order = 31,
    .title = @"Tab Hover Previews",
    .section = @"Sidebar",
    .color = RTColorIndigo,
    .glyph = @"<rect x='8' y='9' width='28' height='26' rx='5'/><path opacity='0.55' d='M8 26H36M14 30.5H23'/>",
    .classes = RTClasses(RTRadianTabRow),
    .available = Available,
    .install = Install,
    .apply = Apply,
    .verify = Verify,
};

static void Changed(RTPatch *patch) { [RTTabPreviews dismiss]; }

#define DETAIL(name, preference, position, label, initial) \
    RT_PATCH(name) { .key = @preference, .partOf = @"tabHoverPreviews", .order = position, .section = @"Sidebar", \
                     .title = @label, .onByDefault = initial, .apply = Changed }

DETAIL(PreviewThumbnail, "previewThumbnail", 32, "Page Thumbnail", YES);
DETAIL(PreviewTitle, "previewTitle", 33, "Tab Title", YES);
DETAIL(PreviewURL, "previewURL", 34, "Short URL", YES);
DETAIL(PreviewMemory, "previewMemory", 35, "Estimated Memory", YES);
DETAIL(PreviewGlass, "previewGlass", 36, "Liquid Glass", YES);
DETAIL(PreviewClear, "previewClear", 37, "Clear Glass", NO);
