/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <DiskArbitration/DiskArbitration.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>

static NSDictionary *diskEntity(DASessionRef session, NSString *name) {
    NSMutableDictionary *entity = [NSMutableDictionary dictionaryWithObject:[@"/dev" stringByAppendingPathComponent:name]
                                                                     forKey:@"dev-entry"];
    DADiskRef disk = DADiskCreateFromBSDName(NULL, session, name.UTF8String);
    if (disk) {
        NSDictionary *description = [(id)DADiskCopyDescription(disk) autorelease];
        NSURL *mount = description[(id)kDADiskDescriptionVolumePathKey];
        if (mount.path.length) entity[@"mount-point"] = mount.path;
        NSString *kind = description[(id)kDADiskDescriptionVolumeKindKey];
        if (kind) entity[@"content-hint"] = kind;
        CFRelease(disk);
    }
    return entity;
}

static NSString *imageCache(void) {
    NSString *base=NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject;
    return [base stringByAppendingPathComponent:@"disk-images"];
}
static NSDictionary *imageRecord(NSString *backing) {
    NSString *dir=[backing stringByDeletingLastPathComponent];
    if (![[dir stringByDeletingLastPathComponent] isEqual:imageCache()] || ![backing.lastPathComponent isEqual:@"volume.img"]) return nil;
    return [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:@"origin.plist"]];
}
static BOOL directlyMounted(NSString *path) {
    struct stat dir,parent;
    return path && !stat(path.fileSystemRepresentation,&dir) && !stat(path.stringByDeletingLastPathComponent.fileSystemRepresentation,&parent) && dir.st_dev!=parent.st_dev;
}
static NSArray *attachedImages(void) {
    NSString *blockRoot = @"/sys/class/block";
    NSArray *names = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:blockRoot error:NULL]
                         sortedArrayUsingSelector:@selector(compare:)];
    if (!names) return nil;
    DASessionRef session = DASessionCreate(NULL);
    if (!session) return nil;
    NSMutableArray *images = [NSMutableArray array];
    for (NSString *name in names) {
        NSString *sys = [blockRoot stringByAppendingPathComponent:name];
        NSString *backing = [sys stringByAppendingPathComponent:@"loop/backing_file"];
        NSString *path = [NSString stringWithContentsOfFile:backing encoding:NSUTF8StringEncoding error:NULL];
        if ([path hasSuffix:@"\n"]) path = [path substringToIndex:path.length - 1];
        if (!path.length) continue;
        NSMutableArray *entities = [NSMutableArray arrayWithObject:diskEntity(session, name)];
        NSString *whole = sys.stringByResolvingSymlinksInPath;
        for (NSString *candidate in names) {
            NSString *child = [blockRoot stringByAppendingPathComponent:candidate];
            if ([child.stringByResolvingSymlinksInPath.stringByDeletingLastPathComponent isEqual:whole] &&
                [NSFileManager.defaultManager fileExistsAtPath:[child stringByAppendingPathComponent:@"partition"]])
                [entities addObject:diskEntity(session, candidate)];
        }
        NSDictionary *record=imageRecord(path);
        [images addObject:@{@"image-path":record[@"image-path"] ?: path, @"system-entities":entities}];
    }
    CFRelease(session);
    NSString *cache=imageCache();
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:cache error:NULL]) {
        NSString *folder=[cache stringByAppendingPathComponent:name];
        NSDictionary *record=[NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:@"origin.plist"]];
        NSString *mount=[folder stringByAppendingPathComponent:@"volume"];
        if ([record[@"driver"] isEqual:@"apfs-fuse"] && [record[@"image-path"] length] && directlyMounted(mount))
            [images addObject:@{@"image-path":record[@"image-path"], @"system-entities":@[@{@"dev-entry":record[@"image-path"], @"mount-point":[mount stringByAppendingPathComponent:@"root"], @"content-hint":@"Apple_APFS"}]}];
    }
    return images;
}

static BOOL runTool(NSString *tool,NSArray *arguments,NSFileHandle *destination,NSString **output) {
    NSTask *task=[[[NSTask alloc] init] autorelease];
    task.launchPath=tool; task.arguments=arguments; task.standardInput=NSFileHandle.fileHandleWithNullDevice;
    NSMutableDictionary *environment=[[NSProcessInfo.processInfo.environment mutableCopy] autorelease];
    environment[@"LC_ALL"]=@"C.UTF-8"; task.environment=environment;
    NSPipe *pipe=output ? [NSPipe pipe] : nil;
    task.standardOutput=pipe ?: (id)(destination ?: NSFileHandle.fileHandleWithNullDevice);
    NSError *error=nil;
    if (![task launchAndReturnError:&error]) {
        fprintf(stderr,"hdiutil: cannot launch %s: %s\n",tool.UTF8String,error.localizedDescription.UTF8String);
        return NO;
    }
    if (pipe) {
        NSData *data=[pipe.fileHandleForReading readDataToEndOfFile];
        *output=[[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
    }
    [task waitUntilExit]; return task.terminationStatus==0;
}
static BOOL udisks(NSArray *arguments,NSString **output) {
    return runTool(@"/usr/bin/udisksctl",arguments,nil,output);
}
// UDisks2 attaches a real read-only loop device owned by the launching uid.
// UDIF partitions can be individually compressed, so decode just the actual
// filesystem partitions before handing them to the kernel filesystem driver.
static BOOL mountPartition(NSString *image, NSString *entry, NSString *folder, NSDictionary **result) {
    if ([entry rangeOfString:@"Apple_APFS"].location!=NSNotFound) {
        NSString *mount=[folder stringByAppendingPathComponent:@"volume"];
        if (mkdir(mount.fileSystemRepresentation,0700)) return NO;
        if (![@{@"image-path":image,@"driver":@"apfs-fuse"} writeToFile:[folder stringByAppendingPathComponent:@"origin.plist"] atomically:YES]) return NO;
        // The FUSE reader can address the ADC/zlib DMG chunks on demand.
        // Applications see POSIX modes, symlinks and the original read-only volume.
        NSString *bin=NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
        NSString *helper=[bin.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"libexec/mine/apfs-fuse"];
        // The reader selects its UDIF backend by extension. Callers often
        // cache a valid disk image under an arbitrary temporary name.
        NSString *dmg=[folder stringByAppendingPathComponent:@"source.dmg"];
        if (symlink(image.fileSystemRepresentation,dmg.fileSystemRepresentation)) return NO;
        if (!runTool(helper,@[dmg,mount],nil,NULL) || !directlyMounted(mount)) return NO;
        *result=@{@"dev-entry":image, @"mount-point":[mount stringByAppendingPathComponent:@"root"], @"content-hint":@"Apple_APFS"};
        return YES;
    }
    NSString *backing=[folder stringByAppendingPathComponent:@"volume.img"];
    int fd=open(backing.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL,0600);
    if (fd<0) return NO;
    NSFileHandle *raw=[[[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES] autorelease];
    BOOL ok=runTool(@"/usr/bin/7z",@[@"x",@"-so",@"-tDMG",@"--",image,entry],raw,NULL);
    [raw closeFile];
    if (!ok) return NO;
    if (![@{@"image-path":image} writeToFile:[folder stringByAppendingPathComponent:@"origin.plist"] atomically:YES]) return NO;
    NSString *description=nil;
    if (!udisks(@[@"loop-setup",@"--no-user-interaction",@"--read-only",@"--file",backing],&description)) return NO;
    NSRange dev=[description rangeOfString:@"/dev/loop" options:NSBackwardsSearch];
    if (dev.location==NSNotFound) return NO;
    NSUInteger end=NSMaxRange(dev);
    while (end<description.length && [description characterAtIndex:end]>='0' && [description characterAtIndex:end]<='9') ++end;
    if (end==NSMaxRange(dev)) return NO;
    NSString *device=[description substringWithRange:NSMakeRange(dev.location,end-dev.location)];
    BOOL mounted=udisks(@[@"mount",@"--no-user-interaction",@"-b",device,@"-o",@"ro"],NULL);
    if (mounted) {
        DASessionRef session=DASessionCreate(NULL);
        if (session) { *result=diskEntity(session,device.lastPathComponent); CFRelease(session); }
        if ([*result objectForKey:@"mount-point"]) return YES;
        if (!udisks(@[@"unmount",@"--no-user-interaction",@"-b",device],NULL)) return NO;
    }
    udisks(@[@"loop-delete",@"--no-user-interaction",@"-b",device],NULL);
    return NO;
}
static BOOL detachEntity(NSDictionary *entity) {
    NSString *device=entity[@"dev-entry"];
    if ([entity[@"content-hint"] isEqual:@"Apple_APFS"]) {
        NSString *mount=[entity[@"mount-point"] stringByDeletingLastPathComponent], *folder=mount.stringByDeletingLastPathComponent;
        if (![folder.stringByDeletingLastPathComponent isEqual:imageCache()] || !directlyMounted(mount)) return NO;
        if (!runTool(@"/usr/bin/fusermount3",@[@"-u",@"--",mount],nil,NULL)) return NO;
        return [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
    }
    if (![device hasPrefix:@"/dev/loop"]) return NO;
    NSString *sys=[@"/sys/class/block" stringByAppendingPathComponent:device.lastPathComponent];
    NSString *backing=[NSString stringWithContentsOfFile:[sys stringByAppendingPathComponent:@"loop/backing_file"]
                                               encoding:NSUTF8StringEncoding error:NULL];
    backing=[backing stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    BOOL own=imageRecord(backing)!=nil;
    if (entity[@"mount-point"] && !udisks(@[@"unmount",@"--no-user-interaction",@"-b",device],NULL)) return NO;
    if (!udisks(@[@"loop-delete",@"--no-user-interaction",@"-b",device],NULL)) return NO;
    if (own) [NSFileManager.defaultManager removeItemAtPath:backing.stringByDeletingLastPathComponent error:NULL];
    return YES;
}
static NSArray *attach(NSString *source) {
    char *real=realpath(source.fileSystemRepresentation,NULL);
    if (!real) return nil;
    NSString *image=[NSFileManager.defaultManager stringWithFileSystemRepresentation:real length:strlen(real)];
    free(real);
    NSString *listing=nil;
    if (!runTool(@"/usr/bin/7z",@[@"l",@"-ba",@"-slt",@"-tDMG",@"--",image],nil,&listing)) return nil;
    NSString *cache=imageCache();
    if (!cache || ![NSFileManager.defaultManager createDirectoryAtPath:cache withIntermediateDirectories:YES attributes:nil error:NULL]) return nil;
    NSMutableArray *entities=[NSMutableArray array];
    for (NSString *line in [listing componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:@"Path = "]) continue;
        NSString *entry=[line substringFromIndex:7];
        if ([entry rangeOfString:@"Apple_HFS"].location==NSNotFound && [entry rangeOfString:@"Apple_APFS"].location==NSNotFound) continue;
        NSString *pattern=[cache stringByAppendingPathComponent:@"mount.XXXXXX"];
        char *temporary=strdup(pattern.fileSystemRepresentation);
        if (!temporary) { for (NSDictionary *prior in entities) detachEntity(prior); return nil; }
        NSString *folder=mkdtemp(temporary) ? [NSFileManager.defaultManager stringWithFileSystemRepresentation:temporary length:strlen(temporary)] : nil;
        free(temporary);
        NSDictionary *entity=nil;
        if (!folder || !mountPartition(image,entry,folder,&entity)) {
            if (folder) [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
            for (NSDictionary *prior in entities) detachEntity(prior);
            return nil;
        }
        [entities addObject:entity];
    }
    return entities.count ? entities : nil;
}
static BOOL printPlist(NSDictionary *value) {
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:value format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    return data && fwrite(data.bytes,1,data.length,stdout)==data.length;
}
static void printEntities(NSArray *entities) {
    for (NSDictionary *entity in entities)
        printf("%s\t%s\t%s\n", [entity[@"dev-entry"] UTF8String], [entity[@"content-hint"] UTF8String] ?: "", [entity[@"mount-point"] UTF8String] ?: "");
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc<2) return 2;
        BOOL plist=NO;
        NSString *source=nil;
        for (int i=2;i<argc;++i) {
            if (!strcmp(argv[i],"-plist")) plist=YES;
            else if (!strcmp(argv[i],"-readonly") || !strcmp(argv[i],"-nobrowse") || !strcmp(argv[i],"-autoopen")) continue;
            else if (!source && argv[i][0]!='-') source=[NSString stringWithUTF8String:argv[i]];
            else return 2;
        }
        if (!strcmp(argv[1],"attach") && source) {
            NSArray *entities=attach(source);
            if (!entities) { fputs("hdiutil: unable to mount disk image read-only\n",stderr); return 1; }
            if (plist) return printPlist(@{@"system-entities":entities}) ? 0 : 1;
            printEntities(entities); return ferror(stdout) ? 1 : 0;
        }
        NSArray *images=attachedImages();
        if (!images) return 1;
        if (!strcmp(argv[1],"detach") && source) {
            for (NSDictionary *image in images) for (NSDictionary *entity in image[@"system-entities"])
                if ([source isEqual:entity[@"dev-entry"]] || [source isEqual:entity[@"mount-point"]]) return detachEntity(entity) ? 0 : 1;
            return 1;
        }
        if (strcmp(argv[1],"info") || source) {
            fputs("usage: hdiutil info [-plist] | attach image [-readonly] [-plist] | detach device-or-mount\n",stderr); return 2;
        }
        if (plist) return printPlist(@{@"images":images}) ? 0 : 1;
        puts("framework       : Mine DiskArbitration\nimages          :");
        for (NSDictionary *image in images) {
            printf("================================================\nimage-path      : %s\n",[image[@"image-path"] UTF8String]);
            printEntities(image[@"system-entities"]);
        }
        return ferror(stdout) ? 1 : 0;
    }
}
