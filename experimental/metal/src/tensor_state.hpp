// SPDX-License-Identifier: MIT -- shared, CPU-testable terminal failure policy.
#pragma once
#include <atomic>
namespace mine_tensor {
inline int commandState(bool hasTarget,bool quarantined,int state,int failed){return hasTarget&&quarantined?failed:state;}
template<class F>void commitOnce(std::atomic<int>&state,int encoding,int failed,F&&operation){
 if(state.load()!=encoding)throw std::invalid_argument("tensor command cannot be retried");
 try{operation();}catch(...){state.store(failed);throw;}
}
}
