/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdlib.h>
static char zeroContext, valueContext;
@interface DefaultsObserver : NSObject
@property int zeroCalls, valueCalls;
@property(retain) NSDictionary *change;
@end
@implementation DefaultsObserver
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    CHECK([path isEqual:@"values.SUEnableAutomaticChecks"]);
    if(context==&zeroContext)++_zeroCalls;
    else {CHECK(context==&valueContext);++_valueCalls;self.change=change;}
}
- (void)dealloc { [_change release];[super dealloc]; }
@end
@interface PreferenceEditor : NSObject <NSEditor>
@property BOOL accept;
@property int commits,discards;
@property(nonatomic,weak) NSController *controller;
@end
@implementation PreferenceEditor
- (BOOL)commitEditing { ++_commits;if(_accept)[self.controller objectDidEndEditing:self];return _accept; }
- (void)discardEditing { ++_discards;[self.controller objectDidEndEditing:self]; }
@end
int main(void) {
    char directory[]="/tmp/mine-defaults-controller-XXXXXX";
    CHECK(mkdtemp(directory) && !setenv("XDG_DATA_HOME",directory,1));
    @autoreleasepool {
        NSFileManager *fm=NSFileManager.defaultManager;
        @try {
            NSUserDefaults *store=[[[NSUserDefaults alloc] initWithSuiteName:@"org.mine.controller-probe"] autorelease];
            [store registerDefaults:@{@"SUEnableAutomaticChecks":@NO,@"registered":@"registry"}];
            NSUserDefaultsController *controller=[[[NSUserDefaultsController alloc] initWithDefaults:store
                initialValues:@{@"SUEnableAutomaticChecks":@YES,@"initial":@"first"}] autorelease];
            CHECK(controller.defaults==store && controller.appliesImmediately && !controller.hasUnappliedChanges);
            CHECK([controller isKindOfClass:NSController.class]);
            DefaultsObserver *observer=[DefaultsObserver new];
            // This matches Sparkle: register with options 0 before reading the leaf value.
            [controller addObserver:observer forKeyPath:@"values.SUEnableAutomaticChecks" options:0 context:&zeroContext];
            [controller addObserver:observer forKeyPath:@"values.SUEnableAutomaticChecks"
                options:NSKeyValueObservingOptionOld|NSKeyValueObservingOptionNew context:&valueContext];
            [store setBool:YES forKey:@"SUEnableAutomaticChecks"];
            CHECK(observer.zeroCalls==1 && observer.valueCalls==1);
            CHECK(![observer.change[NSKeyValueChangeOldKey] boolValue] && [observer.change[NSKeyValueChangeNewKey] boolValue]);
            NSButton *button=[NSButton checkboxWithTitle:@"Automatic checks" target:nil action:NULL];
            [button bind:NSValueBinding toObject:controller withKeyPath:@"values.SUEnableAutomaticChecks" options:nil];
            CHECK(button.state==NSControlStateValueOn);
            [button performClick:nil];
            CHECK(![store boolForKey:@"SUEnableAutomaticChecks"] && observer.zeroCalls==2);
            CHECK([[controller.values valueForKey:@"initial"] isEqual:@"first"]);
            CHECK(![store objectForKey:@"initial"]); // Fallbacks are not written merely by reading them.

            controller.appliesImmediately=NO;
            [controller.values setValue:@YES forKey:@"SUEnableAutomaticChecks"];
            [controller.values setValue:@17 forKey:@"buffered"];
            CHECK(controller.hasUnappliedChanges && ![store boolForKey:@"SUEnableAutomaticChecks"]);
            int before=observer.zeroCalls;[controller save:nil];
            CHECK(!controller.hasUnappliedChanges && [store boolForKey:@"SUEnableAutomaticChecks"] && [store integerForKey:@"buffered"]==17);
            CHECK(observer.zeroCalls==before); // Saving multiple keys does not temporarily revert a pending key.
            [controller.values setValue:@NO forKey:@"SUEnableAutomaticChecks"];
            [controller revert:nil];CHECK([controller.values valueForKey:@"SUEnableAutomaticChecks"] && !controller.hasUnappliedChanges);
            CHECK([[controller.values valueForKey:@"SUEnableAutomaticChecks"] boolValue]);
            [store setObject:@"user" forKey:@"registered"];
            [controller.values setValue:nil forKey:@"registered"];
            CHECK([[controller.values valueForKey:@"registered"] isEqual:@"registry"] && [[store objectForKey:@"registered"] isEqual:@"user"]);
            [controller save:nil];CHECK([[store objectForKey:@"registered"] isEqual:@"registry"]);

            PreferenceEditor *editor=[PreferenceEditor new];editor.controller=controller;
            [controller objectDidBeginEditing:editor];CHECK(controller.editing);
            [controller.values setValue:@19 forKey:@"buffered"];
            [controller save:nil];CHECK(controller.hasUnappliedChanges && [store integerForKey:@"buffered"]==17 && editor.commits==1);
            editor.accept=YES;[controller save:nil];
            CHECK(!controller.hasUnappliedChanges && !controller.editing && [store integerForKey:@"buffered"]==19);
            [controller objectDidBeginEditing:editor];[controller revert:nil];CHECK(editor.discards==1 && !controller.editing);
            [editor release];
            [store setObject:@"changed" forKey:@"initial"];
            controller.initialValues=@{@"initial":@"reset",@"SUEnableAutomaticChecks":@NO};
            [controller revertToInitialValues:nil];CHECK(controller.hasUnappliedChanges);
            [controller save:nil];CHECK(![store boolForKey:@"SUEnableAutomaticChecks"] && [[store objectForKey:@"initial"] isEqual:@"reset"]);
            CHECK(NSUserDefaultsController.sharedUserDefaultsController==NSUserDefaultsController.sharedUserDefaultsController);
            [button unbind:NSValueBinding];
            [controller removeObserver:observer forKeyPath:@"values.SUEnableAutomaticChecks" context:&zeroContext];
            [controller removeObserver:observer forKeyPath:@"values.SUEnableAutomaticChecks" context:&valueContext];
            [observer release];
        } @finally { [fm removeItemAtPath:[NSString stringWithUTF8String:directory] error:NULL]; }
    }
    puts("defaults-controller:Sparkle KVO binding persistence staged save revert and editor veto");return 0;
}
