/* SPDX-License-Identifier: MIT -- public AppKit ABI constants. */
#import <AppKit/NSAppKitConstants.h>

NSString *const NSAccessibilityCloseButtonAttribute = @"AXCloseButton";
NSString *const NSAccessibilityDescriptionAttribute = @"AXDescription";
NSString *const NSAccessibilityFullScreenButtonAttribute = @"AXFullScreenButton";
NSString *const NSAccessibilityHelpAttribute = @"AXHelp";
NSString *const NSAccessibilityMinimizeButtonAttribute = @"AXMinimizeButton";
NSString *const NSAccessibilityPressAction = @"AXPress";
NSString *const NSAccessibilityStandardWindowSubrole = @"AXStandardWindow";
NSString *const NSAccessibilitySubroleAttribute = @"AXSubrole";
NSString *const NSAccessibilityTitleAttribute = @"AXTitle";
NSString *const NSAccessibilityValueAttribute = @"AXValue";
NSString *const NSAccessibilityZoomButtonAttribute = @"AXZoomButton";
NSString *const NSFullScreenModeAllScreens = @"NSFullScreenModeAllScreens";
NSString *const NSFullScreenModeApplicationPresentationOptions = @"NSFullScreenModeApplicationPresentationOptions";
NSString *const NSFullScreenModeSetting = @"NSFullScreenModeSetting";
NSString *const NSFullScreenModeWindowLevel = @"NSFullScreenModeWindowLevel";
// Implemented AppKit API floor; independent of the selected process OS profile.
double NSAppKitVersionNumber = 1561.0;
NSString *const NSApplicationDidBecomeActiveNotification = @"NSApplicationDidBecomeActiveNotification";
NSString *const NSApplicationDidChangeScreenParametersNotification = @"NSApplicationDidChangeScreenParametersNotification";
NSString *const NSBackgroundColorAttributeName = @"NSBackgroundColor";
NSString *const NSBaselineOffsetAttributeName = @"NSBaselineOffset";
NSString *const NSKernAttributeName = @"NSKern";
NSString *const NSStrokeColorAttributeName = @"NSStrokeColor";
NSString *const NSStrokeWidthAttributeName = @"NSStrokeWidth";
NSString *const NSCharacterEncodingDocumentOption = @"CharacterEncoding";
NSString *const NSControlTintDidChangeNotification = @"NSControlTintDidChangeNotification";
const CGFloat NSDarkGray = 1.0 / 3.0;
/* The misspelled SDK export remains in use by precompiled AppKit clients. */
const CGFloat NSViewNoInstrinsicMetric = -1;
NSString *const NSFilenamesPboardType = @"NSFilenamesPboardType";
NSString *const NSImageNameComputer = @"NSComputer";
NSString *const NSImageNameNetwork = @"NSNetwork";
NSString *const NSImageNamePreferencesGeneral = @"NSPreferencesGeneral";
NSString *const NSImageNameActionTemplate = @"NSActionTemplate";
NSString *const NSImageNameCaution = @"NSCaution";
NSString *const NSImageNameGoLeftTemplate = @"NSGoLeftTemplate";
NSString *const NSImageNameGoRightTemplate = @"NSGoRightTemplate";
NSString *const NSImageNameInfo = @"NSInfo";
NSString *const NSImageNameMultipleDocuments = @"NSMultipleDocuments";
NSString *const NSImageNameQuickLookTemplate = @"NSQuickLookTemplate";
NSString *const NSImageNameRevealFreestandingTemplate = @"NSRevealFreestandingTemplate";
NSString *const NSImageNameSmartBadgeTemplate = @"NSSmartBadgeTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeHighTemplate = @"NSTouchBarAudioOutputVolumeHighTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeLowTemplate = @"NSTouchBarAudioOutputVolumeLowTemplate";
NSString *const NSImageNameTouchBarAudioOutputVolumeMediumTemplate = @"NSTouchBarAudioOutputVolumeMediumTemplate";
NSString *const NSImageNameTouchBarFastForwardTemplate = @"NSTouchBarFastForwardTemplate";
NSString *const NSImageNameTouchBarFavoriteOffTemplate = @"NSTouchBarFavoriteOffTemplate";
NSString *const NSImageNameTouchBarFavoriteOnTemplate = @"NSTouchBarFavoriteOnTemplate";
NSString *const NSImageNameTouchBarGetInfoTemplate = @"NSTouchBarGetInfoTemplate";
NSString *const NSImageNameTouchBarPauseTemplate = @"NSTouchBarPauseTemplate";
NSString *const NSImageNameTouchBarPlayTemplate = @"NSTouchBarPlayTemplate";
NSString *const NSImageNameTouchBarRewindTemplate = @"NSTouchBarRewindTemplate";
NSString *const NSParagraphStyleAttributeName = @"NSParagraphStyle";
NSString *const NSLigatureAttributeName = @"NSLigature";
NSString *const NSObliquenessAttributeName = @"NSObliqueness";
NSString *const NSExpansionAttributeName = @"NSExpansion";
NSString *const NSImageHintCTM = @"NSImageHintCTM";
NSString *const NSImageHintInterpolation = @"NSImageHintInterpolation";
NSString *const NSAllRomanInputSourcesLocaleIdentifier = @"NSAllRomanInputSourcesLocaleIdentifier";
NSString *const NSPasteboardTypeString = @"public.utf8-plain-text";
NSString *const NSPasteboardTypeFileURL = @"public.file-url";
NSString *const NSPasteboardTypeURL = @"public.url";
NSString *const NSPasteboardURLReadingContentsConformToTypesKey = @"NSPasteboardURLReadingContentsConformToTypesKey";
NSString *const NSPasteboardURLReadingFileURLsOnlyKey = @"NSPasteboardURLReadingFileURLsOnlyKey";
NSString *const NSPlainTextDocumentType = @"NSPlainText";
NSString *const NSSelectedIndexBinding = @"selectedIndex";
NSString *const NSSelectedTagBinding = @"selectedTag";
NSString *const NSPasteboardTypeSound = @"com.apple.cocoa.pasteboard.sound";
NSString *const NSSoundPboardType = @"NSSoundPboardType";
NSString *const NSURLPboardType = @"public.url";
NSString *const NSColorPboardType = @"com.apple.cocoa.pasteboard.color";
NSString *const NSFontPboardType = @"com.apple.cocoa.pasteboard.font";
NSString *const NSHTMLPboardType = @"public.html";
NSString *const NSMultipleTextSelectionPboardType = @"com.apple.cocoa.pasteboard.multiple-text-selection";
NSString *const NSPDFPboardType = @"com.adobe.pdf";
NSString *const NSPostScriptPboardType = @"com.adobe.encapsulated-postscript";
NSString *const NSRTFDPboardType = @"public.rtfd";
NSString *const NSRulerPboardType = @"com.apple.cocoa.pasteboard.ruler";
NSString *const NSTIFFPboardType = @"public.tiff";
NSString *const NSTabularTextPboardType = @"public.tabular-text";

NSInteger NSBestDepth(NSString *colorSpace, NSInteger bitsPerSample, NSInteger samplesPerPixel,
                      BOOL planar, BOOL *isExact) {
    (void)colorSpace; (void)planar;
    if (isExact) *isExact = YES;
    return bitsPerSample * samplesPerPixel;
}
NSInteger NSBitsPerSampleFromDepth(NSInteger depth) {
    if (depth <= 0) return 0;
    if (depth <= 16) return depth;
    return depth <= 32 ? 8 : 16;
}
NSString *NSColorSpaceFromDepth(NSInteger depth) {
    return depth <= 8 ? @"NSCalibratedWhiteColorSpace" : @"NSDeviceRGBColorSpace";
}
NSString *const NSToolbarFlexibleSpaceItemIdentifier = @"NSToolbarFlexibleSpaceItem";
NSString *const NSCalibratedRGBColorSpace = @"NSCalibratedRGBColorSpace";
NSString *const NSCalibratedWhiteColorSpace = @"NSCalibratedWhiteColorSpace";
NSString *const NSDeviceWhiteColorSpace = @"NSDeviceWhiteColorSpace";
NSString *const NSDeviceRGBColorSpace = @"NSDeviceRGBColorSpace";
NSString *const NSDeviceCMYKColorSpace = @"NSDeviceCMYKColorSpace";
NSString *const NSCustomColorSpace = @"NSCustomColorSpace";
NSString *const NSNamedColorSpace = @"NSNamedColorSpace";
NSString *const NSCalibratedBlackColorSpace = @"NSCalibratedBlackColorSpace";
NSString *const NSDeviceBlackColorSpace = @"NSDeviceBlackColorSpace";
NSString *const NSPatternColorSpace = @"NSPatternColorSpace";
NSString *const NSStrikethroughStyleAttributeName = @"NSStrikethrough";
NSString *const NSStrikethroughColorAttributeName = @"NSStrikethroughColor";
NSString *const NSUnderlineStyleAttributeName = @"NSUnderline";
NSString *const NSViewAnimationEffectKey = @"NSViewAnimationEffectKey";
NSString *const NSViewAnimationEndFrameKey = @"NSViewAnimationEndFrameKey";
NSString *const NSViewAnimationFadeInEffect = @"NSViewAnimationFadeInEffect";
NSString *const NSViewAnimationFadeOutEffect = @"NSViewAnimationFadeOutEffect";
NSString *const NSViewAnimationStartFrameKey = @"NSViewAnimationStartFrameKey";
NSString *const NSViewAnimationTargetKey = @"NSViewAnimationTargetKey";
NSString *const NSViewBoundsDidChangeNotification = @"NSViewBoundsDidChangeNotification";
NSString *const NSViewFrameDidChangeNotification = @"NSViewFrameDidChangeNotification";
NSString *const NSWindowDidChangeScreenNotification = @"NSWindowDidChangeScreenNotification";
NSString *const NSWindowDidChangeScreenProfileNotification = @"NSWindowDidChangeScreenProfileNotification";
NSString *const NSTouchBarItemIdentifierFlexibleSpace = @"NSTouchBarItemIdentifierFlexibleSpace";
NSString *const NSWindowWillMiniaturizeNotification = @"NSWindowWillMiniaturizeNotification";
NSString *const NSWorkspaceApplicationKey = @"NSWorkspaceApplicationKey";
NSString *const NSWorkspaceDidActivateApplicationNotification = @"NSWorkspaceDidActivateApplicationNotification";
NSString *const NSWorkspaceDidMountNotification = @"NSWorkspaceDidMountNotification";
NSString *const NSWorkspaceDidTerminateApplicationNotification = @"NSWorkspaceDidTerminateApplicationNotification";
NSString *const NSWorkspaceDidUnmountNotification = @"NSWorkspaceDidUnmountNotification";
NSString *const NSWorkspaceRecycleOperation = @"recycle";
NSString *const NSWorkspaceWillPowerOffNotification = @"NSWorkspaceWillPowerOffNotification";
NSString *const NSWorkspaceWillSleepNotification = @"NSWorkspaceWillSleepNotification";
/* Pasteboard flavors and notifications used by embedded engine bundles. */
NSString *const NSPasteboardTypeColor = @"com.apple.cocoa.pasteboard.color";
NSString *const NSPasteboardTypeFont = @"com.apple.cocoa.pasteboard.font";
NSString *const NSPasteboardTypeHTML = @"public.html";
NSString *const NSPasteboardTypeMultipleTextSelection = @"com.apple.cocoa.pasteboard.multiple-text-selection";
NSString *const NSPasteboardTypePDF = @"com.adobe.pdf";
NSString *const NSPasteboardTypeRTF = @"public.rtf";
NSString *const NSPasteboardTypeRTFD = @"public.rtfd";
NSString *const NSPasteboardTypeRuler = @"com.apple.cocoa.pasteboard.ruler";
NSString *const NSPasteboardTypeTabularText = @"public.tabular-text";
NSString *const NSPasteboardTypeTIFF = @"public.tiff";
NSString *const NSFileContentsPboardType = @"Apple File Contents Pboard Type";
NSString *const NSPasteboardNameDrag = @"Apple CFPasteboard drag";
NSString *const NSImageNameApplicationIcon = @"NSApplicationIcon";
NSString *const NSUnderlineColorAttributeName = @"NSUnderlineColor";
NSString *const NSColorPanelColorDidChangeNotification = @"NSColorPanelColorDidChangeNotification";
NSString *const NSFontSetChangedNotification = @"NSFontSetChangedNotification";
NSString *const NSVCardPboardType = @"public.vcard";
NSString *const NSInkTextPboardType = @"com.apple.ink.inktext";
NSString *const NSSystemColorsDidChangeNotification = @"NSSystemColorsDidChangeNotification";
NSString *const NSTextInputContextKeyboardSelectionDidChangeNotification = @"NSTextInputContextKeyboardSelectionDidChangeNotification";
NSString *const NSWindowWillStartLiveResizeNotification = @"NSWindowWillStartLiveResizeNotification";
NSString *const NSWindowDidEndLiveResizeNotification = @"NSWindowDidEndLiveResizeNotification";
NSString *const NSWindowDidChangeBackingPropertiesNotification = @"NSWindowDidChangeBackingPropertiesNotification";
NSString *const NSBackingPropertyOldScaleFactorKey = @"NSBackingPropertyOldScaleFactorKey";
NSString *const NSBackingPropertyOldColorSpaceKey = @"NSBackingPropertyOldColorSpaceKey";

/* Public ABI values independently defined; verified against locked MIT Cocotron. */
NSString *NSDragPboard = @"NSDragPboard";
NSString *const NSWorkspaceLaunchConfigurationArguments = @"NSWorkspaceLaunchConfigurationArguments";
NSString *const NSMarkedClauseSegmentAttributeName=@"NSMarkedClauseSegment";
NSString *const NSWritingDirectionAttributeName=@"NSWritingDirection";
NSString *const NSStringPboardType=@"NSStringPboardType";
NSString *const NSDisplayPatternBindingOption=@"NSDisplayPattern";
NSString *const NSDisplayNameBindingOption=@"NSDisplayName";
NSString *const NSWorkspaceScreensDidWakeNotification=@"NSWorkspaceScreensDidWakeNotification";
NSString *const NSWorkspaceScreensDidSleepNotification=@"NSWorkspaceScreensDidSleepNotification";
NSString *const NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification=@"NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification";
NSString *const NSImageNameFolder=@"NSFolder";
NSString *const NSTouchBarItemIdentifierCharacterPicker=@"NSTouchBarItemIdentifierCharacterPicker";
NSString *const NSTouchBarItemIdentifierCandidateList=@"NSTouchBarItemIdentifierCandidateList";
NSString *const NSSharingServiceNameAddToSafariReadingList=@"com.apple.share.System.add-to-safari-reading-list";
NSString *const NSSharingServiceNamePostOnTwitter=@"com.apple.share.Twitter.post";
NSString *const NSSharingServiceNameComposeEmail=@"com.apple.share.Mail.compose";
NSString *const NSCharacterEncodingDocumentAttribute = @"CharacterEncoding";
NSString *const NSCursorAttributeName = @"NSCursor";
NSString *const NSFindPboard = @"NSFindPboard";
NSString *const NSFontPboard = @"NSFontPboard";
NSString *const NSGeneralPboard = @"NSGeneralPboard";
NSString *const NSImageInterlaced = @"NSImageInterlaced";
NSString *const NSImageNameShareTemplate = @"NSShareTemplate";
NSString *const NSImageNameTouchBarColorPickerFill = @"NSTouchBarColorPickerFill";
NSString *const NSImageNameTouchBarGoDownTemplate = @"NSTouchBarGoDownTemplate";
NSString *const NSImageNameTouchBarGoUpTemplate = @"NSTouchBarGoUpTemplate";
NSString *const NSPrintPanelAccessorySummaryItemDescriptionKey = @"Description";
NSString *const NSPrintPanelAccessorySummaryItemNameKey = @"Name";
NSString *const NSRTFPboardType = @"public.rtf";
NSString *const NSTouchBarItemIdentifierOtherItemsProxy = @"NSTouchBarItemIdentifierOtherItemsProxy";
NSString *const NSWorkspaceDidDeactivateApplicationNotification = @"NSWorkspaceDidDeactivateApplicationNotification";
NSString *const NSWorkspaceSessionDidBecomeActiveNotification = @"NSWorkspaceSessionDidBecomeActiveNotification";
NSString *const NSWorkspaceSessionDidResignActiveNotification = @"NSWorkspaceSessionDidResignActiveNotification";

/* Template and navigation image names used by toolbar/table clients. */
NSString *const NSImageNameAddTemplate = @"NSAddTemplate";
NSString *const NSImageNameRemoveTemplate = @"NSRemoveTemplate";
NSString *const NSImageNameGoBackTemplate = @"NSGoBackTemplate";
NSString *const NSImageNameGoForwardTemplate = @"NSGoForwardTemplate";
NSString *const NSImageNameRefreshTemplate = @"NSRefreshTemplate";

/* Image frame metadata keys. */
NSString *const NSImageFrameCount = @"NSImageFrameCount";
NSString *const NSImageCurrentFrame = @"NSImageCurrentFrame";
NSString *const NSImageCurrentFrameDuration = @"NSImageCurrentFrameDuration";
NSString *const NSImageLoopCount = @"NSImageLoopCount";

/* Device and calendar constants. */
NSString *const NSDeviceResolution = @"NSDeviceResolution";
NSString *const NSDeviceIsPrinter = @"NSDeviceIsPrinter";
NSString *const NSChineseCalendar = @"NSChineseCalendar";
NSString *const NSGregorianCalendar = @"NSGregorianCalendar";

/* Notification names. */
NSNotificationName const NSApplicationDidChangeOcclusionStateNotification =
    @"NSApplicationDidChangeOcclusionStateNotification";
NSNotificationName const NSCalendarDayChangedNotification = @"NSCalendarDayChangedNotification";
NSNotificationName const NSSystemClockDidChangeNotification = @"NSSystemClockDidChangeNotification";
NSNotificationName const NSWindowDidExposeNotification = @"NSWindowDidExposeNotification";
NSNotificationName const NSScrollViewWillStartLiveMagnifyNotification =
    @"NSScrollViewWillStartLiveMagnifyNotification";
NSNotificationName const NSScrollViewDidEndLiveMagnifyNotification =
    @"NSScrollViewDidEndLiveMagnifyNotification";
NSNotificationName const NSTextStorageDidProcessEditingNotification =
    @"NSTextStorageDidProcessEditingNotification";
NSNotificationName const NSTextViewDidChangeSelectionNotification =
    @"NSTextViewDidChangeSelectionNotification";

/* Table/outline view user-info keys and tooltip attributes. */
NSString *const NSTableViewRowViewKey = @"NSTableViewRowViewKey";
NSString *const NSOutlineViewDisclosureButtonKey = @"NSOutlineViewDisclosureButtonKey";
NSString *const NSToolTipAttributeName = @"NSToolTipAttribute";

/* Accessibility subroles. */
NSString *const NSAccessibilityFullScreenButtonSubrole = @"AXFullScreenButton";

/* Text document and printing flags. */
NSString *const NSRTFDTextDocumentType = @"NSRTFDTextDocumentType";
NSString *const NSPrintHeaderAndFooter = @"NSPrintHeaderAndFooter";

/* About panel option keys. */
NSString *const NSAboutPanelOptionApplicationIcon = @"ApplicationIcon";
NSString *const NSAboutPanelOptionApplicationName = @"ApplicationName";
NSString *const NSAboutPanelOptionApplicationVersion = @"ApplicationVersion";
NSString *const NSAboutPanelOptionCredits = @"Credits";
NSString *const NSAboutPanelOptionVersion = @"Version";

/* Standard image names. */
NSString *const NSImageNameAdvanced = @"NSAdvanced";
NSString *const NSImageNameBluetoothTemplate = @"NSBluetoothTemplate";
NSString *const NSImageNameBookmarksTemplate = @"NSBookmarksTemplate";
NSString *const NSImageNameColorPanel = @"NSColorPanel";
NSString *const NSImageNameColumnViewTemplate = @"NSColumnViewTemplate";
NSString *const NSImageNameEnterFullScreenTemplate = @"NSEnterFullScreenTemplate";
NSString *const NSImageNameEveryone = @"NSEveryone";
NSString *const NSImageNameExitFullScreenTemplate = @"NSExitFullScreenTemplate";
NSString *const NSImageNameFlowViewTemplate = @"NSFlowViewTemplate";
NSString *const NSImageNameFolderBurnable = @"NSFolderBurnable";
NSString *const NSImageNameFolderSmart = @"NSFolderSmart";
NSString *const NSImageNameFollowLinkFreestandingTemplate = @"NSFollowLinkFreestandingTemplate";
NSString *const NSImageNameFontPanel = @"NSFontPanel";
NSString *const NSImageNameHomeTemplate = @"NSHomeTemplate";
NSString *const NSImageNameIChatTheaterTemplate = @"NSIChatTheaterTemplate";
NSString *const NSImageNameIconViewTemplate = @"NSIconViewTemplate";
NSString *const NSImageNameInvalidDataFreestandingTemplate = @"NSInvalidDataFreestandingTemplate";
NSString *const NSImageNameLeftFacingTriangleTemplate = @"NSLeftFacingTriangleTemplate";
NSString *const NSImageNameListViewTemplate = @"NSListViewTemplate";
NSString *const NSImageNameLockLockedTemplate = @"NSLockLockedTemplate";
NSString *const NSImageNameLockUnlockedTemplate = @"NSLockUnlockedTemplate";
NSString *const NSImageNameMenuMixedStateTemplate = @"NSMenuMixedStateTemplate";
NSString *const NSImageNameMenuOnStateTemplate = @"NSMenuOnStateTemplate";
NSString *const NSImageNameMobileMe = @"NSMobileMe";
NSString *const NSImageNamePathTemplate = @"NSPathTemplate";
NSString *const NSImageNameRefreshFreestandingTemplate = @"NSRefreshFreestandingTemplate";
NSString *const NSImageNameRightFacingTriangleTemplate = @"NSRightFacingTriangleTemplate";
NSString *const NSImageNameSlideshowTemplate = @"NSSlideshowTemplate";
NSString *const NSImageNameStatusAvailable = @"NSStatusAvailable";
NSString *const NSImageNameStatusNone = @"NSStatusNone";
NSString *const NSImageNameStatusPartiallyAvailable = @"NSStatusPartiallyAvailable";
NSString *const NSImageNameStatusUnavailable = @"NSStatusUnavailable";
NSString *const NSImageNameStopProgressFreestandingTemplate = @"NSStopProgressFreestandingTemplate";
NSString *const NSImageNameStopProgressTemplate = @"NSStopProgressTemplate";
NSString *const NSImageNameTrashEmpty = @"NSTrashEmpty";
NSString *const NSImageNameTrashFull = @"NSTrashFull";
NSString *const NSImageNameUser = @"NSUser";
NSString *const NSImageNameUserAccounts = @"NSUserAccounts";
NSString *const NSImageNameUserGroup = @"NSUserGroup";
NSString *const NSImageNameUserGuest = @"NSUserGuest";

/* Accessibility constants. */
NSString *const NSAccessibilityDialogSubrole = @"AXDialog";
NSString *const NSAccessibilityFontFamilyKey = @"AXFontFamily";
NSString *const NSAccessibilityLanguageTextAttribute = @"AXLanguage";
NSString *const NSAccessibilityStrikethroughColorTextAttribute = @"AXStrikethroughColor";
NSString *const NSAccessibilityTabButtonSubrole = @"AXTabButton";
NSString *const NSAccessibilityTextAlignmentAttribute = @"AXTextAlignment";
NSString *const NSAccessibilityToggleSubrole = @"AXToggle";
NSString *const NSAccessibilityUnderlineColorTextAttribute = @"AXUnderlineColor";
