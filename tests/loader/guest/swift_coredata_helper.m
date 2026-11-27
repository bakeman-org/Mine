/* SPDX-License-Identifier: MIT -- Swift ABI fixture, real model/context/object. */
#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
id mine_swift_managed_new(void) {
    @autoreleasepool {
        NSEntityDescription *entity=[NSEntityDescription new];entity.name=@"SwiftRecord";entity.managedObjectClassName=@"MineSwiftDynamicRecord";
        NSAttributeDescription *score=[NSAttributeDescription new],*weight=[NSAttributeDescription new],*enabled=[NSAttributeDescription new];
        score.name=@"score";score.attributeType=NSInteger64AttributeType;score.optional=YES;weight.name=@"weight";weight.attributeType=NSDoubleAttributeType;weight.optional=YES;enabled.name=@"enabled";enabled.attributeType=NSBooleanAttributeType;enabled.optional=YES;entity.properties=@[score,weight,enabled];
        NSManagedObjectModel *model=[NSManagedObjectModel new];model.entities=@[entity];
        NSPersistentStoreCoordinator *coordinator=[[NSPersistentStoreCoordinator alloc]initWithManagedObjectModel:model];
        if(![coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL])return nil;
        static NSManagedObjectContext *context;context=[NSManagedObjectContext new];context.persistentStoreCoordinator=coordinator;
        id object=[[NSEntityDescription insertNewObjectForEntityForName:@"SwiftRecord" inManagedObjectContext:context]retain];
        [score release];[weight release];[enabled release];[entity release];[model release];[coordinator release];return object;
    }
}
