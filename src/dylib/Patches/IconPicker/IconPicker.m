#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"
#import <dlfcn.h>
#import <objc/runtime.h>
#import <mach-o/getsect.h>

NSData *RTIconData(void) {
    Dl_info here;
    if (!dladdr((void *)RTIconData, &here)) return NSData.data;
    unsigned long size = 0;
    const uint8_t *bytes = getsectiondata(here.dli_fbase, "__TEXT", "__doo_icons", &size);
    return bytes ? [NSData dataWithBytes:bytes length:size] : NSData.data;
}

static NSString *Verify(RTPatch *patch) {
    return RTViews(RTRadianTabList).count ? nil : @"The sidebar tab list was not found.";
}


static BOOL sWatchInstalled = NO;
static BOOL sPickerOn = NO;
static BOOL sTileTintOn = NO;

static void Watch(const char *name, SEL selector) {
    Class listClass = RTClass(RTRadianTabList);
    Class rowClass = RTClass(RTRadianTabRow);
    __block void (*original)(id, SEL);
    original = (void *)RTHook(name, selector, imp_implementationWithBlock(^(NSView *view) {
        original(view, selector);
        if (!sPickerOn && !sTileTintOn) return;
        NSView *list = view;
        while (list && ![list isKindOfClass:listClass]) list = list.superview;
        if (!list) return;
        if ([view isKindOfClass:rowClass]) [RTIconPicker syncRow:view inList:list];
        [RTIconPicker invalidateList:list];
    }));
}

static void EnsureWatch(void) {
    if (sWatchInstalled) return;
    sWatchInstalled = YES;
    Watch(RTRadianTabList, @selector(layout));
    Watch(RTRadianTabList, @selector(viewDidMoveToWindow));
    Watch(RTRadianTabList, @selector(viewDidChangeEffectiveAppearance));
    Watch(RTRadianTabRow, @selector(layout));
    Watch(RTRadianFolderRow, @selector(layout));
    RTIconPicker.refreshLists = ^{
        for (NSView *list in RTViews(RTRadianTabList)) [RTIconPicker invalidateList:list];
    };
}

static void Install(RTPatch *patch) {
    EnsureWatch();
    __block void (*moveEditor)(id, SEL);
    moveEditor = (void *)RTHook("SavedFolderEditorView", @selector(viewDidMoveToWindow),
        imp_implementationWithBlock(^(NSView *view) {
            moveEditor(view, @selector(viewDidMoveToWindow));
            if (sPickerOn) [RTIconPicker editorMoved:view];
        }));
}

static void InstallTileTint(RTPatch *patch) { EnsureWatch(); }

static void Apply(RTPatch *patch) {
    sPickerOn = patch->on;
    [RTIconPicker setActive:patch->on];
    if (patch->on && RTIconPicker.refreshLists) RTIconPicker.refreshLists();
}
static void ApplyTileTint(RTPatch *patch) {
    sTileTintOn = patch->on;
    [RTIconPicker setTileTint:patch->on];
    if (patch->on && RTIconPicker.refreshLists) RTIconPicker.refreshLists();
}
RT_PATCH(IconPicker) {
 .key = @"dooPicker", .order = 35, .title = @"Icon Picker", .section = @"Icon Picker",
 .detail = @"Right-click a tab and choose Change Icon, or Option-click a tab or folder.",
 .color = RTColorYellow, .glyph = @"<circle cx='22' cy='22' r='13'/><path d='M16 22H28M22 16V28'/>",
 .classes = RTClasses(RTRadianTabList, RTRadianTabRow, RTRadianFolderRow),
 .install = Install, .apply = Apply, .verify = Verify,
};
RT_PATCH(IconPickerTileTint) {
 .key = @"dooTileTint", .order = 36, .title = @"Tint Tile Backgrounds", .section = @"Icon Picker",
 .detail = @"Adds a subtle tint from the selected tile’s icon or favicon.",
 .color = RTColorYellow, .glyph = @"<rect x='8' y='10' width='28' height='24' rx='7'/><rect x='14' y='16' width='16' height='12' rx='3.5' fill='white' stroke='none' opacity='0.55'/>",
 .classes = RTClasses(RTRadianTabList, RTRadianTabRow),
 .onByDefault = YES, .install = InstallTileTint, .apply = ApplyTileTint,
};
