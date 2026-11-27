// SPDX-License-Identifier: MIT -- private Native draw specialization, not a new Guest ABI.
#pragma once
#include <cstdint>
#include <memory>
#include <string>
#include <vector>
namespace mine {
enum class RectDrawResult { Drawn,Unaffected,Unsupported,Failed };
// Only scalar GLSL110/120 rectangle uniforms, LINEAR + CLAMP_TO_EDGE, base level
// zero, no shared contexts or explicit sampler objects in this first slice.
// Original program/textures remain authoritative and are never rewritten.
class RectDrawBridge {
 struct Impl;std::unique_ptr<Impl> p;
public:
 RectDrawBridge();~RectDrawBridge();
 bool linked(uint32_t originalProgram);
 void programDeleted(uint32_t);
 // GPU texture is a borrowed 2D EGLImage sibling. Caller owns its GL lifetime.
 // owner pins its hardware frame independently until all GPU reads finish.
 void alias(uint32_t rectangleTexture,uint32_t gpu2D,int width,int height,bool legacyLuma,bool legacyChroma,std::shared_ptr<void> owner);
 void invalidated(uint32_t rectangleTexture);
 void abandon();
 void sharedContext(bool);
 RectDrawResult drawArrays(uint32_t mode,int first,int count);
 RectDrawResult drawElements(uint32_t mode,int count,uint32_t type,const void *indices);
 const std::string &reason()const;
 bool fallbackUsageKnown()const;
 const std::vector<uint32_t>& fallbackTextures()const;
};
uint64_t rect_pending_reads();uint64_t rect_unsafe_reads();
}
