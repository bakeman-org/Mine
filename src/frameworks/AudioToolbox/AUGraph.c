/* SPDX-License-Identifier: MIT -- AUGraph compatibility. */
#include <AudioToolbox/AudioToolbox.h>
#include <stdint.h>
#include <stdlib.h>

struct MineAUGraph { int open, running; };
const UInt32 AudioComponentsChangeFlags_AllowRoleChanges;

OSStatus NewAUGraph(AUGraph *out) {
    if (!out) return -50;
    AUGraph g = calloc(1, sizeof(*g));
    if (!g) return -108;
    *out = g;
    return 0;
}
OSStatus DisposeAUGraph(AUGraph g) {
    free(g);
    return 0;
}
OSStatus AUGraphOpen(AUGraph g) {
    if (!g) return -50;
    g->open = 1;
    return 0;
}
OSStatus AUGraphClose(AUGraph g) {
    if (!g) return -50;
    g->open = 0;
    return 0;
}
OSStatus AUGraphInitialize(AUGraph g) { return g ? 0 : -50; }
OSStatus AUGraphUninitialize(AUGraph g) { return g ? 0 : -50; }
OSStatus AUGraphStart(AUGraph g) {
    if (!g) return -50;
    g->running = 1;
    return 0;
}
OSStatus AUGraphStop(AUGraph g) {
    if (!g) return -50;
    g->running = 0;
    return 0;
}
OSStatus AUGraphUpdate(AUGraph g, Boolean *updated) {
    if (updated) *updated = 0;
    return g ? 0 : -50;
}
OSStatus AUGraphAddNode(AUGraph g, const AudioComponentDescription *desc, AUNode *node) {
    (void)desc;
    if (!g || !node) return -50;
    *node = 1;
    return 0;
}
OSStatus AUGraphRemoveNode(AUGraph g, AUNode node) {
    (void)node;
    return g ? 0 : -50;
}
OSStatus AUGraphNodeInfo(AUGraph g, AUNode node, AudioComponentDescription *desc, AudioUnit *unit) {
    (void)node;
    (void)desc;
    if (unit) *unit = NULL;
    return g ? 0 : -50;
}
OSStatus AUGraphConnectNodeInput(AUGraph g, AUNode src, UInt32 srcOut, AUNode dst, UInt32 dstIn) {
    (void)src;(void)srcOut;(void)dst;(void)dstIn;
    return g ? 0 : -50;
}
OSStatus AUGraphDisconnectNodeInput(AUGraph g, AUNode node, UInt32 input) {
    (void)node;(void)input;
    return g ? 0 : -50;
}
OSStatus AUGraphSetNodeInputCallback(AUGraph g, AUNode node, UInt32 input, const AURenderCallbackStruct *cb) {
    (void)node;(void)input;(void)cb;
    return g ? 0 : -50;
}

