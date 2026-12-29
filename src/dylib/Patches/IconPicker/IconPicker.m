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


static void Watch(RTPatch *patch, const char *name, SEL selector) {
    Class listClass = RTClass(RTRadianTabList);
    __block void (*original)(id, SEL);
    original = (void *)RTHook(name, selector, imp_implementationWithBlock(^(NSView *view) {
        original(view, selector);
        if (!patch->on) return;
        NSView *list = view;
        while (list && ![list isKindOfClass:listClass]) list = list.superview;
        if (list) [RTIconPicker invalidateList:list];
    }));
}

static void Install(RTPatch *patch) {
    __block void (*moveEditor)(id, SEL);
    moveEditor = (void *)RTHook("SavedFolderEditorView", @selector(viewDidMoveToWindow),
        imp_implementationWithBlock(^(NSView *view) {
            moveEditor(view, @selector(viewDidMoveToWindow));
            if (patch->on) [RTIconPicker editorMoved:view];
        }));
    Watch(patch, RTRadianTabList, @selector(layout));
    Watch(patch, RTRadianTabList, @selector(viewDidMoveToWindow));
    Watch(patch, RTRadianTabList, @selector(viewDidChangeEffectiveAppearance));
    Watch(patch, RTRadianTabRow, @selector(layout));
    Watch(patch, RTRadianFolderRow, @selector(layout));
    RTIconPicker.refreshLists = ^{
        for (NSView *list in RTViews(RTRadianTabList)) [RTIconPicker invalidateList:list];
    };
}

static void Apply(RTPatch *patch) {
    [RTIconPicker setActive:patch->on];
    if (patch->on) RTIconPicker.refreshLists();
}
RT_PATCH(IconPicker) {
 .key = @"dooPicker", .order = 35, .title = @"Icon Picker", .section = @"Sidebar",
 .detail = @"Right-click a tab and choose Change Icon, or Option-click a tab or folder.",
 .color = RTColorBlue, .glyph = @"<circle cx='22' cy='22' r='13'/><path d='M16 22H28M22 16V28'/>",
 .classes = RTClasses(RTRadianTabList, RTRadianTabRow, RTRadianFolderRow),
 .install = Install, .apply = Apply, .verify = Verify,
};
