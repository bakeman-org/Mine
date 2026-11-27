// SPDX-License-Identifier: MIT
#pragma once
#include <string>
namespace mine {
// These assets belong to the selected guest runtime, not the host font library.
void set_runtime_font_directory(std::string directory);
// Read-only standard Darwin font resource adaptation. Call only after the
// original read operation failed with ENOENT. Empty means preserve that failure.
// Returns an existing real font file whose selected face is index zero. Neither
// the logical Darwin path nor any font's names, bytes or metadata are created.
std::string readonly_font_resource(const char *path);
}
