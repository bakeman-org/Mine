/* SPDX-License-Identifier: MIT -- own OpenType name-table reader; no synthesized names. */
#pragma once
#include <unicode/ucnv.h>
#include <unicode/ucnv_err.h>
#include <unicode/uloc.h>
static uint16_t mineName16(const uint8_t *p){return (uint16_t)p[0]<<8|p[1];}
static uint32_t mineName32(const uint8_t *p){return (uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3];}
static NSString *mineNameUnicode(const uint8_t *bytes,size_t length){
 if(!length||(length&1))return nil;size_t n=length/2;UniChar *units=malloc(n*sizeof(*units));if(!units)return nil;
 BOOL valid=YES;for(size_t i=0;i<n;i++)units[i]=mineName16(bytes+2*i);
 for(size_t i=0;i<n;i++){if(units[i]>=0xd800&&units[i]<=0xdbff){if(i+1>=n||units[i+1]<0xdc00||units[i+1]>0xdfff){valid=NO;break;}i++;}else if(units[i]>=0xdc00&&units[i]<=0xdfff){valid=NO;break;}}
 NSString *result=valid?[[NSString alloc]initWithCharacters:units length:n]:nil;free(units);return result;
}
static NSString *mineNameMacRoman(const uint8_t *bytes,size_t length){
 if(!length||length>INT32_MAX)return nil;UErrorCode status=U_ZERO_ERROR;UConverter *converter=ucnv_open("macintosh",&status);if(U_FAILURE(status)||!converter)return nil;
 ucnv_setToUCallBack(converter,UCNV_TO_U_CALLBACK_STOP,NULL,NULL,NULL,&status);
 int32_t needed=U_FAILURE(status)?0:ucnv_toUChars(converter,NULL,0,(const char*)bytes,length,&status);
 if((status!=U_BUFFER_OVERFLOW_ERROR&&U_FAILURE(status))||needed<=0){ucnv_close(converter);return nil;}
 UChar *units=malloc((size_t)needed*sizeof(*units));if(!units){ucnv_close(converter);return nil;}status=U_ZERO_ERROR;
 int32_t n=ucnv_toUChars(converter,units,needed,(const char*)bytes,length,&status);
 NSString *result=U_SUCCESS(status)&&n==needed?[[NSString alloc]initWithCharacters:(UniChar*)units length:n]:nil;
 free(units);ucnv_close(converter);return result;
}

static NSString *mineSFNTLanguage(unsigned platform,unsigned language) {
    if(platform==3) {
        char locale[ULOC_FULLNAME_CAPACITY],tag[ULOC_FULLNAME_CAPACITY];
        UErrorCode error=U_ZERO_ERROR;
        if(uloc_getLocaleForLCID(language,locale,sizeof(locale),&error)<=0||U_FAILURE(error))return nil;
        if(uloc_toLanguageTag(locale,tag,sizeof(tag),true,&error)<=0||U_FAILURE(error))return nil;
        return [NSString stringWithUTF8String:tag];
    }
    // These legacy platform-1 language IDs cover the Mac Roman names we decode.
    if(platform==1) {
        static NSString *const tags[]={@"en",@"fr",@"de",@"it",@"nl",@"sv",@"es",@"da",@"pt",@"no",
                                       @"he",@"ja",@"ar",@"fi",@"el",@"is",@"mt",@"tr",@"hr",@"zh-Hant",
                                       @"ur",@"hi",@"th",@"ko",@"lt",@"pl",@"hu",@"et",@"lv",@"se",
                                       @"fo",@"fa",@"ru",@"zh-Hans"};
        if(language<sizeof(tags)/sizeof(*tags))return tags[language];
    }
    return nil;
}

static BOOL mineSFNTLocale(NSString *tag,char *language,char *script) {
    char locale[ULOC_FULLNAME_CAPACITY],maximized[ULOC_FULLNAME_CAPACITY];
    int32_t consumed=0;
    const char *utf8=tag.UTF8String;
    UErrorCode error=U_ZERO_ERROR;
    if(!utf8)return NO;
    uloc_forLanguageTag(utf8,locale,sizeof(locale),&consumed,&error);
    if(U_FAILURE(error)||(size_t)consumed!=strlen(utf8))return NO;
    uloc_addLikelySubtags(locale,maximized,sizeof(maximized),&error);
    if(U_FAILURE(error))return NO;
    if(uloc_getLanguage(maximized,language,ULOC_LANG_CAPACITY,&error)<=0)return NO;
    uloc_getScript(maximized,script,ULOC_SCRIPT_CAPACITY,&error);
    return U_SUCCESS(error);
}

static int mineSFNTLanguageAffinity(NSString *tag,NSString *preference) {
    if(!tag.length||!preference.length)return 0;
    if([tag caseInsensitiveCompare:preference]==NSOrderedSame)return 2;
    char nameLanguage[ULOC_LANG_CAPACITY],nameScript[ULOC_SCRIPT_CAPACITY];
    char preferredLanguage[ULOC_LANG_CAPACITY],preferredScript[ULOC_SCRIPT_CAPACITY];
    if(!mineSFNTLocale(tag,nameLanguage,nameScript)||
       !mineSFNTLocale(preference,preferredLanguage,preferredScript))return 0;
    return !strcmp(nameLanguage,preferredLanguage)&&!strcmp(nameScript,preferredScript);
}

static CFStringRef mineCopySFNTName(CFDataRef data,uint16_t wanted,NSArray *preferences,CFStringRef *actualLanguage) {
    if(!data)return NULL;
    CFIndex size=CFDataGetLength(data);
    const uint8_t *bytes=CFDataGetBytePtr(data);
    if(size<6||!bytes)return NULL;
    unsigned version=mineName16(bytes),count=mineName16(bytes+2),storage=mineName16(bytes+4);
    size_t records=6+(size_t)count*12;
    if(version>1||records>(size_t)size||storage<records||storage>(size_t)size)return NULL;
    unsigned languages=0;
    if(version==1) {
        if(records+2>storage)return NULL;
        languages=mineName16(bytes+records);
        if(records+2+(size_t)languages*4>storage)return NULL;
    }
    NSString *best=nil,*bestLanguage=nil;
    NSUInteger bestPreference=NSNotFound;
    int bestScore=-1;
    for(unsigned i=0;i<count;i++) {
        const uint8_t *record=bytes+6+i*12;
        unsigned platform=mineName16(record),encoding=mineName16(record+2),language=mineName16(record+4);
        unsigned name=mineName16(record+6),length=mineName16(record+8),offset=mineName16(record+10);
        if(name!=wanted||!length||offset>(size_t)size-storage||length>(size_t)size-storage-offset)continue;
        NSString *tag=nil;
        BOOL english=NO;
        if(language>=0x8000) {
            unsigned index=language-0x8000;
            if(index>=languages)continue;
            const uint8_t *entry=bytes+records+2+index*4;
            unsigned n=mineName16(entry),off=mineName16(entry+2);
            if(off>(size_t)size-storage||n>(size_t)size-storage-off)continue;
            tag=[mineNameUnicode(bytes+storage+off,n) autorelease];
            if(!tag)continue;
            NSString *lower=tag.lowercaseString;
            english=[lower isEqual:@"en"]||[lower hasPrefix:@"en-"];
        } else {
            if(preferences||actualLanguage)tag=mineSFNTLanguage(platform,language);
            english=(platform==3&&(language&0x3ff)==9)||(platform==1&&language==0);
        }
        int score=-1;
        NSString *text=nil;
        if(platform==0&&encoding<=6) {
            score=15;
            text=mineNameUnicode(bytes+storage+offset,length);
        } else if(platform==3&&(encoding==0||encoding==1||encoding==10)) {
            score=20;
            text=mineNameUnicode(bytes+storage+offset,length);
        } else if(platform==1&&encoding==0) {
            score=10;
            text=mineNameMacRoman(bytes+storage+offset,length);
        }
        if(!text)continue;
        score+=english?100:language==0?50:0;
        NSUInteger priority=NSNotFound;
        for(NSUInteger n=0;n<preferences.count;n++) {
            int affinity=mineSFNTLanguageAffinity(tag,[preferences objectAtIndex:n]);
            if(!affinity)continue;
            priority=n;
            score+=affinity*1000;
            break;
        }
        if(!best||priority<bestPreference||(priority==bestPreference&&score>bestScore)) {
            [best release];
            best=text;
            bestLanguage=tag;
            bestPreference=priority;
            bestScore=score;
        } else {
            [text release];
        }
    }
    if(actualLanguage&&best)*actualLanguage=(CFStringRef)[bestLanguage copy];
    return (CFStringRef)best;
}
