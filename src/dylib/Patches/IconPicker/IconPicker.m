#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"
#import <dlfcn.h>
#import <mach-o/getsect.h>

NSData *RTIconData(BOOL groups) {
    Dl_info here;
    if (!dladdr((void *)RTIconData, &here)) return NSData.data;
    unsigned long size = 0;
    const uint8_t *bytes = getsectiondata(here.dli_fbase, "__TEXT", groups ? "__doo_groups" : "__doo_stroke", &size);
    return bytes ? [NSData dataWithBytes:bytes length:size] : NSData.data;
}

static NSString *Verify(RTPatch *patch) {
    return RTViews(RTRadianTabList).count ? nil : @"The sidebar tab list was not found.";
}

static void Apply(RTPatch *patch) { [RTIconPicker setActive:patch->on]; }
RT_PATCH(IconPicker) {
 .key = @"dooPicker", .order = 35, .title = @"Icon Picker", .section = @"Sidebar",
 .detail = @"Right-click a tab and choose Change Icon, or Option-click a tab or folder.",
 .color = RTColorBlue, .glyph = @"<circle cx='22' cy='22' r='13'/><path d='M16 22H28M22 16V28'/>",
 .classes = RTClasses(RTRadianTabList, RTRadianTabRow),
 .apply = Apply,
 .verify = Verify,
};
