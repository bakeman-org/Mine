// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <string>
#include <string_view>
namespace mine {
struct FileReferenceToken { uint64_t volume=0,link=0; };
enum class FileReferenceType:uint32_t { Other=0,Regular=1,Directory=2,SymbolicLink=3 };
// Matching contexts use one RPC: broker watches the parent before opening.
// Older services or nondelegable contexts use a caller-authorized borrowed fd.
// Both outputs change only on success.
int create_file_reference(std::string_view knownHostPath,FileReferenceToken *,FileReferenceType *);
// knownHostPath is the canonical parent + original leaf opened by the caller.
// The service borrows fd through SCM_RIGHTS; it never closes the caller's fd.
int register_file_reference(int fd,std::string_view knownHostPath,FileReferenceToken *);
int resolve_file_reference(FileReferenceToken,std::string &hostPath);
// Call before Mine initiates unmount/eject. Retires IDs for this real fsid and
// releases their O_PATH anchors; external host unmount is not intercepted.
int release_file_references_for_volume(uint64_t volume);
}
