/* SPDX-License-Identifier: MIT -- immutable snapshots at the Metal/Native boundary. */
#pragma once
#include <mine_shader_constants.h>
@interface MTLFunctionConstantValues (MineStorage)
- (NSData *)mineConstantData;
@end
