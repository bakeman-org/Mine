/* SPDX-License-Identifier: MIT */
#pragma once
#include <AudioUnit/AudioUnit.h>

/* AudioToolbox installs the observer once. A null property marks disposal. */
typedef void (*MineAudioUnitObserver)(AudioUnit, const AudioUnitProperty *);
void mine_audio_unit_set_observer(MineAudioUnitObserver observer);
