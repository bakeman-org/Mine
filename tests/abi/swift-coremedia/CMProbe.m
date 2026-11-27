/* SPDX-License-Identifier: MIT -- independent ABI field/struct exchange oracle. */
#include "CMProbe.h"
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>
_Static_assert(sizeof(CMTime)==24 && _Alignof(CMTime)==8,"CMTime LP64");
_Static_assert(sizeof(CMTimeRange)==48 && _Alignof(CMTimeRange)==8,"CMTimeRange LP64");
_Static_assert(offsetof(CMTime,flags)==12 && offsetof(CMTime,epoch)==16,"CMTime offsets");
void CMProbeFail(void){fflush(NULL);abort();}
int CMProbeLayout(void){return sizeof(CMTimeFlags)==4 && offsetof(CMTimeRange,duration)==24;}
CMTime CMProbeEcho(CMTime t){return (CMTime){t.value+1,t.timescale+2,t.flags,t.epoch+3};}
CMTimeRange CMProbeRange(CMTimeRange r){return (CMTimeRange){r.duration,r.start};}
