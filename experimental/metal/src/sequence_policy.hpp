// SPDX-License-Identifier: MIT -- shared compound completion/submission policy, no Vulkan dependency.
#pragma once
#include <cstdint>
namespace mine_sequence {
template<class Children,class State>
int state(const Children&children,int phase,State childState){
 if(phase==0||phase==3)return phase;
 bool complete=true;
 for(auto&child:children){int value=childState(child);if(value==3)return 3;if(value!=2)complete=false;}
 return complete?2:1;
}
inline uint64_t remaining(uint64_t budget,uint64_t elapsed){return elapsed<budget?budget-elapsed:0;}
}
