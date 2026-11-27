/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSLinguisticTagger.h>
#import <Foundation/NSAttributedString.h>
#import <Foundation/NSValue.h>
#include <unicode/ubrk.h>
#include <unicode/uchar.h>
#include <unicode/uloc.h>
#include <unicode/uscript.h>
#include <unicode/utf16.h>

extern int mine_text_language(const char *, size_t, char *, size_t);

#define SCHEME(name) NSLinguisticTagScheme const NSLinguisticTagScheme##name = @#name
SCHEME(TokenType); SCHEME(Language); SCHEME(Script); SCHEME(LexicalClass);
SCHEME(Lemma); SCHEME(NameType); SCHEME(NameTypeOrLexicalClass);
#undef SCHEME
#define TAG(name) NSLinguisticTag const NSLinguisticTag##name = @#name
TAG(Word); TAG(Punctuation); TAG(Whitespace); TAG(Other);
#undef TAG

@implementation NSOrthography
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)orthographyWithDominantScript:(NSString *)script languageMap:(NSDictionary *)map {
    return [[[self alloc] initWithDominantScript:script languageMap:map] autorelease];
}
+ (instancetype)defaultOrthographyForLanguage:(NSString *)language {
    char locale[ULOC_FULLNAME_CAPACITY], script[ULOC_SCRIPT_CAPACITY];
    UErrorCode status = U_ZERO_ERROR;
    uloc_addLikelySubtags(language.UTF8String ?: "und", locale, sizeof(locale), &status);
    NSString *name = @"Zyyy";
    if (U_SUCCESS(status) && uloc_getScript(locale, script, sizeof(script), &status) > 0 && U_SUCCESS(status))
        name = [NSString stringWithUTF8String:script];
    return [self orthographyWithDominantScript:name languageMap:@{name:@[language ?: @"und"]}];
}
- (instancetype)initWithDominantScript:(NSString *)script languageMap:(NSDictionary *)map {
    if ((self = [super init])) {
        _dominantScript = [script copy];
        NSMutableDictionary *snapshot = [NSMutableDictionary dictionaryWithCapacity:map.count];
        for (NSString *key in map) snapshot[key] = [[map[key] copy] autorelease];
        _languageMap = [snapshot copy];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSArray *)languagesForScript:(NSString *)script { return script ? _languageMap[script] : nil; }
- (NSString *)dominantLanguageForScript:(NSString *)script { return [[self languagesForScript:script] firstObject]; }
- (NSString *)dominantLanguage { return [self dominantLanguageForScript:_dominantScript]; }
- (NSArray *)allScripts {
    NSArray *scripts = _languageMap.allKeys;
    return _dominantScript && ![scripts containsObject:_dominantScript] ?
        [scripts arrayByAddingObject:_dominantScript] : scripts;
}
- (NSArray *)allLanguages {
    NSMutableSet *languages = [NSMutableSet set];
    for (NSArray *list in _languageMap.allValues) [languages addObjectsFromArray:list];
    return languages.allObjects;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithDominantScript:[coder decodeObjectOfClass:NSString.class forKey:@"dominantScript"]
                           languageMap:[coder decodeObjectOfClasses:[NSSet setWithArray:@[NSDictionary.class, NSArray.class, NSString.class]]
                                                               forKey:@"languageMap"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_dominantScript forKey:@"dominantScript"];
    [coder encodeObject:_languageMap forKey:@"languageMap"];
}
- (void)dealloc { [_dominantScript release]; [_languageMap release]; [super dealloc]; }
@end

typedef struct { NSRange range; NSLinguisticTaggerOptions type; } LinguisticToken;
static NSString *const orthographyKey = @"Mine.Orthography";

static NSData *characterData(NSString *string) {
    NSUInteger length = string.length;
    if (length > INT32_MAX) mineRaise(NSInvalidArgumentException, @"Linguistic text exceeds ICU's UTF-16 length limit");
    NSMutableData *data = [NSMutableData dataWithLength:length * sizeof(UChar)];
    if (length) [string getCharacters:data.mutableBytes range:NSMakeRange(0, length)];
    return data;
}

static NSString *scriptForText(const UChar *text, NSRange range) {
    unsigned counts[USCRIPT_CODE_LIMIT] = {0};
    UScriptCode selected = USCRIPT_COMMON;
    int32_t position = (int32_t)range.location, limit = (int32_t)NSMaxRange(range);
    while (position < limit) {
        UChar32 codepoint;
        U16_NEXT(text, position, limit, codepoint);
        UErrorCode status = U_ZERO_ERROR;
        UScriptCode script = uscript_getScript(codepoint, &status);
        if (U_FAILURE(status) || script <= USCRIPT_INHERITED || script >= USCRIPT_CODE_LIMIT) continue;
        if (script == USCRIPT_HIRAGANA || script == USCRIPT_KATAKANA) script = USCRIPT_JAPANESE;
        if (script == USCRIPT_HANGUL) script = USCRIPT_KOREAN;
        if (++counts[script] > counts[selected]) selected = script;
    }
    if (selected == USCRIPT_HAN) {
        if (counts[USCRIPT_JAPANESE]) selected = USCRIPT_JAPANESE;
        else if (counts[USCRIPT_KOREAN]) selected = USCRIPT_KOREAN;
    }
    return [NSString stringWithUTF8String:uscript_getShortName(selected)];
}

static NSString *languageForText(NSString *text, NSString *script) {
    if (!text.length) return nil;
    if ([script isEqualToString:@"Jpan"]) return @"ja";
    if ([script isEqualToString:@"Kore"]) return @"ko";
    // A bounded sample is enough for the n-gram classifier. Keep UTF-16 and UTF-8 boundaries intact.
    if (text.length > 512) {
        NSRange last = [text rangeOfComposedCharacterSequenceAtIndex:511];
        text = [text substringToIndex:NSMaxRange(last) == 512 ? 512 : last.location];
    }
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    char tag[ULOC_FULLNAME_CAPACITY];
    if (mine_text_language(bytes.bytes, bytes.length, tag, sizeof(tag))) return [NSString stringWithUTF8String:tag];
    return @"und";
}

static NSLinguisticTaggerOptions tokenType(const UChar *text, int32_t begin, int32_t end, int32_t status) {
    if (status >= UBRK_WORD_NUMBER) return NSLinguisticTaggerOmitWords;
    BOOL space = YES, punctuation = YES;
    for (int32_t i = begin; i < end;) {
        UChar32 codepoint;
        U16_NEXT(text, i, end, codepoint);
        space = space && u_isUWhiteSpace(codepoint);
        punctuation = punctuation && u_ispunct(codepoint);
    }
    if (space) return NSLinguisticTaggerOmitWhitespace;
    return punctuation ? NSLinguisticTaggerOmitPunctuation : NSLinguisticTaggerOmitOther;
}

static void addToken(NSMutableData *tokens, int32_t begin, int32_t end, NSLinguisticTaggerOptions type) {
    if (end > begin) {
        LinguisticToken token = {NSMakeRange(begin, end - begin), type};
        [tokens appendBytes:&token length:sizeof(token)];
    }
}

static NSUInteger firstToken(NSData *data, NSUInteger offset) {
    const LinguisticToken *tokens = data.bytes;
    NSUInteger low = 0, high = data.length / sizeof(*tokens);
    while (low < high) {
        NSUInteger middle = low + (high - low) / 2;
        if (NSMaxRange(tokens[middle].range) <= offset) low = middle + 1;
        else high = middle;
    }
    return low;
}

@implementation NSLinguisticTagger {
    NSUInteger _options;
    NSString *_string, *_language;
    NSData *_characters, *_tokens[4];
    NSMutableAttributedString *_orthographies;
}
- (instancetype)init { return [self initWithTagSchemes:@[] options:0]; }
- (instancetype)initWithTagSchemes:(NSArray *)schemes options:(NSUInteger)options {
    if ((self = [super init])) { _tagSchemes = [schemes copy]; _options = options; }
    return self;
}
+ (NSArray *)availableTagSchemesForUnit:(NSLinguisticTaggerUnit)unit language:(NSString *)language {
    if (unit == NSLinguisticTaggerUnitWord)
        return @[NSLinguisticTagSchemeTokenType, NSLinguisticTagSchemeLanguage, NSLinguisticTagSchemeScript];
    if (unit < NSLinguisticTaggerUnitWord || unit > NSLinguisticTaggerUnitDocument) return @[];
    return @[NSLinguisticTagSchemeLanguage, NSLinguisticTagSchemeScript];
}
+ (NSArray *)availableTagSchemesForLanguage:(NSString *)language {
    return [self availableTagSchemesForUnit:NSLinguisticTaggerUnitWord language:language];
}
+ (NSString *)dominantLanguageForString:(NSString *)string {
    NSData *data = characterData(string);
    return languageForText(string, scriptForText(data.bytes, NSMakeRange(0, string.length)));
}
- (void)mineResetAnalysis {
    [_characters release]; _characters = nil;
    [_language release]; _language = nil;
    for (unsigned i = 0; i < 4; ++i) { [_tokens[i] release]; _tokens[i] = nil; }
}
- (NSString *)string { return _string; }
- (void)setString:(NSString *)string {
    [string retain]; [_string release]; _string = string;
    [_orthographies release]; _orthographies = nil;
    [self mineResetAnalysis];
}
- (NSData *)mineCharacters {
    if (!_characters) _characters = [characterData(_string) retain];
    return _characters;
}
- (NSString *)dominantLanguage {
    if (!_language && _string.length) {
        NSRange range = NSMakeRange(0, _string.length), effective;
        NSOrthography *orthography = [_orthographies attribute:orthographyKey atIndex:0 effectiveRange:&effective];
        NSString *provided = orthography && NSEqualRanges(range,effective) ? orthography.dominantLanguage : nil;
        _language = [(provided ?: languageForText(_string, scriptForText([self mineCharacters].bytes, range))) copy];
    }
    return _language;
}
- (void)setOrthography:(NSOrthography *)orthography range:(NSRange)range {
    mineCheckRange(range, _string.length);
    if (!range.length) return;
    if (!_orthographies && orthography) _orthographies = [[NSMutableAttributedString alloc] initWithString:_string];
    if (orthography) [_orthographies addAttribute:orthographyKey value:orthography range:range];
    else [_orthographies removeAttribute:orthographyKey range:range];
    [_language release]; _language = nil;
}
- (void)stringEditedInRange:(NSRange)range changeInLength:(NSInteger)delta {
    mineCheckRange(range, _string.length);
    if (_orthographies) {
        NSUInteger priorLength = range.length - (NSUInteger)delta;
        mineCheckRange(NSMakeRange(range.location, priorLength), _orthographies.length);
        NSAttributedString *replacement = [NSAttributedString attributedStringWithString:[_string substringWithRange:range]];
        [_orthographies replaceCharactersInRange:NSMakeRange(range.location, priorLength) withAttributedString:replacement];
    }
    [self mineResetAnalysis];
}
- (NSData *)mineTokens:(NSLinguisticTaggerUnit)unit {
    if (unit < NSLinguisticTaggerUnitWord || unit > NSLinguisticTaggerUnitDocument)
        mineRaise(NSInvalidArgumentException, @"Unknown linguistic tagging unit");
    if (_tokens[unit]) return _tokens[unit];
    NSData *characters = [self mineCharacters];
    const UChar *text = characters.bytes;
    int32_t length = (int32_t)(characters.length / sizeof(UChar));
    NSMutableData *tokens = [NSMutableData data];
    if (unit == NSLinguisticTaggerUnitDocument) addToken(tokens, 0, length, NSLinguisticTaggerOmitWords);
    else if (unit == NSLinguisticTaggerUnitParagraph) {
        int32_t begin = 0;
        for (int32_t i = 0; i < length; ++i) {
            if (text[i] != '\r' && text[i] != '\n' && text[i] != 0x2029) continue;
            if (text[i] == '\r' && i + 1 < length && text[i+1] == '\n') ++i;
            addToken(tokens, begin, i+1, NSLinguisticTaggerOmitWords);
            begin = i+1;
        }
        addToken(tokens, begin, length, NSLinguisticTaggerOmitWords);
    } else if (length) {
        UErrorCode status = U_ZERO_ERROR;
        BOOL words = unit == NSLinguisticTaggerUnitWord;
        UBreakIterator *iterator = ubrk_open(words ? UBRK_WORD : UBRK_SENTENCE, NULL, text, length, &status);
        if (U_SUCCESS(status) && iterator) {
            @try {
                int32_t begin = ubrk_first(iterator), end;
                while ((end = ubrk_next(iterator)) != UBRK_DONE) {
                    addToken(tokens, begin, end, words ? tokenType(text, begin, end, ubrk_getRuleStatus(iterator)) :
                                                       NSLinguisticTaggerOmitWords);
                    begin = end;
                }
            } @finally { ubrk_close(iterator); }
        } else if (iterator) ubrk_close(iterator);
    }
    return _tokens[unit] = [tokens copy];
}
- (NSRange)tokenRangeAtIndex:(NSUInteger)index unit:(NSLinguisticTaggerUnit)unit {
    if (index >= _string.length) mineRaise(NSRangeException, @"Linguistic index is outside the assigned text");
    NSData *data = [self mineTokens:unit];
    const LinguisticToken *tokens = data.bytes;
    NSUInteger offset = firstToken(data,index);
    return offset < data.length / sizeof(*tokens) ? tokens[offset].range : NSMakeRange(NSNotFound,0);
}
- (NSRange)sentenceRangeForRange:(NSRange)range {
    mineCheckRange(range, _string.length);
    if (range.location == _string.length) return range;
    NSRange first = [self tokenRangeAtIndex:range.location unit:NSLinguisticTaggerUnitSentence];
    if (!range.length || first.location == NSNotFound) return first;
    NSRange last = [self tokenRangeAtIndex:NSMaxRange(range)-1 unit:NSLinguisticTaggerUnitSentence];
    return NSUnionRange(first,last);
}
- (NSOrthography *)orthographyAtIndex:(NSUInteger)index effectiveRange:(NSRange *)range {
    NSRange sentence = [self tokenRangeAtIndex:index unit:NSLinguisticTaggerUnitSentence], overrideRange = sentence;
    NSOrthography *explicit = [_orthographies attribute:orthographyKey atIndex:index effectiveRange:&overrideRange];
    if (explicit) { if (range) *range = overrideRange; return explicit; }
    sentence = NSIntersectionRange(sentence, overrideRange);
    if (range) *range = sentence;
    NSString *script = scriptForText([self mineCharacters].bytes, sentence);
    NSString *language = languageForText([_string substringWithRange:sentence], script);
    if (!language || [language isEqual:@"und"]) language = self.dominantLanguage ?: @"und";
    if ([script isEqual:@"Hani"] && [language hasPrefix:@"zh-"]) script = [language substringFromIndex:3];
    return [NSOrthography orthographyWithDominantScript:script languageMap:@{script:@[language]}];
}
- (NSLinguisticTag)mineTag:(LinguisticToken)token unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme {
    if (![_tagSchemes containsObject:scheme]) return nil;
    if ([scheme isEqual:NSLinguisticTagSchemeTokenType] && unit == NSLinguisticTaggerUnitWord) {
        switch (token.type) {
            case NSLinguisticTaggerOmitWords: return NSLinguisticTagWord;
            case NSLinguisticTaggerOmitWhitespace: return NSLinguisticTagWhitespace;
            case NSLinguisticTaggerOmitPunctuation: return NSLinguisticTagPunctuation;
            default: return NSLinguisticTagOther;
        }
    }
    BOOL languageScheme = [scheme isEqual:NSLinguisticTagSchemeLanguage];
    if (!languageScheme && ![scheme isEqual:NSLinguisticTagSchemeScript]) return nil;
    NSOrthography *orthography = [_orthographies attribute:orthographyKey atIndex:token.range.location effectiveRange:NULL];
    if (languageScheme && !orthography &&
        (unit == NSLinguisticTaggerUnitDocument || unit == NSLinguisticTaggerUnitWord)) return self.dominantLanguage;
    NSString *script = scriptForText([self mineCharacters].bytes, token.range);
    if (languageScheme) {
        if (orthography) return [orthography dominantLanguageForScript:script] ?: orthography.dominantLanguage;
        NSString *language = languageForText([_string substringWithRange:token.range], script);
        return [language isEqual:@"und"] ? self.dominantLanguage : language;
    }
    if ([script isEqual:@"Hani"]) {
        NSString *language = orthography.dominantLanguage ?: self.dominantLanguage;
        if ([language hasPrefix:@"zh-"]) return [language substringFromIndex:3];
        if ([language isEqual:@"ja"]) return @"Jpan";
        if ([language isEqual:@"ko"]) return @"Kore";
    }
    return orthography && [script isEqual:@"Zyyy"] ? orthography.dominantScript : script;
}
- (NSLinguisticTag)tagAtIndex:(NSUInteger)index unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme tokenRange:(NSRange *)range {
    NSRange tokenRange = [self tokenRangeAtIndex:index unit:unit];
    if (range) *range = tokenRange;
    NSData *data = [self mineTokens:unit];
    const LinguisticToken *tokens = data.bytes;
    return tokenRange.location == NSNotFound ? nil : [self mineTag:tokens[firstToken(data,index)] unit:unit scheme:scheme];
}
- (NSLinguisticTag)tagAtIndex:(NSUInteger)index scheme:(NSLinguisticTagScheme)scheme tokenRange:(NSRange *)range sentenceRange:(NSRange *)sentence {
    if (sentence) *sentence = [self tokenRangeAtIndex:index unit:NSLinguisticTaggerUnitSentence];
    return [self tagAtIndex:index unit:NSLinguisticTaggerUnitWord scheme:scheme tokenRange:range];
}
- (void)enumerateTagsInRange:(NSRange)range unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme
                     options:(NSLinguisticTaggerOptions)options usingBlock:(void (^)(NSLinguisticTag, NSRange, BOOL *))block {
    mineCheckRange(range, _string.length);
    if (!range.length || !block) return;
    NSData *data = [[[self mineTokens:unit] retain] autorelease];
    const LinguisticToken *tokens = data.bytes;
    BOOL stop = NO;
    options |= _options;
    for (NSUInteger i = firstToken(data,range.location); i < data.length / sizeof(*tokens) && !stop; ++i) {
        LinguisticToken token = tokens[i];
        if (token.range.location >= NSMaxRange(range)) break;
        if (unit != NSLinguisticTaggerUnitWord || !(token.type & options))
            block([self mineTag:token unit:unit scheme:scheme], token.range, &stop);
    }
}
- (void)enumerateTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options
                  usingBlock:(void (^)(NSLinguisticTag, NSRange, NSRange, BOOL *))block {
    if (!block) return;
    [self enumerateTagsInRange:range unit:NSLinguisticTaggerUnitWord scheme:scheme options:options
                     usingBlock:^(NSLinguisticTag tag, NSRange token, BOOL *stop) {
        block(tag, token, [self tokenRangeAtIndex:token.location unit:NSLinguisticTaggerUnitSentence], stop);
    }];
}
- (NSArray *)tagsInRange:(NSRange)range unit:(NSLinguisticTaggerUnit)unit scheme:(NSLinguisticTagScheme)scheme
                 options:(NSLinguisticTaggerOptions)options tokenRanges:(NSArray **)ranges {
    NSMutableArray *tags = [NSMutableArray array], *locations = ranges ? [NSMutableArray array] : nil;
    [self enumerateTagsInRange:range unit:unit scheme:scheme options:options usingBlock:^(NSLinguisticTag tag, NSRange token, BOOL *stop) {
        if (tag) { [tags addObject:tag]; [locations addObject:[NSValue valueWithRange:token]]; }
    }];
    if (ranges) *ranges = [[locations copy] autorelease];
    return [[tags copy] autorelease];
}
- (NSArray *)tagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme options:(NSLinguisticTaggerOptions)options tokenRanges:(NSArray **)ranges {
    return [self tagsInRange:range unit:NSLinguisticTaggerUnitWord scheme:scheme options:options tokenRanges:ranges];
}
- (void)dealloc {
    [self mineResetAnalysis];
    [_tagSchemes release]; [_string release]; [_orthographies release];
    [super dealloc];
}
@end

static NSLinguisticTagger *taggerForString(NSString *string, NSLinguisticTagScheme scheme, NSOrthography *orthography) {
    NSLinguisticTagger *tagger = [[[NSLinguisticTagger alloc] initWithTagSchemes:@[scheme] options:0] autorelease];
    tagger.string = string;
    if (orthography) [tagger setOrthography:orthography range:NSMakeRange(0,string.length)];
    return tagger;
}
@implementation NSString (NSLinguisticAnalysis)
- (NSArray *)linguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme
                           options:(NSLinguisticTaggerOptions)options orthography:(NSOrthography *)orthography tokenRanges:(NSArray **)ranges {
    return [taggerForString(self,scheme,orthography) tagsInRange:range scheme:scheme options:options tokenRanges:ranges];
}
- (void)enumerateLinguisticTagsInRange:(NSRange)range scheme:(NSLinguisticTagScheme)scheme
                               options:(NSLinguisticTaggerOptions)options orthography:(NSOrthography *)orthography
                            usingBlock:(void (^)(NSLinguisticTag,NSRange,NSRange,BOOL *))block {
    [taggerForString(self,scheme,orthography) enumerateTagsInRange:range scheme:scheme options:options usingBlock:block];
}
@end
