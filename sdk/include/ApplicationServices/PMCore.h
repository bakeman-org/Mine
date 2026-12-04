/* SPDX-License-Identifier: MIT -- Carbon printing subset (headless). */
#pragma once
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFDictionary.h>
#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFURL.h>
#include <CoreGraphics/CGContext.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef double PMScalar;
typedef struct PMRect { PMScalar top, left, bottom, right; } PMRect;
typedef struct PMResolution { PMScalar h, v; } PMResolution;
typedef struct OpaquePMPrintSession *PMPrintSession;
typedef struct OpaquePMPrintSettings *PMPrintSettings;
typedef struct OpaquePMPageFormat *PMPageFormat;
typedef struct OpaquePMPrinter *PMPrinter;
typedef struct OpaquePMPaper *PMPaper;
typedef int32_t PMOrientation, PMDuplexMode, PMDestinationType;
enum { kPMPortrait=1, kPMLandscape=2, kPMReversePortrait=3, kPMReverseLandscape=4 };
enum { kPMDuplexNone=1, kPMDuplexDuplexTumble=2, kPMDuplexDuplexNoTumble=3 };
enum { kPMDestinationInvalid=0, kPMDestinationPrinter=1, kPMDestinationPreview=3,
       kPMDestinationFile=4, kPMDestinationPDF=5 };
enum { kPMSuccess=0 };
typedef int32_t PMSessionError;
PMSessionError PMCreateSession(PMPrintSession *);
PMSessionError PMRelease(void *object);
PMSessionError PMSessionCopyDestinationLocation(PMPrintSession, CFURLRef *);
PMSessionError PMSessionCopyDestinationFormat(PMPrintSession, CFStringRef *);
PMSessionError PMSessionGetDestinationType(PMPrintSession, PMDestinationType *);
PMSessionError PMSessionSetDestination(PMPrintSession, PMDestinationType, CFStringRef, CFStringRef);
PMSessionError PMSessionGetCurrentPrinter(PMPrintSession, PMPrinter *);
PMSessionError PMSessionSetCurrentPMPrinter(PMPrintSession, PMPrinter);
PMSessionError PMSessionValidatePageFormat(PMPrintSession, PMPageFormat, Boolean *);
PMSessionError PMSessionValidatePrintSettings(PMPrintSession, PMPrintSettings, Boolean *);
PMSessionError PMSessionBeginCGDocumentNoDialog(PMPrintSession, PMPrintSettings, PMPageFormat);
PMSessionError PMSessionGetCGGraphicsContext(PMPrintSession, CGContextRef *);
PMSessionError PMSessionBeginPageNoDialog(PMPrintSession, PMPageFormat, PMRect *);
PMSessionError PMSessionEndPageNoDialog(PMPrintSession);
PMSessionError PMSessionEndDocumentNoDialog(PMPrintSession);
PMSessionError PMCopyPageFormat(PMPageFormat, PMPageFormat);
PMSessionError PMCopyPrintSettings(PMPrintSettings, PMPrintSettings);
PMSessionError PMCreatePageFormatWithPMPaper(PMPageFormat *, PMPaper);
PMSessionError PMPrintSettingsSetValue(PMPrintSettings, CFStringRef, CFTypeRef);
CFDataRef PMPrintSettingsCreateDataRepresentation(PMPrintSettings);
CFDataRef PMPageFormatCreateDataRepresentation(PMPageFormat);
PMSessionError PMPageFormatCreateWithDataRepresentation(CFDataRef, PMPageFormat *);
PMSessionError PMPrintSettingsCreateWithDataRepresentation(CFDataRef, PMPrintSettings *);
PMSessionError PMPrintSettingsSetJobName(PMPrintSettings, CFStringRef);
PMSessionError PMSetDuplex(PMPrintSettings, PMDuplexMode);
PMSessionError PMSetCollate(PMPrintSettings, Boolean);
PMSessionError PMSetCopies(PMPrintSettings, uint32_t, Boolean);
PMSessionError PMSetLastPage(PMPrintSettings, Boolean);
PMSessionError PMSetFirstPage(PMPrintSettings, uint32_t, Boolean);
PMSessionError PMSetOrientation(PMPageFormat, PMOrientation, Boolean);
PMSessionError PMPaperGetPPDPaperName(PMPaper, CFStringRef *);
PMSessionError PMPaperGetHeight(PMPaper, double *);
PMSessionError PMPaperGetWidth(PMPaper, double *);
PMSessionError PMPaperCreateCustom(PMPrinter, CFStringRef, CFStringRef, double, double,
                                   const PMRect *, PMPaper *);
PMSessionError PMPaperGetMargins(PMPaper, PMRect *);
PMSessionError PMGetPageFormatPaper(PMPageFormat, PMPaper *);
PMSessionError PMPrinterCreateFromPrinterID(CFStringRef, PMPrinter *);
PMSessionError PMPrinterGetIndexedPrinterResolution(PMPrinter, uint32_t, PMResolution *);
PMSessionError PMPrinterGetPrinterResolutionCount(PMPrinter, uint32_t *);
PMSessionError PMPrinterGetID(PMPrinter, CFStringRef *);
PMSessionError PMPrinterGetPaperList(PMPrinter, CFArrayRef *);
PMSessionError PMPrinterSetOutputResolution(PMPrinter, const PMResolution *);
PMSessionError PMGetAdjustedPaperRect(PMPageFormat, PMRect *);
PMSessionError PMGetAdjustedPageRect(PMPageFormat, PMRect *);
PMSessionError PMGetOrientation(PMPageFormat, PMOrientation *);
typedef uint32_t PMPrinterState;
enum { kPMPrinterIdle = 3, kPMPrinterProcessing = 4, kPMPrinterStopped = 5 };
PMSessionError PMRetain(void *);
PMSessionError PMCreatePageFormat(PMPageFormat *);
PMSessionError PMCreatePrintSettings(PMPrintSettings *);
PMSessionError PMSessionDefaultPageFormat(PMPrintSession, PMPageFormat);
PMSessionError PMSessionDefaultPrintSettings(PMPrintSession, PMPrintSettings);
PMSessionError PMGetCollate(PMPrintSettings, Boolean *);
PMSessionError PMGetCopies(PMPrintSettings, uint32_t *);
PMSessionError PMGetDuplex(PMPrintSettings, PMDuplexMode *);
PMSessionError PMPrintSettingsGetJobName(PMPrintSettings, CFStringRef *);
PMSessionError PMPaperCreateLocalizedName(PMPaper, PMPrinter, CFStringRef *);
PMSessionError PMPrinterGetName(PMPrinter, CFStringRef *);
PMSessionError PMPrinterCopyDescriptionURL(PMPrinter, CFStringRef, CFURLRef *);
PMSessionError PMPrinterGetLocation(PMPrinter, CFStringRef *);
PMSessionError PMPrinterGetMakeAndModelName(PMPrinter, CFStringRef *);
PMSessionError PMPrinterGetMimeTypes(PMPrinter, PMPaper, CFArrayRef *);
PMSessionError PMPrinterGetOutputResolution(PMPrinter, PMPaper, PMResolution *);
PMSessionError PMPrinterGetState(PMPrinter, PMPrinterState *);
Boolean PMPrinterIsDefault(PMPrinter);
PMSessionError PMPrinterIsRemote(PMPrinter, Boolean *);
PMSessionError PMServerCreatePrinterList(CFArrayRef *);
#ifdef __cplusplus
}
#endif
