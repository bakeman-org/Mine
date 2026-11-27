// SPDX-License-Identifier: MIT
#include "msl_tokens.hpp"
#include <mine_msl.h>
#include <clang/Basic/SourceManager.h>
#include <clang/Frontend/CompilerInstance.h>
#include <clang/Frontend/FrontendAction.h>
#include <clang/Lex/Preprocessor.h>
#include <llvm/Support/MemoryBuffer.h>
#include <llvm/Support/VirtualFileSystem.h>

namespace mine::msl {
namespace {
class Diagnostics final : public clang::DiagnosticConsumer {
  public:
    std::string message;
    void HandleDiagnostic(clang::DiagnosticsEngine::Level level, const clang::Diagnostic &report) override {
        DiagnosticConsumer::HandleDiagnostic(level, report);
        if (level < clang::DiagnosticsEngine::Error || !message.empty()) return;
        if (report.hasSourceManager()) {
            auto at = report.getSourceManager().getPresumedLoc(report.getLocation());
            if (at.isValid())
                message = "line " + std::to_string(at.getLine()) + ":" + std::to_string(at.getColumn()) + ": ";
        }
        llvm::SmallString<192> body;
        report.FormatDiagnostic(body);
        message.append(body.data(), body.size());
    }
};

class CollectTokens final : public clang::PreprocessorFrontendAction {
  public:
    std::vector<Token> tokens;
    std::string error;
  private:
    void ExecuteAction() override {
        auto &compiler = getCompilerInstance();
        auto &preprocessor = compiler.getPreprocessor();
        auto &sources = compiler.getSourceManager();
        preprocessor.EnterMainSourceFile();
        size_t spellingBytes = 0;
        for (;;) {
            clang::Token token;
            preprocessor.Lex(token);
            const auto position = sources.getPresumedLoc(token.getLocation());
            const size_t line = position.isValid() ? position.getLine() : 1;
            const size_t column = position.isValid() ? position.getColumn() : 1;
            if (token.is(clang::tok::eof)) {
                tokens.push_back({"<end>", line, column});
                return;
            }
            if (token.isAnnotation()) {
                error = "unsupported Metal pragma on line " + std::to_string(line);
                return;
            }
            auto spelling = preprocessor.getSpelling(token);
            spellingBytes += spelling.size();
            if (tokens.size() >= 65536 || spellingBytes > 4 * 1024 * 1024) {
                error = "preprocessed shader exceeds token limit on line " + std::to_string(line);
                return;
            }
            tokens.push_back({std::move(spelling), line, column});
        }
    }
};
}

std::vector<Token> preprocess(const char *source, size_t length, uint32_t languageVersion) {
    // Metal's standard types/functions are implemented by Mine's typed parser.
    // The input and the two corresponding headers live entirely in memory.
    auto files = llvm::makeIntrusiveRefCnt<llvm::vfs::InMemoryFileSystem>();
    files->addFile("/metal/metal_stdlib", 0, llvm::MemoryBuffer::getMemBuffer(""));
    files->addFile("/metal/simd/simd.h", 0, llvm::MemoryBuffer::getMemBuffer(""));
    files->addFile("/shader.metal", 0, llvm::MemoryBuffer::getMemBufferCopy({source, length}));
    auto invocation = std::make_shared<clang::CompilerInvocation>();
    Diagnostics diagnostics;
    clang::CompilerInstance compiler(invocation);
    compiler.setVirtualFileSystem(files);
    compiler.createDiagnostics(&diagnostics, false);
    const char *version = languageVersion == MINE_MSL_LANGUAGE_2_0 ? "-D__METAL_VERSION__=200" : "-D__METAL_VERSION__=120";
    const char *arguments[] = {"-triple", "arm64-apple-macos", "-x", "c++", "-std=c++14", "-E",
                               "-undef", "-nostdsysteminc", "-nobuiltininc", "-I", "/metal",
                               "-D__METAL_MACOS__=1", version, "-Werror=unknown-pragmas", "/shader.metal"};
    if (!clang::CompilerInvocation::CreateFromArgs(*invocation, arguments, compiler.getDiagnostics()))
        throw Error(MINE_MSL_INTERNAL, diagnostics.message);
    CollectTokens action;
    const bool succeeded = compiler.ExecuteAction(action);
    if (!diagnostics.message.empty()) throw Error(MINE_MSL_INVALID, diagnostics.message);
    if (!action.error.empty()) throw Error(MINE_MSL_INVALID, action.error);
    if (!succeeded) throw Error(MINE_MSL_INTERNAL, "could not preprocess Metal source");
    return std::move(action.tokens);
}
}
