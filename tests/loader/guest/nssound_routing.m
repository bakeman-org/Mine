/* SPDX-License-Identifier: MIT -- observed PCM routing on real audio streams. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks,finished;
#define C(v) do{checks++;if(!(v)){fprintf(stderr,"sound-routing:%d:%s\n",__LINE__,#v);return 1;}}while(0)
@interface RouteSoundEnd:NSObject<NSSoundDelegate>@end
@implementation RouteSoundEnd
- (void)sound:(NSSound *)sound didFinishPlaying:(BOOL)success {
    if(success&&NSThread.isMainThread&&!sound.isPlaying)finished++;
}
@end
int main(int argc,char **argv){@autoreleasepool{
    C(argc==3);int mode=atoi(argv[2]);C(mode>=0&&mode<=3);
    NSSound *sound=[[NSSound alloc]initWithContentsOfFile:[NSString stringWithUTF8String:argv[1]] byReference:NO];
    C(sound&&sound.duration==.6&&sound.channelMapping==nil);
    NSArray *expected=mode==0?@[@1,@0]:mode==1?@[@-1,@0]:mode==2?@[@1,@-1]:@[@-1,@1,@0,@1,@0,@-1];
    NSMutableArray *mapping=[NSMutableArray arrayWithArray:expected];
    sound.channelMapping=mapping;[mapping replaceObjectAtIndex:0 withObject:@0];
    C([sound.channelMapping isEqual:expected]);
    NSSound *copy=[sound copy];C(copy&&[copy.channelMapping isEqual:sound.channelMapping]);copy.channelMapping=nil;C(copy.channelMapping==nil&&sound.channelMapping!=nil);[copy release];
    BOOL raised=NO;@try{sound.channelMapping=@[@2];}@catch(NSException *e){raised=[e.name isEqual:NSInvalidArgumentException];}C(raised&&sound.channelMapping.count==expected.count);
    RouteSoundEnd *observer=[RouteSoundEnd new];sound.delegate=observer;
    if(mode==2){
        sound.channelMapping=nil;sound.volume=0;C([sound play]);C([sound pause]&&!sound.isPlaying);
        sound.channelMapping=@[@1,@-1];C(!sound.isPlaying);sound.currentTime=0;sound.volume=1;C(sound.currentTime==0&&!sound.isPlaying);
    }
    printf("{\"phase\":\"ready\",\"mode\":%d,\"checks\":%u}\n",mode,checks);fflush(stdout);C(getchar()=='s');
    C(mode==2?[sound resume]:[sound play]);
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:4];
    while(!finished&&until.timeIntervalSinceNow>0)[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    C(finished==1&&!sound.isPlaying&&sound.currentTime==sound.duration);
    sound.delegate=nil;[observer release];[sound release];
    printf("{\"phase\":\"done\",\"checks\":%u,\"main_finish\":%u}\n",checks,finished);return 0;
}}
