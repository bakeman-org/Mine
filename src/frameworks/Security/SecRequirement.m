/* SPDX-License-Identifier: MIT */
#import "SecRequirementPrivate.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { maxRequirementBytes = 65536, maxInstructions = 512, maxNesting = 64, cdhashLength = 20 };
typedef enum {
    testIdentifier, testCDHash, testAppleAnchor, testSignerTeam, testDeveloperApplication,
    testDeveloperIssuer, invertResult, andResults, orResults
} RequirementOp;
enum { needsIdentifier = 1, needsCDHash = 2, needsSigner = 4 };

typedef struct {
    RequirementOp op;
    uint32_t offset, length;
} RequirementInstruction;

typedef struct {
    const uint8_t *bytes;
    size_t length, cursor;
    NSMutableData *instructions, *literals;
    unsigned requiredFacts;
    OSStatus error;
} RequirementParser;

@interface MineSecRequirement : NSObject {
  @public
    NSString *source;
    NSData *instructions, *literals;
    unsigned requiredFacts;
}
@end

@implementation MineSecRequirement
- (void)dealloc {
    [source release];
    [instructions release];
    [literals release];
    [super dealloc];
}
@end

static BOOL wordByte(uint8_t ch) {
    return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
           (ch >= '0' && ch <= '9') || ch == '.';
}

static BOOL skipTrivia(RequirementParser *parser) {
    while (parser->cursor < parser->length) {
        const uint8_t ch = parser->bytes[parser->cursor];
        if (ch == ' ' || (ch >= '\t' && ch <= '\r')) {
            ++parser->cursor;
            continue;
        }
        if (ch != '/' || parser->length - parser->cursor < 2) break;
        const uint8_t next = parser->bytes[parser->cursor + 1];
        if (next == '/') {
            parser->cursor += 2;
            while (parser->cursor < parser->length &&
                   parser->bytes[parser->cursor] != '\n' && parser->bytes[parser->cursor] != '\r')
                ++parser->cursor;
        } else if (next == '*') {
            parser->cursor += 2;
            while (parser->length - parser->cursor >= 2 &&
                   !(parser->bytes[parser->cursor] == '*' && parser->bytes[parser->cursor + 1] == '/'))
                ++parser->cursor;
            if (parser->length - parser->cursor < 2) {
                parser->error = errSecCSReqInvalid;
                return NO;
            }
            parser->cursor += 2;
        } else {
            break;
        }
    }
    return !parser->error;
}

static BOOL takeByte(RequirementParser *parser, uint8_t byte) {
    if (!skipTrivia(parser) || parser->cursor == parser->length || parser->bytes[parser->cursor] != byte)
        return NO;
    ++parser->cursor;
    return YES;
}

static size_t wordEnd(const RequirementParser *parser) {
    size_t cursor = parser->cursor;
    while (cursor < parser->length && wordByte(parser->bytes[cursor])) ++cursor;
    return cursor;
}

static BOOL spanEquals(const uint8_t *bytes, size_t length, const char *word) {
    return length == strlen(word) && memcmp(bytes, word, length) == 0;
}

static BOOL takeKeyword(RequirementParser *parser, const char *keyword) {
    if (!skipTrivia(parser)) return NO;
    const size_t end = wordEnd(parser);
    if (!spanEquals(parser->bytes + parser->cursor, end - parser->cursor, keyword)) return NO;
    parser->cursor = end;
    return YES;
}

static BOOL unsupportedKeyword(const uint8_t *word, size_t length) {
    static const char *const unsupported[] = {
        "always", "anchor", "cert", "certificate", "designated", "entitlement", "guest",
        "host", "info", "legacy", "library", "never", "notarized", "platform", "trusted"
    };
    for (size_t i = 0; i < sizeof(unsupported) / sizeof(unsupported[0]); ++i)
        if (spanEquals(word, length, unsupported[i])) return YES;
    return NO;
}

static BOOL reservedWord(const uint8_t *word, size_t length) {
    static const char *const keywords[] = {
        "and", "apple", "cdhash", "exists", "false", "generic", "identifier", "leaf", "or", "root", "true"
    };
    for (size_t i = 0; i < sizeof(keywords) / sizeof(keywords[0]); ++i)
        if (spanEquals(word, length, keywords[i])) return YES;
    return unsupportedKeyword(word, length);
}

static BOOL emit(RequirementParser *parser, RequirementOp op, size_t offset, size_t length) {
    if (parser->instructions.length / sizeof(RequirementInstruction) == maxInstructions) {
        parser->error = errSecCSReqUnsupported;
        return NO;
    }
    const RequirementInstruction instruction = {op, (uint32_t)offset, (uint32_t)length};
    [parser->instructions appendBytes:&instruction length:sizeof(instruction)];
    return YES;
}

static BOOL readQuotedIdentifier(RequirementParser *parser) {
    size_t segment = parser->cursor;
    while (parser->cursor < parser->length) {
        size_t position = parser->cursor++;
        const uint8_t ch = parser->bytes[position];
        if (ch == '"') {
            [parser->literals appendBytes:parser->bytes + segment length:position - segment];
            return YES;
        }
        if (ch < ' ' || ch == 0x7f) return NO;
        if (ch == '\\') {
            if (parser->cursor == parser->length) return NO;
            const uint8_t escaped = parser->bytes[parser->cursor];
            if (escaped != '"' && escaped != '\\') return NO;
            [parser->literals appendBytes:parser->bytes + segment length:position - segment];
            segment = parser->cursor++;
        }
    }
    return NO;
}

static BOOL readStringTest(RequirementParser *parser, RequirementOp op, unsigned fact) {
    if (!skipTrivia(parser)) return NO;
    const size_t offset = parser->literals.length;
    if (takeByte(parser, '"')) {
        if (!readQuotedIdentifier(parser)) return NO;
    } else {
        const size_t end = wordEnd(parser);
        const size_t length = end - parser->cursor;
        const uint8_t *word = parser->bytes + parser->cursor;
        if (!length || reservedWord(word, length)) return NO;
        [parser->literals appendBytes:word length:length];
        parser->cursor = end;
    }
    parser->requiredFacts |= fact;
    return emit(parser, op, offset, parser->literals.length - offset);
}

static int hexValue(uint8_t ch) {
    if (ch >= '0' && ch <= '9') return ch - '0';
    if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
    if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
    return -1;
}

static BOOL readCDHash(RequirementParser *parser) {
    if (!skipTrivia(parser) || parser->length - parser->cursor < 3 + 2 * cdhashLength)
        return NO;
    const uint8_t *hash = parser->bytes + parser->cursor;
    if (hash[0] != 'H' || hash[1] != '"' || hash[2 + 2 * cdhashLength] != '"') return NO;

    uint8_t decoded[cdhashLength];
    for (size_t i = 0; i < cdhashLength; ++i) {
        int high = hexValue(hash[2 + 2 * i]), low = hexValue(hash[3 + 2 * i]);
        if (high < 0 || low < 0) return NO;
        decoded[i] = (uint8_t)((high << 4) | low);
    }
    parser->cursor += 3 + 2 * cdhashLength;
    parser->requiredFacts |= needsCDHash;
    const size_t offset = parser->literals.length;
    [parser->literals appendBytes:decoded length:sizeof(decoded)];
    return emit(parser, testCDHash, offset, sizeof(decoded));
}

static BOOL unsupported(RequirementParser *parser, const char *predicate) {
    if (!parser->error) parser->error = errSecCSReqUnsupported;
    if (getenv("MINE_TRACE_CODE_SIGNING"))
        fprintf(stderr, "mine: SecRequirement unsupported %s predicate\n", predicate);
    return NO;
}

static BOOL emitSignerTest(RequirementParser *parser, RequirementOp op) {
    parser->requiredFacts |= needsSigner;
    return emit(parser, op, 0, 0);
}

static BOOL readAnchor(RequirementParser *parser) {
    if (!takeKeyword(parser, "apple") || !takeKeyword(parser, "generic")) return unsupported(parser, "anchor");
    return emitSignerTest(parser, testAppleAnchor);
}

static BOOL readCertificate(RequirementParser *parser) {
    const BOOL leaf = takeKeyword(parser, "leaf") || takeKeyword(parser, "0");
    if (!leaf && !takeKeyword(parser, "1")) return unsupported(parser, "certificate slot");
    if (!takeByte(parser, '[')) return unsupported(parser, "certificate test");

    if (leaf && takeKeyword(parser, "subject.OU")) {
        if (!takeByte(parser, ']')) return NO;
        if (!takeByte(parser, '=')) return unsupported(parser, "certificate team");
        return readStringTest(parser, testSignerTeam, needsSigner);
    }
    const char *field = leaf ? "field.1.2.840.113635.100.6.1.13" : "field.1.2.840.113635.100.6.2.6";
    if (!takeKeyword(parser, field)) return unsupported(parser, "certificate field");
    if (!takeByte(parser, ']')) return NO;
    // Apple's requirement dumps spell the default presence test as /* exists */.
    takeKeyword(parser, "exists");
    if (parser->error) return NO;
    return emitSignerTest(parser, leaf ? testDeveloperApplication : testDeveloperIssuer);
}

static BOOL readOr(RequirementParser *, unsigned);

static BOOL readUnary(RequirementParser *parser, unsigned nesting) {
    if (nesting == maxNesting) {
        parser->error = errSecCSReqUnsupported;
        return NO;
    }
    if (takeByte(parser, '!'))
        return readUnary(parser, nesting + 1) && emit(parser, invertResult, 0, 0);
    if (takeByte(parser, '('))
        return readOr(parser, nesting + 1) && takeByte(parser, ')');
    if (takeKeyword(parser, "identifier")) {
        takeByte(parser, '=');
        return readStringTest(parser, testIdentifier, needsIdentifier);
    }
    if (takeKeyword(parser, "cdhash")) return readCDHash(parser);
    if (takeKeyword(parser, "anchor")) return readAnchor(parser);
    if (takeKeyword(parser, "certificate") || takeKeyword(parser, "cert")) return readCertificate(parser);
    if (!parser->error && unsupportedKeyword(parser->bytes + parser->cursor, wordEnd(parser) - parser->cursor))
        parser->error = errSecCSReqUnsupported;
    return NO;
}

static BOOL readAnd(RequirementParser *parser, unsigned nesting) {
    if (!readUnary(parser, nesting)) return NO;
    while (takeKeyword(parser, "and"))
        if (!readUnary(parser, nesting) || !emit(parser, andResults, 0, 0)) return NO;
    return YES;
}

static BOOL readOr(RequirementParser *parser, unsigned nesting) {
    if (!readAnd(parser, nesting)) return NO;
    while (takeKeyword(parser, "or"))
        if (!readAnd(parser, nesting) || !emit(parser, orResults, 0, 0)) return NO;
    return YES;
}

CFTypeID SecRequirementGetTypeID(void) {
    return (CFTypeID)MineSecRequirement.class;
}

static MineSecRequirement *requirementObject(SecRequirementRef reference) {
    if (!reference || object_getClass((id)reference) != MineSecRequirement.class) return nil;
    MineSecRequirement *requirement = (MineSecRequirement *)reference;
    return requirement->source && requirement->instructions.length ? requirement : nil;
}

static OSStatus createRequirement(CFStringRef text, SecCSFlags flags, SecRequirementRef *out) {
    if (!out) return errSecParam;
    *out = NULL;
    if (flags != kSecCSDefaultFlags) return errSecCSInvalidFlags;
    if (!text || CFGetTypeID(text) != CFStringGetTypeID()) return errSecParam;
    if (CFStringGetLength(text) > maxRequirementBytes) return errSecCSReqUnsupported;

    @autoreleasepool {
        NSString *source = [[(NSString *)text copy] autorelease];
        NSData *encoded = [source dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:NO];
        if (!encoded.length) return errSecCSReqInvalid;
        if (encoded.length > maxRequirementBytes) return errSecCSReqUnsupported;
        if (memchr(encoded.bytes, 0, encoded.length)) return errSecCSReqInvalid;

        RequirementParser parser = { .bytes = encoded.bytes, .length = encoded.length,
            .instructions = [NSMutableData data], .literals = [NSMutableData data] };
        if (!readOr(&parser, 0) || !skipTrivia(&parser) || parser.cursor != parser.length)
            return parser.error ?: errSecCSReqInvalid;

        MineSecRequirement *requirement = [MineSecRequirement new];
        if (!requirement) return errSecAllocate;
        requirement->source = [source retain];
        requirement->instructions = [parser.instructions copy];
        requirement->literals = [parser.literals copy];
        requirement->requiredFacts = parser.requiredFacts;
        *out = (SecRequirementRef)requirement;
        return errSecSuccess;
    }
}

OSStatus SecRequirementCreateWithString(CFStringRef text, SecCSFlags flags, SecRequirementRef *out) {
    const OSStatus result = createRequirement(text, flags, out);
    if (getenv("MINE_TRACE_CODE_SIGNING"))
        fprintf(stderr, "mine: SecRequirementCreateWithString flags=0x%x result=%d\n", flags, result);
    return result;
}

OSStatus SecRequirementCopyString(SecRequirementRef reference, SecCSFlags flags, CFStringRef *out) {
    if (!out) return errSecParam;
    *out = NULL;
    if (flags != kSecCSDefaultFlags) return errSecCSInvalidFlags;
    MineSecRequirement *requirement = requirementObject(reference);
    if (!requirement) return errSecCSInvalidObjectRef;
    *out = (CFStringRef)[requirement->source copy];
    return errSecSuccess;
}

static BOOL nonzeroDigest(const uint8_t *digest) {
    for (size_t i = 0; i < 32; ++i)
        if (digest[i]) return YES;
    return NO;
}

static BOOL signerFactsArePresent(const struct mine_codesign_cms_facts *signer) {
    if (!signer || signer->signer_kind != MINE_CODESIGN_DEVELOPER_ID_APPLICATION ||
        signer->reserved || signer->team_identifier[10] ||
        !nonzeroDigest(signer->anchor_sha256) || !nonzeroDigest(signer->leaf_sha256))
        return NO;
    for (size_t i = 0; i < 10; ++i) {
        unsigned char ch = signer->team_identifier[i];
        if (!((ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9'))) return NO;
    }
    return YES;
}

OSStatus MineSecRequirementEvaluateVerifiedSigner(SecRequirementRef reference, CFStringRef verifiedIdentifier,
    CFDataRef verifiedCDHash, const struct mine_codesign_cms_facts *verifiedSigner) {
    MineSecRequirement *requirement = requirementObject(reference);
    if (!requirement) return errSecCSInvalidObjectRef;
    @autoreleasepool {
        if ((requirement->requiredFacts & needsSigner) && !signerFactsArePresent(verifiedSigner))
            return errSecCSReqFailed;
        NSData *identifier = nil;
        if (requirement->requiredFacts & needsIdentifier) {
            if (!verifiedIdentifier || CFGetTypeID(verifiedIdentifier) != CFStringGetTypeID())
                return errSecCSReqFailed;
            identifier = [(NSString *)verifiedIdentifier dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:NO];
            if (!identifier.length || memchr(identifier.bytes, 0, identifier.length)) return errSecCSReqFailed;
        }
        const uint8_t *cdhash = NULL;
        if (requirement->requiredFacts & needsCDHash) {
            if (!verifiedCDHash || CFGetTypeID(verifiedCDHash) != CFDataGetTypeID() ||
                CFDataGetLength(verifiedCDHash) != cdhashLength)
                return errSecCSReqFailed;
            cdhash = CFDataGetBytePtr(verifiedCDHash);
            if (!cdhash) return errSecCSReqFailed;
        }
        const uint8_t *literals = requirement->literals.bytes;
        const RequirementInstruction *instructions = requirement->instructions.bytes;
        size_t count = requirement->instructions.length / sizeof(*instructions);
        BOOL stack[maxInstructions];
        size_t top = 0;
        for (size_t i = 0; i < count; ++i) {
            const RequirementInstruction value = instructions[i];
            switch (value.op) {
            case testIdentifier:
                stack[top++] = value.length == identifier.length &&
                    memcmp(literals + value.offset, identifier.bytes, value.length) == 0;
                break;
            case testCDHash:
                stack[top++] = memcmp(literals + value.offset, cdhash, cdhashLength) == 0;
                break;
            case testSignerTeam:
                stack[top++] = value.length == 10 &&
                    memcmp(literals + value.offset, verifiedSigner->team_identifier, value.length) == 0;
                break;
            case testAppleAnchor:
            case testDeveloperApplication:
            case testDeveloperIssuer:
                // The verified Developer ID Application role establishes these three facts.
                stack[top++] = YES;
                break;
            case invertResult:
                stack[top - 1] = !stack[top - 1];
                break;
            case andResults:
                --top;
                stack[top - 1] = stack[top - 1] && stack[top];
                break;
            case orResults:
                --top;
                stack[top - 1] = stack[top - 1] || stack[top];
                break;
            }
        }
        return top == 1 && stack[0] ? errSecSuccess : errSecCSReqFailed;
    }
}

OSStatus MineSecRequirementEvaluateVerified(SecRequirementRef reference, CFStringRef verifiedIdentifier,
                                            CFDataRef verifiedCDHash) {
    return MineSecRequirementEvaluateVerifiedSigner(reference, verifiedIdentifier, verifiedCDHash, NULL);
}
