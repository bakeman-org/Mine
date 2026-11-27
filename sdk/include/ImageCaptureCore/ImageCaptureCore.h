/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <sys/types.h>

@class ICDeviceBrowser, ICDevice, ICCameraDevice, ICCameraItem, ICCameraFile;
typedef NSUInteger ICDeviceType, ICDeviceTypeMask, ICDeviceLocationTypeMask;
enum {
    ICDeviceTypeCamera = 1, ICDeviceTypeMaskCamera = 1, ICDeviceTypeMaskScanner = 2,
    ICDeviceLocationTypeLocal = 0x100, ICDeviceLocationTypeMaskLocal = 0x100
};
FOUNDATION_EXPORT NSString *const ICDeviceCanEjectOrDisconnect;
FOUNDATION_EXPORT NSString *const ICTransportTypeMassStorage;
FOUNDATION_EXPORT NSString *const ICDownloadsDirectoryURL, *const ICSaveAsFilename, *const ICOverwrite, *const ICSavedFilename;

@protocol ICDeviceBrowserDelegate <NSObject>
- (void)deviceBrowser:(ICDeviceBrowser *)browser didAddDevice:(ICDevice *)device moreComing:(BOOL)more;
- (void)deviceBrowser:(ICDeviceBrowser *)browser didRemoveDevice:(ICDevice *)device moreGoing:(BOOL)more;
@optional
- (void)deviceBrowserDidEnumerateLocalDevices:(ICDeviceBrowser *)browser;
@end
@protocol ICDeviceDelegate <NSObject>
- (void)device:(ICDevice *)device didOpenSessionWithError:(NSError *)error;
- (void)device:(ICDevice *)device didCloseSessionWithError:(NSError *)error;
- (void)didRemoveDevice:(ICDevice *)device;
@optional
- (void)device:(ICDevice *)device didEjectWithError:(NSError *)error;
@end
@protocol ICCameraDeviceDelegate <ICDeviceDelegate>
- (void)cameraDevice:(ICCameraDevice *)device didAddItems:(NSArray<ICCameraItem *> *)items;
- (void)deviceDidBecomeReadyWithCompleteContentCatalog:(ICCameraDevice *)device;
@end

@interface ICDeviceBrowser : NSObject
@property(assign) id<ICDeviceBrowserDelegate> delegate;
@property ICDeviceTypeMask browsedDeviceTypeMask;
@property(readonly, getter=isBrowsing) BOOL browsing;
@property(readonly, copy) NSArray<ICDevice *> *devices;
- (void)start;
- (void)stop;
@end
@interface ICDevice : NSObject
@property(assign) id<ICDeviceDelegate> delegate;
@property(readonly, copy) NSString *name, *UUIDString, *transportType;
@property(readonly, copy) NSArray<NSString *> *capabilities;
@property(readonly) ICDeviceType type;
@property(readonly) BOOL hasOpenSession;
- (void)requestOpenSession;
- (void)requestCloseSession;
- (void)requestEject;
@end
@interface ICCameraDevice : ICDevice
@property(readonly, copy) NSString *mountPoint;
@property(readonly, copy) NSArray<ICCameraItem *> *contents, *mediaFiles;
@property(readonly) NSInteger contentCatalogPercentCompleted;
@property(readonly, getter=isEjectable) BOOL ejectable;
@property(readonly, getter=isAccessRestrictedAppleDevice) BOOL accessRestrictedAppleDevice;
- (void)requestDownloadFile:(ICCameraFile *)file options:(NSDictionary *)options downloadDelegate:(id)delegate
     didDownloadSelector:(SEL)selector contextInfo:(void *)context;
- (void)requestReadDataFromFile:(ICCameraFile *)file atOffset:(off_t)offset length:(off_t)length
                   readDelegate:(id)delegate didReadDataSelector:(SEL)selector contextInfo:(void *)context;
@end
@interface ICCameraItem : NSObject
@property(readonly, copy) NSString *name, *UTI, *fileSystemPath;
@property(readonly, retain) ICCameraDevice *device;
@property(readonly, retain) NSDate *creationDate, *modificationDate;
@end
@interface ICCameraFile : ICCameraItem
@property(readonly) off_t fileSize;
@property(readonly, copy) NSString *originalFilename;
@end
