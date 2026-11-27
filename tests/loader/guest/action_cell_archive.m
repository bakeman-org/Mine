/* SPDX-License-Identifier: MIT -- authored action-cell tag inheritance archive. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"action-cell-archive:%d %s\n",__LINE__,#x);exit(1);}}while(0)
static id uid(NSUInteger value){return @{ @"CF$UID":@(value) };}
static NSActionCell *decode(NSString *name,NSNumber *tag){
 NSMutableDictionary *cell=[@{@"$class":uid(1),@"NSContents":@"Archived value"}mutableCopy];if(tag)cell[@"NSTag"]=tag;
 NSArray *o=@[@"$null",@{@"$classname":name,@"$classes":@[name,@"NSActionCell",@"NSCell",@"NSObject"]},cell];NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"cell":uid(2)}}format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];CHECK(data);NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:data]autorelease];NSActionCell *result=[u decodeObjectForKey:@"cell"];[u finishDecoding];[cell release];CHECK([result isKindOfClass:NSActionCell.class]);return result;
}
static void matrix(void){
 NSArray *o=@[@"$null",@{@"$classname":@"NSMatrix",@"$classes":@[@"NSMatrix",@"NSControl",@"NSView",@"NSObject"]},@{@"$class":uid(1),@"NSNumRows":@1,@"NSNumCols":@2,@"NSCells":uid(3),@"NSMatrixFlags":@0x40000000U,@"NSSelectedRow":@-1,@"NSSelectedCol":@-1},@{@"$class":uid(4),@"NS.objects":@[uid(5),uid(6)]},@{@"$classname":@"NSArray",@"$classes":@[@"NSArray",@"NSObject"]},@{@"$class":uid(7),@"NSContents":@"First",@"NSTag":@-2},@{@"$class":uid(7),@"NSContents":@"MP4",@"NSTag":@3},@{@"$classname":@"NSButtonCell",@"$classes":@[@"NSButtonCell",@"NSActionCell",@"NSCell",@"NSObject"]}];
 NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":o,@"$top":@{@"matrix":uid(2),@"MP4":uid(6)}}format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];CHECK(data);NSKeyedUnarchiver *u=[[[NSKeyedUnarchiver alloc]initForReadingWithData:data]autorelease];NSMatrix *m=[u decodeObjectForKey:@"matrix"];NSCell *specific=[u decodeObjectForKey:@"MP4"];[u finishDecoding];CHECK(m.cells.count==2);CHECK([m cellWithTag:3]==specific);CHECK([m selectCellWithTag:3]);CHECK(m.selectedCell==specific&&m.selectedRow==0&&m.selectedColumn==1&&m.selectedCell.tag==3);CHECK([m selectCellWithTag:-2]&&m.selectedColumn==0);CHECK(![m selectCellWithTag:99]&&m.selectedColumn==0);
}
int main(void){@autoreleasepool{
 for(NSString *name in @[@"NSActionCell",@"NSButtonCell",@"NSTextFieldCell",@"NSStepperCell",@"NSPopUpButtonCell"]){
  for(NSNumber *tag in @[@-7,@0,@3,@987654]){NSActionCell *cell=decode(name,tag);CHECK(cell.tag==tag.integerValue);NSActionCell *copy=[[cell copy]autorelease];CHECK(copy!=cell&&copy.tag==cell.tag);}
  CHECK(decode(name,nil).tag==0);
 }
 matrix();printf("action-cell-archive:%u checks tagged action subclasses signed defaults copy and matrix selection identity\n",checks);
}return 0;}
