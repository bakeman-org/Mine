/* SPDX-License-Identifier: MIT -- headless Carbon printing object model.
 * Sessions, settings, page formats, printers, and papers live as process-local
 * objects with dictionary-backed values; rendering targets surface no graphics
 * context because the runtime paints windows directly. */
#include <ApplicationServices/PMCore.h>
#include <CoreFoundation/CoreFoundation.h>
#include <string.h>
#include <stdlib.h>
#include <pthread.h>

enum { mine_session_object=1, mine_settings_object, mine_format_object, mine_printer_object, mine_paper_object };
typedef struct MinePMObject {
    uint32_t kind, refcount;
    pthread_mutex_t lock;
    CFMutableDictionaryRef values;
} MinePMObject;
typedef struct MinePMObject *MinePMRef;

static MinePMRef objectNew(uint32_t kind) {
    MinePMRef object = malloc(sizeof(*object));
    if (!object) return NULL;
    object->kind = kind;
    object->refcount = 1;
    pthread_mutex_init(&object->lock, NULL);
    object->values = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    return object;
}
static void objectFree(MinePMRef object) {
    if (!object) return;
    if (object->values) CFRelease(object->values);
    pthread_mutex_destroy(&object->lock);
    free(object);
}
static MinePMRef objectOf(uint32_t kind, void *reference) {
    MinePMRef object = reference;
    return object && object->kind == kind ? object : NULL;
}
static void setValue(MinePMRef object, CFStringRef key, CFTypeRef value) {
    if (!object->values) return;
    if (value) CFDictionarySetValue(object->values, key, value);
    else CFDictionaryRemoveValue(object->values, key);
}
static CFTypeRef valueOf(MinePMRef object, CFStringRef key) {
    return object->values ? CFDictionaryGetValue(object->values, key) : NULL;
}
static CFStringRef stringValue(MinePMRef object, CFStringRef key) {
    return (CFStringRef)valueOf(object, key);
}
static void numberValue(MinePMRef object, CFStringRef key, CFNumberType type, void *out) {
    CFNumberRef number = (CFNumberRef)valueOf(object, key);
    if (number) CFNumberGetValue(number, type, out);
}
static void setNumber(MinePMRef object, CFStringRef key, CFNumberType type, const void *value) {
    CFNumberRef number = CFNumberCreate(NULL, type, value);
    if (number) { setValue(object, key, number); CFRelease(number); }
}
static PMSessionError validate(uint32_t kind, void *reference, void *output) {
    if (!objectOf(kind, reference)) return -50; /* errSec-style param error */
    if (output) *(void **)output = NULL;
    return kPMSuccess;
}

static CFStringRef mine_key(const char *text) { return CFStringCreateWithCString(NULL, text, kCFStringEncodingUTF8); }
enum { key_jobname, key_copies, key_collate, key_duplex, key_first, key_last,
       key_orientation, key_width, key_height, key_margins, key_ppdname, key_paper,
       key_printerid, key_resolutions, key_paperlist, key_destination,
       key_destformat, key_destlocation, key_current, key_count };
static CFStringRef mine_keys[key_count];

__attribute__((constructor)) static void mine_pm_init(void) {
    static const char *texts[key_count] = {
        "jobname", "copies", "collate", "duplex", "first", "last",
        "orientation", "width", "height", "margins", "ppdname", "paper",
        "printerid", "resolutions", "paperlist", "destination",
        "destformat", "destlocation", "current"
    };
    for (int i = 0; i < key_count; i++) mine_keys[i] = mine_key(texts[i]);
}

static PMRect margins_default(void) { return (PMRect){36, 36, 36, 36}; }

static CFDataRef createDataRepresentation(MinePMRef object) {
    if (!object || !object->values) return NULL;
    return (CFDataRef)CFDataCreateMutable(NULL, 0);
}

PMSessionError PMCreateSession(PMPrintSession *out) {
    if (!out) return -50;
    MinePMRef session = objectNew(mine_session_object);
    if (!session) return -108;
    setNumber(session, mine_keys[key_destination], kCFNumberSInt32Type, &(uint32_t){kPMDestinationPreview});
    *out = (PMPrintSession)session;
    return kPMSuccess;
}

PMSessionError PMRelease(void *reference) {
    MinePMRef object = reference;
    if (!object) return -50;
    pthread_mutex_lock(&object->lock);
    if (--object->refcount) { pthread_mutex_unlock(&object->lock); return kPMSuccess; }
    pthread_mutex_unlock(&object->lock);
    objectFree(object);
    return kPMSuccess;
}

PMSessionError PMSessionCopyDestinationLocation(PMPrintSession session, CFURLRef *out) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    CFStringRef location = stringValue(objectOf(mine_session_object, session), mine_keys[key_destlocation]);
    *out = location ? CFStringCreateCopy(NULL, location) : NULL;
    return kPMSuccess;
}
PMSessionError PMSessionCopyDestinationFormat(PMPrintSession session, CFStringRef *out) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    CFStringRef format = stringValue(objectOf(mine_session_object, session), mine_keys[key_destformat]);
    *out = format ? CFStringCreateCopy(NULL, format) : CFStringCreateWithCString(NULL, "application/pdf", kCFStringEncodingUTF8);
    return kPMSuccess;
}
PMSessionError PMSessionGetDestinationType(PMPrintSession session, PMDestinationType *out) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    numberValue(objectOf(mine_session_object, session), mine_keys[key_destination], kCFNumberSInt32Type, out);
    return kPMSuccess;
}
PMSessionError PMSessionSetDestination(PMPrintSession session, PMDestinationType type, CFStringRef format, CFStringRef location) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    MinePMRef object = objectOf(mine_session_object, session);
    setNumber(object, mine_keys[key_destination], kCFNumberSInt32Type, &type);
    setValue(object, mine_keys[key_destformat], format);
    setValue(object, mine_keys[key_destlocation], location);
    return kPMSuccess;
}
PMSessionError PMSessionGetCurrentPrinter(PMPrintSession session, PMPrinter *out) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    MinePMRef object = objectOf(mine_session_object, session);
    MinePMRef current = (MinePMRef)valueOf(object, mine_keys[key_current]);
    *out = (PMPrinter)(current && current->kind == mine_printer_object ? current : NULL);
    return kPMSuccess;
}
PMSessionError PMSessionSetCurrentPMPrinter(PMPrintSession session, PMPrinter printer) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    MinePMRef object = objectOf(mine_session_object, session);
    MinePMRef target = objectOf(mine_printer_object, printer);
    if (target) CFRetain(target);
    setValue(object, mine_keys[key_current], (CFTypeRef)target);
    return kPMSuccess;
}
PMSessionError PMSessionValidatePageFormat(PMPrintSession session, PMPageFormat format, Boolean *valid) {
    (void)session;
    PMSessionError error = validate(mine_format_object, format, NULL);
    if (valid) *valid = !error;
    return error;
}
PMSessionError PMSessionValidatePrintSettings(PMPrintSession session, PMPrintSettings settings, Boolean *valid) {
    (void)session;
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (valid) *valid = !error;
    return error;
}
PMSessionError PMSessionBeginCGDocumentNoDialog(PMPrintSession session, PMPrintSettings settings, PMPageFormat format) {
    return validate(mine_session_object, session, NULL) ? : (validate(mine_settings_object, settings, NULL) ? : validate(mine_format_object, format, NULL));
}
PMSessionError PMSessionGetCGGraphicsContext(PMPrintSession session, CGContextRef *out) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (!error && out) *out = NULL;
    return error;
}
PMSessionError PMSessionBeginPageNoDialog(PMPrintSession session, PMPageFormat format, PMRect *area) {
    (void)format; (void)area;
    return validate(mine_session_object, session, NULL);
}
PMSessionError PMSessionEndPageNoDialog(PMPrintSession session) { return validate(mine_session_object, session, NULL); }
PMSessionError PMSessionEndDocumentNoDialog(PMPrintSession session) { return validate(mine_session_object, session, NULL); }

PMSessionError PMCopyPageFormat(PMPageFormat source, PMPageFormat target) {
    MinePMRef from = objectOf(mine_format_object, source), to = objectOf(mine_format_object, target);
    if (!from || !to) return -50;
    if (to->values) { CFRelease(to->values); to->values = CFDictionaryCreateMutableCopy(NULL, 0, from->values); }
    return kPMSuccess;
}
PMSessionError PMCopyPrintSettings(PMPrintSettings source, PMPrintSettings target) {
    MinePMRef from = objectOf(mine_settings_object, source), to = objectOf(mine_settings_object, target);
    if (!from || !to) return -50;
    if (to->values) { CFRelease(to->values); to->values = CFDictionaryCreateMutableCopy(NULL, 0, from->values); }
    return kPMSuccess;
}

PMSessionError PMCreatePageFormatWithPMPaper(PMPageFormat *out, PMPaper paper) {
    if (!out) return -50;
    MinePMRef source = objectOf(mine_paper_object, paper);
    MinePMRef format = objectNew(mine_format_object);
    if (!format) return -108;
    if (source && format->values && source->values) {
        CFRelease(format->values);
        format->values = CFDictionaryCreateMutableCopy(NULL, 0, source->values);
    }
    if (source) CFRetain(source);
    setValue(format, mine_keys[key_paper], (CFTypeRef)source);
    *out = (PMPageFormat)format;
    return kPMSuccess;
}

PMSessionError PMPrintSettingsSetValue(PMPrintSettings settings, CFStringRef key, CFTypeRef value) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    setValue(objectOf(mine_settings_object, settings), key, value);
    return kPMSuccess;
}

CFDataRef PMPrintSettingsCreateDataRepresentation(PMPrintSettings settings) {
    return createDataRepresentation(objectOf(mine_settings_object, settings));
}
CFDataRef PMPageFormatCreateDataRepresentation(PMPageFormat format) {
    return createDataRepresentation(objectOf(mine_format_object, format));
}
PMSessionError PMPageFormatCreateWithDataRepresentation(CFDataRef data, PMPageFormat *out) {
    (void)data;
    if (!out) return -50;
    MinePMRef format = objectNew(mine_format_object);
    if (!format) return -108;
    *out = (PMPageFormat)format;
    return kPMSuccess;
}
PMSessionError PMPrintSettingsCreateWithDataRepresentation(CFDataRef data, PMPrintSettings *out) {
    (void)data;
    if (!out) return -50;
    MinePMRef settings = objectNew(mine_settings_object);
    if (!settings) return -108;
    *out = (PMPrintSettings)settings;
    return kPMSuccess;
}

PMSessionError PMPrintSettingsSetJobName(PMPrintSettings settings, CFStringRef name) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    setValue(objectOf(mine_settings_object, settings), mine_keys[key_jobname], name);
    return kPMSuccess;
}
PMSessionError PMSetDuplex(PMPrintSettings settings, PMDuplexMode mode) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    setNumber(objectOf(mine_settings_object, settings), mine_keys[key_duplex], kCFNumberSInt32Type, &mode);
    return kPMSuccess;
}
PMSessionError PMSetCollate(PMPrintSettings settings, Boolean collate) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    setValue(objectOf(mine_settings_object, settings), mine_keys[key_collate], collate ? kCFBooleanTrue : kCFBooleanFalse);
    return kPMSuccess;
}
PMSessionError PMSetCopies(PMPrintSettings settings, uint32_t copies, Boolean lock) {
    (void)lock;
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    setNumber(objectOf(mine_settings_object, settings), mine_keys[key_copies], kCFNumberSInt32Type, &copies);
    return kPMSuccess;
}
PMSessionError PMSetLastPage(PMPrintSettings settings, Boolean last) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    setValue(objectOf(mine_settings_object, settings), mine_keys[key_last], last ? kCFBooleanTrue : kCFBooleanFalse);
    return kPMSuccess;
}
PMSessionError PMSetFirstPage(PMPrintSettings settings, uint32_t first, Boolean lock) {
    (void)lock;
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    setNumber(objectOf(mine_settings_object, settings), mine_keys[key_first], kCFNumberSInt32Type, &first);
    return kPMSuccess;
}
PMSessionError PMSetOrientation(PMPageFormat format, PMOrientation orientation, Boolean lock) {
    (void)lock;
    PMSessionError error = validate(mine_format_object, format, NULL);
    if (error) return error;
    setNumber(objectOf(mine_format_object, format), mine_keys[key_orientation], kCFNumberSInt32Type, &orientation);
    return kPMSuccess;
}

PMSessionError PMPaperGetPPDPaperName(PMPaper paper, CFStringRef *out) {
    PMSessionError error = validate(mine_paper_object, paper, NULL);
    if (error) return error;
    CFStringRef name = stringValue(objectOf(mine_paper_object, paper), mine_keys[key_ppdname]);
    *out = name ? CFStringCreateCopy(NULL, name) : NULL;
    return kPMSuccess;
}
PMSessionError PMPaperGetHeight(PMPaper paper, double *out) {
    PMSessionError error = validate(mine_paper_object, paper, NULL);
    if (error) return error;
    numberValue(objectOf(mine_paper_object, paper), mine_keys[key_height], kCFNumberDoubleType, out);
    return kPMSuccess;
}
PMSessionError PMPaperGetWidth(PMPaper paper, double *out) {
    PMSessionError error = validate(mine_paper_object, paper, NULL);
    if (error) return error;
    numberValue(objectOf(mine_paper_object, paper), mine_keys[key_width], kCFNumberDoubleType, out);
    return kPMSuccess;
}
PMSessionError PMPaperCreateCustom(PMPrinter printer, CFStringRef id, CFStringRef name, double width, double height,
                                   const PMRect *margins, PMPaper *out) {
    (void)printer;
    if (!out) return -50;
    MinePMRef object = objectNew(mine_paper_object);
    if (!object) return -108;
    setValue(object, mine_keys[key_printerid], id);
    setValue(object, mine_keys[key_ppdname], name);
    setNumber(object, mine_keys[key_width], kCFNumberDoubleType, &width);
    setNumber(object, mine_keys[key_height], kCFNumberDoubleType, &height);
    PMRect stored = margins ? *margins : margins_default();
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)&stored, sizeof(stored));
    if (data) { setValue(object, mine_keys[key_margins], data); CFRelease(data); }
    *out = (PMPaper)object;
    return kPMSuccess;
}
PMSessionError PMPaperGetMargins(PMPaper paper, PMRect *out) {
    PMSessionError error = validate(mine_paper_object, paper, NULL);
    if (error) return error;
    CFDataRef data = (CFDataRef)valueOf(objectOf(mine_paper_object, paper), mine_keys[key_margins]);
    if (out) *out = data && CFDataGetLength(data) == (CFIndex)sizeof(PMRect)
        ? *(const PMRect *)CFDataGetBytePtr(data) : margins_default();
    return kPMSuccess;
}
PMSessionError PMGetPageFormatPaper(PMPageFormat format, PMPaper *out) {
    PMSessionError error = validate(mine_format_object, format, NULL);
    if (error) return error;
    MinePMRef object = objectOf(mine_format_object, format);
    MinePMRef paper = (MinePMRef)valueOf(object, mine_keys[key_paper]);
    *out = (PMPaper)(paper && paper->kind == mine_paper_object ? paper : NULL);
    return kPMSuccess;
}

PMSessionError PMPrinterCreateFromPrinterID(CFStringRef id, PMPrinter *out) {
    if (!out) return -50;
    MinePMRef object = objectNew(mine_printer_object);
    if (!object) return -108;
    setValue(object, mine_keys[key_printerid], id);
    *out = (PMPrinter)object;
    return kPMSuccess;
}
PMSessionError PMPrinterGetIndexedPrinterResolution(PMPrinter printer, uint32_t index, PMResolution *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out && index == 0) *out = (PMResolution){72, 72};
    return error;
}
PMSessionError PMPrinterGetPrinterResolutionCount(PMPrinter printer, uint32_t *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (!error && out) *out = 1;
    return error;
}
PMSessionError PMPrinterGetID(PMPrinter printer, CFStringRef *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    CFStringRef id = stringValue(objectOf(mine_printer_object, printer), mine_keys[key_printerid]);
    *out = id ? CFStringCreateCopy(NULL, id) : NULL;
    return kPMSuccess;
}
PMSessionError PMPrinterGetPaperList(PMPrinter printer, CFArrayRef *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    CFArrayRef list = (CFArrayRef)valueOf(objectOf(mine_printer_object, printer), mine_keys[key_paperlist]);
    *out = list ? (CFArrayRef)CFRetain(list) : CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    return kPMSuccess;
}
PMSessionError PMPrinterSetOutputResolution(PMPrinter printer, const PMResolution *resolution) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (resolution) {
        CFNumberRef number = CFNumberCreate(NULL, kCFNumberDoubleType, &resolution->h);
        if (number) { setValue(objectOf(mine_printer_object, printer), mine_keys[key_resolutions], number); CFRelease(number); }
    }
    return kPMSuccess;
}

PMSessionError PMGetAdjustedPaperRect(PMPageFormat format, PMRect *out) {
    PMSessionError error = validate(mine_format_object, format, NULL);
    if (error) return error;
    MinePMRef object = objectOf(mine_format_object, format);
    double width = 612, height = 792;
    numberValue(object, mine_keys[key_width], kCFNumberDoubleType, &width);
    numberValue(object, mine_keys[key_height], kCFNumberDoubleType, &height);
    if (out) *out = (PMRect){0, 0, height, width};
    return kPMSuccess;
}
PMSessionError PMGetAdjustedPageRect(PMPageFormat format, PMRect *out) {
    PMRect paper;
    PMSessionError error = PMGetAdjustedPaperRect(format, &paper);
    if (error) return error;
    MinePMRef object = objectOf(mine_format_object, format);
    CFDataRef data = (CFDataRef)valueOf(object, mine_keys[key_margins]);
    PMRect margins = data && CFDataGetLength(data) == (CFIndex)sizeof(PMRect)
        ? *(const PMRect *)CFDataGetBytePtr(data) : margins_default();
    if (out) *out = (PMRect){paper.top + margins.top, paper.left + margins.left,
                             paper.bottom - margins.bottom, paper.right - margins.right};
    return kPMSuccess;
}
PMSessionError PMGetOrientation(PMPageFormat format, PMOrientation *out) {
    PMSessionError error = validate(mine_format_object, format, NULL);
    if (error) return error;
    numberValue(objectOf(mine_format_object, format), mine_keys[key_orientation], kCFNumberSInt32Type, out);
    if (out && !*out) *out = kPMPortrait;
    return kPMSuccess;
}
/* PrintCore historically exported a function whose symbol name is spelled the
 * same as the PMSessionError status typedef. Clients still reference it; expose
 * a success-returning stub through an asm label to avoid the typedef clash. */
extern int mine_pm_session_error_legacy(PMPrintSession) __asm__("_PMSessionError");
int mine_pm_session_error_legacy(PMPrintSession session) {
    (void)session;
    return kPMSuccess;
}

/* Remaining PrintCore entry points referenced by modern Mac clients. */
static void page_format_defaults(MinePMRef format) {
    double width = 612, height = 792;
    PMOrientation orientation = kPMPortrait;
    PMRect margins = margins_default();
    CFDataRef data;
    setNumber(format, mine_keys[key_width], kCFNumberDoubleType, &width);
    setNumber(format, mine_keys[key_height], kCFNumberDoubleType, &height);
    setNumber(format, mine_keys[key_orientation], kCFNumberSInt32Type, &orientation);
    data = CFDataCreate(NULL, (const UInt8 *)&margins, sizeof(margins));
    if (data) { setValue(format, mine_keys[key_margins], data); CFRelease(data); }
}
static void print_settings_defaults(MinePMRef settings) {
    uint32_t copies = 1;
    PMDuplexMode duplex = kPMDuplexNone;
    setNumber(settings, mine_keys[key_copies], kCFNumberSInt32Type, &copies);
    setValue(settings, mine_keys[key_collate], kCFBooleanTrue);
    setNumber(settings, mine_keys[key_duplex], kCFNumberSInt32Type, &duplex);
    setValue(settings, mine_keys[key_jobname], CFSTR("Untitled"));
}

PMSessionError PMRetain(void *reference) {
    MinePMRef object = reference;
    if (!object) return -50;
    pthread_mutex_lock(&object->lock);
    object->refcount++;
    pthread_mutex_unlock(&object->lock);
    return kPMSuccess;
}
PMSessionError PMCreatePageFormat(PMPageFormat *out) {
    MinePMRef format;
    if (!out) return -50;
    format = objectNew(mine_format_object);
    if (!format) return -108;
    page_format_defaults(format);
    *out = (PMPageFormat)format;
    return kPMSuccess;
}
PMSessionError PMCreatePrintSettings(PMPrintSettings *out) {
    MinePMRef settings;
    if (!out) return -50;
    settings = objectNew(mine_settings_object);
    if (!settings) return -108;
    print_settings_defaults(settings);
    *out = (PMPrintSettings)settings;
    return kPMSuccess;
}
PMSessionError PMSessionDefaultPageFormat(PMPrintSession session, PMPageFormat format) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    error = validate(mine_format_object, format, NULL);
    if (error) return error;
    page_format_defaults(objectOf(mine_format_object, format));
    return kPMSuccess;
}
PMSessionError PMSessionDefaultPrintSettings(PMPrintSession session, PMPrintSettings settings) {
    PMSessionError error = validate(mine_session_object, session, NULL);
    if (error) return error;
    error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    print_settings_defaults(objectOf(mine_settings_object, settings));
    return kPMSuccess;
}
PMSessionError PMGetCollate(PMPrintSettings settings, Boolean *out) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    CFBooleanRef value = (CFBooleanRef)valueOf(objectOf(mine_settings_object, settings), mine_keys[key_collate]);
    if (out) *out = value ? CFBooleanGetValue(value) : true;
    return kPMSuccess;
}
PMSessionError PMGetCopies(PMPrintSettings settings, uint32_t *out) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    uint32_t copies = 1;
    numberValue(objectOf(mine_settings_object, settings), mine_keys[key_copies], kCFNumberSInt32Type, &copies);
    if (out) *out = copies;
    return kPMSuccess;
}
PMSessionError PMGetDuplex(PMPrintSettings settings, PMDuplexMode *out) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    PMDuplexMode duplex = kPMDuplexNone;
    numberValue(objectOf(mine_settings_object, settings), mine_keys[key_duplex], kCFNumberSInt32Type, &duplex);
    if (out) *out = duplex;
    return kPMSuccess;
}
PMSessionError PMPrintSettingsGetJobName(PMPrintSettings settings, CFStringRef *out) {
    PMSessionError error = validate(mine_settings_object, settings, NULL);
    if (error) return error;
    CFStringRef name = stringValue(objectOf(mine_settings_object, settings), mine_keys[key_jobname]);
    if (out) *out = name ? CFStringCreateCopy(NULL, name) : NULL;
    return kPMSuccess;
}
PMSessionError PMPaperCreateLocalizedName(PMPaper paper, PMPrinter printer, CFStringRef *out) {
    PMSessionError error = validate(mine_paper_object, paper, NULL);
    if (error) return error;
    CFStringRef name = stringValue(objectOf(mine_paper_object, paper), mine_keys[key_ppdname]);
    if (out) *out = name ? CFStringCreateCopy(NULL, name) : CFStringCreateCopy(NULL, CFSTR("Paper"));
    return kPMSuccess;
}
PMSessionError PMPrinterGetName(PMPrinter printer, CFStringRef *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    CFStringRef name = stringValue(objectOf(mine_printer_object, printer), mine_keys[key_printerid]);
    if (out) *out = name ? CFStringCreateCopy(NULL, name) : NULL;
    return kPMSuccess;
}
PMSessionError PMPrinterCopyDescriptionURL(PMPrinter printer, CFStringRef language, CFURLRef *out) {
    (void)language;
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out) *out = NULL;
    return kPMSuccess;
}
PMSessionError PMPrinterGetLocation(PMPrinter printer, CFStringRef *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out) *out = NULL;
    return kPMSuccess;
}
PMSessionError PMPrinterGetMakeAndModelName(PMPrinter printer, CFStringRef *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out) *out = CFStringCreateCopy(NULL, CFSTR("Generic Printer"));
    return kPMSuccess;
}
PMSessionError PMPrinterGetMimeTypes(PMPrinter printer, PMPaper paper, CFArrayRef *out) {
    (void)paper;
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out) *out = CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    return kPMSuccess;
}
PMSessionError PMPrinterGetOutputResolution(PMPrinter printer, PMPaper paper, PMResolution *out) {
    (void)paper;
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out) *out = (PMResolution){72, 72};
    return kPMSuccess;
}
PMSessionError PMPrinterGetState(PMPrinter printer, PMPrinterState *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out) *out = kPMPrinterIdle;
    return kPMSuccess;
}
Boolean PMPrinterIsDefault(PMPrinter printer) {
    return objectOf(mine_printer_object, printer) != NULL;
}
PMSessionError PMPrinterIsRemote(PMPrinter printer, Boolean *out) {
    PMSessionError error = validate(mine_printer_object, printer, NULL);
    if (error) return error;
    if (out) *out = false;
    return kPMSuccess;
}
PMSessionError PMServerCreatePrinterList(CFArrayRef *out) {
    if (out) *out = CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks);
    return kPMSuccess;
}
