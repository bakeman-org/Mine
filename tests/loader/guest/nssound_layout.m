/* SPDX-License-Identifier: MIT -- object/layout checks, no audio device needed. */
#import <AppKit/AppKit.h>
#include <mine/sound_abi.h>
#include <mine/sound_file_abi.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"nssound-layout:%d %s\n",__LINE__,#x);return 1;}}while(0)
int main(int argc,char **argv){@autoreleasepool{
 CHECK(argc>=3);
 NSData *data=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];CHECK(data);
 if(!strcmp(argv[2],"reject")){
  CHECK(![[[NSSound alloc]initWithData:data]autorelease]);
  printf("nssound-layout:%u rejected malformed container\n",checks);return 0;
 }
 CHECK(argc==7);
 unsigned channels=(unsigned)strtoul(argv[2],NULL,0);
 uint64_t frames=strtoull(argv[3],NULL,0);
 uint32_t positions[MINE_SOUND_MAX_CHANNELS]={};
 char *cursor=argv[4];
 for(unsigned i=0;i<channels;i++){
  CHECK(i<MINE_SOUND_MAX_CHANNELS&&*cursor);
  char *end=NULL;positions[i]=(uint32_t)strtoul(cursor,&end,0);CHECK(end!=cursor);
  if(i+1<channels){CHECK(*end==',');cursor=end+1;}else CHECK(!*end);
 }
 struct mine_sound_pcm pcm={.struct_size=sizeof(pcm)};
 CHECK(sizeof(pcm)==40&&mine_sound_file_decode(data.bytes,data.length,&pcm)==MINE_SOUND_FILE_OK);
 CHECK(pcm.frame_count==frames&&pcm.channels==channels&&pcm.sample_rate==48000);
 struct {struct mine_sound_layout value;uint64_t canary;} layout={.value={.struct_size=sizeof(layout.value)},.canary=0x123456789abcdef0ULL};
 CHECK(sizeof(layout.value)==136&&!mine_sound_file_layout(pcm.owner,&layout.value));
 CHECK(layout.canary==0x123456789abcdef0ULL&&layout.value.channels==channels);
 CHECK(!memcmp(layout.value.positions,positions,channels*sizeof(uint32_t)));
 struct mine_sound_layout wrong=layout.value;wrong.struct_size--;
 CHECK(mine_sound_file_layout(pcm.owner,&wrong)==MINE_SOUND_FILE_INVALID&&wrong.struct_size==135);
 uintptr_t stream=0xdeadbeef;wrong=layout.value;wrong.channels=2;wrong.positions[1]=wrong.positions[0];
 CHECK(mine_sound_open_layout(0,48000,&wrong,&stream)==MINE_SOUND_UNKNOWN_CHANNEL&&stream==0);
 CHECK([[NSData dataWithBytes:pcm.samples length:frames*channels*sizeof(float)] writeToFile:[NSString stringWithUTF8String:argv[5]]atomically:NO]);
 mine_sound_file_release(pcm.owner);
 NSSound *sound=[[[NSSound alloc]initWithData:data]autorelease];CHECK(sound&&fabs(sound.duration-(double)frames/48000)<1e-12);
 NSSound *copy=[[sound copy]autorelease];CHECK(copy&&copy.duration==sound.duration);
 NSError *error=nil;
 NSData *archive=[NSKeyedArchiver archivedDataWithRootObject:sound requiringSecureCoding:YES error:&error];CHECK(archive&&!error);
 NSSound *decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:NSSound.class fromData:archive error:&error];CHECK(decoded&&!error&&decoded.duration==sound.duration);
 NSData *referenceWave=[sound pasteboardPropertyListForType:@"com.microsoft.waveform-audio"];CHECK(referenceWave);
 for(NSSound *item in @[sound,copy,decoded]){
  NSData *wave=[item pasteboardPropertyListForType:@"com.microsoft.waveform-audio"];
  CHECK(wave&&[wave isEqual:referenceWave]);
  NSSound *roundtrip=[[[NSSound alloc]initWithData:wave]autorelease];CHECK(roundtrip&&roundtrip.duration==sound.duration);
  if(item==sound)CHECK([wave writeToFile:[NSString stringWithUTF8String:argv[6]]atomically:NO]);
 }
 printf("nssound-layout:%u layout PCM ABI copy secure archive and WAVE checks\n",checks);return 0;
}}
