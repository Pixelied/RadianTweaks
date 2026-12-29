#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"
#import <objc/runtime.h>

static BOOL Available(void) {
    Class coordinator = RTClass(RTRadianFieldCoordinator);
    return class_getInstanceVariable(RTClass(RTRadianSearchSettings), "_preferences")
        && class_getInstanceMethod(coordinator, @selector(controlTextDidChange:));
}

static void Install(RTPatch *patch) {
    SEL changed = @selector(controlTextDidChange:);
    __block void (*change)(id, SEL, NSNotification *);
    change = (void *)RTHook(RTRadianFieldCoordinator, changed, imp_implementationWithBlock(^(id owner, NSNotification *note) {
        if (!patch->on) return change(owner, changed, note);
        [RTSearchAliases edit:note.object coordinator:owner run:^{ change(owner, changed, note); }];
    }));

    if (class_getInstanceMethod(RTClass(RTRadianSettingsTextField), changed)) {
        __block void (*edit)(id, SEL, NSNotification *);
        edit = (void *)RTHook(RTRadianSettingsTextField, changed, imp_implementationWithBlock(^(NSTextField *field, NSNotification *note) {
            if (!patch->on || ![RTAliasEditor change:field]) edit(field, changed, note);
        }));
    }
}

RT_PATCH(SearchAliases) {
    .key = @"searchAliases",
    .order = 111,
    .title = @"Smart Search Shortcuts",
    .detail = @"Press Tab after a unique prefix or initials, like yo or yt for YouTube. Add your own comma-separated shortcuts in Website Search.",
    .section = @"Websites",
    .color = RTColorPink,
    .glyph = @"<circle cx='18' cy='18' r='10'/><path d='M25.5 25.5L35 35'/><path opacity='0.55' d='M14 18H22M18 14V22'/>",
    .classes = RTClasses(RTRadianFieldCoordinator, RTRadianSearchSettings, RTRadianSettingsTextField),
    .available = Available,
    .install = Install,
};
