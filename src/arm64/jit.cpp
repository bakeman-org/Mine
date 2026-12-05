// SPDX-License-Identifier: MIT
#include "cpu.hpp"
#include <algorithm>
#include <bit>
#include <cerrno>
#include <cstring>
#include <cstdlib>
#include <initializer_list>
#include <sys/mman.h>
#include <unistd.h>
#include <utility>

namespace mine::arm64 {
namespace {
int64_t signExtend(uint32_t bits, unsigned width);
std::atomic<uint64_t> instructionGeneration{0};

// SysV x86_64 entry receives State* in rdi and the validated data ranges in r9.
// The public entry receives the ranges in rsi, copied to r9 before lowering.
struct FusedExclusive {
    // A single LDXR/STXR pair on one base and width, separated only by
    // always-lowering ALU/select operations, compiles to one native
    // LOCK CMPXCHG retry instead of recording a guest reservation.
    bool active = false;
    unsigned base = 31, size = 0;
};
struct ConditionalEdges {
    unsigned condition;
    uint64_t taken, fallthrough;
};
class Emitter {
  public:
    explicit Emitter(NativeCodeCache &codeCache) : cache(&codeCache) {}

    std::vector<uint8_t> code;
    // A terminal conditional compare can lower into two paths, each with a
    // taken and fallthrough edge. Keep these records in the emitter itself.
    std::array<NativeCodeCache::Relocation, 4> relocations{};
    size_t relocationCount = 0;
    std::span<const NativeCodeCache::Relocation> patchSites() const {
        return std::span(relocations).first(relocationCount);
    }
    bool mayStore = false;
    bool requiresExclusive = false;
    FusedExclusive fusedExclusive;
    std::array<unsigned, 32> integerReferences{};
    std::array<bool, 32> integerWritten{};
    const EdgeTable *edges = nullptr;
    NativeCodeCache *cache;
    static constexpr unsigned loopQuota = 128;

    void selectLoopRegisters(const std::array<unsigned, 32> &references,
                             const std::array<bool, 32> &written, bool loopBlock) {
        residentWritten_ = written;
        std::array<unsigned, 32> order;
        for (unsigned i = 0; i < order.size(); ++i) order[i] = i;
        std::stable_sort(order.begin(), order.end(), [&](unsigned a, unsigned b) {
            return references[a] > references[b];
        });
        if (!loopBlock) {
            // For non-loop basic blocks, promote the hottest guest register
            // into caller-saved r11 (zero push/pop cost) when touched >= 2 times,
            // and a second hot register into r12 when touched >= 4 times.
            if (references[order[0]] >= 2)
                residentRegisters_[order[0]] = 11;
            if (references[order[1]] >= 4)
                residentRegisters_[order[1]] = 12;
            return;
        }
        // r9 holds the checked ranges, r10 the dispatch budget, and the other
        // caller-saved registers are lowering temporaries. Keep a fixed guest
        // register assignment for the whole loop, including memory fallbacks.
        constexpr unsigned hosts[] = {11, 12, 13, 14, 15};
        for (unsigned i = 0; i < std::size(hosts) && references[order[i]]; ++i)
            residentRegisters_[order[i]] = hosts[i];
    }
    void beginRegisters() {
        for (unsigned guest = 0; guest < residentRegisters_.size(); ++guest) {
            const auto host = residentRegisters_[guest];
            if (!host) continue;
            if (host >= 12) {
                bytes({0x41, uint8_t(0x50 + (host & 7))}); // push callee-saved host register
                savedRegisters_.push_back(host);
            }
            memory(0x8b, host, offset(guest), true);
        }
    }

    void bytes(std::initializer_list<uint8_t> values) {
        code.insert(code.end(), values);
    }
    void constant(uint64_t value, unsigned size) {
        for (unsigned i = 0; i < size; ++i)
            code.push_back(uint8_t(value >> (8 * i)));
    }
    void move(uint64_t value, unsigned target, bool wide = true) {
        if (wide || target >= 8)
            bytes({uint8_t(0x40 | (wide ? 8 : 0) | (target >= 8 ? 1 : 0))});
        bytes({uint8_t(0xb8 + (target & 7))});
        constant(value, wide ? 8 : 4);
    }
    void load(unsigned target, unsigned index, bool wide, bool stack = false) {
        if (index == 31 && !stack) {
            bytes({0x31, uint8_t(0xc0 | (target << 3) | target)});
            return;
        }
        ++integerReferences[index];
        if (const auto host = residentRegisters_[index]) {
            registerMove(target, host, wide);
            return;
        }
        memory(0x8b, target, offset(index), wide);
    }
    void store(unsigned source, unsigned index, bool stack = false) {
        if (index == 31 && !stack) return;
        ++integerReferences[index];
        integerWritten[index] = true;
        if (const auto host = residentRegisters_[index])
            registerMove(host, source, true);
        else memory(0x89, source, offset(index), true);
    }
    void memory(uint8_t op, unsigned reg, size_t displacement, bool wide) {
        if (wide || reg >= 8) bytes({uint8_t(0x40 | (wide ? 8 : 0) | (reg >= 8 ? 4 : 0))});
        const bool shortOffset = displacement < 128;
        bytes({op, uint8_t((shortOffset ? 0x47 : 0x87) | ((reg & 7) << 3))});
        constant(displacement, shortOffset ? 1 : 4);
    }
    void binary(uint8_t operation, bool wide, unsigned target = 0, unsigned source = 1) {
        const auto rex = uint8_t(0x40 | (wide ? 8 : 0) | (source >= 8 ? 4 : 0) | (target >= 8 ? 1 : 0));
        if (rex != 0x40) bytes({rex});
        bytes({operation, uint8_t(0xc0 | ((source & 7) << 3) | (target & 7))});
    }
    unsigned inPlaceRegister(unsigned destination, unsigned source, bool stack = false) const {
        if (destination != source || (destination == 31 && !stack)) return 0;
        return residentRegisters_[destination];
    }
    void registerImmediate(unsigned operation, uint32_t value, bool wide, unsigned target) {
        const auto rex = uint8_t(0x40 | (wide ? 8 : 0) | (target >= 8 ? 1 : 0));
        if (rex != 0x40) bytes({rex});
        const bool small = value <= 127;
        bytes({uint8_t(small ? 0x83 : 0x81), uint8_t(0xc0 | (operation << 3) | (target & 7))});
        constant(value, small ? 1 : 4);
    }
    void residentBinary(uint8_t operation, bool wide, unsigned target, unsigned right,
                        unsigned shiftType = 4, unsigned amount = 0, bool invert = false) {
        // Reuse the source's resident register directly when no transformation
        // is needed. Otherwise use the ordinary scratch register, including
        // when the shifted right operand aliases the destination.
        if (!amount && !invert && right != 31 && residentRegisters_[right]) {
            binary(operation, wide, target, residentRegisters_[right]);
        } else {
            load(1, right, wide);
            shift(shiftType, amount, wide);
            if (invert) {
                if (wide) bytes({0x48});
                bytes({0xf7, 0xd1});
            }
            binary(operation, wide, target, 1);
        }
    }
    void residentLogicalImmediate(unsigned operation, uint64_t value, bool wide, unsigned target) {
        const auto signExtended = uint64_t(int64_t(std::bit_cast<int32_t>(uint32_t(value))));
        if (!wide || signExtended == value) {
            constexpr unsigned groups[] = {4, 1, 6, 4};
            registerImmediate(groups[operation], uint32_t(value), wide, target);
        } else {
            constexpr uint8_t instructions[] = {0x21, 0x09, 0x31, 0x21};
            move(value, 1);
            binary(instructions[operation], wide, target, 1);
        }
    }
    void shift(unsigned x86Shift, unsigned amount, bool wide, unsigned target = 1) {
        if (!amount) return;
        if (wide) bytes({0x48});
        bytes({0xc1, uint8_t(0xc0 | (x86Shift << 3) | target), uint8_t(amount)});
    }
    void logicalImmediate(unsigned op, uint64_t value, bool wide) {
        // The accumulator has short encodings for a sign-extended imm32.
        const auto signExtended = uint64_t(int64_t(std::bit_cast<int32_t>(uint32_t(value))));
        if (!wide || signExtended == value) {
            constexpr uint8_t instructions[] = {0x25, 0x0d, 0x35, 0x25};
            if (wide) bytes({0x48});
            bytes({instructions[op]});
            constant(value, 4);
        } else {
            constexpr uint8_t instructions[] = {0x21, 0x09, 0x31, 0x21};
            move(value, 1);
            binary(instructions[op], true);
        }
    }
    void addImmediate(unsigned value, bool wide, bool subtract, bool compare) {
        if (wide) bytes({0x48});
        if (value <= 127) {
            const uint8_t operand = compare ? 0xf8 : subtract ? 0xe8 : 0xc0;
            bytes({0x83, operand, uint8_t(value)});
        } else {
            bytes({uint8_t(compare ? 0x3d : subtract ? 0x2d : 0x05)});
            constant(value, 4);
        }
    }
    void addCarry(uint32_t word, std::optional<bool> previousSubtract) {
        const bool wide = word >> 31, subtract = word >> 30 & 1;
        const unsigned destination = word & 31, left = word >> 5 & 31, right = word >> 16 & 31;
        const auto host = inPlaceRegister(destination, left);
        if (!host) {
            // XOR zeroing would destroy a carry already held in EFLAGS.
            if (previousSubtract && left == 31) move(0, 0, false);
            else load(0, left, wide);
        }
        if (right != 31) load(1, right, wide);
        if (!previousSubtract) {
            bytes({0x0f, 0xba, 0xa7}); // bt [rdi+nzcv],29
            constant(offsetof(State, nzcv), 4);
            bytes({29});
        }
        // x86 subtraction carries the borrow. ARM subtraction carries its
        // inverse. Switch the polarity when crossing between the two forms.
        if (subtract != previousSubtract.value_or(false)) bytes({0xf5}); // cmc
        if (right == 31) registerImmediate(subtract ? 3 : 2, 0, wide, host);
        else binary(subtract ? 0x19 : 0x11, wide, host); // sbb / adc
        if (!host) store(0, destination);
    }
    void flags(bool logical, bool subtract) {
        // Save NZCV before any host instruction overwrites EFLAGS.
        // Pack N(bit31), Z(bit30), C(bit29), V(bit28) branchlessly:
        // Build N:Z and C:V independently, then combine the two pairs.
        if (!logical) {
            bytes({0x0f, 0x90, 0xc2});                         // seto dl (V)
            bytes({0x0f, uint8_t(subtract ? 0x93 : 0x92), 0xc1}); // setnc/c cl (C)
        }
        bytes({0x40, 0x0f, 0x98, 0xc6});                   // sets sil (N)
        bytes({0x41, 0x0f, 0x94, 0xc0});                   // setz r8b (Z)
        bytes({0x40, 0x0f, 0xb6, 0xf6});                   // movzx esi, sil
        bytes({0x45, 0x0f, 0xb6, 0xc0});                   // movzx r8d, r8b
        bytes({0x41, 0x8d, 0x34, 0x70});                   // lea esi,[r8+rsi*2]
        if (!logical) {
            bytes({0x0f, 0xb6, 0xc9, 0x0f, 0xb6, 0xd2});   // movzx ecx,cl; movzx edx,dl
            bytes({0x8d, 0x0c, 0x4a});                     // lea ecx,[rdx+rcx*2]
            bytes({0x8d, 0x34, 0xb1});                     // lea esi,[rcx+rsi*4]
        }
        bytes({0xc1, 0xe6, uint8_t(logical ? 30 : 28)});
        memory(0x89, 6, offsetof(State, nzcv), false);
    }
    void finish(uint64_t pc) {
        if (edges && cache->canPatch() && relocationCount < relocations.size() &&
            (!loopStart || pc != loopPC)) {
            finishRegisters();
            chainEdge(pc, true);
            // A warm static edge needs no architectural PC store. Guard
            // failures and dispatcher exits still publish their exact PC.
            move(pc, 0);
            memory(0x89, 0, offsetof(State, pc), true);
            bytes({0xb0, 1, 0xc3});
            return;
        }
        move(pc, 0);
        finishFromRax(pc);
    }
    void beginLoop(uint64_t guestPC) {
        // Bound each native entry to keep the normal dispatch cadence for a
        // long-running loop. No guest register or condition flag owns r10.
        bytes({0x41, 0xba}); // mov r10d,imm32
        constant(loopQuota, 4);
        loopPC = guestPC;
        loopStart = code.size();
    }
    void branch(uint64_t pc) {
        if (loopStart && pc == loopPC) {
            bytes({0x41, 0xff, 0xca, 0x0f, 0x85}); // dec r10d; jnz
            auto displacement = int64_t(loopStart) - int64_t(code.size() + 4);
            constant(uint32_t(displacement), 4);
        }
        finish(pc);
    }
    // Both forms keep the host stack and pass checked ranges in rsi.
    // Computed exits still need the bounded edge cache and a full PC match.
    void chainEdge(std::optional<uint64_t> knownPC, bool direct = false) {
        if (!edges) return;
        const auto *link = knownPC && !direct ? cache->link(*knownPC) : nullptr;
        if (knownPC && !direct && !link) return;
        static_assert(sizeof(NativeCodeCache::Link) == sizeof(void *) &&
                      NativeCodeCache::Link::is_always_lock_free);
        constexpr size_t entryOffset = offsetof(EdgeTable, entries);
        constexpr size_t codeOffset = entryOffset + offsetof(EdgeEntry, code);
        static_assert(entryOffset < 128 && codeOffset < 128 && sizeof(EdgeEntry) == 16);
        auto shortJump = [&](uint8_t condition) {
            bytes({condition, 0}); // rel8, patched below
            return code.size() - 1;
        };
        bytes({0x4c, 0x89, 0xce});    // mov rsi, r9
        bytes({0x49, 0xbb});          // movabs r11, table
        constant(reinterpret_cast<uintptr_t>(edges), 8);
        bytes({0x41, 0x83, 0x3b, 0x00}); // cmp dword [r11], 0
        const size_t blocked = shortJump(0x75); // jne
        size_t mismatch = 0;
        if (!knownPC) {
            // Only the low slot bits survive. Use narrower host operations
            // without truncating the full guest PC tested at the destination.
            static_assert((EdgeTable::count - 1) <= (UINT32_MAX >> 13));
            bytes({0x89, 0xc2});       // mov edx, eax
            bytes({0x89, 0xc1});       // mov ecx, eax
            bytes({0xc1, 0xea, 0x02}); // shr edx, 2
            bytes({0xc1, 0xe9, 0x0d}); // shr ecx, 13
            bytes({0x31, 0xca});       // xor edx, ecx
            bytes({0x81, 0xe2}); constant(EdgeTable::count - 1, 4); // and edx, count-1
            bytes({0xc1, 0xe2, 0x04}); // shl edx, 4
            bytes({0x49, 0x39, 0x44, 0x13, uint8_t(entryOffset)}); // cmp [r11+rdx+disp8],rax
            mismatch = shortJump(0x75); // jne
        }
        if (loopStart) {
            // Charge local back-edges as well as this exit. A chain through
            // several short loops must still yield for signals and other threads.
            bytes({0x41, 0x8d, 0x8a}); // lea ecx,[r10-loopQuota-1]
            constant(uint32_t(-loopQuota - 1), 4);
            bytes({0x01, 0x8f}); // add [rdi+chainBudget],ecx
            constant(offsetof(State, chainBudget), 4);
        } else {
            bytes({0x83, 0xaf}); // sub dword [rdi+chainBudget], 1
            constant(offsetof(State, chainBudget), 4);
            bytes({0x01});
        }
        const size_t spent = shortJump(0x7e); // jle fallback
        if (direct) {
            bytes({0xe9}); // jmp rel32; zero reaches the dispatcher exit below
            relocations[relocationCount++] = {*knownPC, code.size()};
            constant(0, 4);
        } else if (link) {
            move(reinterpret_cast<uintptr_t>(link), 11);
            bytes({0x41, 0xff, 0x23}); // jmp [r11]
        } else bytes({0x41, 0xff, 0x64, 0x13, uint8_t(codeOffset)}); // jmp [r11+rdx+disp8]
        const size_t fallback = code.size();
        code[blocked] = uint8_t(fallback - blocked - 1);
        if (mismatch) code[mismatch] = uint8_t(fallback - mismatch - 1);
        code[spent] = uint8_t(fallback - spent - 1);
    }
    void finishFromRax(std::optional<uint64_t> knownPC = {}) {
        memory(0x89, 0, offsetof(State, pc), true);
        finishRegisters();
        // Always return to the dispatcher on an exhausted local back-edge.
        if (!loopStart || knownPC != loopPC) chainEdge(knownPC);
        bytes({0xb0, 1, 0xc3}); // mov al,1; ret
    }
    void rememberHostCallBranch(uint64_t pc, bool link) {
        // Guest code lives in the lower half. Preserve the old LR only
        // when a synthetic-target branch replaces it before dispatch.
        bytes({0x48, 0x85, 0xc0, 0x79, 0}); // test rax,rax; jns ordinary
        const auto ordinary = code.size() - 1;
        move(pc | uint64_t(link), 1);
        memory(0x89, 1, offsetof(State, hostCallSite), true);
        if (link) {
            const auto references = integerReferences[30];
            load(1, 30, true);
            integerReferences[30] = references; // Do not promote a register for the cold arm.
            memory(0x89, 1, offsetof(State, hostCallIncomingLR), true);
        }
        code[ordinary] = uint8_t(code.size() - ordinary - 1);
    }
    void choose(uint8_t condition, uint64_t taken, uint64_t fallthrough) {
        const auto takenBranch = forwardJump(condition + 0x10);
        branch(fallthrough);
        patchJump(takenBranch, code.size());
        branch(taken);
    }
    uint8_t conditionJump(unsigned condition) {
        if (condition < 8) {
            constexpr uint8_t positions[] = {30, 29, 31, 28};
            bytes({0x0f, 0xba, 0xa7}); // bt dword ptr [rdi+disp32], imm8
            constant(offsetof(State, nzcv), 4);
            bytes({positions[condition >> 1]});
            return condition & 1 ? 0x73 : 0x72;
        }
        memory(0x8b, 0, offsetof(State, nzcv), false);
        if (condition < 10) {
            // HI = C && !Z
            logicalImmediate(0, 0x60000000, false);
            bytes({0x3d}); // cmp eax,0x20000000
            constant(0x20000000, 4);
            return condition & 1 ? 0x75 : 0x74;
        }
        bytes({0x89, 0xc1}); // mov ecx,eax
        shift(4, 3, false);
        binary(0x31, false);
        // GE = N == V; GT also requires !Z. The shift clears bit 30.
        bytes({0xa9}); // test eax,imm32
        constant(condition < 12 ? 0x80000000u : 0xc0000000u, 4);
        return condition & 1 ? 0x75 : 0x74;
    }
    void conditional(unsigned condition, uint64_t taken, uint64_t fallthrough) {
        if (condition >= 14) branch(taken);
        else choose(conditionJump(condition), taken, fallthrough);
    }
    // Map ARM64 B.cc condition (0..13) directly to an x86 short-jump opcode
    // (0x70..0x7f) immediately after an x86 ALU op (ADD/SUB/CMP/AND/TEST)
    // whose EFLAGS are still live. For subtraction, ARM C = !x86_CF.
    // Returns 0 if the condition needs more than one x86 flag check.
    static uint8_t fusedConditionJump(unsigned condition, bool logical, bool subtract) {
        if (logical) {
            // ARM logical flag-setters clear C=0, V=0 and set N=SF, Z=ZF.
            switch (condition) {
            case 0: return 0x74; // EQ: Z==1 -> JE
            case 1: return 0x75; // NE: Z==0 -> JNE
            case 2: return 0x72; // CS: logical CF is clear
            case 3: return 0x73; // CC
            case 4: return 0x78; // MI: N==1 -> JS
            case 5: return 0x79; // PL: N==0 -> JNS
            case 6: return 0x70; // VS: logical OF is clear
            case 7: return 0x71; // VC
            case 8: return 0x72; // HI: never true when C=0
            case 9: return 0x73; // LS: always true when C=0
            case 10: return 0x79; // GE (N==V, V=0 -> N==0) -> JNS
            case 11: return 0x78; // LT (N!=V, V=0 -> N==1) -> JS
            case 12: return 0x7f; // GT
            case 13: return 0x7e; // LE
            default: return 0;
            }
        }
        switch (condition) {
        case 0: return 0x74; // EQ -> JE
        case 1: return 0x75; // NE -> JNE
        case 2: return subtract ? 0x73 : 0x72; // CS/HS -> JAE (sub) / JB (add)
        case 3: return subtract ? 0x72 : 0x73; // CC/LO -> JB (sub) / JAE (add)
        case 4: return 0x78; // MI -> JS
        case 5: return 0x79; // PL -> JNS
        case 6: return 0x70; // VS -> JO
        case 7: return 0x71; // VC -> JNO
        case 8: return subtract ? 0x77 : 0; // HI: C && !Z -> JA (for sub)
        case 9: return subtract ? 0x76 : 0; // LS: !C || Z -> JBE (for sub)
        case 10: return 0x7d; // GE -> JGE
        case 11: return 0x7c; // LT -> JL
        case 12: return 0x7f; // GT -> JG
        case 13: return 0x7e; // LE -> JLE
        default: return 0;
        }
    }
    // Emit a fused conditional branch while x86 EFLAGS from the immediately
    // preceding flag-setting instruction are still live.
    // When loopBackEdgeDeadFlags is true and one target is loopPC, the hot
    // back-edge skips packing/storing State::nzcv entirely; only the exit edge
    // (where EFLAGS are still intact!) materializes State::nzcv.
    void fusedConditional(unsigned condition, bool logical, bool subtract,
                          uint64_t taken, uint64_t fallthrough, bool loopEntryDeadFlags) {
        const uint8_t jcc = fusedConditionJump(condition, logical, subtract);
        if (!jcc) {
            flags(logical, subtract);
            conditional(condition, taken, fallthrough);
            return;
        }
        if (loopStart && loopEntryDeadFlags && (taken == loopPC || fallthrough == loopPC)) {
            const bool takenIsLoop = (taken == loopPC);
            const uint8_t exitJump = takenIsLoop ? uint8_t(jcc ^ 1) : jcc;
            const auto toExit = forwardJump(uint8_t(exitJump + 0x10));
            // Preserve EFLAGS across the quota check. On a dispatcher yield
            // the current guest NZCV must be visible to a signal handler.
            bytes({0x45, 0x8d, 0x52, 0xff}); // lea r10d,[r10-1]
            bytes({0x44, 0x89, 0xd1, 0x67, 0xe3, 0x05}); // mov ecx,r10d; jecxz +5
            bytes({0xe9}); // jmp loopStart
            auto displacement = int64_t(loopStart) - int64_t(code.size() + 4);
            constant(uint32_t(displacement), 4);
            flags(logical, subtract);
            finish(loopPC);
            // Exit path: EFLAGS are still live from the compare!
            patchJump(toExit, code.size());
            flags(logical, subtract);
            finish(takenIsLoop ? fallthrough : taken);
            return;
        }
        // Non-loop fused branch: capture the branch decision directly from
        // hardware EFLAGS with setcc al (flags() preserves al), pack State::nzcv, then
        // test al, al to branch without reading State::nzcv back from memory.
        bytes({0x0f, uint8_t(0x90 | (jcc & 15)), 0xc0}); // setcc al
        flags(logical, subtract);
        bytes({0x84, 0xc0}); // test al, al
        choose(0x75, taken, fallthrough);
    }
    void fusedConditionalSelect(uint32_t word, bool logical, bool subtract, bool flagsDeadAfter) {
        const unsigned condition = word >> 12 & 15, left = word >> 5 & 31, right = word >> 16 & 31;
        const bool wide = word >> 31;
        const bool invert = (word & (1u << 30)) != 0, increment = (word & (1u << 10)) != 0;
        const uint8_t jcc = fusedConditionJump(condition, logical, subtract);
        if (!jcc || (invert && increment)) { // CSNEG (neg) clobbers EFLAGS -> fallback
            flags(logical, subtract);
            conditionalSelect(word);
            return;
        }
        // All instructions emitted below (MOV, NOT, LEA, CMOVcc) preserve x86 EFLAGS!
        if (right == 31) move(0, 2, wide);
        else load(2, right, wide);
        if (invert) {
            if (wide) bytes({0x48});
            bytes({0xf7, 0xd2}); // not rdx / edx (preserves EFLAGS)
        } else if (increment) {
            if (wide) bytes({0x48});
            bytes({0x8d, 0x52, 0x01}); // lea rdx/edx, [rdx+1] (preserves EFLAGS)
        }
        if (left == 31) move(0, 0, wide);
        else load(0, left, wide);
        if (wide) bytes({0x48});
        bytes({0x0f, uint8_t(0x40 | ((jcc & 15) ^ 1)), 0xc2}); // cmov!cc rax, rdx
        store(0, word & 31);
        if (!flagsDeadAfter) flags(logical, subtract);
    }
    void conditionalSelect(uint32_t word) {
        const unsigned condition = word >> 12 & 15, left = word >> 5 & 31, right = word >> 16 & 31;
        const bool wide = word >> 31;
        if (condition < 14) {
            // Keep the false operand in rdx while testing guest NZCV in rax/rcx.
            load(2, right, wide);
            const bool invert = word & (1u << 30), increment = word & (1u << 10);
            if (invert || increment) {
                if (wide) bytes({0x48});
                if (invert) bytes({0xf7, uint8_t(increment ? 0xda : 0xd2)}); // neg / not rdx
                else bytes({0xff, 0xc2}); // inc rdx
            }
            const auto jump = conditionJump(condition);
            // MOV preserves host flags even when the guest chooses WZR/XZR.
            if (left == 31) move(0, 0, wide);
            else load(0, left, wide);
            if (wide) bytes({0x48});
            bytes({0x0f, uint8_t(0x40 | ((jump & 15) ^ 1)), 0xc2}); // cmov!cc rax,rdx
        } else load(0, left, wide);
        store(0, word & 31);
    }
    void conditionalCompare(uint32_t word, uint8_t liveJump = 0, const ConditionalEdges *next = nullptr,
                            bool loopEntryDeadFlags = false) {
        const bool wide = word >> 31, subtract = word & (1u << 30);
        const unsigned condition = word >> 12 & 15, right = word >> 16 & 31;
        size_t useImmediateFlags = 0;
        if (condition < 14) {
            const auto jump = liveJump ? liveJump : conditionJump(condition);
            useImmediateFlags = forwardJump(uint8_t((jump ^ 1) + 0x10));
        }
        load(0, word >> 5 & 31, wide);
        if (word & (1u << 11))
            addImmediate(right, wide, subtract, subtract);
        else {
            load(1, right, wide);
            binary(subtract ? 0x39 : 0x01, wide); // cmp / add
        }
        if (next)
            fusedConditional(next->condition, false, subtract, next->taken, next->fallthrough,
                             loopEntryDeadFlags);
        else
            flags(false, subtract);
        if (condition < 14) {
            // A fused branch already terminated the arithmetic path. For an
            // ordinary compare, skip the immediate-outcome block and rejoin.
            size_t done = 0;
            if (!next) {
                bytes({0xe9});
                done = relativeOffset();
            }
            patchJump(useImmediateFlags, code.size());
            const uint32_t immediateFlags = (word & 15) << 28;
            memory(0xc7, 0, offsetof(State, nzcv), false); // mov dword [rdi+nzcv], imm32
            constant(immediateFlags, 4);
            if (next)
                branch(conditionHolds(immediateFlags, next->condition) ? next->taken : next->fallthrough);
            else
                patchJump(done, code.size());
        }
    }
    void multiply(uint32_t word) {
        const bool wide = word >> 31;
        const unsigned mode = word >> 21 & 7, accum = word >> 10 & 31;
        load(0, word >> 5 & 31, wide && mode != 1 && mode != 5);
        load(1, word >> 16 & 31, wide && mode != 1 && mode != 5);
        if (mode == 2 || mode == 6) { // SMULH / UMULH leave the upper half in rdx.
            bytes({0x48, 0xf7, uint8_t(mode == 2 ? 0xe9 : 0xe1)});
            store(2, word & 31);
            return;
        }
        if (mode == 1) bytes({0x48, 0x63, 0xc0, 0x48, 0x63, 0xc9}); // signed 32-bit factors
        if (wide) bytes({0x48});
        bytes({0x0f, 0xaf, 0xc1}); // imul rax,rcx
        if (word & (1u << 15)) {
            if (wide) bytes({0x48});
            bytes({0xf7, 0xd8}); // accum - product
        }
        if (accum != 31) {
            load(1, accum, wide);
            binary(0x01, wide);
        }
        store(0, word & 31);
    }
    void loadStore(uint32_t word, uint64_t pc) {
        const bool scaled = word >> 24 & 1, indexed = !scaled && (word >> 21 & 1);
        const bool vector = word >> 26 & 1;
        const unsigned mode = scaled || indexed ? 0 : word >> 10 & 3;
        const unsigned base = word >> 5 & 31, target = word & 31;
        const unsigned operation = word >> 22 & 3;
        const unsigned size = vector && (operation & 2) ? 4 : word >> 30;
        const bool read = vector ? (operation & 1) : operation != 0;
        const int32_t delta = scaled ? (word >> 10 & 4095) << size : signExtend(word >> 12, 9);
        load(0, base, true, true);
        if (indexed) {
            const unsigned option = word >> 13 & 7;
            load(1, word >> 16 & 31, (option & 1) != 0);
            if (option == 6) bytes({0x48, 0x63, 0xc9}); // movsxd rcx,ecx
            if (word >> 12 & 1) shift(4, size, true);
            binary(0x01, true);
        } else if (mode != 1)
            offsetAddress(delta);
        guardMemory(pc, read, 1u << size);
        if (vector) transferVector(target, size, read);
        else transfer(target, size, operation);
        if (mode == 1) offsetAddress(delta);
        if (mode & 1) store(0, base, true);
    }
    void loadPair(uint32_t word, uint64_t pc) {
        const unsigned base = word >> 5 & 31, first = word & 31, second = word >> 10 & 31;
        const unsigned kind = word >> 30, mode = word >> 23 & 3;
        const bool vector = word >> 26 & 1, read = word >> 22 & 1;
        const unsigned size = vector ? kind + 2 : kind == 2 ? 3 : 2;
        const unsigned count = 1u << size;
        const int32_t delta = signExtend(word >> 15, 7) * count;
        load(0, base, true, true);
        if (mode != 1) offsetAddress(delta);
        guardMemory(pc, read, 2 * count);
        if (vector) {
            transferVector(first, size, read);
            transferVector(second, size, read, count);
        } else {
            const unsigned operation = read ? (kind == 1 ? 2 : 1) : 0;
            transfer(first, size, operation);
            transfer(second, size, operation, count);
        }
        if (mode == 1) offsetAddress(delta);
        if (mode & 1) store(0, base, true);
    }
    bool vectorStructure(uint32_t word, uint64_t pc) {
        // LD1/ST1 can transfer a list of consecutive registers. Validate the
        // whole access before changing any register, memory or base address.
        unsigned registers;
        switch (word >> 12 & 15) {
        case 7: registers = 1; break;
        case 10: registers = 2; break;
        case 6: registers = 3; break;
        case 2: registers = 4; break;
        default: return false; // Interleaved LD2/3/4 and ST2/3/4 have different lane ordering.
        }
        const unsigned base = word >> 5 & 31, first = word & 31;
        const unsigned size = word & (1u << 30) ? 4 : 3, count = registers << size;
        const bool read = word & (1u << 22);
        load(0, base, true, true);
        guardMemory(pc, read, count);
        for (unsigned i = 0; i < registers; ++i)
            transferVector((first + i) & 31, size, read, i << size);
        advanceStructureAddress(word, base, count);
        return true;
    }
    void vectorLaneStructure(uint32_t word, uint64_t pc) {
        const unsigned registers = 1 + (word >> 21 & 1) + 2 * (word >> 13 & 1);
        const unsigned scale = word >> 14 & 3;
        const unsigned size = scale == 2 && (word & 0x400) ? 3 : scale;
        const unsigned count = registers << size;
        const unsigned lane = ((word >> 30 & 1) << 3 | (word >> 10 & 7)) & ~((1u << size) - 1);
        const unsigned base = word >> 5 & 31, first = word & 31;
        const bool read = word & (1u << 22);
        const uint8_t loadValue = size ? 0x8b : 0x8a, storeValue = size ? 0x89 : 0x88;
        load(0, base, true, true);
        guardMemory(pc, read, count);
        for (unsigned i = 0; i < registers; ++i) {
            const size_t slot = vectorOffset((first + i) & 31) + lane;
            const unsigned displacement = i << size;
            // Transfer just the selected lane, including on a load. Other
            // vector elements and the base survive until the entire range
            // has passed the memory guard.
            if (!read) {
                if (size == 1) bytes({0x66});
                memory(loadValue, 1, slot, size == 3);
            }
            if (size == 1) bytes({0x66});
            if (size == 3) bytes({0x48});
            bytes({read ? loadValue : storeValue, uint8_t(displacement ? 0x48 : 0x08)});
            if (displacement) bytes({uint8_t(displacement)});
            if (read) {
                if (size == 1) bytes({0x66});
                memory(storeValue, 1, slot, size == 3);
            }
        }
        advanceStructureAddress(word, base, count);
    }
    void vectorReplicate(uint32_t word, uint64_t pc) {
        const unsigned registers = 1 + ((word >> 21) & 1) + 2 * ((word >> 13) & 1);
        const unsigned size = (word >> 10) & 3, count = registers << size;
        const unsigned base = (word >> 5) & 31, first = word & 31;
        const bool wide = word & (1u << 30);
        load(0, base, true, true);
        guardMemory(pc, true, count);
        for (unsigned i = 0; i < registers; ++i) {
            loadVectorValue(size, i << size);
            if (!size) vectorOp(0x60, 0, 0); // duplicate the low byte into a word
            if (size <= 1) bytes({0xf2,0x0f,0x70,0xc0,0}); // pshuflw
            if (size <= 2) bytes({0x66,0x0f,0x70,0xc0,0}); // pshufd
            else if (wide) vectorOp(0x6c, 0, 0); // punpcklqdq
            if (!wide && size < 3) vectorRegister(0xf3, 0x7e, 0, 0); // clear high 64 bits
            vectorState(0, (first + i) & 31, true, false);
        }
        advanceStructureAddress(word, base, count);
    }
    void advanceStructureAddress(uint32_t word, unsigned base, unsigned count) {
        if (word & (1u << 23)) {
            const unsigned increment = word >> 16 & 31;
            if (increment == 31) offsetAddress(count);
            else {
                load(1, increment, true);
                binary(0x01, true);
            }
            store(0, base, true);
        }
    }
    void loadLiteral(uint32_t word, uint64_t pc) {
        const unsigned op = word >> 30, d = word & 31;
        const bool vector = (word >> 26 & 1) != 0;
        const uint64_t address = pc + uint64_t(signExtend(word >> 5, 19) * 4);
        const unsigned count = vector ? (op == 2 ? 16 : (op ? 8 : 4))
                                      : (op == 1 ? 8 : 4);
        move(address, 0);
        guardMemory(pc, true, count);
        if (vector) transferVector(d, op == 2 ? 4 : (op ? 3 : 2), true);
        else transfer(d, op == 1 ? 3 : 2, op == 2 ? 2 : 1);
    }
    void divide(uint32_t word, bool isSigned) {
        const bool wide = word >> 31;
        const unsigned d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31;
        load(0, n, wide);
        load(1, m, wide);
        if (wide) bytes({0x48});
        bytes({0x85, 0xc9}); // test rcx, rcx
        const auto zeroDiv = forwardJump(0x84); // jz -> return 0
        size_t minDivDone = 0;
        if (isSigned) {
            // Guard INT_MIN / -1 -> INT_MIN (x86 idiv traps with #DE).
            if (wide) bytes({0x48, 0x83, 0xf9, 0xff}); // cmp rcx, -1
            else bytes({0x83, 0xf9, 0xff});            // cmp ecx, -1
            const auto notMinusOne = forwardJump(0x85); // jne normal
            if (wide) {
                move(uint64_t{1} << 63, 2); // movabs rdx, INT64_MIN
                bytes({0x48, 0x39, 0xd0});  // cmp rax, rdx
            } else {
                bytes({0x3d}); constant(0x80000000u, 4); // cmp eax, INT32_MIN
            }
            minDivDone = forwardJump(0x84); // je done (rax already INT_MIN)
            patchJump(notMinusOne, code.size());
            if (wide) bytes({0x48, 0x99}); // cqo
            else bytes({0x99});            // cdq
            if (wide) bytes({0x48});
            bytes({0xf7, 0xf9}); // idiv rcx
        } else {
            bytes({0x31, 0xd2}); // xor edx, edx
            if (wide) bytes({0x48});
            bytes({0xf7, 0xf1}); // div rcx
        }
        bytes({0xe9});
        const auto done = relativeOffset();
        patchJump(zeroDiv, code.size());
        bytes({0x31, 0xc0}); // xor eax, eax
        patchJump(done, code.size());
        if (isSigned) patchJump(minDivDone, code.size());
        store(0, d);
    }
    bool integerUnary(uint32_t word) {
        const bool wide = word >> 31;
        const unsigned d = word & 31, n = word >> 5 & 31, op = word >> 10 & 63;
        if (op == 2 && !wide) { // REV32 Wd, Wn
            load(0, n, false);
            bytes({0x0f, 0xc8}); // bswap eax
            store(0, d);
            return true;
        }
        if (op == 3 && wide) { // REV Xd, Xn
            load(0, n, true);
            bytes({0x48, 0x0f, 0xc8}); // bswap rax
            store(0, d);
            return true;
        }
        if (op == 4) { // CLZ
            load(0, n, wide);
            if (wide) bytes({0x48, 0x0f, 0xbd, 0xc8}); // bsr rcx, rax
            else bytes({0x0f, 0xbd, 0xc8});            // bsr ecx, eax
            const auto isZero = forwardJump(0x84);     // jz -> bits
            move(wide ? 63u : 31u, 0, false);
            bytes({0x29, 0xc8});                       // sub eax, ecx
            bytes({0xe9});
            const auto done = relativeOffset();
            patchJump(isZero, code.size());
            move(wide ? 64u : 32u, 0, false);
            patchJump(done, code.size());
            store(0, d);
            return true;
        }
        return false;
    }
    bool scalarFloating(uint32_t word) {
        const bool fp64 = (word & (1u << 22)) != 0;
        const uint8_t prefix = fp64 ? 0xf2 : 0xf3;
        if ((word & 0xff203c07) == 0x1e202000) { // FCMP / FCMPE
            // Load Vn into xmm0; compare with Vm or +0.0 using UCOMISD/UCOMISS.
            bytes({prefix, 0x0f, 0x10, 0x87});
            constant(vectorOffset(word >> 5 & 31), 4);
            if (word & 8) {
                vectorOp(0x57, 1, 1); // xorpd xmm1, xmm1
                if (fp64) bytes({0x66});
                bytes({0x0f, 0x2e, 0xc1}); // ucomisd/ucomiss xmm0, xmm1
            } else {
                if (fp64) bytes({0x66});
                bytes({0x0f, 0x2e, 0x87}); // ucomisd/ucomiss xmm0, [rdi+Vm]
                constant(vectorOffset(word >> 16 & 31), 4);
            }
            // Map x86 ZF/PF/CF to ARM64 NZCV:
            // unordered (PF=1): C|V (0x30000000)
            // less (CF=1,PF=0): N   (0x80000000)
            // equal (ZF=1,PF=0): Z|C (0x60000000)
            // greater (ZF=0,CF=0,PF=0): C (0x20000000)
            bytes({0xba}); constant(0x20000000u, 4); // mov edx, C
            bytes({0xb9}); constant(0x60000000u, 4); // mov ecx, Z|C
            bytes({0x0f, 0x44, 0xd1});               // cmove edx, ecx
            bytes({0xb9}); constant(0x80000000u, 4); // mov ecx, N
            bytes({0x0f, 0x42, 0xd1});               // cmovb edx, ecx
            bytes({0xb9}); constant(0x30000000u, 4); // mov ecx, C|V
            bytes({0x0f, 0x4a, 0xd1});               // cmovp edx, ecx
            memory(0x89, 2, offsetof(State, nzcv), false);
            return true;
        }
        if ((word & 0xffa00c00) == 0x1e200c00) { // FCSEL
            const unsigned cond = word >> 12 & 15;
            const unsigned n = word >> 5 & 31, m = word >> 16 & 31, d = word & 31;
            bytes({prefix, 0x0f, 0x10, 0x87}); // movsd/ss xmm0, [rdi+Vn]
            constant(vectorOffset(n), 4);
            if (cond < 14) {
                const auto takeTrue = forwardJump(uint8_t(conditionJump(cond) + 0x10));
                bytes({prefix, 0x0f, 0x10, 0x87}); // movsd/ss xmm0, [rdi+Vm]
                constant(vectorOffset(m), 4);
                patchJump(takeTrue, code.size());
            }
            vectorState(0, d, true, false);
            return true;
        }
        if ((word & 0xffa00c00) != 0x1e200800) return false;
        const unsigned op = word >> 12 & 15;
        if (op > 3) return false;
        // MOVSD/MOVSS from memory also zeros the higher lanes, as a scalar
        // AArch64 write does. Both source registers are consumed before Vd changes.
        bytes({prefix, 0x0f, 0x10, 0x87});
        constant(vectorOffset(word >> 5 & 31), 4);
        constexpr uint8_t instructions[] = {0x59, 0x5e, 0x58, 0x5c}; // MUL, DIV, ADD, SUB
        bytes({prefix, 0x0f, instructions[op], 0x87});
        constant(vectorOffset(word >> 16 & 31), 4);
        vectorState(0, word & 31, true, false);
        return true;
    }
    void floatingAbsDifference(uint32_t word) {
        const bool scalar = word & (1u << 28), fp64 = word & (1u << 22);
        const bool wide = word & (1u << 30);
        const unsigned left = word >> 5 & 31, right = word >> 16 & 31;
        if (scalar) {
            const uint8_t prefix = fp64 ? 0xf2 : 0xf3;
            bytes({prefix, 0x0f, 0x10, 0x87}); // MOVSD/MOVSS also clear unused lanes.
            constant(vectorOffset(left), 4);
            bytes({prefix, 0x0f, 0x5c, 0x87});
            constant(vectorOffset(right), 4);
        } else {
            vectorState(0, left, wide, true);
            vectorState(1, right, wide, true);
            if (fp64) bytes({0x66});
            bytes({0x0f, 0x5c, 0xc1}); // SUBPD/SUBPS
        }
        vectorOp(0x76, 1, 1); // PCMPEQD: all ones
        bytes({0x66, 0x0f, uint8_t(fp64 ? 0x73 : 0x72), 0xd1, 1}); // PSRLQ/PSRLD: sign mask
        vectorOp(0xdb, 0, 1);
        vectorState(0, word & 31, true, false);
    }
    void floatingTruncateSigned(uint32_t word) {
        const bool integer64 = word >> 31, fp64 = word & (1u << 22);
        const uint8_t prefix = fp64 ? 0xf2 : 0xf3;
        bytes({prefix, 0x0f, 0x10, 0x87});
        constant(vectorOffset(word >> 5 & 31), 4);
        bytes({prefix});
        if (integer64) bytes({0x48});
        bytes({0x0f, 0x2c, 0xc0}); // CVTTSD2SI/CVTTSS2SI to EAX or RAX
        // x86 reuses the signed minimum as its NaN/overflow result. Let
        // the interpreter's conversion distinguish and saturate those cases.
        if (integer64) {
            move(uint64_t{1} << 63, 1);
            binary(0x39, true);
        } else {
            registerImmediate(7, 0x80000000, false, 0);
        }
        const auto exceptional = forwardJump(0x84);
        // All in-range truncated integers round-trip exactly at the input
        // precision. A changed value raises IXC without touching NZCV.
        bytes({prefix});
        if (integer64) bytes({0x48});
        bytes({0x0f, 0x2a, 0xc8});
        if (fp64) bytes({0x66});
        bytes({0x0f, 0x2e, 0xc1});
        const auto exact = forwardJump(0x84);
        memory(0x83, 1, offsetof(State, fpsr), false); // OR [fpsr], 16
        constant(16, 1);
        patchJump(exact, code.size());
        bytes({0xe9});
        const auto done = relativeOffset();
        patchJump(exceptional, code.size());
        callStateHelper(reinterpret_cast<uintptr_t>(&truncateFloatToSignedInteger), [&] { move(word, 6, false); });
        patchJump(done, code.size());
        store(0, word & 31);
    }
    bool floatingRegisterConvert(uint32_t word) {
        const bool integer64 = word >> 31, fp64 = word & (1u << 22);
        const unsigned kind = word >> 16 & 31, source = word >> 5 & 31, target = word & 31;
        if (kind == 24) {
            floatingTruncateSigned(word);
            return true;
        }
        if ((kind == 6 || kind == 7) && integer64 == fp64) { // FMOV between integer and FP registers
            if (kind == 6) {
                memory(0x8b, 0, vectorOffset(source), fp64);
                store(0, target);
            } else {
                load(0, source, integer64);
                bytes({0x66});
                if (fp64) bytes({0x48});
                bytes({0x0f,0x6e,0xc0}); // MOVD/MOVQ also clears the unused lanes
                vectorState(0, target, true, false);
            }
            return true;
        }
        if (kind != 2 && (kind != 3 || integer64)) return false;
        load(0, source, integer64);
        vectorOp(0xef, 0, 0);
        bytes({uint8_t(fp64 ? 0xf2 : 0xf3)});
        // Unsigned Wn was zero-extended by the load. Convert RAX so bit 31 is positive.
        if (integer64 || kind == 3) bytes({0x48});
        bytes({0x0f,0x2a,0xc0}); // CVTSI2SD/SS
        vectorState(0, target, true, false);
        return true;
    }
    void floatPrecision(uint32_t word) {
        const bool doubleSource = word & (1u << 22);
        vectorOp(0xef, 0, 0);
        bytes({uint8_t(doubleSource ? 0xf2 : 0xf3),0x0f,0x5a,0x87}); // CVTSD2SS/CVTSS2SD
        constant(vectorOffset(word >> 5 & 31), 4);
        vectorState(0, word & 31, true, false);
    }
    bool vectorFloatPrecision(uint32_t word) {
        if ((word & 0xbfffec00) != 0x0e616800) return false;
        const bool widen = word & 0x1000, upper = word & (1u << 30);
        const unsigned source = word >> 5 & 31, target = word & 31;
        if (widen) {
            bytes({0x0f,0x5a,0x87}); // CVTPS2PD consumes exactly two floats
            constant(vectorOffset(source) + (upper ? 8 : 0), 4);
        } else {
            bytes({0x66,0x0f,0x5a,0x87}); // CVTPD2PS zeros the top two lanes
            constant(vectorOffset(source), 4);
            if (upper) {
                vectorState(1, target, false, true);
                vectorOp(0x6c, 1, 0);
                vectorState(1, target, true, false);
                return true;
            }
        }
        vectorState(0, target, true, false);
        return true;
    }
    bool aesRound(uint32_t word) {
        static const bool accelerated = __builtin_cpu_supports("aes");
        if (!accelerated) return false;
        const unsigned op = word >> 12 & 3;
        vectorState(0, word >> 5 & 31, true, true);
        if (op < 2) {
            vectorState(1, word & 31, true, true);
            vectorOp(0xef, 0, 1);
        }
        if (op == 3) bytes({0x66, 0x0f, 0x38, 0xdb, 0xc0}); // AESIMC
        else {
            vectorOp(0xef, 1, 1);
            bytes({0x66, 0x0f, 0x38, uint8_t(op == 0 ? 0xdd : 0xdf), 0xc1});
            if (op == 2) bytes({0x66, 0x0f, 0x38, 0xdc, 0xc1}); // inverse final round + AESENC = MixColumns
        }
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool sha1(uint32_t word) {
        const unsigned d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31;
        if ((word & 0xfffffc00) == 0x5e280800) { // SHA1H
            memory(0x8b, 0, vectorOffset(n), false);
            bytes({0xc1, 0xc8, 0x02}); // ror eax,2
            memory(0x89, 0, vectorOffset(d), true);
            bytes({0x31, 0xc0});
            memory(0x89, 0, vectorOffset(d) + sizeof(uint64_t), true);
            return true;
        }
        const unsigned operation = word >> 12 & 3;
        if (operation == 3) { // SHA1SU0
            vectorState(0, d, true, true);
            vectorState(1, n, true, true);
            vectorState(2, m, true, true);
            vectorOp(0x6f, 3, 0);
            bytes({0x0f, 0xc6, 0xc1, 0x4e}); // shufps xmm0,xmm1: D2, D3, N0, N1
            vectorOp(0xef, 0, 3);
            vectorOp(0xef, 0, 2);
            vectorState(0, d, true, false);
            return true;
        }
        static const bool accelerated = __builtin_cpu_supports("sha");
        if (!accelerated) return false;

        vectorState(0, d, true, true);
        vectorOp(0x70, 0, 0);
        bytes({0x1b}); // SHA-NI orders the first word at the high end.
        if ((word & 0xfffffc00) == 0x5e281800) { // SHA1SU1
            vectorState(1, n, true, true);
            vectorOp(0x70, 1, 1);
            bytes({0x1b, 0x0f, 0x38, 0xca, 0xc1}); // sha1msg2 xmm0,xmm1
        } else {
            vectorState(1, m, true, true);
            vectorOp(0x70, 1, 1);
            bytes({0x1b});
            vectorState(2, n, false, true);
            bytes({0x66, 0x0f, 0x73, 0xfa, 0x0c}); // pslldq xmm2,12: E in the high lane
            vectorOp(0xfe, 1, 2);
            // The ARM message operand already includes any round constant.
            // Cancel the constant chosen by SHA1RNDS4 before its four rounds.
            constexpr uint32_t roundConstants[] = {0x5a827999, 0x6ed9eba1, 0x8f1bbcdc};
            move(roundConstants[operation], 0, false);
            vectorOp(0x6e, 3, 0); // movd xmm3,eax
            vectorOp(0x70, 3, 3);
            bytes({0});
            vectorOp(0xfa, 1, 3); // psubd xmm1,xmm3
            bytes({0x0f, 0x3a, 0xcc, 0xc1, uint8_t(operation)}); // sha1rnds4 xmm0,xmm1
        }
        vectorOp(0x70, 0, 0);
        bytes({0x1b});
        vectorState(0, d, true, false);
        return true;
    }
    bool sha256(uint32_t word) {
        static const bool accelerated = __builtin_cpu_supports("sha");
        if (!accelerated) return false;
        const unsigned d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31;
        const unsigned operation = word >> 12 & 7;
        if (operation == 2) {
            vectorState(0, d, true, true);
            vectorState(1, n, true, true);
            bytes({0x0f, 0x38, 0xcc, 0xc1}); // SHA256MSG1 xmm0,xmm1
            vectorState(0, d, true, false);
        } else if (operation == 6) {
            if (!__builtin_cpu_supports("ssse3")) return false;
            vectorState(0, d, true, true);
            vectorState(1, n, true, true);
            vectorState(2, m, true, true);
            vectorOp(0x6f, 3, 2);
            bytes({0x66, 0x0f, 0x3a, 0x0f, 0xd9, 0x04}); // PALIGNR xmm3,xmm1,4
            vectorOp(0xfe, 0, 3);
            bytes({0x0f, 0x38, 0xcd, 0xc2}); // SHA256MSG2 xmm0,xmm2
            vectorState(0, d, true, false);
        } else {
            const bool second = operation == 5;
            vectorState(0, m, true, true);
            vectorState(1, second ? n : d, true, true); // ABCD
            vectorState(2, second ? d : n, true, true); // EFGH
            vectorOp(0x6f, 3, 1);
            vectorOp(0x62, 1, 2);
            vectorOp(0x6a, 3, 2);
            // SHA-NI packs the state as [F,E,B,A] and [H,G,D,C].
            bytes({0x66, 0x0f, 0x70, 0xc9, 0x27});
            bytes({0x66, 0x0f, 0x70, 0xdb, 0x27});
            bytes({0x0f, 0x38, 0xcb, 0xd9}); // SHA256RNDS2 xmm3,xmm1
            bytes({0x66, 0x0f, 0x70, 0xc0, 0x0e}); // Use the second pair of WK lanes.
            bytes({0x0f, 0x38, 0xcb, 0xcb}); // SHA256RNDS2 xmm1,xmm3
            vectorOp(second ? 0x6c : 0x6d, 1, 3);
            bytes({0x66, 0x0f, 0x70, 0xc9, 0xb1});
            vectorState(1, d, true, false);
        }
        return true;
    }
    bool reverseByteBits(uint32_t word) {
        if (!__builtin_cpu_supports("gfni")) return false;
        vectorState(0, word >> 5 & 31, word & (1u << 30), true);
        move(UINT64_C(0x8040201008040201), 0);
        bytes({0x66,0x48,0x0f,0x6e,0xc8}); // movq xmm1,rax
        vectorOp(0x6c, 1, 1);
        bytes({0x66,0x0f,0x3a,0xce,0xc1,0}); // GF(2) anti-diagonal matrix
        vectorState(0, word & 31, true, false);
        return true;
    }
    void vectorReverse(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const unsigned group = word & 0x1000 ? 2 : (word & (1u << 29)) ? 4 : 8;
        vectorState(0, word >> 5 & 31, word & (1u << 30), true);
        if (!size) { // Swap the two bytes in each word.
            vectorOp(0x6f, 1, 0);
            bytes({0x66, 0x0f, 0x71, 0xf0, 8, 0x66, 0x0f, 0x71, 0xd1, 8});
            vectorOp(0xeb, 0, 1);
        }
        if (size <= 1 && group >= 4) {
            const uint8_t order = group == 8 ? 0x1b : 0xb1;
            bytes({0xf2, 0x0f, 0x70, 0xc0, order, 0xf3, 0x0f, 0x70, 0xc0, order});
        } else if (size == 2) {
            bytes({0x66, 0x0f, 0x70, 0xc0, 0xb1}); // REV64 .2s/.4s
        }
        vectorState(0, word & 31, true, false);
    }
    void vectorCountBits(uint32_t word) {
        const bool wide = word & (1u << 30);
        vectorState(0, word >> 5 & 31, wide, true);
        const auto shiftedCopy = [&](unsigned shift) {
            vectorOp(0x6f, 1, 0); // movdqa xmm1, xmm0
            bytes({0x66, 0x0f, 0x71, 0xd1, uint8_t(shift)}); // psrlw xmm1, imm8
        };
        // Sum adjacent 1-, 2-, then 4-bit groups. The masks remove any
        // bits shifted into a byte from its neighbor within the host word.
        shiftedCopy(1);
        vectorConstant32(2, 0x55555555);
        vectorOp(0xdb, 1, 2);
        vectorOp(0xf8, 0, 1); // psubb xmm0, xmm1
        shiftedCopy(2);
        vectorConstant32(2, 0x33333333);
        vectorOp(0xdb, 0, 2);
        vectorOp(0xdb, 1, 2);
        vectorOp(0xfc, 0, 1); // paddb xmm0, xmm1
        shiftedCopy(4);
        vectorOp(0xfc, 0, 1);
        vectorConstant32(2, 0x0f0f0f0f);
        vectorOp(0xdb, 0, 2);
        vectorState(0, word & 31, true, false);
    }
    bool vectorRoundedVariableShift(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        if (!(word & (1u << 12)) || (size != 1 && size != 2) || !__builtin_cpu_supports("avx2"))
            return false;
        const bool wide = word & (1u << 30), sign = !(word & (1u << 29));
        const bool words = size == 1, ymm = words && wide;
        const unsigned value = word >> 5 & 31, counts = word >> 16 & 31;
        const auto vex = [&](unsigned map, uint8_t op, unsigned d, unsigned n, unsigned m, bool xmm = false) {
            bytes({0xc4, uint8_t(0xe0 | map), uint8_t(0x01 | ((~n & 15) << 3) | (ymm && !xmm ? 4 : 0)),
                   op, uint8_t(0xc0 | (d << 3) | m)});
        };
        const auto shiftDwords = [&](unsigned d, unsigned source, unsigned op, uint8_t amount) {
            vex(1, 0x72, op, d, source);
            bytes({amount});
        };
        if (words) {
            // Widen words to dwords for AVX2's lane-variable shifts.
            bytes({0xc4, 0xe2, uint8_t(ymm ? 0x7d : 0x79), uint8_t(sign ? 0x23 : 0x33), 0x87});
            constant(vectorOffset(value), 4);
            bytes({0xc4, 0xe2, uint8_t(ymm ? 0x7d : 0x79), 0x33, 0x8f});
            constant(vectorOffset(counts), 4);
        } else {
            vectorState(0, value, wide, true);
            vectorState(1, counts, wide, true);
        }
        shiftDwords(1, 1, 6, 24);
        shiftDwords(1, 1, 4, 24); // Each count is the signed low byte.
        vex(2, 0x47, 2, 0, 1);   // VPSLLVD: negative counts produce zero.
        vex(1, 0x76, 3, 3, 3);  // All ones for ~count and the rounding bit.
        vex(1, 0xef, 1, 1, 3);
        // Take one fewer right shift, then round with the last discarded bit.
        // For a nonnegative count, ~count forces a zero or all-ones right
        // intermediate. Either rounds to zero, leaving only the left result.
        vex(2, sign ? 0x46 : 0x45, 0, 0, 1); // VPSRAVD/VPSRLVD
        shiftDwords(3, 3, 2, 31);
        if (words) {
            vex(1, 0xfe, 0, 0, 3); // Widened 16-bit values can add one without overflow.
            shiftDwords(0, 0, sign ? 4 : 2, 1);
        } else {
            vex(1, 0xdb, 1, 0, 3);
            shiftDwords(0, 0, sign ? 4 : 2, 1);
            vex(1, 0xfe, 0, 0, 1);
        }
        vex(1, 0xeb, 0, 0, 2);
        if (words) {
            // Retain the low 16 bits of each dword before narrowing.
            shiftDwords(0, 0, 6, 16);
            shiftDwords(0, 0, 4, 16);
            if (ymm) bytes({0xc4, 0xe3, 0x7d, 0x39, 0xc1, 1}); // VEXTRACTI128 xmm1,ymm0,1
            vex(1, 0x6b, 0, 0, ymm ? 1 : 0, true); // VPACKSSDW
            if (ymm) bytes({0xc5, 0xf8, 0x77}); // VZEROUPPER before subsequent legacy SSE.
            else vectorRegister(0xf3, 0x7e, 0, 0); // Clear the inactive upper 64 bits.
        }
        vectorState(0, word & 31, true, false);
        return true;
    }
    void packedFloatingMinMax(uint32_t word) {
        const bool wide = word >> 30 & 1, fp64 = word >> 22 & 1, minimum = word >> 23 & 1;
        // Use the common ARM rules for flush-to-zero, NaN payloads, and FPSR.
        bytes({0xf7, 0x87}); // test [rdi + FPCR], FZ
        constant(offsetof(State, fpcr), 4);
        constant(1u << 24, 4);
        const auto flush = forwardJump(0x85);
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, wide, true);
        auto packed = [&](uint8_t opcode, uint8_t operands) {
            if (fp64) bytes({0x66});
            bytes({0x0f, opcode, operands});
        };
        vectorOp(0x6f, 2, 0);
        packed(0xc2, 0xd1); // cmpunordps / cmpunordpd xmm2,xmm1
        bytes({0x03});
        packed(0x50, 0xc2); // movmskps / movmskpd eax,xmm2
        bytes({0x85, 0xc0});
        const auto unordered = forwardJump(0x85);

        // SSE returns its second operand for ties. Combine both orders so
        // that mixed-sign zeros produce +0 for max and -0 for min.
        vectorOp(0x6f, 2, 0);
        const uint8_t opcode = minimum ? 0x5d : 0x5f;
        packed(opcode, 0xc1);
        packed(opcode, 0xca);
        vectorOp(minimum ? 0xeb : 0xdb, 0, 1);
        if (!wide) vectorRegister(0xf3, 0x7e, 0, 0);
        vectorState(0, word & 31, true, false);
        bytes({0xe9});
        const auto done = relativeOffset();
        patchJump(flush, code.size());
        patchJump(unordered, code.size());
        callStateHelper(reinterpret_cast<uintptr_t>(&executePackedFloating), [&] { move(word, 6, false); });
        patchJump(done, code.size());
    }
    bool packedFloating(uint32_t word) {
        const bool wide = word >> 30 & 1, fp64 = word >> 22 & 1;
        const unsigned form = word & 0xbfa0fc00;
        if ((word & 0xbf20fc00) == 0x0e20f400 || (word & 0xbf20fc00) == 0x0e20c400) {
            packedFloatingMinMax(word);
            return true;
        }
        if (form == 0x0e20cc00 || form == 0x0ea0cc00) { // FMLA / FMLS
            static const bool fma = __builtin_cpu_supports("fma");
            if (!fma) return false;
            vectorState(0, word & 31, wide, true);
            vectorState(1, word >> 5 & 31, wide, true);
            vectorState(2, word >> 16 & 31, wide, true);
            bytes({0xc4, 0xe2, uint8_t(fp64 ? 0xf1 : 0x71),
                   uint8_t(form == 0x0e20cc00 ? 0xb8 : 0xbc), 0xc2});
            vectorState(0, word & 31, true, false);
            return true;
        }
        if (form == 0x2e20d400 || form == 0x3e20d800) { // FADDP
            static const bool sse3 = __builtin_cpu_supports("sse3");
            if (!sse3) return false;
            const bool scalar = form == 0x3e20d800;
            vectorState(0, word >> 5 & 31, wide, true);
            if (!scalar) vectorState(1, word >> 16 & 31, wide, true);
            if (!wide && !scalar) { // Concatenate two 2S operands before the horizontal sum.
                vectorOp(0x6c, 0, 1);
                vectorOp(0xef, 1, 1);
            }
            vectorRegister(fp64 ? 0x66 : 0xf2, 0x7c, 0, scalar ? 0 : 1);
            if (scalar && fp64) vectorRegister(0xf3, 0x7e, 0, 0);
            else if (scalar) {
                vectorRegister(0x66, 0x7e, 0, 0);
                vectorRegister(0x66, 0x6e, 0, 0);
            }
            vectorState(0, word & 31, true, false);
            return true;
        }
        uint8_t opcode;
        switch (word & 0xbfa0fc00) {
        case 0x0e20d400: opcode = 0x58; break; // ADDPS / ADDPD
        case 0x0ea0d400: opcode = 0x5c; break; // SUBPS / SUBPD
        case 0x2e20dc00: opcode = 0x59; break; // MULPS / MULPD
        case 0x2e20fc00: opcode = 0x5e; break; // DIVPS / DIVPD
        default: return false;
        }
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, wide, true);
        if (word >> 22 & 1) bytes({0x66});
        bytes({0x0f, opcode, 0xc1});
        if (!wide) vectorRegister(0xf3, 0x7e, 0, 0);
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool indexedFloating(uint32_t word) {
        if ((word >> 12 & 15) != 9) return false;
        const bool fp64 = word & (1u << 22), scalar = word & (1u << 28), wide = word & (1u << 30);
        const unsigned lane = fp64 ? (word >> 11 & 1) : ((word >> 10 & 2) | (word >> 21 & 1));
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, true, true);
        vectorRegister(0x66, 0x70, 1, 1);
        bytes({uint8_t(fp64 ? (lane ? 0xee : 0x44) : 0x55 * lane)}); // pshufd broadcasts the indexed element.
        if (fp64) bytes({0x66});
        bytes({0x0f, 0x59, 0xc1}); // mulpd / mulps
        if (scalar && !fp64) {
            vectorRegister(0x66, 0x7e, 0, 0); // movd eax,xmm0
            vectorRegister(0x66, 0x6e, 0, 0); // movd xmm0,eax
        } else if (scalar || !wide) vectorRegister(0xf3, 0x7e, 0, 0);
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool floatingFused(uint32_t word) {
        static const bool fma = __builtin_cpu_supports("fma");
        if (!fma) return false;
        const bool fp64 = (word >> 22 & 1) != 0;
        const bool sub = (word & (1u << 15)) != 0;
        const bool neg = (word & (1u << 21)) != 0;
        const unsigned d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31, a = word >> 10 & 31;
        // Load addend->xmm0, first->xmm1, second->xmm2 (scalar low lane).
        vectorState(0, a, false, true);
        vectorState(1, n, false, true);
        vectorState(2, m, false, true);
        // VEX.LIG.66.0F38.W{fp64} opcode /r : dst=xmm0, vvvv=xmm1 (~1 = 0xe), rm=xmm2
        // 0xb9 = vfmadd231sd/ss   (xmm0 = +xmm1*xmm2 + xmm0)  -> FMADD  (sub=0, neg=0)
        // 0xbd = vfnmadd231sd/ss  (xmm0 = -xmm1*xmm2 + xmm0)  -> FMSUB  (sub=1, neg=0)
        // 0xbb = vfmsub231sd/ss   (xmm0 = +xmm1*xmm2 - xmm0)  -> FNMSUB (sub=1, neg=1)
        // 0xbf = vfnmsub231sd/ss  (xmm0 = -xmm1*xmm2 - xmm0)  -> FNMADD (sub=0, neg=1)
        const uint8_t op = (!sub && !neg) ? 0xb9 : (sub && !neg) ? 0xbd : (sub && neg) ? 0xbb : 0xbf;
        bytes({0xc4, 0xe2, uint8_t(fp64 ? 0xf1 : 0x71), op, 0xc2});
        if (!fp64) {
            vectorRegister(0x66, 0x7e, 0, 0); // movd eax, xmm0
            vectorRegister(0x66, 0x6e, 0, 0); // movd xmm0, eax (zero upper 96 bits)
        } else {
            vectorRegister(0xf3, 0x7e, 0, 0); // movq xmm0, xmm0 (zero upper 64 bits)
        }
        vectorState(0, d, true, false);
        return true;
    }
    void vectorPermute(uint32_t word) {
        const unsigned kind = word >> 12 & 3;
        const unsigned size = word >> 22 & 3;
        const bool wide = word >> 30 & 1, upper = word >> 14 & 1;
        if (kind == 3) {
            vectorZip(word);
            return;
        }
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, wide, true);
        const auto compactLowDwords = [&] {
            vectorOp(0x70, 0, 0);
            bytes({0xd8}); // pshufd xmm0, xmm0, [0,2,1,3]
        };
        if (size == 3) {
            // For two 64-bit lanes, both permutations are the same unpack.
            vectorOp(upper ? 0x6d : 0x6c, 0, 1);
        } else if (size == 2) {
            const uint8_t mask = upper ? 0xdd : 0x88;
            if (kind == 1 || !wide) {
                bytes({0x0f, 0xc6, 0xc1, mask}); // shufps xmm0,xmm1
                if (!wide) compactLowDwords(); // [n,0,m,0] -> [n,m,0,0]
            } else {
                bytes({0x0f, 0xc6, 0xc0, mask}); // select two lanes from n
                bytes({0x0f, 0xc6, 0xc9, mask}); // select two lanes from m
                vectorOp(0x62, 0, 1); // interleave the selected lanes
            }
        } else {
            // Treat each pair of guest byte or halfword lanes as one SSE2
            // word or doubleword. Shift away the unwanted half of each pair.
            const uint8_t shiftOp = 0x71 + size;
            const uint8_t amount = 8 << size;
            const auto shift = [&](unsigned group, unsigned xmm) {
                bytes({0x66, 0x0f, shiftOp, uint8_t(0xc0 | (group << 3) | xmm), amount});
            };
            if (kind == 1) {
                for (unsigned xmm : {0u, 1u}) {
                    if (!upper) shift(6, xmm); // psllw / pslld
                    shift(4, xmm);             // psraw / psrad
                }
                // Sign extension makes signed packing preserve every bit
                // of the chosen lanes, regardless of their unsigned value.
                vectorOp(size == 0 ? 0x63 : 0x6b, 0, 1); // packsswb / packssdw
                if (!wide) compactLowDwords();
            } else {
                if (!upper) shift(6, 0);
                shift(2, 0); // psrlw / psrld: n's selected lane in the low half
                if (upper) shift(2, 1);
                shift(6, 1); // m's selected lane in the high half
                vectorOp(0xeb, 0, 1); // por
            }
        }
        vectorState(0, word & 31, true, false);
    }
    bool vectorCopy(uint32_t word) {
        const unsigned index = word >> 16 & 31;
        const unsigned shift = std::countr_zero(index);
        if (shift > 3) return false;
        const unsigned bytesCount = 1u << shift, lane = index >> (shift + 1);
        const unsigned imm4 = word >> 11 & 15;
        const bool wide = word >> 30 & 1;
        const unsigned d = word & 31, n = word >> 5 & 31;
        if (word >> 29 & 1) { // INS (element)
            if (!wide || (imm4 & (bytesCount - 1))) return false;
            const unsigned srcLane = imm4 >> shift;
            const size_t srcOff = vectorOffset(n) + srcLane * bytesCount;
            const size_t dstOff = vectorOffset(d) + lane * bytesCount;
            if (bytesCount == 8) {
                memory(0x8b, 0, srcOff, true);
                memory(0x89, 0, dstOff, true);
            } else if (bytesCount == 4) {
                memory(0x8b, 0, srcOff, false);
                memory(0x89, 0, dstOff, false);
            } else if (bytesCount == 2) {
                bytes({0x66}); memory(0x8b, 0, srcOff, false);
                bytes({0x66}); memory(0x89, 0, dstOff, false);
            } else {
                memory(0x8a, 0, srcOff, false);
                memory(0x88, 0, dstOff, false);
            }
            return true;
        }
        if (imm4 == 3 && wide) { // INS (general)
            load(0, n, bytesCount == 8);
            const size_t dstOff = vectorOffset(d) + lane * bytesCount;
            if (bytesCount == 8) memory(0x89, 0, dstOff, true);
            else if (bytesCount == 4) memory(0x89, 0, dstOff, false);
            else if (bytesCount == 2) { bytes({0x66}); memory(0x89, 0, dstOff, false); }
            else memory(0x88, 0, dstOff, false);
            return true;
        }
        if (imm4 == 0 || imm4 == 1) { // DUP (element/general)
            if (!wide && bytesCount == 8) return false;
            const bool scalarDup = (word & (1u << 28)) != 0;
            if (imm4) {
                load(0, n, bytesCount == 8);
                if (bytesCount == 1) bytes({0x0f, 0xb6, 0xc0});
                else if (bytesCount == 2) bytes({0x0f, 0xb7, 0xc0});
            } else {
                const size_t srcOff = vectorOffset(n) + lane * bytesCount;
                if (bytesCount == 8) memory(0x8b, 0, srcOff, true);
                else if (bytesCount == 4) memory(0x8b, 0, srcOff, false);
                else if (bytesCount == 2) {
                    bytes({0x0f, 0xb7, 0x87}); constant(srcOff, 4); // movzx eax, word [rdi+srcOff]
                } else {
                    bytes({0x0f, 0xb6, 0x87}); constant(srcOff, 4); // movzx eax, byte [rdi+srcOff]
                }
            }
            if (scalarDup) {
                memory(0x89, 0, vectorOffset(d), true);
                bytes({0x31, 0xc0});
                memory(0x89, 0, vectorOffset(d) + 8, true);
                return true;
            }
            // Replicate into 64-bit rax, then store low (and high if wide).
            if (bytesCount == 1) {
                move(0x0101010101010101ULL, 1, true);
                bytes({0x48, 0x0f, 0xaf, 0xc1}); // imul rax, rcx
            } else if (bytesCount == 2) {
                move(0x0001000100010001ULL, 1, true);
                bytes({0x48, 0x0f, 0xaf, 0xc1});
            } else if (bytesCount == 4) {
                bytes({0x48, 0x89, 0xc1, 0x48, 0xc1, 0xe1, 32, 0x48, 0x09, 0xc8}); // rcx=rax<<32; rax|=rcx
            }
            memory(0x89, 0, vectorOffset(d), true);
            if (wide) memory(0x89, 0, vectorOffset(d) + 8, true);
            else {
                bytes({0x31, 0xc0});
                memory(0x89, 0, vectorOffset(d) + 8, true);
            }
            return true;
        }
        if (imm4 == 5 || imm4 == 7) { // SMOV / UMOV
            const bool sign = imm4 == 5;
            if (sign ? bytesCount >= (wide ? 8u : 4u) : wide != (bytesCount == 8)) return false;
            const size_t srcOff = vectorOffset(n) + lane * bytesCount;
            if (!sign) {
                if (bytesCount == 8) memory(0x8b, 0, srcOff, true);
                else if (bytesCount == 4) memory(0x8b, 0, srcOff, false);
                else if (bytesCount == 2) { bytes({0x0f, 0xb7, 0x87}); constant(srcOff, 4); }
                else { bytes({0x0f, 0xb6, 0x87}); constant(srcOff, 4); }
            } else {
                if (wide) bytes({0x48});
                if (bytesCount == 4) { bytes({0x63, 0x87}); constant(srcOff, 4); } // movsxd rax, [rdi+srcOff]
                else if (bytesCount == 2) { bytes({0x0f, 0xbf, 0x87}); constant(srcOff, 4); }
                else { bytes({0x0f, 0xbe, 0x87}); constant(srcOff, 4); }
            }
            store(0, d);
            return true;
        }
        return false;
    }
    bool vectorImmediate(uint32_t word) {
        const unsigned mode = word >> 12 & 15;
        const bool invert = (word >> 29 & 1) != 0, wide = (word >> 30 & 1) != 0;
        if (mode == 15) return false; // FMOV vector float immediate -> interpreter
        if (mode < 12 && (mode & 1)) return false; // ORR/BIC immediate
        const auto byte = uint8_t(((word >> 16 & 7) << 5) | (word >> 5 & 31));
        uint64_t value = 0;
        if (mode < 8) {
            value = (uint64_t(byte) << (8 * (mode >> 1))) * 0x0000000100000001ull;
        } else if (mode < 12) {
            value = (uint64_t(byte) << (8 * ((mode >> 1) & 1))) * 0x0001000100010001ull;
        } else if (mode < 14) {
            const unsigned sh = 8 * (mode - 11);
            value = ((uint64_t(byte) << sh) | ((uint64_t{1} << sh) - 1)) * 0x0000000100000001ull;
        } else if (invert) {
            for (unsigned lane = 0; lane < 8; ++lane)
                if (byte >> lane & 1) value |= uint64_t{255} << (8 * lane);
        } else {
            value = byte * 0x0101010101010101ull;
        }
        if (mode < 14 && invert) value = ~value;
        const unsigned d = word & 31;
        if (value == 0) {
            bytes({0x31, 0xc0}); // xor eax, eax
        } else {
            move(value, 0, true);
        }
        memory(0x89, 0, vectorOffset(d), true);
        if (wide) memory(0x89, 0, vectorOffset(d) + 8, true);
        else {
            if (value != 0) bytes({0x31, 0xc0});
            memory(0x89, 0, vectorOffset(d) + 8, true);
        }
        return true;
    }
    void vectorZip(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const bool wide = word >> 30 & 1, upper = word >> 14 & 1;
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, wide, true);
        if (upper && !wide) {
            bytes({0x66, 0x0f, 0x73, 0xd8, 4}); // psrldq xmm0,4
            bytes({0x66, 0x0f, 0x73, 0xd9, 4});
        }
        constexpr uint8_t low[] = {0x60, 0x61, 0x62, 0x6c};
        constexpr uint8_t high[] = {0x68, 0x69, 0x6a, 0x6d};
        vectorOp(wide && upper ? high[size] : low[size], 0, 1);
        if (!wide) vectorRegister(0xf3, 0x7e, 0, 0);
        vectorState(0, word & 31, true, false);
    }
    void widenLanes(unsigned target, unsigned size, bool sign, bool high) {
        vectorOp(0xef, 2, 2); // pxor xmm2,xmm2
        if (sign) vectorOp(0x64 + size, 2, target); // sign bits of the narrow operand
        vectorOp((high ? 0x68 : 0x60) + size, target, 2);
    }
    void vectorWideAdd(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const bool sign = !(word & (1u << 29)), high = word >> 30 & 1;
        vectorState(0, word >> 5 & 31, true, true);
        vectorState(1, word >> 16 & 31, true, true);
        if (!(word & 0x1000)) widenLanes(0, size, sign, high);
        widenLanes(1, size, sign, high);
        constexpr uint8_t add[] = {0xfd, 0xfe, 0xd4}, sub[] = {0xf9, 0xfa, 0xfb};
        vectorOp(word & 0x2000 ? sub[size] : add[size], 0, 1);
        vectorState(0, word & 31, true, false);
    }
    /* MUL/MLA/MLS by indexed element. The selected lane is broadcast with
     * pshuflw/pshufd; the arithmetic is pmullw (16-bit) or SSE4.1 pmulld
     * (32-bit) followed by padd/psub for the accumulate forms. */
    bool vectorIndexedMultiply(uint32_t word) {
        static const bool disabled = std::getenv("MINE_ARM64_NO_INDEXED_MUL") != nullptr;
        if (disabled) return false;
        const unsigned size = word >> 22 & 3;
        if (size != 1 && size != 2) return false;
        if (size == 2 && !__builtin_cpu_supports("sse4.1")) return false;
        unsigned lane, source;
        if (size == 1) {
            lane = (((word >> 11) & 1) << 2) | ((word >> 20) & 3);
            source = (word >> 16) & 15;
        } else {
            lane = (((word >> 11) & 1) << 1) | ((word >> 21) & 1);
            source = (word >> 16) & 31;
        }
        vectorState(0, word >> 5 & 31, true, true);   // Vn
        vectorState(1, source, true, true);           // Vm
        if (size == 1) {
            if (lane >= 4)
                bytes({0x66, 0x0f, 0x70, 0xc9, 0xee}); // pshufd high qword
            // pshuflw has four two-bit selectors. Broadcast the chosen
            // halfword to all four positions before duplicating the qword.
            bytes({0xf2, 0x0f, 0x70, 0xc9, uint8_t((lane & 3) * 0x55)});
            vectorOp(0x6c, 1, 1); // punpcklqdq
            vectorOp(0xd5, 0, 1); // pmullw
        } else {
            const uint8_t imm = uint8_t(lane | (lane << 2) | (lane << 4) | (lane << 6));
            bytes({0x66, 0x0f, 0x70, 0xc9, imm});     // pshufd
            bytes({0x66, 0x0f, 0x38, 0x40, 0xc1});    // pmulld xmm0,xmm1
        }
        unsigned result = 0;
        if (word & (1u << 29)) {
            vectorState(2, word & 31, true, true);    // Vd
            const uint8_t add = size == 1 ? 0xfd : 0xfe, sub = size == 1 ? 0xf9 : 0xfa;
            const bool subtract = word & 0x4000;
            result = subtract ? 2 : 0;
            vectorOp(subtract ? sub : add, result, subtract ? 0 : 2);
        }
        vectorState(result, word & 31, true, false);
        return true;
    }
    bool vectorWideMultiply(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const bool sign = !(word & (1u << 29)), high = word & (1u << 30);
        if (size == 2 && sign && !__builtin_cpu_supports("sse4.1")) return false;
        vectorState(0, word >> 5 & 31, true, true);
        vectorState(1, word >> 16 & 31, true, true);
        if (!size) {
            widenLanes(0, 0, sign, high);
            widenLanes(1, 0, sign, high);
            vectorOp(0xd5, 0, 1); // pmullw
        } else if (size == 1) {
            vectorOp(0x6f, 2, 0);
            vectorOp(0xd5, 0, 1);
            vectorOp(sign ? 0xe5 : 0xe4, 2, 1); // pmulhw/pmulhuw
            vectorOp(high ? 0x69 : 0x61, 0, 2); // interleave halves
        } else {
            const uint8_t order = high ? 0xfa : 0x50;
            bytes({0x66,0x0f,0x70,0xc0,order,0x66,0x0f,0x70,0xc9,order});
            if (sign) bytes({0x66,0x0f,0x38,0x28,0xc1}); // pmuldq
            else vectorOp(0xf4, 0, 1);
        }
        if (!(word & (1u << 14))) {
            vectorState(1, word & 31, true, true);
            constexpr uint8_t add[] = {0xfd,0xfe,0xd4}, sub[] = {0xf9,0xfa,0xfb};
            vectorOp(word & (1u << 13) ? sub[size] : add[size], 1, 0);
            vectorState(1, word & 31, true, false);
        } else vectorState(0, word & 31, true, false);
        return true;
    }
    bool polynomialMultiply(uint32_t word) {
        if (!(word & (1u << 22)) || !__builtin_cpu_supports("pclmul")) return false;
        vectorState(0, word >> 5 & 31, true, true);
        vectorState(1, word >> 16 & 31, true, true);
        bytes({0x66,0x0f,0x3a,0x44,0xc1,uint8_t(word & (1u << 30) ? 0x11 : 0)});
        vectorState(0, word & 31, true, false);
        return true;
    }
    void vectorThreeInputBits(uint32_t word) {
        vectorState(0, word >> 5 & 31, true, true);
        vectorState(1, word >> 16 & 31, true, true);
        vectorState(2, word >> 10 & 31, true, true);
        vectorOp(word & (1u << 21) ? 0xdf : 0xef, 2, 1); // pandn or pxor
        vectorOp(0xef, 0, 2);
        vectorState(0, word & 31, true, false);
    }
    bool vectorHalving(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        if (size > 1) return false;
        const bool wide = word & (1u << 30);
        const bool sign = !(word & (1u << 29));
        const bool subtract = word & (1u << 13), round = word & (1u << 12);
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, wide, true);
        if (sign || subtract) vectorLaneSignBits(3, size);
        if (sign) {
            vectorOp(0xef, 0, 3); // bias signed operands into unsigned order
            vectorOp(0xef, 1, 3);
        }
        if (subtract) {
            // Averaging a and ~b gives floor((a - b) / 2) plus the lane sign bit.
            vectorOp(0x76, 2, 2);
            vectorOp(0xef, 1, 2);
        } else if (!round) {
            // PAVG rounds up. Subtract the low sum bit for a floor average.
            vectorOp(0x6f, 2, 0);
            vectorOp(0xef, 2, 1);
            vectorConstant32(4, size ? 0x00010001 : 0x01010101);
            vectorOp(0xdb, 2, 4);
        }
        vectorOp(size ? 0xe3 : 0xe0, 0, 1); // pavgw/pavgb
        if (!subtract && !round) vectorOp(0xf8 + size, 0, 2); // psubb/w
        if (sign || subtract) vectorOp(0xef, 0, 3);
        if (!wide) vectorRegister(0xf3, 0x7e, 0, 0);
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool vectorSaturatingAdd(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        if (size > 1) return false;
        const bool scalar = word & (1u << 28), wide = word & (1u << 30);
        const bool sign = !(word & (1u << 29)), subtract = word & (1u << 13);
        vectorState(0, word >> 5 & 31, wide && !scalar, true);
        vectorState(1, word >> 16 & 31, wide && !scalar, true);
        vectorOp(0x6f, 2, 0);
        vectorOp((subtract ? 0xf8 : 0xfc) + size, 2, 1); // wrapping subtraction/addition
        const uint8_t add = sign ? 0xec : 0xdc, sub = sign ? 0xe8 : 0xd8;
        vectorOp((subtract ? sub : add) + size, 0, 1);
        // A saturated lane differs from its wrapping result. OR the sticky
        // QC bit, restricting the equality check to lane zero in scalar forms.
        vectorOp(0x74 + size, 2, 0);
        bytes({0x66, 0x0f, 0xd7, 0xc2}); // pmovmskb eax,xmm2
        if (scalar) {
            const uint8_t mask = (1u << (1u << size)) - 1;
            bytes({0x83, 0xe0, mask, 0x83, 0xf8, mask}); // and eax,mask; cmp eax,mask
        } else {
            bytes({0x3d}); // The inactive half of narrow inputs is already zero.
            constant(0xffff, 4);
        }
        bytes({0x0f, 0x95, 0xc0, 0x0f, 0xb6, 0xc0, 0xc1, 0xe0, 27});
        memory(0x09, 0, offsetof(State, fpsr), false);
        if (scalar) {
            const auto discard = uint8_t(16 - (1u << size));
            bytes({0x66, 0x0f, 0x73, 0xf8, discard}); // pslldq xmm0
            bytes({0x66, 0x0f, 0x73, 0xd8, discard}); // psrldq xmm0
        }
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool absoluteDifference(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        if (!(word & (1u << 29)) || !(word & (1u << 10)) || size > 1) return false;
        const bool wide = word & (1u << 30);
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, wide, true);
        vectorOp(0x6f, 2, 0);
        vectorOp(0xd8 + size, 0, 1); // psubusb/w
        vectorOp(0xd8 + size, 1, 2);
        vectorOp(0xeb, 0, 1);
        if (word & (1u << 11)) {
            vectorState(1, word & 31, wide, true);
            vectorOp(0xfc + size, 0, 1);
        }
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool vectorTableLookup(uint32_t word) {
        if ((word & 0x7000) || !__builtin_cpu_supports("ssse3")) return false;
        const bool wide = word & (1u << 30);
        vectorState(0, word >> 5 & 31, true, true);
        vectorState(1, word >> 16 & 31, wide, true);
        move(0x10101010, 0, false);
        bytes({0x66,0x0f,0x6e,0xd0,0x66,0x0f,0x70,0xd2,0});
        vectorOp(0x64, 2, 1); // 16 > signed index; indices >=128 already have the shuffle zero bit
        bytes({0x66,0x0f,0x38,0x00,0xc1}); // pshufb
        vectorOp(0xdb, 0, 2);
        if (!wide) vectorRegister(0xf3,0x7e,0,0);
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool widenPairBytes(uint32_t word) {
        if ((word >> 22 & 3) || !__builtin_cpu_supports("ssse3")) return false;
        const bool wide = word & (1u << 30);
        vectorState(0, word >> 5 & 31, wide, true);
        move(0x01010101, 0, false);
        bytes({0x66,0x0f,0x6e,0xc8,0x66,0x0f,0x70,0xc9,0}); // sixteen byte weights of one
        const bool sign = !(word & (1u << 29));
        bytes({0x66,0x0f,0x38,0x04,uint8_t(sign ? 0xc8 : 0xc1)}); // pmaddubsw
        const unsigned result = sign ? 1 : 0;
        if (word & (1u << 14)) {
            vectorState(2, word & 31, wide, true);
            vectorOp(0xfd, result, 2);
        }
        vectorState(result, word & 31, true, false);
        return true;
    }
    void vectorWidenShift(uint32_t word) {
        const unsigned imm = word >> 16 & 63;
        const unsigned size = std::bit_width(imm) - 4; // 0, 1, 2 for 8-, 16-, 32-bit inputs
        const unsigned shift = imm - (8u << size);
        vectorState(0, word >> 5 & 31, true, true);
        widenLanes(0, size, !(word & (1u << 29)), word >> 30 & 1);
        if (shift) bytes({0x66, 0x0f, uint8_t(0x71 + size), 0xf0, uint8_t(shift)});
        vectorState(0, word & 31, true, false);
    }
    bool pairAdd(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const bool wide = word >> 30 & 1, scalar = word & (1u << 28);
        if (size < 3 && (size == 0 || !__builtin_cpu_supports("ssse3"))) return false;
        vectorState(0, word >> 5 & 31, wide, true);
        if (!scalar) vectorState(1, word >> 16 & 31, wide, true);
        if (size == 3) {
            if (scalar) {
                vectorRegister(0x66, 0x6f, 1, 0);
                bytes({0x66, 0x0f, 0x73, 0xd9, 8}); // psrldq xmm1,8
                vectorOp(0xd4, 0, 1);
                vectorRegister(0xf3, 0x7e, 0, 0); // movq: upper 64 bits are zero
            } else {
                vectorRegister(0x66, 0x6f, 2, 0);
                vectorOp(0x6c, 0, 1); // low qwords of the two operands
                vectorOp(0x6d, 2, 1); // high qwords
                vectorOp(0xd4, 0, 2);
            }
        } else {
            if (!wide) {
                vectorOp(0x6c, 0, 1);
                vectorOp(0xef, 1, 1);
            }
            bytes({0x66, 0x0f, 0x38, uint8_t(size == 1 ? 0x01 : 0x02), 0xc1}); // phaddw/d
        }
        vectorState(0, word & 31, true, false);
        return true;
    }
    void sumUnsignedBytes(uint32_t word) {
        const bool wide = word >> 30 & 1;
        vectorState(0, word >> 5 & 31, wide, true);
        vectorOp(0xef, 1, 1);
        vectorOp(0xf6, 0, 1); // psadbw against zero sums eight lanes per half
        if (wide) {
            vectorRegister(0x66, 0x6f, 1, 0);
            bytes({0x66, 0x0f, 0x73, 0xd9, 8}); // psrldq xmm1,8
            vectorOp(0xd4, 0, 1);
            vectorRegister(0xf3, 0x7e, 0, 0);
        }
        if (word & (1u << 15)) {
            bytes({0x66, 0x0f, 0x71, 0xf0, 8, 0x66, 0x0f, 0x71, 0xd0, 8}); // ADDV truncates to a byte.
        }
        vectorState(0, word & 31, true, false);
    }
    void vectorExtract(uint32_t word) {
        const bool wide = word >> 30 & 1;
        const uint8_t offset = word >> 11 & 15;
        vectorState(0, word >> 5 & 31, wide, true);
        if (offset) {
            vectorState(1, word >> 16 & 31, wide, true);
            bytes({0x66, 0x0f, 0x73, 0xd8, offset}); // psrldq xmm0
            bytes({0x66, 0x0f, 0x73, 0xf9, uint8_t((wide ? 16 : 8) - offset)}); // pslldq xmm1
            vectorOp(0xeb, 0, 1);
            if (!wide) vectorRegister(0xf3, 0x7e, 0, 0);
        }
        vectorState(0, word & 31, true, false);
    }
    bool vectorAbsNeg(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const bool neg = word & (1u << 29);
        if (!neg && size == 3) return false;
        const bool wide = (word & (1u << 30)) && !(word & (1u << 28));
        vectorState(0, word >> 5 & 31, wide, true);
        vectorOp(0xef, 1, 1);
        constexpr uint8_t subtract[] = {0xf8, 0xf9, 0xfa, 0xfb};
        if (neg) {
            vectorOp(subtract[size], 1, 0);
        } else {
            vectorOp(0x64 + size, 1, 0); // sign mask = (0 > lane)
            vectorOp(0xef, 0, 1);
            vectorOp(subtract[size], 0, 1);
        }
        vectorState(neg ? 1 : 0, word & 31, true, false);
        return true;
    }
    void storeNarrowVector(uint32_t word, unsigned scalarBits) {
        if (scalarBits) {
            // The packed word/dword paths still contain results for the
            // other lanes. A scalar destination clears everything above it.
            if (scalarBits < 32) {
                const auto discard = uint8_t(16 - scalarBits / 8);
                bytes({0x66, 0x0f, 0x73, 0xf8, discard}); // pslldq xmm0
                bytes({0x66, 0x0f, 0x73, 0xd8, discard}); // psrldq xmm0
            }
            vectorState(0, word & 31, true, false);
        } else if (word & (1u << 30)) {
            // The 2 form preserves Vd's lower half, including when Vd == Vn.
            bytes({0x66, 0x0f, 0xd6, 0x87});
            constant(vectorOffset(word & 31) + 8, 4);
        } else {
            vectorRegister(0xf3, 0x7e, 0, 0);
            vectorState(0, word & 31, true, false);
        }
    }
    bool vectorNarrow(uint32_t word, Opcode opcode) {
        const bool shifting = opcode != Opcode::VectorSaturatingNarrow;
        const bool saturating = opcode != Opcode::VectorNarrowShift;
        const bool scalar = !shifting && (word & (1u << 28));
        const unsigned imm = word >> 16 & 63;
        const unsigned bits = shifting ? std::bit_floor(imm) : 8u << (word >> 22 & 3);
        if (bits != 8 && bits != 16 && bits != 32) return false;
        const unsigned sourceBits = bits * 2, shift = shifting ? sourceBits - imm : 0;
        const bool round = shifting && (word & 0x800);
        const bool signedResult = saturating && !(word & (1u << 29));
        const bool signedToUnsigned = shifting ? (word & 0xbf80fc00) == 0x2f008400 ||
                                                 (word & 0xbf80fc00) == 0x2f008c00
                                               : !(word & (1u << 14));
        const bool signedSource = saturating && (signedResult || signedToUnsigned);
        if (bits == 32) {
            // SSE2 has no saturating qword pack. Handle each lane with
            // integer operations and keep the quotient and rounding bit
            // separate so adding the bias cannot overflow.
            for (unsigned lane = 0; lane < (scalar ? 1u : 2u); ++lane) {
                memory(0x8b, 0, vectorOffset(word >> 5 & 31) + lane * 8, true);
                if (round) {
                    binary(0x89, true, 1, 0); // mov rcx,rax
                    this->shift(5, shift - 1, true);
                    bytes({0x83, 0xe1, 1});
                }
                this->shift(signedSource ? 7 : 5, shift, true, 0);
                if (round) binary(0x01, true);
                if (saturating) {
                    binary(0x89, true, 8, 0); // mov r8,rax: full quotient
                    if (signedResult) {
                        move(INT32_MAX, 2, false);
                        binary(0x39, true, 0, 2);
                        bytes({0x48, 0x0f, 0x4f, 0xc2}); // cmovg rax,rdx
                        move(uint64_t(int64_t(INT32_MIN)), 2);
                        binary(0x39, true, 0, 2);
                        bytes({0x48, 0x0f, 0x4c, 0xc2}); // cmovl rax,rdx
                    } else {
                        if (signedSource) {
                            bytes({0x31, 0xd2}); // xor edx,edx
                            binary(0x39, true, 0, 2);
                            bytes({0x48, 0x0f, 0x4c, 0xc2});
                        }
                        move(UINT32_MAX, 2, false);
                        binary(0x39, true, 0, 2);
                        bytes({0x48, 0x0f, 0x47, 0xc2}); // cmova rax,rdx
                    }
                    binary(0x39, true, 0, 8);
                    bytes({0x0f, 0x95, 0xc1, 0x0f, 0xb6, 0xc9, 0xc1, 0xe1, 27});
                    memory(0x09, 1, offsetof(State, fpsr), false);
                }
                vectorRegister(0x66, 0x6e, lane, 0); // movd xmm0/1,eax
            }
            if (!scalar) vectorOp(0x62, 0, 1); // punpckldq: the two narrow dwords
            storeNarrowVector(word, scalar ? bits : 0);
            return true;
        }
        // Unsigned dword packing and unsigned min need SSE4.1. Signed packs
        // and signed-word to unsigned-byte packs use the baseline SSE2 path.
        if ((!signedSource || (bits == 16 && !signedResult)) &&
            !__builtin_cpu_supports("sse4.1")) return false;
        vectorState(0, word >> 5 & 31, true, true);
        const uint8_t shiftOp = bits == 8 ? 0x71 : 0x72;
        if (round) {
            // Shift the quotient and the rounding bit separately: adding the
            // bias in the source width would overflow at its largest values.
            vectorOp(0x6f, 1, 0);
            bytes({0x66, 0x0f, shiftOp, 0xd1, uint8_t(shift - 1)});
            vectorOp(0x76, 2, 2);
            bytes({0x66, 0x0f, shiftOp, 0xd2, uint8_t(sourceBits - 1)});
            vectorOp(0xdb, 1, 2);
        }
        if (shifting)
            bytes({0x66, 0x0f, shiftOp, uint8_t(signedSource ? 0xe0 : 0xd0), uint8_t(shift)});
        if (round) vectorOp(bits == 8 ? 0xfd : 0xfe, 0, 1);
        if (saturating) vectorOp(0x6f, 3, 0); // original quotient for FPSR.QC
        if (!signedSource) {
            vectorOp(0x76, 2, 2);
            bytes({0x66, 0x0f, shiftOp, 0xd2, uint8_t(bits)});
            if (saturating) {
                // PACKUS* reads signed inputs. Clamp the unsigned quotient
                // first so large positive values cannot be mistaken for <0.
                bytes({0x66, 0x0f, 0x38, uint8_t(bits == 8 ? 0x3a : 0x3b), 0xc2});
            } else vectorOp(0xdb, 0, 2);
        }
        if (signedResult) vectorOp(bits == 8 ? 0x63 : 0x6b, 0, 0);
        else if (bits == 8) vectorOp(0x67, 0, 0);
        else bytes({0x66, 0x0f, 0x38, 0x2b, 0xc0}); // packusdw
        if (saturating) {
            // Widen the packed result and compare with the full quotient.
            // Any changed lane sets the sticky cumulative-saturation bit.
            vectorOp(0x6f, 2, 0);
            vectorOp(0xef, 1, 1);
            if (signedResult) vectorOp(bits == 8 ? 0x64 : 0x65, 1, 0);
            vectorOp(bits == 8 ? 0x60 : 0x61, 2, 1);
            vectorOp(bits == 8 ? 0x75 : 0x76, 2, 3);
            bytes({0x66, 0x0f, 0xd7, 0xc2}); // pmovmskb eax,xmm2
            // For a scalar instruction only the first source lane can set QC.
            const unsigned compared = scalar ? (1u << (sourceBits / 8)) - 1 : 0xffff;
            if (scalar) bytes({0x83, 0xe0, uint8_t(compared)}); // and eax, compare mask
            bytes({0x3d}); constant(compared, 4);
            bytes({0x0f, 0x95, 0xc0, 0x0f, 0xb6, 0xc0, 0xc1, 0xe0, 27});
            memory(0x09, 0, offsetof(State, fpsr), false);
        }
        storeNarrowVector(word, scalar ? bits : 0);
        return true;
    }
    void vectorConstant32(unsigned xmm, uint32_t value) {
        move(value, 0, false);
        vectorOp(0x6e, xmm, 0); // movd xmm,eax
        vectorRegister(0x66, 0x70, xmm, xmm); bytes({0}); // broadcast low dword
    }
    void vectorLaneSignBits(unsigned xmm, unsigned size) {
        constexpr uint32_t masks[] = {0x80808080, 0x80008000, 0x80000000};
        vectorConstant32(xmm, masks[size]);
    }
    void shiftByteLanes(bool left, bool sign, bool round, uint8_t amount) {
        if (left) {
            for (unsigned bit = 0; bit < amount; ++bit) vectorOp(0xfc, 0, 0); // paddb
            return;
        }
        // SSE2 has no byte right shift. Extend both halves to words so the
        // rounding bias fits even when the input byte is at its maximum.
        vectorOp(0xef, 2, 2);
        if (sign) vectorOp(0x64, 2, 0); // pcmpgtb: sign extension
        vectorOp(0x6f, 1, 0);
        vectorOp(0x60, 0, 2); // punpcklbw
        vectorOp(0x68, 1, 2); // punpckhbw
        if (round) {
            vectorConstant32(2, 0x00010001u << (amount - 1));
            vectorOp(0xfd, 0, 2);
            vectorOp(0xfd, 1, 2);
        }
        const uint8_t shift = sign ? 0xe0 : 0xd0;
        bytes({0x66, 0x0f, 0x71, shift, amount});
        bytes({0x66, 0x0f, 0x71, uint8_t(shift + 1), amount});
        vectorOp(sign ? 0x63 : 0x67, 0, 1); // packsswb / packuswb
    }
    bool vectorImmediateShift(uint32_t word) {
        const bool sli = (word & 0xaf80fc00) == 0x2f005400;
        const bool sri = (word & 0xaf80fc00) == 0x2f004400;
        const unsigned imm = word >> 16 & 127, bits = std::bit_floor(imm);
        const bool wide = (word & (1u << 30)) && !(word & (1u << 28));
        const bool left = sli || (!sri && (word & (1u << 14)));
        const bool sign = !(word & (1u << 29));
        const uint8_t amount = left ? imm - bits : 2 * bits - imm;
        const uint8_t shiftOp = bits <= 16 ? 0x71 : bits == 32 ? 0x72 : 0x73;
        if (sli || sri) {
            static const bool disabled = std::getenv("MINE_ARM64_NO_SHIFT_INSERT") != nullptr;
            if (disabled) return false;
            vectorState(0, sri && amount == bits ? (word & 31) : (word >> 5 & 31), wide, true);
            if (amount && amount < bits) {
                vectorState(1, word & 31, wide, true);
                if (bits == 8) {
                    // Shift words, then discard bits that crossed byte boundaries.
                    const uint8_t replace = sli ? uint8_t(0xffu << amount) : uint8_t(0xffu >> amount);
                    vectorConstant32(2, replace * 0x01010101u);
                } else {
                    vectorOp(0x76, 2, 2); // all ones
                    bytes({0x66, 0x0f, shiftOp, uint8_t(sli ? 0xf2 : 0xd2), amount});
                }
                bytes({0x66, 0x0f, shiftOp, uint8_t(sli ? 0xf0 : 0xd0), amount});
                if (bits == 8) vectorOp(0xdb, 0, 2); // discard cross-byte spill
                vectorOp(0xdf, 2, 1); // retained destination bits
                vectorOp(0xeb, 0, 2);
            }
            vectorState(0, word & 31, true, false);
            return true;
        }
        vectorState(0, word >> 5 & 31, wide, true);
        const bool round = !left && (word & (1u << 13));
        if (bits > 8 && round) {
            // Extract the last discarded bit before shifting, so rounding
            // still works when adding a rounding bias to a full lane would overflow.
            vectorOp(0x6f, 2, 0);
            bytes({0x66, 0x0f, shiftOp, 0xf2, uint8_t(bits - amount)});
            bytes({0x66, 0x0f, shiftOp, 0xd2, uint8_t(bits - 1)});
        }
        if (bits == 8) {
            shiftByteLanes(left, sign, round, amount);
        } else if (!left && sign && bits == 64) {
            vectorRegister(0x66, 0x70, 1, 0); bytes({0xf5}); // pshufd: each qword's high dword
            bytes({0x66, 0x0f, 0x72, 0xe1, 31}); // psrad xmm1,31: qword sign masks
            bytes({0x66, 0x0f, 0x73, 0xd0, amount});
            bytes({0x66, 0x0f, 0x73, 0xf1, uint8_t(64 - amount)});
            vectorOp(0xeb, 0, 1);
        } else {
            bytes({0x66, 0x0f, shiftOp, uint8_t(left ? 0xf0 : sign ? 0xe0 : 0xd0), amount});
        }
        const uint8_t addOp = bits == 8 ? 0xfc : bits == 16 ? 0xfd : bits == 32 ? 0xfe : 0xd4;
        if (bits > 8 && round) vectorOp(addOp, 0, 2);
        if (!left && (word & (1u << 12))) {
            vectorState(1, word & 31, wide, true);
            vectorOp(addOp, 0, 1);
        }
        vectorState(0, word & 31, true, false);
        return true;
    }
    bool vectorInteger(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const bool addSub = (word & 0xfc00) == 0x8400;
        const bool minMax = (word & 0xf400) == 0x6400;
        const bool subtract = word & (1u << 29);
        if (!addSub && !minMax && size != 1) return false;
        const bool wide = (word & (1u << 30)) && !(word & (1u << 28));
        vectorState(0, word >> 5 & 31, wide, true);
        vectorState(1, word >> 16 & 31, wide, true);
        unsigned out = 0;
        if (minMax) {
            const bool sign = !(word & (1u << 29)), minimum = word & 0x800;
            if (!sign && size == 0) vectorOp(minimum ? 0xda : 0xde, 0, 1);
            else if (sign && size == 1) vectorOp(minimum ? 0xea : 0xee, 0, 1);
            else {
                if (!__builtin_cpu_supports("sse4.1")) return false;
                const uint8_t op = sign ? (size == 0 ? 0x38 : 0x39) : (size == 1 ? 0x3a : 0x3b);
                bytes({0x66, 0x0f, 0x38, uint8_t(minimum ? op : op + 4), 0xc1});
            }
        } else if (addSub) {
            constexpr uint8_t add[] = {0xfc, 0xfd, 0xfe, 0xd4};
            constexpr uint8_t sub[] = {0xf8, 0xf9, 0xfa, 0xfb};
            vectorOp(subtract ? sub[size] : add[size], 0, 1);
        } else {
            vectorOp(0xd5, 0, 1); // pmullw
            if ((word & 0xfc00) == 0x9400) {
                vectorState(1, word & 31, wide, true);
                vectorOp(subtract ? 0xf9 : 0xfd, 1, 0);
                out = 1;
            }
        }
        vectorState(out, word & 31, true, false);
        return true;
    }
    bool vectorCompare(uint32_t word) {
        const unsigned size = word >> 22 & 3;
        const auto comparison = *decodeLaneComparison(word);
        if (size == 3) return false;
        const bool wide = word >> 30 & 1;
        vectorState(0, word >> 5 & 31, wide, true);
        if (word & 0x400) vectorState(1, word >> 16 & 31, wide, true);
        else vectorOp(0xef, 1, 1); // pxor xmm1,xmm1
        unsigned left = 0, right = 1;
        const bool higher = comparison == LaneComparison::Higher;
        const bool higherSame = comparison == LaneComparison::HigherSame;
        bool invert = false;
        if (size == 0 && (higher || higherSame)) {
            // PMAXUB gives the right operand exactly when left <= right.
            // For >= compare against the original left operand instead.
            if (higherSame) std::swap(left, right);
            vectorOp(0xde, left, right);
            vectorOp(0x74, left, right);
            invert = higher;
        } else {
            if (higher || higherSame) {
                vectorLaneSignBits(2, size);
                vectorOp(0xef, 0, 2);
                vectorOp(0xef, 1, 2);
            }
            if (comparison == LaneComparison::Less || comparison == LaneComparison::GreaterEqual || higherSame)
                std::swap(left, right);
            if (comparison == LaneComparison::Test) {
                vectorOp(0xdb, left, right); // pand
                vectorOp(0xef, right, right);
            }
            const bool equal = comparison == LaneComparison::Equal || comparison == LaneComparison::Test;
            vectorOp((equal ? 0x74 : 0x64) + size, left, right); // pcmpeq or pcmpgt
            invert = comparison == LaneComparison::GreaterEqual || comparison == LaneComparison::LessEqual ||
                     comparison == LaneComparison::Test || higherSame;
        }
        if (invert) {
            vectorOp(0x76, 2, 2); // all ones
            vectorOp(0xef, left, 2);
        }
        if (!wide) vectorRegister(0xf3, 0x7e, left, left);
        vectorState(left, word & 31, true, false);
        return true;
    }
    void vectorLogical(uint32_t word) {
        const unsigned target = word & 31, first = word >> 5 & 31, second = word >> 16 & 31;
        const unsigned op = ((word >> 29 & 1) << 2) | (word >> 22 & 3);
        const bool wide = word >> 30 & 1;
        vectorState(0, first, wide, true);
        if ((word & 0xbffffc00) == 0x2e205800) {
            vectorOp(0x76, 1, 1); // all ones
            vectorOp(0xef, 0, 1);
            if (!wide) vectorRegister(0xf3,0x7e,0,0);
            vectorState(0, target, true, false);
            return;
        }
        vectorState(1, second, wide, true);
        switch (op) {
        case 0: vectorOp(0xdb, 0, 1); break; // pand
        case 1: vectorOp(0xdf, 1, 0); break; // pandn
        case 2: vectorOp(0xeb, 0, 1); break; // por
        case 3: // ORN
            vectorOp(0x76, 2, 2); // pcmpeqd xmm2,xmm2
            vectorOp(0xef, 1, 2); // pxor
            vectorOp(0xeb, 0, 1);
            break;
        case 4: vectorOp(0xef, 0, 1); break;
        case 5: // BSL = b ^ ((a ^ b) & old)
            vectorState(2, target, wide, true);
            vectorOp(0xef, 0, 1);
            vectorOp(0xdb, 0, 2);
            vectorOp(0xef, 0, 1);
            break;
        case 6: // BIT = old ^ ((a ^ old) & b)
            vectorState(2, target, wide, true);
            vectorOp(0xef, 0, 2);
            vectorOp(0xdb, 0, 1);
            vectorOp(0xef, 0, 2);
            break;
        case 7: // BIF = a ^ ((old ^ a) & b)
            vectorState(2, target, wide, true);
            vectorOp(0xef, 2, 0);
            vectorOp(0xdb, 2, 1);
            vectorOp(0xef, 0, 2);
            break;
        }
        if (!wide && op == 3) vectorRegister(0xf3, 0x7e, 0, 0); // clear the upper half of Dd
        vectorState(op == 1 ? 1 : 0, target, true, false);
    }
    void scalarFPBits(uint32_t word, unsigned operation) {
        const bool wide = word >> 22 & 1;
        const unsigned source = word >> 5 & 31, target = word & 31;
        memory(0x8b, 0, vectorOffset(source), wide);
        if (operation) {
            const uint64_t sign = uint64_t{1} << (wide ? 63 : 31);
            logicalImmediate(operation == 1 ? 0 : 2, operation == 1 ? ~sign : sign, wide);
        }
        memory(0x89, 0, vectorOffset(target), true);
        bytes({0x31, 0xc0});
        memory(0x89, 0, vectorOffset(target) + sizeof(uint64_t), true);
    }
    bool scalarFPRound(uint32_t word, unsigned kind) {
        if (!__builtin_cpu_supports("sse4.1")) return false;
        const bool wide = word & (1u << 22);
        constexpr uint8_t directions[] = {0, 2, 1, 3}; // Nearest, plus, minus, zero.
        vectorOp(0x57, 0, 0); // xorpd xmm0,xmm0: scalar writes clear all upper lanes.
        bytes({0x66, 0x0f, 0x3a, uint8_t(wide ? 0x0b : 0x0a), 0x87}); // ROUNDSD/ROUNDSS xmm0,[rdi+Vn]
        constant(vectorOffset(word >> 5 & 31), 4);
        bytes({uint8_t(8 | directions[kind - 8])}); // Suppress precision exception.
        vectorState(0, word & 31, true, false);
        return true;
    }
    void scalarFloatingImmediate(uint32_t word) {
        const bool wide = word >> 22 & 1;
        const auto destination = vectorOffset(word & 31);
        move(expandFloatImmediate(uint8_t(word >> 13), wide), 0, wide);
        memory(0x89, 0, destination, true);
        memory(0xc7, 0, destination + sizeof(uint64_t), true); // mov qword [rdi+offset], 0
        constant(0, 4);
    }
    // Host helpers take State in rdi. Save the reserved caller-saved
    // registers and align the host stack before emitting other arguments.
    template<class Arguments> void callStateHelper(uintptr_t helper, Arguments arguments) {
        const bool pad = savedRegisters_.size() % 2 == 0;
        bytes({0x57});        // push rdi
        bytes({0x41, 0x51});   // push r9 (checked memory ranges)
        bytes({0x41, 0x52});   // push r10 (loop budget)
        bytes({0x41, 0x53});   // push r11 (may hold a resident guest register)
        if (pad) bytes({0x55}); // push rbp
        arguments();
        move(helper, 11, true); // movabs r11, helper
        bytes({0x41, 0xff, 0xd3}); // call r11
        if (pad) bytes({0x5d}); // pop rbp
        bytes({0x41, 0x5b}); // pop r11
        bytes({0x41, 0x5a}); // pop r10
        bytes({0x41, 0x59}); // pop r9
        bytes({0x5f}); // pop rdi
    }
    void authenticateAddress(uint64_t pc, uint32_t word, uintptr_t helper) {
        callStateHelper(helper, [&] { move(word, 6, false); });
        bytes({0x48, 0x85, 0xc0}); // test rax, rax
        instructionFailures.emplace_back(forwardJump(0x84), pc);
    }
    bool authenticatedLoad(uint64_t pc, uint32_t word) {
        const unsigned base = word >> 5 & 31, target = word & 31;
        const bool writeback = word & (1u << 11);
        if (writeback && base != 31 && target == base) return false;
        authenticateAddress(pc, word, reinterpret_cast<uintptr_t>(&Cpu::nativeAuthenticatedLoadBase));
        if (base == 31) {
            bytes({0xa8, 0x0f}); // test al, 15
            instructionFailures.emplace_back(forwardJump(0x85), pc);
        }
        offsetAddress(authenticatedLoadOffset(word));
        guardMemory(pc, true, 8);
        transfer(target, 3, 1);
        if (writeback) store(0, base, true);
        return true;
    }
    void callReservationHelper(uintptr_t helper, unsigned width, bool store) {
        callStateHelper(helper, [&] {
            bytes({0x48, 0x89, 0xc6}); // mov rsi, range-checked address in rax
            move(width, store ? 1 : 2, false);
        });
    }
    bool atomic(uint64_t pc, uint32_t word) {
        const bool compare = (word & 0x3fa07c00) == 0x08a07c00;
        const bool exchange = (word & 0x3f20fc00) == 0x38208000;
        // Single-register exclusive pairs run natively: LDXR records the
        // reservation through a helper call. As in the interpreter, reserving
        // and committing need exclusive execution access so another processor
        // cannot change memory between the load/check and reservation update.
        if (!compare && !exchange && (word & 0x3fa07c00) == 0x08007c00) {
            const unsigned size = word >> 30, count = 1u << size;
            const unsigned base = word >> 5 & 31, destination = word & 31, status = word >> 16 & 31;
            const bool read = word & (1u << 22);
            if (fusedExclusive.active && base == fusedExclusive.base && size == fusedExclusive.size) {
                // The recognized read-modify-write pair compiles to one native
                // LOCK CMPXCHG, the LSE CAS contract: no guest reservation is
                // recorded, so the hot uncontended path never takes the
                // exclusive lease. The old value rides in xmm5 between the
                // pair; the selection pass only admits operations that
                // neither touch xmm5 nor rewrite the base register.
                load(0, base, true, true);
                if (size) {
                    bytes({0x48, 0xa9}); // test rax, imm32
                    constant(count - 1, 4);
                    instructionFailures.emplace_back(forwardJump(0x85), pc);
                }
                guardMemory(pc, true, count);
                if (read) {
                    // LDXR: plain range-checked load; stash the old value for
                    // the paired compare-exchange.
                    transfer(destination, size, 1);
                    load(0, destination, size == 3);
                    bytes({0x66, 0x48, 0x0f, 0x6e, 0xe8}); // movq xmm5, rax
                    return true;
                }
                // STXR: LOCK CMPXCHG with the stashed old value as expected.
                // guardMemory's reservation check still bails to the checked
                // path while any guest LDXR reservation is live.
                guardMemory(pc, false, count);
                bytes({0x48, 0x89, 0xc1});                // rcx = checked address
                bytes({0x66, 0x48, 0x0f, 0x7e, 0xe8});     // movq rax, xmm5 (expected)
                load(2, destination, size == 3);           // rdx = stored guest value
                if (size == 1) bytes({0x66});
                bytes({0xf0});                             // LOCK CMPXCHG is at least as strong as every ARM ordering
                if (size == 3) bytes({0x48});
                bytes({0x0f, uint8_t(size ? 0xb1 : 0xb0), 0x11}); // cmpxchg [rcx], rdx
                // ARM STXR: 0 on success, 1 on failure. cmpxchg sets ZF on
                // success, so setne yields exactly the ARM status encoding.
                bytes({0x0f, 0x95, 0xc1});                 // setne cl
                bytes({0x0f, 0xb6, 0xc9});                 // movzx ecx, cl
                store(1, status);
                return true;
            }
            if (read && status != 31) return false;
            requiresExclusive = true;
            load(0, base, true, true);
            // ARM exclusive pairs require natural alignment; bail before the
            // helpers touch memory when the address is unaligned.
            if (size) {
                bytes({0x48, 0xa9}); // test rax, imm32
                constant(count - 1, 4);
                instructionFailures.emplace_back(forwardJump(0x85), pc);
            }
            guardMemory(pc, true, count);
            if (read) {
                callReservationHelper(reinterpret_cast<uintptr_t>(&Cpu::reservationLoad), count, false);
                store(0, destination);
                return true;
            }
            // STXR itself validates and clears overlapping reservations.
            guardMemory(pc, false, count, false);
            load(2, destination, true); // rdx = stored guest value
            callReservationHelper(reinterpret_cast<uintptr_t>(&Cpu::reservationStore), count, true);
            store(0, status);
            return true;
        }
        if (!compare && !exchange) return false;
        // LSE CAS/SWP use native LOCK CMPXCHG / XCHG which are safe under a
        // shared execution lease: guardMemory already checks reservations_ and
        // bails if an LDXR/STXR pair is active, and executeParallelBlock checks
        // exclusiveWaiters_ so a spinning LSE loop yields promptly to writers.
        const unsigned size = word >> 30, count = 1u << size;
        const unsigned base = word >> 5 & 31, source = word >> 16 & 31, target = word & 31;
        load(0, base, true, true);
        // ARM atomics require natural alignment even though x86 permits an
        // unaligned locked access. Exit before touching memory in that case.
        if (size) {
            bytes({0x48, 0xa9}); // test rax, imm32
            constant(count - 1, 4);
            instructionFailures.emplace_back(forwardJump(0x85), pc);
        }
        guardMemory(pc, true, count);
        guardMemory(pc, false, count);
        bytes({0x48, 0x89, 0xc2}); // rdx = checked address, before register aliases are written
        if (compare) {
            load(0, source, size == 3);
            load(1, target, size == 3);
            if (size == 1) bytes({0x66});
            bytes({0xf0}); // LOCK CMPXCHG is at least as strong as every CAS ordering
            if (size == 3) bytes({0x48});
            bytes({0x0f, uint8_t(size ? 0xb1 : 0xb0), 0x0a});
            if (size < 2) bytes({0x0f, uint8_t(size ? 0xb7 : 0xb6), 0xc0});
            store(0, source);
        } else {
            load(1, source, size == 3);
            if (size == 1) bytes({0x66});
            if (size == 3) bytes({0x48});
            bytes({uint8_t(size ? 0x87 : 0x86), 0x0a}); // memory XCHG is implicitly locked
            if (size < 2) bytes({0x0f, uint8_t(size ? 0xb7 : 0xb6), 0xc1});
            else {
                if (size == 3) bytes({0x48});
                bytes({0x89, 0xc8});
            }
            store(0, target);
        }
        // Guest NZCV lives in State, independent of the host atomic flags.
        // mayStore (set by the write guard) keeps active guest LDXR/STXR
        // reservations on the existing serialized interpreter path.
        return true;
    }
    void finishFallbacks(uint64_t blockStart) {
        auto returnToInterpreter = [&](uint64_t pc) {
            move(pc, 0);
            memory(0x89, 0, offsetof(State, pc), true);
            // Only a guard miss needs the containing block's address.
            move(blockStart, 0);
            memory(0x89, 0, offsetof(State, blockStart), true);
            finishRegisters();
            bytes({0x31, 0xc0, 0xc3}); // xor eax,eax; ret
        };
        for (const auto &failure : failures) {
            patchJump(failure.primaryStart, code.size());
            patchJump(failure.primaryEnd, code.size());
            for (size_t index = 1; index < std::tuple_size_v<DataRanges::Cache>; ++index) {
                const auto range = failure.range + index * sizeof(CheckedRange);
                const auto start = compareStart(range);
                bytes({0x49, 0x3b, 0x49, uint8_t(range + offsetof(CheckedRange, end))});
                patchJump(forwardJump(0x86), failure.resume); // jbe: range contains the whole access
                patchJump(start, code.size());
            }
            // A page selects a previously validated range. Check its exact
            // endpoints because distinct allocations can occupy the same page.
            bytes({0x48, 0x89, 0xc2, 0x48, 0xc1, 0xea, uint8_t(DataRanges::pageShift)}); // rdx = rax >> 12
            bytes({0x83, 0xe2, uint8_t(std::tuple_size_v<DataRanges::Pages> - 1), 0x48, 0xc1, 0xe2, 4});
            bytes({0x49, 0x8d, 0x94, 0x11}); // lea rdx,[r9+rdx+disp32]
            constant(failure.range == offsetof(DataRanges, read) ? offsetof(DataRanges, readPages)
                                                                : offsetof(DataRanges, writePages), 4);
            bytes({0x48, 0x3b, 0x02}); // cmp rax,[rdx]
            auto before = forwardJump(0x82);
            bytes({0x48, 0x3b, 0x4a, 8}); // cmp rcx,[rdx+8]
            patchJump(forwardJump(0x86), failure.resume);
            patchJump(before, code.size());
            patchJump(failure.overflow, code.size());
            returnToInterpreter(failure.pc);
        }
        for (const auto &[branch, pc] : instructionFailures) {
            patchJump(branch, code.size());
            returnToInterpreter(pc);
        }
    }

  private:
    struct Fallback {
        size_t overflow, primaryStart, primaryEnd, resume;
        uint64_t pc;
        size_t range;
    };
    std::vector<Fallback> failures;
    std::vector<std::pair<size_t, uint64_t>> instructionFailures;
    std::array<unsigned, 32> residentRegisters_{};
    std::array<bool, 32> residentWritten_{};
    std::vector<unsigned> savedRegisters_;
    uint64_t loopPC = 0;
    size_t loopStart = 0;
    void registerMove(unsigned target, unsigned source, bool wide) {
        const auto rex = uint8_t(0x40 | (wide ? 8 : 0) | (source >= 8 ? 4 : 0) | (target >= 8 ? 1 : 0));
        if (rex != 0x40) bytes({rex});
        bytes({0x89, uint8_t(0xc0 | ((source & 7) << 3) | (target & 7))});
    }
    void finishRegisters() {
        // The interpreter, host callbacks and asynchronous state readers see
        // a complete architectural state at every dispatcher exit. A failed
        // memory guard reaches this path before executing its instruction.
        // Skip writing back resident registers that are read-only in this block.
        for (unsigned guest = 0; guest < residentRegisters_.size(); ++guest)
            if (const auto host = residentRegisters_[guest])
                if (residentWritten_[guest])
                    memory(0x89, host, offset(guest), true);
        for (auto host = savedRegisters_.rbegin(); host != savedRegisters_.rend(); ++host)
            bytes({0x41, uint8_t(0x58 + (*host & 7))});
    }
    size_t forwardJump(uint8_t condition) {
        bytes({0x0f, condition});
        return relativeOffset();
    }
    size_t relativeOffset() {
        size_t offset = code.size();
        constant(0, 4);
        return offset;
    }
    void patchJump(size_t offset, size_t target) {
        uint32_t displacement = uint32_t(int64_t(target) - int64_t(offset + 4));
        for (unsigned i = 0; i < 4; ++i)
            code[offset + i] = uint8_t(displacement >> (8 * i));
    }
    void offsetAddress(int32_t delta) {
        if (delta > 0) addImmediate(delta, true, false, false);
        if (delta < 0) addImmediate(-delta, true, true, false);
    }
    size_t compareStart(size_t range) {
        bytes({0x49, 0x3b, 0x41, uint8_t(range + offsetof(CheckedRange, start))});
        return forwardJump(0x82); // jb
    }
    size_t compareEnd(size_t range) {
        bytes({0x49, 0x3b, 0x49, uint8_t(range + offsetof(CheckedRange, end))});
        return forwardJump(0x87); // ja
    }
    void guardMemory(uint64_t pc, bool read, unsigned count, bool checkReservations = true) {
        mayStore |= !read;
        static_assert(offsetof(DataRanges, readPages) <= 128); // the four hot ranges use disp8
        static_assert(sizeof(CheckedRange) == 16 && std::has_single_bit(std::tuple_size_v<DataRanges::Pages>));
        const auto range = read ? offsetof(DataRanges, read) : offsetof(DataRanges, write);
        if (!read && checkReservations) {
            // With a live reservation the checked path considers the entire
            // store range, including any granule after the first.
            bytes({0x49, 0x8b, 0x91}); // mov rdx, [r9 + reservations]
            constant(offsetof(DataRanges, reservations), 4);
            bytes({0x83, 0x3a, 0});    // cmp dword [rdx], 0
            instructionFailures.emplace_back(forwardJump(0x85), pc);
        }
        // The first range is in the hot path. Other ranges are checked out
        // of line before falling back at this instruction.
        bytes({0x48, 0x89, 0xc1, 0x48, 0x83, 0xc1, uint8_t(count)}); // rcx = rax + count
        const auto overflow = forwardJump(0x82); // jc
        const auto start = compareStart(range);
        const auto end = compareEnd(range);
        failures.push_back({overflow, start, end, code.size(), pc, range});
    }
    void transfer(unsigned target, unsigned size, unsigned operation, unsigned displacement = 0) {
        const uint8_t operand = displacement ? 0x48 : 0x08; // [rax+disp8] or [rax], with rcx
        if (operation) {
            if (operation == 1) {
                if (size == 0) bytes({0x0f, 0xb6, operand});
                if (size == 1) bytes({0x0f, 0xb7, operand});
                if (size == 2) bytes({0x8b, operand});
                if (size == 3) bytes({0x48, 0x8b, operand});
            } else {
                if (operation == 2) bytes({0x48});
                if (size == 0) bytes({0x0f, 0xbe, operand});
                if (size == 1) bytes({0x0f, 0xbf, operand});
                if (size == 2) bytes({0x63, operand});
            }
            if (displacement) bytes({uint8_t(displacement)});
            store(1, target);
        } else {
            load(1, target, size == 3);
            if (size == 1) bytes({0x66});
            if (size == 3) bytes({0x48});
            bytes({uint8_t(size ? 0x89 : 0x88), operand});
            if (displacement) bytes({uint8_t(displacement)});
        }
    }
    void loadVectorValue(unsigned size, unsigned displacement) {
        if (size < 2) {
            bytes({0x0f, uint8_t(size ? 0xb7 : 0xb6), uint8_t(displacement ? 0x48 : 0x08)});
            if (displacement) bytes({uint8_t(displacement)});
            vectorRegister(0x66, 0x6e, 0, 1); // movd xmm0,ecx
        } else {
            bytes({uint8_t(size == 2 ? 0x66 : 0xf3), 0x0f,
                   uint8_t(size == 3 ? 0x7e : size == 4 ? 0x6f : 0x6e),
                   uint8_t(displacement ? 0x40 : 0x00)});
            if (displacement) bytes({uint8_t(displacement)});
        }
    }
    void transferVector(unsigned target, unsigned size, bool reading, unsigned displacement = 0) {
        if (reading) {
            loadVectorValue(size, displacement);
            vectorState(0, target, true, false);
        } else if (size < 2) {
            memory(0x8b, 1, vectorOffset(target), false);
            if (size) bytes({0x66});
            bytes({uint8_t(size ? 0x89 : 0x88), uint8_t(displacement ? 0x48 : 0x08)});
            if (displacement) bytes({uint8_t(displacement)});
        } else {
            vectorState(0, target, size == 4, true);
            bytes({uint8_t(size == 4 ? 0xf3 : 0x66), 0x0f,
                   uint8_t(size == 2 ? 0x7e : size == 3 ? 0xd6 : 0x7f),
                   uint8_t(displacement ? 0x40 : 0x00)});
            if (displacement) bytes({uint8_t(displacement)});
        }
    }
    static size_t vectorOffset(unsigned index) { return offsetof(State, v) + index * 16; }
    void vectorState(unsigned xmm, unsigned index, bool wide, bool reading) {
        bytes({0xf3, 0x0f, uint8_t(reading ? (wide ? 0x6f : 0x7e) : 0x7f), uint8_t(0x87 | (xmm << 3))});
        constant(vectorOffset(index), 4);
    }
    void vectorRegister(uint8_t prefix, uint8_t op, unsigned to, unsigned from) {
        bytes({prefix, 0x0f, op, uint8_t(0xc0 | (to << 3) | from)});
    }
    void vectorOp(uint8_t op, unsigned to, unsigned from) { vectorRegister(0x66, op, to, from); }
    static size_t offset(unsigned index) {
        return index == 31 ? offsetof(State, sp) : offsetof(State, x) + index * 8;
    }
};

int64_t signExtend(uint32_t bits, unsigned width) {
    uint32_t sign = uint32_t{1} << (width - 1);
    bits &= (sign << 1) - 1;
    return std::bit_cast<int32_t>((bits ^ sign) - sign);
}
bool hasLoopBackEdge(uint64_t start, std::span<const Operation> operations) {
    if (operations.empty())
        return false;
    const auto &last = operations.back();
    const auto pc = start + 4 * (operations.size() - 1);
    switch (last.opcode) {
    case Opcode::Branch:
        return !(last.word >> 31) && pc + signExtend(last.word, 26) * 4 == start;
    case Opcode::ConditionalBranch:
    case Opcode::CompareBranch:
        return pc + signExtend(last.word >> 5, 19) * 4 == start;
    case Opcode::TestBranch:
        return pc + signExtend(last.word >> 5, 14) * 4 == start;
    default:
        return false;
    }
}

bool flagsOverwrittenBeforeExit(std::span<const Operation> operations) {
    // A memory guard or an unsupported operation can return to the interpreter
    // before the next flag setter. Only look through instructions that always
    // lower, cannot bail out, and do not read NZCV.
    for (const auto &op : operations) {
        const uint32_t w = op.word;
        switch (op.opcode) {
        case Opcode::AddImmediate:
            if (w >> 29 & 1) return true;
            break;
        case Opcode::AddRegister:
            if (w >> 21 & 1) {
                if ((w >> 22 & 3) || (w >> 10 & 7) > 4) return false;
            } else if ((w >> 22 & 3) == 3 || (!(w >> 31) && (w >> 10 & 63) >= 32)) {
                return false;
            }
            if (w >> 29 & 1) return true;
            break;
        case Opcode::LogicalImmediate:
            if ((!(w >> 31) && (w >> 22 & 1)) ||
                !decodeBitMasks(w >> 22 & 1, w >> 10 & 63, w >> 16 & 63,
                                (w >> 31) ? 64 : 32, true))
                return false;
            if ((w >> 29 & 3) == 3) return true;
            break;
        case Opcode::LogicalRegister:
            if (!(w >> 31) && (w >> 10 & 63) >= 32) return false;
            if ((w >> 29 & 3) == 3) return true; // ANDS/BICS overwrites all NZCV
            break;
        case Opcode::MoveWide:
            if ((w >> 29 & 3) == 1 || (!(w >> 31) && (w >> 21 & 3) >= 2))
                return false;
            break;
        default:
            return false;
        }
    }
    return false;
}

bool lower(Emitter &out, uint64_t pc, const Operation &operation, bool pointerAuthentication, bool deferFlags = false,
           bool *outLogical = nullptr, bool *outSubtract = nullptr,
           std::optional<bool> previousSubtract = {}) {
    auto word = operation.word;
    unsigned d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31;
    bool wide = word >> 31;
    bool setFlags = word >> 29 & 1;
    switch (operation.opcode) {
    case Opcode::PointerAuth:
        if (pointerAuthentication)
            out.callStateHelper(reinterpret_cast<uintptr_t>(&Cpu::nativePointerAuth), [&] { out.move(word, 6, false); });
        else if ((word & 0xffe0fc00) == 0x9ac03000) {
            out.move(0, 0, true);
            out.store(0, d);
        }
        return true;
    case Opcode::Hint:
        return (word & 0xfffff01f) == 0xd503201f && word != 0xd503203f && word != 0xd503205f;
    case Opcode::SystemRegister:
        if ((word & ~31u) == 0xd53bd060) {
            out.bytes({0x49, 0x8b, 0x81}); // mov rax,[r9+disp32]
            out.constant(offsetof(DataRanges, threadPointer), 4);
            out.store(0, d);
            return true;
        }
        if ((word & 0xffdfffe0) != 0xd51b4200) return false;
        if (word & (1u << 21)) {
            out.memory(0x8b, 0, offsetof(State, nzcv), false);
            out.store(0, d);
        } else {
            out.load(0, d, false);
            out.logicalImmediate(0, 0xf0000000u, false);
            out.memory(0x89, 0, offsetof(State, nzcv), false);
        }
        return true;
    case Opcode::Atomic:
        return out.atomic(pc, word);
    case Opcode::Address: {
        auto delta = signExtend(((word >> 5 & 0x7ffff) << 2) | (word >> 29 & 3), 21);
        out.move(wide ? (pc & ~uint64_t{4095}) + delta * 4096 : pc + delta, 0);
        out.store(0, d);
        return true;
    }
    case Opcode::MoveWide: {
        unsigned kind = word >> 29 & 3, shift = (word >> 21 & 3) * 16;
        if (kind == 1 || (!wide && shift >= 32))
            return false;
        uint64_t value = uint64_t(word >> 5 & 0xffff) << shift;
        if (kind == 3) {
            out.load(0, d, wide);
            out.move(~(uint64_t{0xffff} << shift), 1, wide);
            out.binary(0x21, wide);
            out.move(value, 1, wide);
            out.binary(0x09, wide);
        } else out.move(kind == 0 ? ~value : value, 0, wide);
        out.store(0, d);
        return true;
    }
    case Opcode::AddImmediate:
    case Opcode::AddRegister: {
        const bool immediate = operation.opcode == Opcode::AddImmediate;
        const bool extended = !immediate && (word >> 21 & 1);
        const unsigned type = word >> 22 & 3, amount = word >> 10 & (extended ? 7 : 63);
        if (!immediate && (extended ? (amount > 4 || type) : (type == 3 || (!wide && amount >= 32))))
            return false;
        const bool sub = word >> 30 & 1;
        if (!extended) {
            // Most loop induction and accumulation operations update their
            // left operand. Keep that value in its assigned host register
            // instead of copying it through rax for every guest instruction.
            const auto host = out.inPlaceRegister(d, n, immediate && !setFlags);
            if (host) {
                if (immediate) {
                    const unsigned value = (word >> 10 & 4095) << (word >> 22 & 1 ? 12 : 0);
                    out.registerImmediate(sub ? 5 : 0, value, wide, host);
                } else {
                    constexpr unsigned shifts[] = {4, 5, 7};
                    out.residentBinary(sub ? 0x29 : 0x01, wide, host, m, shifts[type], amount);
                }
                if (setFlags) {
                    if (deferFlags) {
                        if (outLogical) *outLogical = false;
                        if (outSubtract) *outSubtract = sub;
                    } else out.flags(false, sub);
                }
                return true;
            }
        }
        out.load(0, n, wide, immediate || extended);
        if (immediate) {
            unsigned value = (word >> 10 & 4095) << (word >> 22 & 1 ? 12 : 0);
            out.addImmediate(value, wide, sub, sub && setFlags && d == 31);
        } else {
            constexpr unsigned shifts[] = {4, 5, 7};
            const unsigned extend = word >> 13 & 7;
            out.load(1, m, wide && (!extended || (extend & 3) == 3));
            if (extended) {
                switch (extend) {
                case 0: out.bytes({0x0f, 0xb6, 0xc9}); break; // movzx ecx,cl
                case 1: out.bytes({0x0f, 0xb7, 0xc9}); break;
                case 4:
                case 5:
                    if (wide) out.bytes({0x48});
                    out.bytes({0x0f, uint8_t(extend == 4 ? 0xbe : 0xbf), 0xc9});
                    break;
                case 6:
                    if (wide) out.bytes({0x48, 0x63, 0xc9}); // movsxd rcx,ecx
                    break;
                }
            }
            out.shift(extended ? 4 : shifts[type], amount, wide);
            out.binary(sub ? 0x29 : 0x01, wide);
        }
        // store() emits only MOV (never modifies EFLAGS), so storing before
        // flags/fusedConditional preserves hardware EFLAGS cleanly.
        out.store(0, d, (immediate || extended) && !setFlags);
        if (setFlags) {
            if (deferFlags) {
                if (outLogical) *outLogical = false;
                if (outSubtract) *outSubtract = sub;
            } else out.flags(false, sub);
        }
        return true;
    }
    case Opcode::AddCarry: {
        const bool subtract = word >> 30 & 1;
        out.addCarry(word, previousSubtract);
        if (setFlags) {
            if (deferFlags) {
                if (outLogical) *outLogical = false;
                if (outSubtract) *outSubtract = subtract;
            } else out.flags(false, subtract);
        }
        return true;
    }
    case Opcode::LogicalRegister: {
        unsigned type = word >> 22 & 3, amount = word >> 10 & 63, kind = word >> 29 & 3;
        if (!wide && amount >= 32)
            return false;
        constexpr unsigned shifts[] = {4, 5, 7, 1};
        constexpr uint8_t instructions[] = {0x21, 0x09, 0x31, 0x21};
        if (const auto host = out.inPlaceRegister(d, n)) {
            out.residentBinary(instructions[kind], wide, host, m, shifts[type], amount, word >> 21 & 1);
            if (kind == 3) {
                if (deferFlags) {
                    if (outLogical) *outLogical = true;
                    if (outSubtract) *outSubtract = false;
                } else out.flags(true, false);
            }
            return true;
        }
        out.load(0, n, wide);
        out.load(1, m, wide);
        out.shift(shifts[type], amount, wide);
        if (word >> 21 & 1) {
            if (wide) out.bytes({0x48});
            out.bytes({0xf7, 0xd1}); // not ecx/rcx
        }
        out.binary(instructions[kind], wide);
        out.store(0, d);
        if (kind == 3) {
            if (deferFlags) {
                if (outLogical) *outLogical = true;
                if (outSubtract) *outSubtract = false;
            } else out.flags(true, false);
        }
        return true;
    }
    case Opcode::LogicalImmediate: {
        const unsigned high = word >> 22 & 1, kind = word >> 29 & 3;
        if (!wide && high)
            return false;
        auto masks = decodeBitMasks(high, word >> 10 & 63, word >> 16 & 63, wide ? 64 : 32, true);
        if (!masks)
            return false;
        if (const auto host = out.inPlaceRegister(d, n)) {
            out.residentLogicalImmediate(kind, masks->write, wide, host);
            if (kind == 3) {
                if (deferFlags) {
                    if (outLogical) *outLogical = true;
                    if (outSubtract) *outSubtract = false;
                } else out.flags(true, false);
            }
            return true;
        }
        out.load(0, n, wide);
        out.logicalImmediate(kind, masks->write, wide);
        out.store(0, d);
        if (kind == 3) {
            if (deferFlags) {
                if (outLogical) *outLogical = true;
                if (outSubtract) *outSubtract = false;
            } else out.flags(true, false);
        }
        return true;
    }
    case Opcode::Bitfield: {
        const unsigned bits = wide ? 64 : 32, high = word >> 22 & 1;
        const unsigned kind = word >> 29 & 3, end = word >> 10 & 63, start = word >> 16 & 63;
        if (high != wide || end >= bits || start >= bits || kind == 3)
            return false;
        if (kind == 1) { // BFM, including BFI, BFXIL and BFC
            const auto masks = decodeBitMasks(high, end, start, bits, false);
            if (!masks) return false;
            if (d == 31) return true;
            const uint64_t replaced = masks->write & masks->test;
            out.load(0, n, wide);
            out.shift(1, start, wide, 0); // ror eax/rax
            if (replaced != (wide ? UINT64_MAX : UINT32_MAX)) {
                // Merge only the source bits selected by both masks. Keep the
                // old destination in rdx because a wide immediate can use rcx.
                out.load(2, d, wide);
                out.binary(0x31, wide, 0, 2);
                out.logicalImmediate(0, replaced, wide);
                out.binary(0x31, wide, 0, 2);
            }
            out.store(0, d);
            return true;
        }
        out.load(0, n, wide);
        if (end >= start) {
            if (kind == 2) {
                out.shift(5, start, wide, 0);
                const unsigned length = end - start + 1;
                if (end != bits - 1)
                    out.logicalImmediate(0, (uint64_t{1} << length) - 1, wide);
            } else {
                out.shift(4, bits - 1 - end, wide, 0);
                out.shift(7, bits - 1 - end + start, wide, 0);
            }
        } else {
            if (kind == 2) {
                out.logicalImmediate(0, (uint64_t{1} << (end + 1)) - 1, wide);
                out.shift(4, bits - start, wide, 0);
            } else {
                out.shift(4, bits - 1 - end, wide, 0);
                out.shift(7, start - end - 1, wide, 0);
            }
        }
        out.store(0, d);
        return true;
    }
    case Opcode::Extract: {
        const unsigned amount = word >> 10 & 63;
        if ((word >> 22 & 1) != wide || (!wide && amount >= 32)) return false;
        if (d == 31) return true;
        out.load(0, m, wide);
        if (amount && n != m) {
            out.load(1, n, wide);
            if (wide) out.bytes({0x48});
            out.bytes({0x0f, 0xac, 0xc8, uint8_t(amount)}); // shrd eax/rax, ecx/rcx, imm8
        } else {
            out.shift(1, amount, wide, 0); // ROR aliases EXTR with equal sources
        }
        out.store(0, d);
        return true;
    }
    case Opcode::LoadLiteral:
        if ((word >> 30) == 3) return !(word & (1u << 26)); // PRFM literal
        out.loadLiteral(word, pc);
        return true;
    case Opcode::LoadAuth:
        return pointerAuthentication && out.authenticatedLoad(pc, word);
    case Opcode::LoadStore: {
        const bool vector = word >> 26 & 1;
        const unsigned size = word >> 30, mode = word >> 10 & 3, kind = word >> 22 & 3;
        const unsigned indexOption = word >> 13 & 7;
        if (!(word >> 24 & 1)) {
            if (word >> 21 & 1) {
                if (mode != 2 || !(indexOption & 2)) return false;
            } else if (mode == 2 && !vector) {
                return false;
            }
        }
        // PRFM and PRFUM are optional cache hints, including for unmapped
        // addresses. Once the encoding is validated, no memory guard or
        // dispatcher exit is required.
        if (!vector && size == 3 && kind == 2)
            return (word & ((1u << 24) | (1u << 21))) || mode == 0;
        if (vector ? (kind >= 2 && size) : ((kind >= 2 && size == 3) || (kind == 3 && size == 2)))
            return false;
        out.loadStore(word, pc);
        return true;
    }
    case Opcode::LoadPair:
        if ((word >> 30) == 3 ||
            (!(word >> 26 & 1) && (word >> 30) == 1 && !(word >> 22 & 1)))
            return false;
        out.loadPair(word, pc);
        return true;
    case Opcode::ConditionalSelect:
        out.conditionalSelect(word);
        return true;
    case Opcode::ConditionalCompare:
        out.conditionalCompare(word);
        return true;
    case Opcode::Multiply:
        out.multiply(word);
        return true;
    case Opcode::DivideShift: {
        const unsigned mode = word >> 10 & 63;
        if (mode == 2 || mode == 3) {
            out.divide(word, mode == 3);
            return true;
        }
        if (mode < 8 || mode > 11) return false;
        constexpr uint8_t shifts[] = {4, 5, 7, 1}; // LSLV, LSRV, ASRV, RORV
        out.load(0, n, wide);
        out.load(1, m, false);
        if (wide) out.bytes({0x48});
        out.bytes({0xd3, uint8_t(0xc0 | (shifts[mode - 8] << 3))});
        out.store(0, d);
        return true;
    }
    case Opcode::IntegerUnary:
        return out.integerUnary(word);
    case Opcode::Floating:
        return out.scalarFloating(word);
    case Opcode::FloatingAbsDifference:
        out.floatingAbsDifference(word);
        return true;
    case Opcode::FloatingImmediate:
        out.scalarFloatingImmediate(word);
        return true;
    case Opcode::FloatingFused:
        return out.floatingFused(word);
    case Opcode::FloatingConvert:
        return out.floatingRegisterConvert(word);
    case Opcode::VectorNarrowWiden:
        return out.vectorFloatPrecision(word);
    case Opcode::FloatingUnary: {
        const unsigned kind = word >> 15 & 63;
        if ((kind == 4 && (word & (1u << 22))) || (kind == 5 && !(word & (1u << 22)))) {
            out.floatPrecision(word);
            return true;
        }
        if (kind >= 8 && kind <= 11) return out.scalarFPRound(word, kind);
        if (kind > 2) return false;
        out.scalarFPBits(word, kind); // FMOV, FABS, FNEG
        return true;
    }
    case Opcode::PackedFloating:
        return out.packedFloating(word);
    case Opcode::IndexedFloating:
        return out.indexedFloating(word);
    case Opcode::VectorCompare:
        return out.vectorCompare(word);
    case Opcode::VectorInteger:
        return out.vectorInteger(word);
    case Opcode::VectorPairAdd:
        return out.pairAdd(word);
    case Opcode::VectorPairMinMax:
        return false;
    case Opcode::VectorFixedConvert:
        return false;
    case Opcode::VectorFloatingRound:
        return false;
    case Opcode::VectorWidenShift:
        out.vectorWidenShift(word);
        return true;
    case Opcode::VectorWideAdd:
        out.vectorWideAdd(word);
        return true;
    case Opcode::VectorWideMultiply:
        return out.vectorWideMultiply(word);
    case Opcode::PolynomialMultiply:
        return out.polynomialMultiply(word);
    case Opcode::VectorThreeInputBits:
        out.vectorThreeInputBits(word);
        return true;
    case Opcode::VectorHalving:
        return out.vectorHalving(word);
    case Opcode::VectorSaturatingAdd:
        return out.vectorSaturatingAdd(word);
    case Opcode::VectorAbsoluteDifference:
        return out.absoluteDifference(word);
    case Opcode::VectorTableLookup:
        return out.vectorTableLookup(word);
    case Opcode::VectorWidenPairAdd:
        return out.widenPairBytes(word);
    case Opcode::VectorSum:
        if ((word >> 22 & 3) || !(word & ((1u << 15) | (1u << 29)))) return false;
        out.sumUnsignedBytes(word);
        return true;
    case Opcode::VectorReduce:
        return false;
    case Opcode::VectorExtract:
        out.vectorExtract(word);
        return true;
    case Opcode::VectorStructure:
        return out.vectorStructure(word, pc);
    case Opcode::VectorLaneStructure:
        out.vectorLaneStructure(word, pc);
        return true;
    case Opcode::VectorCountBits:
        out.vectorCountBits(word);
        return true;
    case Opcode::VectorShift:
        return out.vectorRoundedVariableShift(word);
    case Opcode::VectorReplicate:
        out.vectorReplicate(word, pc);
        return true;
    case Opcode::AesRound:
        return out.aesRound(word);
    case Opcode::Sha1:
        return out.sha1(word);
    case Opcode::Sha256:
        return out.sha256(word);
    case Opcode::VectorReverse:
        out.vectorReverse(word);
        return true;
    case Opcode::VectorReverseBits:
        return out.reverseByteBits(word);
    case Opcode::VectorImmediateShift:
        return out.vectorImmediateShift(word);
    case Opcode::VectorNarrowShift:
    case Opcode::VectorSaturatingNarrowShift:
    case Opcode::VectorSaturatingNarrow:
        return out.vectorNarrow(word, operation.opcode);
    case Opcode::VectorIndexedMultiply:
        return out.vectorIndexedMultiply(word);
    case Opcode::VectorAbsNeg:
        return out.vectorAbsNeg(word);
    case Opcode::VectorNot:
    case Opcode::VectorInsertBits:
    case Opcode::VectorLogical:
        out.vectorLogical(word);
        return true;
    case Opcode::VectorPermute:
        out.vectorPermute(word);
        return true;
    case Opcode::VectorCopy:
        return out.vectorCopy(word);
    case Opcode::VectorImmediate:
        return out.vectorImmediate(word);
    case Opcode::Branch:
        if (wide) {
            out.move(pc + 4, 0);
            out.store(0, 30);
        }
        out.branch(pc + signExtend(word, 26) * 4);
        return true;
    case Opcode::BranchRegister: {
        if (plainRegisterBranch(word)) out.load(0, n, true);
        else if (!authenticatedRegisterBranch(word)) return false;
        else if (pointerAuthentication)
            out.authenticateAddress(pc, word, reinterpret_cast<uintptr_t>(&Cpu::nativeAuthenticatedTarget));
        else out.load(0, authenticatedReturn(word) ? 30 : n, true);
        const bool link = word & (1u << 21);
        out.rememberHostCallBranch(pc, link);
        if (link) {
            out.move(pc + 4, 1);
            out.store(1, 30);
        }
        out.finishFromRax();
        return true;
    }
    case Opcode::ConditionalBranch: {
        out.conditional(word & 15, pc + signExtend(word >> 5, 19) * 4, pc + 4);
        return true;
    }
    case Opcode::CompareBranch:
        out.load(0, d, wide);
        if (wide) out.bytes({0x48});
        out.bytes({0x85, 0xc0});
        out.choose(word >> 24 & 1 ? 0x75 : 0x74, pc + signExtend(word >> 5, 19) * 4, pc + 4);
        return true;
    case Opcode::TestBranch: {
        unsigned bit = (wide ? 32 : 0) | (word >> 19 & 31);
        out.load(0, d, true);
        out.bytes({0x48, 0x0f, 0xba, 0xe0, uint8_t(bit)});
        out.choose(word >> 24 & 1 ? 0x72 : 0x73, pc + signExtend(word >> 5, 14) * 4, pc + 4);
        return true;
    }
    default:
        return false;
    }
}
} // namespace

NativeBlock::NativeBlock(NativeBlock &&other) noexcept {
    swap(other);
}
void NativeBlock::swap(NativeBlock &other) noexcept {
    std::swap(code_, other.code_);
    std::swap(mayStore_, other.mayStore_);
    std::swap(requiresExclusive_, other.requiresExclusive_);
}
NativeCodeCache::Slab::~Slab() {
    if (write) ::munmap(write, size);
    if (execute) ::munmap(execute, size);
}
void NativeCodeCache::reset() {
    slabs_.clear();
    links_.clear();
    coldExit_ = nullptr;
    publishedBytes_ = 0;
}
const NativeCodeCache::Link *NativeCodeCache::link(uint64_t pc) {
    if (!coldExit_) {
        // Static links can tail-jump through a cold cell directly. The caller
        // has already stored the destination PC and restored its registers.
        constexpr uint8_t exit[] = {0xf3, 0x0f, 0x1e, 0xfa, 0xb0, 0x01, 0xc3};
        coldExit_ = reinterpret_cast<NativeBlock::Entry>(publish(exit));
        if (!coldExit_) return nullptr;
    }
    auto &entry = links_[pc].entry;
    if (!entry.load(std::memory_order_relaxed)) entry.store(coldExit_, std::memory_order_relaxed);
    return &entry;
}
bool NativeCodeCache::patchJump(Patch patch, NativeBlock::Entry target) {
    int32_t displacement = 0;
    if (target) {
        const auto distance = reinterpret_cast<intptr_t>(target) - reinterpret_cast<intptr_t>(patch.next);
        if (std::in_range<int32_t>(distance)) displacement = int32_t(distance);
    }
    int32_t old;
    std::memcpy(&old, patch.write, sizeof(old));
    if (old == displacement) return false;
    std::memcpy(patch.write, &displacement, sizeof(displacement));
    return true;
}
void NativeCodeCache::retarget(LinkTarget &link, NativeBlock::Entry target) {
    const auto entry = target ? target : coldExit_;
    if (link.entry.load(std::memory_order_relaxed) == entry) return;
    link.entry.store(entry, std::memory_order_relaxed);
    bool changed = false;
    for (const auto patch : link.incoming) changed |= patchJump(patch, target);
    // The execution lease excludes native readers during the write. Each
    // executing host thread serializes instruction fetch on its next entry.
    if (changed) instructionGeneration.fetch_add(1, std::memory_order_release);
}
void NativeCodeCache::publishLink(uint64_t pc, void *code) {
    retarget(links_[pc], reinterpret_cast<NativeBlock::Entry>(code));
}
void NativeCodeCache::unlink(uint64_t pc) {
    auto link = links_.find(pc);
    if (link != links_.end()) retarget(link->second, nullptr);
}
void *NativeCodeCache::publish(std::span<const uint8_t> code, std::span<const Relocation> relocations) {
    constexpr size_t slabBytes = 256 * 1024;
    constexpr size_t alignment = 16;
    const size_t needed = (code.size() + alignment - 1) & ~(alignment - 1);
    if (!dualMappingUnavailable_ && (slabs_.empty() || needed > slabs_.back().size - slabs_.back().used)) {
        auto &slab = slabs_.emplace_back();
        slab.size = std::max(slabBytes, needed);
#if defined(MFD_EXEC)
        int fd = ::memfd_create("mine-arm64-code", MFD_CLOEXEC | MFD_EXEC);
        if (fd < 0 && errno == EINVAL)
            fd = ::memfd_create("mine-arm64-code", MFD_CLOEXEC);
#else
        const int fd = ::memfd_create("mine-arm64-code", MFD_CLOEXEC);
#endif
        if (fd >= 0) {
            if (!::ftruncate(fd, slab.size)) {
                void *write = ::mmap(nullptr, slab.size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
                void *execute = ::mmap(nullptr, slab.size, PROT_READ | PROT_EXEC, MAP_SHARED, fd, 0);
                slab.write = write == MAP_FAILED ? nullptr : write;
                slab.execute = execute == MAP_FAILED ? nullptr : execute;
            }
            ::close(fd);
        }
        if (!slab.write || !slab.execute) {
            dualMappingUnavailable_ = true;
            slabs_.pop_back();
        }
    }
    if (dualMappingUnavailable_) {
        if (!relocations.empty()) return nullptr;
        auto &slab = slabs_.emplace_back();
        slab.size = code.size();
        void *memory = ::mmap(nullptr, slab.size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (memory == MAP_FAILED) {
            slabs_.pop_back();
            return nullptr;
        }
        slab.execute = memory;
        std::memcpy(memory, code.data(), code.size());
        if (!::mprotect(memory, slab.size, PROT_READ | PROT_EXEC)) {
            publishedBytes_ += (code.size() + 4095) & ~size_t{4095};
            return memory;
        }
        slabs_.pop_back();
        return nullptr;
    }
    auto &slab = slabs_.back();
    // Write only to a new slot. Its executable alias is exposed to the
    // dispatcher after the complete block has been copied.
    auto *address = static_cast<uint8_t *>(slab.execute) + slab.used;
    auto *write = static_cast<uint8_t *>(slab.write) + slab.used;
    std::memcpy(write, code.data(), code.size());
    slab.used += needed;
    publishedBytes_ += needed;
    for (const auto [target, offset] : relocations) {
        auto &link = links_[target];
        const Patch patch{write + offset, address + offset + sizeof(int32_t)};
        link.incoming.push_back(patch);
        const auto entry = link.entry.load(std::memory_order_relaxed);
        if (entry != coldExit_) patchJump(patch, entry);
    }
    return address;
}
bool NativeBlock::operator()(State &state, const DataRanges &ranges) const {
    static thread_local uint64_t observedGeneration = 0;
    const auto generation = instructionGeneration.load(std::memory_order_acquire);
    if (observedGeneration != generation) {
        unsigned eax, ebx, ecx, edx;
        asm volatile("cpuid" : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx) : "0"(0) : "memory");
        observedGeneration = generation;
    }
    return reinterpret_cast<Entry>(code_)(&state, &ranges);
}
NativeBlock NativeBlock::compile(NativeCodeCache &cache, uint64_t pc, std::span<const Operation> operations,
                                 const EdgeTable *edges, bool pointerAuthentication) {
    Emitter out(cache);
    const bool loop = hasLoopBackEdge(pc, operations);
    const bool deadLoopFlags = loop && flagsOverwrittenBeforeExit(operations);
    // Recognize the classic exclusive read-modify-write retry sequence
    // (ldaxr/ALU/stlxr, plus the plain LDXR/STXR forms) so it compiles to a
    // native LOCK CMPXCHG retry. The selection is deliberately conservative:
    // exactly one exclusive load and one exclusive store of the same base and
    // width with no other atomic in the block, and between them only
    // operations that always lower, never touch xmm5 and never overwrite the
    // base register -- so the old value stashed in xmm5 is guaranteed to
    // survive to the paired compare-exchange, and a truncated compilation can
    // never publish half of the fused pair.
    FusedExclusive fused{};
    {
        // On by default: the recognized read-modify-write retry loop lowers to
        // a single LOCK CMPXCHG pair, removing every break_exclusive (3.4x).
        // The fused load records no reservation, so a guard-bailed store half
        // fails through the interpreter -- whose mismatch branch now primes
        // the write range (see Cpu::execute, Opcode::Atomic), letting the
        // next native pass complete the exchange instead of bailing forever.
        // MINE_ARM64_NO_FUSED_EXCLUSIVE=1 restores the classic
        // reservation-recording path as a diagnostic kill-switch.
        static const bool disabled = std::getenv("MINE_ARM64_NO_FUSED_EXCLUSIVE") != nullptr;
        size_t exclusiveLoad = SIZE_MAX, exclusiveStore = SIZE_MAX;
        unsigned loadBase = 31, storeBase = 31;
        bool fusable = !disabled;
        for (size_t i = 0; i < operations.size() && fusable; ++i) {
            const auto &op = operations[i];
            if (op.opcode != Opcode::Atomic) continue;
            const uint32_t w = op.word;
            if ((w & 0x3fa07c00) != 0x08007c00) {
                fusable = false; // any other atomic shares this block
                break;
            }
            if (w & (1u << 22)) {
                if (exclusiveLoad != SIZE_MAX || (w >> 16 & 31) != 31) fusable = false;
                else {
                    exclusiveLoad = i;
                    loadBase = w >> 5 & 31;
                }
            } else {
                if (exclusiveStore != SIZE_MAX) fusable = false;
                else {
                    exclusiveStore = i;
                    storeBase = w >> 5 & 31;
                }
            }
        }
            if (fusable && exclusiveLoad != SIZE_MAX && exclusiveStore != SIZE_MAX &&
            exclusiveLoad < exclusiveStore && loadBase == storeBase &&
            (operations[exclusiveLoad].word >> 30) == (operations[exclusiveStore].word >> 30) &&
            (operations[exclusiveLoad].word & 31) != 31) {
            auto alwaysLowers = [&](const Operation &op) -> bool {
                const uint32_t w = op.word;
                switch (op.opcode) {
                case Opcode::AddImmediate:
                    return true;
                case Opcode::AddRegister:
                    return !(w >> 21 & 1) && (w >> 22 & 3) != 3 &&
                           ((w >> 31 & 1) || (w >> 10 & 63) < 32);
                case Opcode::LogicalRegister:
                    return (w >> 31 & 1) || (w >> 10 & 63) < 32;
                case Opcode::LogicalImmediate:
                    if (!(w >> 31 & 1) && (w >> 22 & 1)) return false;
                    return decodeBitMasks(w >> 22 & 1, w >> 10 & 63, w >> 16 & 63,
                                          (w >> 31 & 1) ? 64 : 32, true).has_value();
                case Opcode::Multiply:
                case Opcode::DivideShift:
                case Opcode::ConditionalSelect:
                    return true;
                default:
                    return false;
                }
            };
            for (size_t i = exclusiveLoad + 1; i < exclusiveStore; ++i) {
                if (!alwaysLowers(operations[i]) || (operations[i].word & 31) == loadBase) {
                    fusable = false;
                    break;
                }
            }
            if (fusable) {
                fused.active = true;
                fused.base = loadBase;
                fused.size = operations[exclusiveLoad].word >> 30;
            }
        }
    }
    const auto isFlagSetter = [](const Operation &op) -> bool {
        switch (op.opcode) {
        case Opcode::AddImmediate:
        case Opcode::AddRegister:
        case Opcode::AddCarry:
            return (op.word >> 29 & 1) != 0;
        case Opcode::LogicalImmediate:
        case Opcode::LogicalRegister:
            return (op.word >> 29 & 3) == 3;
        default:
            return false;
        }
    };
    const auto conditionalEdgesAt = [&](size_t index) -> std::optional<ConditionalEdges> {
        if (index >= operations.size() || operations[index].opcode != Opcode::ConditionalBranch)
            return std::nullopt;
        const uint32_t word = operations[index].word;
        const unsigned condition = word & 15;
        if (condition >= 14) return std::nullopt;
        const uint64_t address = pc + index * 4;
        return ConditionalEdges{condition, address + signExtend(word >> 5, 19) * 4, address + 4};
    };
    const auto generate = [&](Emitter &emitter) {
        emitter.edges = edges;
        emitter.fusedExclusive = fused;
        // Valid indirect branch landing pad on CET hosts and a NOP on others.
        emitter.bytes({0xf3, 0x0f, 0x1e, 0xfa});
        emitter.bytes({0x49, 0x89, 0xf1}); // mov r9,rsi
        emitter.beginRegisters();
        if (loop) emitter.beginLoop(pc);
        uint64_t address = pc;
        unsigned count = 0;
        bool terminated = false;
        std::optional<bool> liveCarry;
        for (size_t idx = 0; idx < operations.size(); ++idx) {
            const auto &operation = operations[idx];
            const auto nextBranch = conditionalEdgesAt(idx + 1);
            if (operation.opcode == Opcode::ConditionalCompare && nextBranch) {
                emitter.conditionalCompare(operation.word, 0, &*nextBranch, deadLoopFlags);
                count += 2;
                terminated = true;
                break;
            }
            const bool setsFlags = isFlagSetter(operation);
            const bool fuseWithBranch = setsFlags && nextBranch.has_value();
            const bool fuseWithCompare =
                setsFlags && idx + 1 < operations.size() &&
                operations[idx + 1].opcode == Opcode::ConditionalCompare;
            const bool fuseWithSelect =
                setsFlags && idx + 1 < operations.size() &&
                operations[idx + 1].opcode == Opcode::ConditionalSelect &&
                ((operations[idx + 1].word >> 12) & 15) < 14;
            const bool fuseWithCarry =
                setsFlags && idx + 1 < operations.size() &&
                operations[idx + 1].opcode == Opcode::AddCarry && isFlagSetter(operations[idx + 1]);
            auto before = emitter.code.size();
            bool logicalFlags = false, subtractFlags = false;
            if (!lower(emitter, address, operation, pointerAuthentication,
                       fuseWithBranch || fuseWithSelect || fuseWithCompare || fuseWithCarry,
                       &logicalFlags, &subtractFlags, liveCarry)) {
                emitter.code.resize(before);
                break;
            }
            liveCarry = fuseWithCarry ? std::optional{subtractFlags} : std::nullopt;
            address += 4;
            ++count;
            if (fuseWithBranch) {
                emitter.fusedConditional(nextBranch->condition, logicalFlags, subtractFlags,
                                         nextBranch->taken, nextBranch->fallthrough, deadLoopFlags);
                ++count;
                terminated = true;
                break;
            }
            if (fuseWithCompare) {
                const uint32_t compare = operations[idx + 1].word;
                const unsigned condition = compare >> 12 & 15;
                const auto jump = Emitter::fusedConditionJump(condition, logicalFlags, subtractFlags);
                if (condition < 14 && !jump) emitter.flags(logicalFlags, subtractFlags);
                const auto afterCompare = conditionalEdgesAt(idx + 2);
                emitter.conditionalCompare(compare, jump, afterCompare ? &*afterCompare : nullptr,
                                           deadLoopFlags);
                ++count;
                if (afterCompare) {
                    ++count;
                    terminated = true;
                    break;
                }
                address += 4;
                ++idx;
                continue;
            }
            if (fuseWithSelect) {
                const bool deadAfter = flagsOverwrittenBeforeExit(operations.subspan(idx + 2));
                emitter.fusedConditionalSelect(operations[idx + 1].word, logicalFlags, subtractFlags,
                                               deadAfter);
                address += 4;
                ++count;
                ++idx;
                continue;
            }
            if (operation.terminates) {
                terminated = true;
                break;
            }
        }
        if (!count || (!terminated && count < 3)) return std::pair{false, false};
        if (!terminated) emitter.finish(address);
        emitter.finishFallbacks(pc);
        return std::pair{true, terminated};
    };
    const auto [valid, terminated] = generate(out);
    if (!valid) return {};
    const bool readsState = pointerAuthentication && std::ranges::any_of(operations, [](const Operation &op) {
        return op.opcode == Opcode::PointerAuth || op.opcode == Opcode::LoadAuth ||
               (op.opcode == Opcode::BranchRegister && authenticatedRegisterBranch(op.word));
    });
    if (terminated && !readsState) {
        const bool promoteLoop = loop;
        unsigned maxRefs = 0;
        for (unsigned r : out.integerReferences) maxRefs = std::max(maxRefs, r);
        if (promoteLoop || maxRefs >= 2) {
            Emitter resident(cache);
            resident.selectLoopRegisters(out.integerReferences, out.integerWritten, promoteLoop);
            if (generate(resident).first) {
                out = std::move(resident);
            }
        }
    }
    NativeBlock result;
    result.code_ = cache.publish(out.code, out.patchSites());
    // A failed dual mapping is discovered on publication. Re-emit using
    // the stable indirect cells before trying the single-mapping fallback.
    if (!result.code_ && out.relocationCount && !cache.canPatch())
        return compile(cache, pc, operations, edges, pointerAuthentication);
    result.mayStore_ = out.mayStore;
    result.requiresExclusive_ = out.requiresExclusive;
    return result;
}

void *NativeBlock::compileHostCallTrampoline(NativeCodeCache &cache, uint32_t index,
                                             bool (*helper)(State *, uint32_t),
                                             const EdgeTable *edges) {
    Emitter out(cache);
    out.edges = edges;
    // Entry ABI matches NativeBlock: rdi = State*, rsi = DataRanges*, rsp % 16 == 8.
    out.bytes({0xf3, 0x0f, 0x1e, 0xfa}); // endbr64
    out.bytes({0x57, 0x56});             // push rdi; push rsi
    out.bytes({0x48, 0x83, 0xec, 0x08}); // sub rsp, 8  (now rsp % 16 == 0)
    out.bytes({0xbe});                   // mov esi, index (2nd arg to helper)
    out.constant(index, 4);
    out.move(reinterpret_cast<uintptr_t>(helper), 0); // movabs rax, helper
    out.bytes({0xff, 0xd0});             // call rax -> al = fast path succeeded
    out.bytes({0x48, 0x83, 0xc4, 0x08}); // add rsp, 8
    out.bytes({0x5e, 0x5f});             // pop rsi; pop rdi
    out.bytes({0x84, 0xc0});             // test al, al
    out.bytes({0x74, 0x00});             // jz slow (patched below)
    const size_t slowJump = out.code.size() - 1;
    // The helper already set state->pc to the guest return address.
    out.bytes({0x49, 0x89, 0xf1});       // mov r9, rsi
    out.memory(0x8b, 0, offsetof(State, pc), true); // mov rax, [rdi + pc]
    out.chainEdge(std::nullopt);
    const size_t slow = out.code.size();
    out.code[slowJump] = uint8_t(slow - slowJump - 1);
    out.bytes({0xb0, 1, 0xc3});          // mov al, 1; ret
    return cache.publish(out.code);
}
} // namespace mine::arm64
