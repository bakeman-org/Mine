/* SPDX-License-Identifier: MIT -- original Mine persistent store using official SQLite APIs.
 * Mine reads and writes the public Core Data SQLite store shape (Z tables) and
 * keeps its older mine_* schema readable for stores created before that. */
#import "CoreDataSQLite.h"
#include <sqlite3.h>
#include <limits.h>
@implementation MineCDSQLiteBackend {sqlite3 *_db;NSString *_uuid;BOOL _writing,_readOnly,_orderColumn;NSURL *_url;NSDictionary *_model,*_options,*_metadata,*_pendingMetadata;
    BOOL _native;NSDictionary *_nativePlan;NSArray *_nativeOrder;}
static BOOL dbError(sqlite3 *db,NSError **error,int code,NSString *message){
    if(error){int detail=db?sqlite3_extended_errcode(db):code;if(detail==SQLITE_OK)detail=code;NSString *text=db&&sqlite3_errcode(db)!=SQLITE_OK?[NSString stringWithUTF8String:sqlite3_errmsg(db)]:message;
        NSError *under=[NSError errorWithDomain:@"SQLite" code:detail userInfo:@{NSLocalizedDescriptionKey:text?:@"SQLite failure"}];
        *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreSaveError userInfo:@{NSLocalizedDescriptionKey:message?:@"Persistent store operation failed",NSUnderlyingErrorKey:under}];}
    return NO;
}
static BOOL sql(sqlite3 *db,const char *text,NSError **error){int rc=sqlite3_exec(db,text,NULL,NULL,NULL);return rc==SQLITE_OK?YES:dbError(db,error,rc,@"SQLite statement failed");}
static sqlite3_stmt *statement(sqlite3 *db,const char *text,NSError **error){sqlite3_stmt *s=NULL;int rc=sqlite3_prepare_v2(db,text,-1,&s,NULL);if(rc!=SQLITE_OK){dbError(db,error,rc,@"SQLite prepare failed");return NULL;}return s;}
static BOOL bindText(sqlite3 *db,sqlite3_stmt *s,int i,NSString *v,NSError **e){int rc=sqlite3_bind_text(s,i,v.UTF8String,-1,SQLITE_TRANSIENT);return rc==SQLITE_OK?YES:dbError(db,e,rc,@"SQLite text bind failed");}
static BOOL bindData(sqlite3 *db,sqlite3_stmt *s,int i,NSData *v,NSError **e){if(v.length>INT_MAX)return dbError(db,e,SQLITE_TOOBIG,@"Stored value is too large");int rc=sqlite3_bind_blob(s,i,v.bytes,(int)v.length,SQLITE_TRANSIENT);return rc==SQLITE_OK?YES:dbError(db,e,rc,@"SQLite data bind failed");}
static BOOL finish(sqlite3 *db,sqlite3_stmt *s,NSError **e){int rc=sqlite3_step(s);sqlite3_finalize(s);return rc==SQLITE_DONE?YES:dbError(db,e,rc,@"SQLite write failed");}
static NSData *pack(id v,NSError **e){return [NSPropertyListSerialization dataWithPropertyList:v format:NSPropertyListBinaryFormat_v1_0 options:0 error:e];}
static id unpack(sqlite3_stmt *s,int column,NSError **e){const void *bytes=sqlite3_column_blob(s,column);int count=sqlite3_column_bytes(s,column);NSData *data=[NSData dataWithBytes:bytes length:count];return [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:e];}
static NSString *columnText(sqlite3_stmt *s,int i){const unsigned char *p=sqlite3_column_text(s,i);return p?[NSString stringWithUTF8String:(const char *)p]:nil;}
/* Mine's general integer order column. Not an Apple private Z_FOK/relationship schema. */
static BOOL orderColumnPresent(sqlite3 *db,BOOL *present,NSError **error){
    sqlite3_stmt *s=statement(db,"PRAGMA table_info(mine_relationships)",error);if(!s)return NO;BOOL found=NO;int rc;
    while((rc=sqlite3_step(s))==SQLITE_ROW)if([columnText(s,1) isEqual:@"position"])found=YES;
    sqlite3_finalize(s);if(rc!=SQLITE_DONE)return dbError(db,error,rc,@"Unable to inspect relationship order column");*present=found;return YES;
}
static BOOL modelUsesOrderedRelationships(NSDictionary *model){
    for(NSDictionary *entity in [model objectForKey:@"entities"]){if(![entity isKindOfClass:NSDictionary.class])continue;
        for(NSDictionary *prop in [entity objectForKey:@"properties"])if([prop isKindOfClass:NSDictionary.class]&&[[prop objectForKey:@"kind"] isEqual:@"relationship"]&&[[prop objectForKey:@"ordered"] boolValue])return YES;}
    return NO;
}
static BOOL applyStorePragmas(sqlite3 *db,NSDictionary *options,NSError **error){
    NSDictionary *pragmas=[options objectForKey:NSSQLitePragmasOption];
    for(NSString *name in pragmas){id value=[pragmas objectForKey:name];if(![name isKindOfClass:NSString.class]||!([value isKindOfClass:NSString.class]||[value isKindOfClass:NSNumber.class]))return dbError(db,error,SQLITE_MISUSE,@"Invalid SQLite pragma option");
        char *text=sqlite3_mprintf("PRAGMA \"%w\"=%Q",name.UTF8String,[[value description]UTF8String]);BOOL ok=text&&sql(db,text,error);sqlite3_free(text);if(!ok)return NO;}
    return YES;
}
static NSDictionary *metadataFromInfo(NSDictionary *info,NSError **error){
    id stored=[info objectForKey:@"metadata"],uuid=[info objectForKey:@"uuid"];
    if((stored&&![stored isKindOfClass:NSDictionary.class])||![uuid isKindOfClass:NSString.class]){
        dbError(NULL,error,SQLITE_CORRUPT,@"Persistent store metadata is invalid");return nil;
    }
    NSMutableDictionary *result=[NSMutableDictionary dictionaryWithDictionary:stored?:@{}];
    [result setObject:NSSQLiteStoreType forKey:NSStoreTypeKey];[result setObject:uuid forKey:NSStoreUUIDKey];return result;
}

/* ---- Core Data native Z-schema -------------------------------------------
 * Table shape observed on macOS 26.6.2:
 *   ZNOTE(Z_PK INTEGER PRIMARY KEY, Z_ENT, Z_OPT, Z<ATTR> ..., Z<TO-ONE>)
 *   Z_1TAGS(Z_1NOTES, Z_2TAGS, PRIMARY KEY(...))    many-to-many join
 *   Z_PRIMARYKEY(Z_ENT, Z_NAME, Z_SUPER, Z_MAX)
 *   Z_METADATA(Z_VERSION, Z_UUID, Z_PLIST), Z_MODELCACHE(Z_CONTENT)
 * Column names are Z + uppercased attribute/relationship name. A join table is
 * Z<lowEntityNumber><lowSideRelationship> with columns
 * Z<lowEntity><highSideRelationship> and Z<highEntity><lowSideRelationship>.
 */
static NSString *nativeColumn(NSString *name){return [@"Z" stringByAppendingString:name.uppercaseString];}
static NSDictionary *nativeEntityNamed(NSDictionary *model,NSString *name){
    for(NSDictionary *e in [model objectForKey:@"entities"])if([[e objectForKey:@"name"]isEqual:name])return e;
    return nil;
}
static NSString *nativeSQLType(id type){
    switch([type integerValue]){
    case 700:case 1200:return @"VARCHAR";/* NSString / NSURL absolute string */
    case 900:return @"TIMESTAMP";        /* NSDateAttributeType */
    case 1000:case 1100:case 1800:return @"BLOB"; /* binary / UUID bytes / transformable */
    case 500:case 600:return @"FLOAT";   /* double / float */
    default:return @"INTEGER";           /* integers, boolean, decimal */
    }
}
static id nativeReadValue(sqlite3_stmt *s,int column,id type){
    if(sqlite3_column_type(s,column)==SQLITE_NULL)return nil;
    switch([type integerValue]){
    case 700:case 1200:return columnText(s,column);
    case 900:return [NSDate dateWithTimeIntervalSinceReferenceDate:sqlite3_column_double(s,column)];
    case 1000:case 1100:case 1800:{const void *b=sqlite3_column_blob(s,column);int n=sqlite3_column_bytes(s,column);return [NSData dataWithBytes:b length:n];}
    case 500:case 600:return @(sqlite3_column_double(s,column));
    default:return @(sqlite3_column_int64(s,column));
    }
}

- (NSString *)storeUUID{return _uuid;}
- (NSDictionary *)storeMetadata{return _metadata;}
- (BOOL)isReadOnly{return _readOnly||(_db&&sqlite3_db_readonly(_db,"main")>0);}
- (BOOL)setReadOnly:(BOOL)value error:(NSError **)error {
    value=!!value;
    if(error)*error=nil;
    if(_writing)return dbError(_db,error,SQLITE_BUSY,@"Cannot change store access mode during a write transaction");
    if(!_db||[self isReadOnly]==value){_readOnly=value;return YES;}
    NSString *path=_url.path;
    if(!path.length)return dbError(NULL,error,SQLITE_CANTOPEN,@"The persistent store no longer has a file path");
    sqlite3 *next=NULL;
    int rc=sqlite3_open_v2(path.fileSystemRepresentation,&next,(value?SQLITE_OPEN_READONLY:SQLITE_OPEN_READWRITE)|SQLITE_OPEN_FULLMUTEX,NULL);
    @try{
        if(rc!=SQLITE_OK)return dbError(next,error,rc,@"Unable to reopen the existing persistent store");
        sqlite3_extended_result_codes(next,1);sqlite3_busy_timeout(next,250);
        if((sqlite3_db_readonly(next,"main")>0)!=value)return dbError(next,error,SQLITE_READONLY,@"The persistent store cannot be opened in the requested access mode");
        sqlite3_stmt *s=statement(next,"SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",error);if(!s)return NO;
        NSMutableSet *tables=[NSMutableSet set];while((rc=sqlite3_step(s))==SQLITE_ROW)[tables addObject:columnText(s,0)];sqlite3_finalize(s);
        if(rc!=SQLITE_DONE)return dbError(next,error,rc,@"Unable to inspect the reopened store schema");
        if(!_native&&(![tables containsObject:@"mine_metadata"]||![tables containsObject:@"mine_objects"]||![tables containsObject:@"mine_relationships"]))
            return dbError(next,error,SQLITE_SCHEMA,@"The reopened database is not a Mine CoreData SQLite store");
        if(_native&&(![tables containsObject:@"Z_PRIMARYKEY"]||![tables containsObject:@"Z_METADATA"]))
            return dbError(next,error,SQLITE_SCHEMA,@"The reopened database is not a Core Data SQLite store");
        if(!_native){
            s=statement(next,"SELECT value FROM mine_metadata WHERE key='info'",error);if(!s)return NO;
            rc=sqlite3_step(s);id info=rc==SQLITE_ROW?unpack(s,0,error):nil;[info retain];sqlite3_finalize(s);
            BOOL valid=[info isKindOfClass:NSDictionary.class]&&[[info objectForKey:@"format"]isEqual:@"MineCoreDataSQLite/1"]&&[[info objectForKey:@"uuid"]isEqual:_uuid]&&[[info objectForKey:@"model"]isEqual:_model];[info release];
            if(!valid)return dbError(next,error,SQLITE_SCHEMA,@"The persistent store identity or model changed while reopening");
            BOOL orderColumn=NO;if(!orderColumnPresent(next,&orderColumn,error))return NO;
            if(orderColumn!=_orderColumn)return dbError(next,error,SQLITE_SCHEMA,@"The persistent store relationship schema changed while reopening");
        }
        /* Access-mode changes open an existing store: they never create/migrate a database
         * or change its journal mode as a side effect of the default configuration. */
        if(!value&&(!sql(next,"PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL",error)||!applyStorePragmas(next,_options,error)))return NO;
        sqlite3 *previous=_db;_db=next;next=NULL;_readOnly=value;sqlite3_close_v2(previous);return YES;
    }@finally{if(next)sqlite3_close_v2(next);}
}

/* Build (or load) the native entity plan and verify the on-disk tables. */
- (BOOL)buildNativePlan:(NSMutableSet *)tables error:(NSError **)error {
    NSMutableDictionary *numbers=[NSMutableDictionary dictionary];
    if([tables containsObject:@"Z_PRIMARYKEY"]){
        sqlite3_stmt *s=statement(_db,"SELECT Z_ENT,Z_NAME FROM Z_PRIMARYKEY",error);if(!s)return NO;int rc;
        while((rc=sqlite3_step(s))==SQLITE_ROW){NSString *name=columnText(s,1);if(name)[numbers setObject:@(sqlite3_column_int64(s,0)) forKey:name];}
        sqlite3_finalize(s);if(rc!=SQLITE_DONE)return dbError(_db,error,rc,@"Unable to read Z_PRIMARYKEY");
    }
    NSArray *entities=[_model objectForKey:@"entities"];
    if(![numbers count]){NSInteger n=1;for(NSDictionary *e in entities)[numbers setObject:@(n++) forKey:[e objectForKey:@"name"]];}
    NSMutableDictionary *plan=[NSMutableDictionary dictionary],*byName=[NSMutableDictionary dictionary];
    for(NSDictionary *e in entities)byName[[e objectForKey:@"name"]?:@""]=e;
    for(NSDictionary *e in entities){
        NSString *name=[e objectForKey:@"name"]?:@"";NSNumber *number=[numbers objectForKey:name];
        if(!number){if(_native)return dbError(_db,error,SQLITE_SCHEMA,@"The store does not contain this entity");number=@([numbers count]+1);[numbers setObject:number forKey:name];}
        NSMutableDictionary *p=[NSMutableDictionary dictionaryWithObjectsAndKeys:
            name,@"name",number,@"number",[@"Z" stringByAppendingString:name.uppercaseString],@"table",
            [NSMutableArray array],@"attributes",[NSMutableArray array],@"toOne",[NSMutableArray array],@"manyToMany",nil];
        for(NSDictionary *prop in [e objectForKey:@"properties"]?:@[]){
            NSString *kind=[prop objectForKey:@"kind"],*pname=[prop objectForKey:@"name"];
            if(![pname isKindOfClass:NSString.class])continue;
            if([kind isEqual:@"attribute"]){
                if([[prop objectForKey:@"transient"]boolValue])continue;
                [[p objectForKey:@"attributes"]addObject:@{@"name":pname,@"column":nativeColumn(pname),@"type":[prop objectForKey:@"type"]?:@1}];
            } else if([kind isEqual:@"relationship"]){
                NSInteger max=[[prop objectForKey:@"max"]integerValue];
                if(max==1){
                    [[p objectForKey:@"toOne"]addObject:@{@"name":pname,@"column":nativeColumn(pname),
                        @"destination":[prop objectForKey:@"destination"]?:@"",@"inverse":[prop objectForKey:@"inverse"]?:@""}];
                } else {
                    NSString *dest=[prop objectForKey:@"destination"]?:@"",*inverse=[prop objectForKey:@"inverse"]?:@"";
                    NSDictionary *destEntity=[byName objectForKey:dest];NSNumber *destNumber=[numbers objectForKey:dest];
                    if(!destEntity||!destNumber)continue;
                    NSDictionary *inverseProp=nil;
                    for(NSDictionary *q in [destEntity objectForKey:@"properties"]?:@[])if([[q objectForKey:@"name"]isEqual:inverse]){inverseProp=q;break;}
                    if(!inverseProp||[[inverseProp objectForKey:@"max"]integerValue]==1)continue; /* one-to-many is stored by the child's to-one column */
                    NSNumber *low=[number compare:destNumber]==NSOrderedAscending?number:destNumber;
                    NSNumber *high=[low isEqual:number]?destNumber:number;
                    NSString *lowName=[low isEqual:number]?name:dest,*highName=[low isEqual:number]?dest:name;
                    NSString *lowRel=[low isEqual:number]?pname:inverse,*highRel=[low isEqual:number]?inverse:pname;
                    NSString *table=[NSString stringWithFormat:@"Z_%@%@",low,lowRel.uppercaseString];
                    /* The column holding this entity's PK is named after the
                     * other side's relationship name, and vice versa. */
                    NSString *ownColumn=[NSString stringWithFormat:@"Z_%@%@",number,inverse.uppercaseString];
                    NSString *otherColumn=[NSString stringWithFormat:@"Z_%@%@",destNumber,pname.uppercaseString];
                    (void)lowName;(void)highName;(void)highRel;
                    [[p objectForKey:@"manyToMany"]addObject:@{@"name":pname,@"destination":dest,@"inverse":inverse,
                        @"table":table,@"ownColumn":ownColumn,@"otherColumn":otherColumn}];
                }
            }
        }
        [plan setObject:p forKey:name];
        if(_native&&![tables containsObject:[p objectForKey:@"table"]])
            return dbError(_db,error,SQLITE_SCHEMA,[NSString stringWithFormat:@"The store has no table for entity %@",name]);
    }
    [_nativePlan release];_nativePlan=[[NSDictionary alloc]initWithDictionary:plan];
    [_nativeOrder release];
    _nativeOrder=[[[plan allValues]sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [[a objectForKey:@"number"]compare:[b objectForKey:@"number"]];}] retain];
    return YES;
}
/* Reserved primary key for an object that is about to be inserted. Gives the
 * object layer a stable token equal to the on-disk identity (z:ent:pk). */
- (NSString *)tokenForNewObjectInEntity:(NSString *)entity error:(NSError **)error {
    /* UUIDString is already autoreleased; a second autorelease would free the
     * token at the caller's pool drain while an object ID still refers to it. */
    if(!_native||getenv("MINE_LEGACY_TOKENS"))return [[NSUUID UUID]UUIDString];
    NSDictionary *plan=[_nativePlan objectForKey:entity];
    if(!plan)return nil;
    NSNumber *number=[plan objectForKey:@"number"];
    sqlite3_stmt *s=statement(_db,"UPDATE Z_PRIMARYKEY SET Z_MAX=Z_MAX+1 WHERE Z_ENT=?",error);if(!s)return nil;
    sqlite3_bind_int64(s,1,[number longLongValue]);if(!finish(_db,s,error))return nil;
    s=statement(_db,"SELECT Z_MAX FROM Z_PRIMARYKEY WHERE Z_ENT=?",error);if(!s)return nil;
    sqlite3_bind_int64(s,1,[number longLongValue]);long long pk=0;
    if(sqlite3_step(s)==SQLITE_ROW)pk=sqlite3_column_int64(s,0);sqlite3_finalize(s);
    if(pk<=0)return nil;
    return [NSString stringWithFormat:@"z:%@:%lld",number,pk];
}

- (BOOL)createNativeSchema:(NSError **)error {
    if(!sql(_db,"BEGIN IMMEDIATE",error))return NO;_writing=YES;
    if(!sql(_db,"CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER PRIMARY KEY, Z_NAME VARCHAR, Z_SUPER INTEGER, Z_MAX INTEGER);"
               "CREATE TABLE Z_METADATA (Z_VERSION INTEGER PRIMARY KEY, Z_UUID VARCHAR(255), Z_PLIST BLOB);"
               "CREATE TABLE Z_MODELCACHE (Z_CONTENT BLOB)",error))goto failed;
    NSMutableSet *created=[[NSMutableSet alloc]init];
    for(NSDictionary *plan in _nativeOrder){
        NSMutableString *columns=[NSMutableString stringWithString:@"Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER"];
        for(NSDictionary *a in [plan objectForKey:@"attributes"])[columns appendFormat:@", %@ %@",[a objectForKey:@"column"],nativeSQLType([a objectForKey:@"type"])];
        for(NSDictionary *r in [plan objectForKey:@"toOne"])[columns appendFormat:@", %@ INTEGER",[r objectForKey:@"column"]];
        NSString *create=[NSString stringWithFormat:@"CREATE TABLE %@ (%@)",[plan objectForKey:@"table"],columns];
        if(!sql(_db,create.UTF8String,error))goto failed;
        for(NSDictionary *r in [plan objectForKey:@"toOne"]){
            NSString *index=[NSString stringWithFormat:@"CREATE INDEX %@_%@_INDEX ON %@ (%@)",[plan objectForKey:@"table"],[r objectForKey:@"column"],[plan objectForKey:@"table"],[r objectForKey:@"column"]];
            if(!sql(_db,index.UTF8String,error))goto failed;
        }
        for(NSDictionary *r in [plan objectForKey:@"manyToMany"]){
            NSString *table=[r objectForKey:@"table"],*own=[r objectForKey:@"ownColumn"],*other=[r objectForKey:@"otherColumn"];
            if([created containsObject:table])continue;
            [created addObject:table];
            NSString *create=[NSString stringWithFormat:@"CREATE TABLE %@ (%@ INTEGER, %@ INTEGER, PRIMARY KEY (%@, %@))",table,own,other,own,other];
            if(!sql(_db,create.UTF8String,error))goto failed;
            NSString *index=[NSString stringWithFormat:@"CREATE INDEX %@_%@_INDEX ON %@ (%@, %@)",table,other,table,other,own];
            if(!sql(_db,index.UTF8String,error))goto failed;
        }
        NSString *insert=[NSString stringWithFormat:@"INSERT INTO Z_PRIMARYKEY(Z_ENT,Z_NAME,Z_SUPER,Z_MAX) VALUES(%@,'%@',0,0)",[plan objectForKey:@"number"],[plan objectForKey:@"name"]];
        if(!sql(_db,insert.UTF8String,error))goto failed;
    }
    NSString *uuid=[[NSUUID UUID]UUIDString];
    _uuid=[uuid copy];
    NSData *plist=pack(@{@"NSStoreType":NSSQLiteStoreType,@"NSStoreUUID":uuid,
        @"NSStoreModelVersionHashesVersion":@3,@"NSStoreModelVersionIdentifiers":@[],
        @"NSPersistenceFrameworkVersion":@1526,@"NSPersistenceMaximumFrameworkVersion":@1526,
        @"_NSAutoVacuumLevel":@2},error);
    if(!plist)goto failed;
    sqlite3_stmt *s=statement(_db,"INSERT INTO Z_METADATA(Z_VERSION,Z_UUID,Z_PLIST) VALUES(1,?,?)",error);
    if(!s)goto failed;
    if(!bindText(_db,s,1,uuid,error)||!bindData(_db,s,2,plist,error)){sqlite3_finalize(s);goto failed;}
    if(!finish(_db,s,error))goto failed;
    if(!sql(_db,"COMMIT",error))goto failed;_writing=NO;
    [created release];
    _metadata=[@{NSStoreTypeKey:NSSQLiteStoreType,NSStoreUUIDKey:uuid}copy];
    return YES;
failed:[self rollback];return NO;
}

- (instancetype)initWithURL:(NSURL *)url model:(NSDictionary *)model options:(NSDictionary *)options error:(NSError **)error {
    if(!(self=[super init]))return nil;
    if(!url.isFileURL){dbError(NULL,error,SQLITE_CANTOPEN,@"SQLite stores require a file URL");[self release];return nil;}
    _url=[url retain];_model=[model copy];_options=[options copy];_readOnly=[[options objectForKey:NSReadOnlyPersistentStoreOption]boolValue];
    int flags=(_readOnly?SQLITE_OPEN_READONLY:SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE)|SQLITE_OPEN_FULLMUTEX;
    int rc=sqlite3_open_v2(url.path.fileSystemRepresentation,&_db,flags,NULL);
    if(rc!=SQLITE_OK){dbError(_db,error,rc,@"Unable to open SQLite persistent store");[self release];return nil;}
    _readOnly=_readOnly||sqlite3_db_readonly(_db,"main")>0;
    sqlite3_extended_result_codes(_db,1);sqlite3_busy_timeout(_db,250);
    sqlite3_stmt *s=statement(_db,"SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",error);if(!s){[self release];return nil;}
    NSMutableSet *tables=[NSMutableSet set];while((rc=sqlite3_step(s))==SQLITE_ROW)[tables addObject:columnText(s,0)];sqlite3_finalize(s);
    if(rc!=SQLITE_DONE){dbError(_db,error,rc,@"Unable to inspect store schema");[self release];return nil;}
    BOOL fresh=!tables.count;
    BOOL forceLegacy=getenv("MINE_LEGACY_STORE")!=NULL;
    _native=!forceLegacy&&!fresh&&([tables containsObject:@"Z_PRIMARYKEY"]||[tables containsObject:@"Z_METADATA"]);
    if(!fresh&&!_native&&(![tables containsObject:@"mine_metadata"]||![tables containsObject:@"mine_objects"]||![tables containsObject:@"mine_relationships"])){
        dbError(_db,error,SQLITE_SCHEMA,@"Existing database is not a recognised Core Data SQLite store");[self release];return nil;}
    if(_native){
        if(![self buildNativePlan:tables error:error]){[self release];return nil;}
        s=statement(_db,"SELECT Z_VERSION,Z_UUID,Z_PLIST FROM Z_METADATA ORDER BY Z_VERSION DESC LIMIT 1",error);
        if(!s){[self release];return nil;}
        NSString *uuid=nil;id stored=nil;
        if(sqlite3_step(s)==SQLITE_ROW){uuid=[columnText(s,1)copy];stored=unpack(s,2,error);[stored retain];}
        sqlite3_finalize(s);
        if(![uuid isKindOfClass:NSString.class]||![stored isKindOfClass:NSDictionary.class]){
            [uuid release];[stored release];
            dbError(_db,error,SQLITE_CORRUPT,@"Core Data store metadata is missing or invalid");[self release];return nil;
        }
        _uuid=uuid;
        NSMutableDictionary *metadata=[NSMutableDictionary dictionaryWithDictionary:stored];
        [metadata setObject:NSSQLiteStoreType forKey:NSStoreTypeKey];
        [metadata setObject:uuid forKey:NSStoreUUIDKey];
        _metadata=[metadata copy];
        [stored release];
    }
    if(!_readOnly){
        if(!sql(_db,"PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL",error)){[self release];return nil;}
        if(!applyStorePragmas(_db,options,error)){[self release];return nil;}
    }
    if(fresh&&forceLegacy){
        if(_readOnly){dbError(_db,error,SQLITE_READONLY,@"Cannot create a read-only store");[self release];return nil;}
        if(!sql(_db,"BEGIN IMMEDIATE",error)){[self release];return nil;}_writing=YES;
        if(!sql(_db,"CREATE TABLE mine_metadata(key TEXT PRIMARY KEY,value BLOB NOT NULL); CREATE TABLE mine_objects(token TEXT PRIMARY KEY,entity TEXT NOT NULL,version INTEGER NOT NULL,attributes BLOB NOT NULL); CREATE TABLE mine_relationships(owner TEXT NOT NULL,name TEXT NOT NULL,target TEXT NOT NULL,position INTEGER NOT NULL,PRIMARY KEY(owner,name,target),FOREIGN KEY(owner) REFERENCES mine_objects(token) ON DELETE CASCADE); CREATE INDEX mine_objects_entity ON mine_objects(entity); CREATE INDEX mine_relationships_target ON mine_relationships(target)",error)){[self release];return nil;}
        _uuid=[[[NSUUID UUID]UUIDString]copy];_metadata=[@{NSStoreTypeKey:NSSQLiteStoreType,NSStoreUUIDKey:_uuid}copy];NSData *info=pack(@{@"format":@"MineCoreDataSQLite/1",@"uuid":_uuid,@"model":model,@"metadata":_metadata},error);
        s=info?statement(_db,"INSERT INTO mine_metadata(key,value) VALUES('info',?)",error):NULL;
        if(!s){[self release];return nil;}if(!bindData(_db,s,1,info,error)){sqlite3_finalize(s);[self release];return nil;}
        if(!finish(_db,s,error)||!sql(_db,"COMMIT",error)){[self release];return nil;}_writing=NO;
        _orderColumn=YES;
        return self;
    }
    if(fresh){
        if(_readOnly){dbError(_db,error,SQLITE_READONLY,@"Cannot create a read-only store");[self release];return nil;}
        /* Build the plan without on-disk validation, then create the Z schema. */
        if(![self buildNativePlan:tables error:error]){[self release];return nil;}
        _native=YES;
        if(![self createNativeSchema:error]){[self release];return nil;}
    } else if(!_native){
        s=statement(_db,"SELECT value FROM mine_metadata WHERE key='info'",error);if(!s){[self release];return nil;}rc=sqlite3_step(s);id info=rc==SQLITE_ROW?unpack(s,0,error):nil;[info retain];sqlite3_finalize(s);
        BOOL valid=[info isKindOfClass:NSDictionary.class]&&[[info objectForKey:@"format"]isEqual:@"MineCoreDataSQLite/1"]&&[[info objectForKey:@"uuid"]isKindOfClass:NSString.class]&&[[info objectForKey:@"model"]isEqual:model];
        if(!valid){dbError(_db,error,SQLITE_SCHEMA,@"Store format or model descriptor differs; migration is not implemented");[info release];[self release];return nil;}
        _uuid=[[info objectForKey:@"uuid"]copy];_metadata=[metadataFromInfo(info,error)copy];[info release];
        if(!_metadata){[self release];return nil;}
        BOOL present=NO;if(!orderColumnPresent(_db,&present,error)){[self release];return nil;}
        if(!present&&modelUsesOrderedRelationships(model)){
            if(_readOnly){dbError(_db,error,SQLITE_READONLY,@"Ordered relationships require a Mine integer order column; this store is read-only");[self release];return nil;}
            if(!sql(_db,"ALTER TABLE mine_relationships ADD COLUMN position INTEGER NOT NULL DEFAULT 0",error)){[self release];return nil;}
            present=YES;
        }
        _orderColumn=present;
    }
    return self;
}
- (NSDictionary *)readNativeRecords:(NSError **)error {
    NSMutableDictionary *records=[NSMutableDictionary dictionary];
    for(NSDictionary *plan in _nativeOrder){
        NSMutableString *columns=[NSMutableString stringWithString:@"Z_PK, Z_ENT, Z_OPT"];
        for(NSDictionary *a in [plan objectForKey:@"attributes"])[columns appendFormat:@", %@",[a objectForKey:@"column"]];
        for(NSDictionary *r in [plan objectForKey:@"toOne"])[columns appendFormat:@", %@",[r objectForKey:@"column"]];
        NSString *query=[NSString stringWithFormat:@"SELECT %@ FROM %@",columns,[plan objectForKey:@"table"]];
        sqlite3_stmt *s=statement(_db,query.UTF8String,error);if(!s)return nil;int rc;
        while((rc=sqlite3_step(s))==SQLITE_ROW){
            long long pk=sqlite3_column_int64(s,0);
            NSMutableDictionary *values=[NSMutableDictionary dictionary],*rels=[NSMutableDictionary dictionary];
            int index=3;
            for(NSDictionary *a in [plan objectForKey:@"attributes"]){
                id value=nativeReadValue(s,index++,[a objectForKey:@"type"]);
                if(value)[values setObject:value forKey:[a objectForKey:@"name"]];
            }
            for(NSDictionary *r in [plan objectForKey:@"toOne"]){
                long long target=sqlite3_column_type(s,index)==SQLITE_NULL?0:sqlite3_column_int64(s,index);index++;
                NSString *dest=[r objectForKey:@"destination"];
                NSDictionary *destPlan=[_nativePlan objectForKey:dest];
                if(target&&destPlan)[rels setObject:[NSMutableArray arrayWithObject:
                    [NSString stringWithFormat:@"z:%@:%lld",[destPlan objectForKey:@"number"],target]] forKey:[r objectForKey:@"name"]];
            }
            NSString *token=[NSString stringWithFormat:@"z:%@:%lld",[plan objectForKey:@"number"],pk];
            [records setObject:[NSMutableDictionary dictionaryWithDictionary:@{@"entity":[plan objectForKey:@"name"],
                @"version":@(sqlite3_column_int64(s,2)),@"values":values,@"relationships":rels}] forKey:token];
        }
        sqlite3_finalize(s);
        if(rc!=SQLITE_DONE)return dbError(_db,error,rc,@"Unable to read Core Data rows"),nil;
    }
    /* to-one links populate the inverse to-many arrays */
    for(NSString *token in [records allKeys]){
        NSDictionary *record=[records objectForKey:token];NSDictionary *plan=[_nativePlan objectForKey:[record objectForKey:@"entity"]];
        for(NSDictionary *r in [plan objectForKey:@"toOne"]){
            NSArray *targets=[[record objectForKey:@"relationships"]objectForKey:[r objectForKey:@"name"]];
            NSString *inverse=[r objectForKey:@"inverse"];
            if(!targets.count||!inverse.length)continue;
            NSDictionary *target=[records objectForKey:targets.firstObject];
            if(!target)continue;
            NSMutableDictionary *rels=[target objectForKey:@"relationships"];
            NSMutableArray *list=[rels objectForKey:inverse];
            if(!list){list=[NSMutableArray array];[rels setObject:list forKey:inverse];}
            [list addObject:token];
        }
    }
    /* many-to-many join tables fill both sides */
    for(NSDictionary *plan in _nativeOrder){
        for(NSDictionary *r in [plan objectForKey:@"manyToMany"]){
            NSString *table=[r objectForKey:@"table"],*own=[r objectForKey:@"ownColumn"],*other=[r objectForKey:@"otherColumn"];
            NSString *query=[NSString stringWithFormat:@"SELECT %@, %@ FROM %@",own,other,table];
            sqlite3_stmt *s=statement(_db,query.UTF8String,error);if(!s)return nil;int rc;
            while((rc=sqlite3_step(s))==SQLITE_ROW){
                long long left=sqlite3_column_int64(s,0),right=sqlite3_column_int64(s,1);
                NSDictionary *destPlan=[_nativePlan objectForKey:[r objectForKey:@"destination"]];
                if(!destPlan)continue;
                NSString *leftToken=[NSString stringWithFormat:@"z:%@:%lld",[plan objectForKey:@"number"],left];
                NSString *rightToken=[NSString stringWithFormat:@"z:%@:%lld",[destPlan objectForKey:@"number"],right];
                NSDictionary *leftRecord=[records objectForKey:leftToken],*rightRecord=[records objectForKey:rightToken];
                if(leftRecord&&rightRecord){
                    NSMutableDictionary *leftRels=[leftRecord objectForKey:@"relationships"];
                    NSMutableArray *list=[leftRels objectForKey:[r objectForKey:@"name"]];
                    if(!list){list=[NSMutableArray array];[leftRels setObject:list forKey:[r objectForKey:@"name"]];}
                    [list addObject:rightToken];
                    NSMutableDictionary *rightRels=[rightRecord objectForKey:@"relationships"];
                    NSMutableArray *reverse=[rightRels objectForKey:[r objectForKey:@"inverse"]];
                    if(!reverse){reverse=[NSMutableArray array];[rightRels setObject:reverse forKey:[r objectForKey:@"inverse"]];}
                    [reverse addObject:leftToken];
                }
            }
            sqlite3_finalize(s);
            if(rc!=SQLITE_DONE)return dbError(_db,error,rc,@"Unable to read a relationship table"),nil;
        }
    }
    return records;
}
- (BOOL)nativeBindValue:(sqlite3_stmt *)s index:(int)index value:(id)value type:(id)type error:(NSError **)error {
    if(!value)return sqlite3_bind_null(s,index)==SQLITE_OK;
    switch([type integerValue]){
    case 700:case 1200:return bindText(_db,s,index,[value isKindOfClass:NSString.class]?value:[value description],error);
    case 900:return sqlite3_bind_double(s,index,[(NSDate *)value timeIntervalSinceReferenceDate])==SQLITE_OK;
    case 1000:case 1800:return [value isKindOfClass:NSData.class]?bindData(_db,s,index,value,error):dbError(_db,error,SQLITE_MISMATCH,@"Binary attribute requires NSData");
    case 1100:return [value isKindOfClass:NSData.class]&&[(NSData *)value length]==16?bindData(_db,s,index,value,error):dbError(_db,error,SQLITE_MISMATCH,@"UUID attribute requires 16 bytes");
    case 500:case 600:return sqlite3_bind_double(s,index,[value doubleValue])==SQLITE_OK;
    default:return sqlite3_bind_int64(s,index,[value longLongValue])==SQLITE_OK;
    }
}
- (NSDictionary *)readRecords:(NSError **)error {
    if(!_db){dbError(NULL,error,SQLITE_MISUSE,@"Store is closed");return nil;}BOOL reader=!_writing;
    if(reader&&!sql(_db,"BEGIN",error))return nil;
    if(_native){NSDictionary *records=[self readNativeRecords:error];if(!records){if(reader)sql(_db,"ROLLBACK",NULL);return nil;}
        if(reader&&!sql(_db,"COMMIT",error)){sql(_db,"ROLLBACK",NULL);return nil;}return records;}
    NSMutableDictionary *records=[NSMutableDictionary dictionary];sqlite3_stmt *s=statement(_db,"SELECT token,entity,version,attributes FROM mine_objects",error);BOOL ok=s!=NULL;int rc=SQLITE_DONE;
    if(s){while((rc=sqlite3_step(s))==SQLITE_ROW){id values=unpack(s,3,error);NSString *token=columnText(s,0),*entity=columnText(s,1);if(![values isKindOfClass:NSDictionary.class]||!token||!entity){ok=NO;break;}[records setObject:[NSMutableDictionary dictionaryWithDictionary:@{@"entity":entity,@"version":@(sqlite3_column_int64(s,2)),@"values":values,@"relationships":[NSMutableDictionary dictionary]}]forKey:token];}sqlite3_finalize(s);if(rc!=SQLITE_DONE)ok=NO;}
    if(ok){s=statement(_db,_orderColumn?"SELECT owner,name,target FROM mine_relationships ORDER BY owner,name,position,target":"SELECT owner,name,target FROM mine_relationships ORDER BY owner,name,target",error);ok=s!=NULL;
        if(s){while((rc=sqlite3_step(s))==SQLITE_ROW){id rec=[records objectForKey:columnText(s,0)];NSString *name=columnText(s,1),*target=columnText(s,2);if(!rec||!name||!target){ok=NO;break;}NSMutableDictionary *rels=[rec objectForKey:@"relationships"];NSMutableArray *targets=[rels objectForKey:name];if(!targets){targets=[NSMutableArray array];[rels setObject:targets forKey:name];}[targets addObject:target];}sqlite3_finalize(s);if(rc!=SQLITE_DONE)ok=NO;}}
    if(!ok){dbError(_db,error,rc,@"Unable to read persistent records");if(reader)sql(_db,"ROLLBACK",NULL);return nil;}
    if(reader&&!sql(_db,"COMMIT",error)){sql(_db,"ROLLBACK",NULL);return nil;}return records;
}
- (NSDictionary *)beginWrite:(NSError **)error {
    if(!_db||[self isReadOnly]||_writing){dbError(_db,error,[self isReadOnly]?SQLITE_READONLY:SQLITE_MISUSE,@"Store is read-only, closed, or already in a write transaction");return nil;}
    if(!sql(_db,"BEGIN IMMEDIATE",error))return nil;_writing=YES;NSDictionary *records=[self readRecords:error];if(!records)[self rollback];return records;
}
- (BOOL)writeMetadata:(NSDictionary *)metadata error:(NSError **)error {
    if(!_writing||[self isReadOnly])return dbError(_db,error,[self isReadOnly]?SQLITE_READONLY:SQLITE_MISUSE,@"Metadata changes require a writable store transaction");
    if(![metadata isKindOfClass:NSDictionary.class])return dbError(_db,error,SQLITE_MISUSE,@"Persistent store metadata must be a dictionary");
    id uuid=[metadata objectForKey:NSStoreUUIDKey];
    if(![uuid isKindOfClass:NSString.class]||![[metadata objectForKey:NSStoreTypeKey]isEqual:NSSQLiteStoreType])
        return dbError(_db,error,SQLITE_MISUSE,@"Persistent store metadata has an invalid type or UUID");
    if(_native){
        /* Preserve the model-version keys native Core Data needs and replace the
         * public metadata values in the same plist. */
        NSMutableDictionary *plist=[NSMutableDictionary dictionaryWithDictionary:_metadata?:@{}];
        for(NSString *key in metadata)if(![key isEqual:NSStoreTypeKey]&&![key isEqual:NSStoreUUIDKey])[plist setObject:metadata[key] forKey:key];
        [plist setObject:NSSQLiteStoreType forKey:@"NSStoreType"];
        [plist setObject:uuid forKey:@"NSStoreUUID"];
        NSData *data=pack(plist,error);if(!data)return NO;
        sqlite3_stmt *s=statement(_db,"UPDATE Z_METADATA SET Z_UUID=?, Z_PLIST=? WHERE Z_VERSION=(SELECT MAX(Z_VERSION) FROM Z_METADATA)",error);
        if(!s)return NO;
        if(!bindText(_db,s,1,uuid,error)||!bindData(_db,s,2,data,error)){sqlite3_finalize(s);return NO;}
        if(!finish(_db,s,error))return NO;
        _pendingMetadata=[metadata copy];return YES;
    }
    /* Public metadata cannot replace the actual format/model descriptor. UUID
     * changes are explicit input, never newly generated during a metadata save. */
    NSData *data=pack(@{@"format":@"MineCoreDataSQLite/1",@"uuid":uuid,@"model":_model,@"metadata":metadata},error);if(!data)return NO;
    sqlite3_stmt *s=statement(_db,"UPDATE mine_metadata SET value=? WHERE key='info'",error);if(!s)return NO;
    if(!bindData(_db,s,1,data,error)){sqlite3_finalize(s);return NO;}
    if(!finish(_db,s,error))return NO;
    if(sqlite3_changes(_db)!=1)return dbError(_db,error,SQLITE_CORRUPT,@"Persistent store metadata row is missing");
    NSDictionary *pending=[metadata copy];[_pendingMetadata release];_pendingMetadata=pending;return YES;
}
/* token -> (entity, entity number, PK) for native rows. */
- (BOOL)nativeIdentity:(NSString *)token entity:(NSString **)entity number:(NSNumber **)number pk:(long long *)pk {
    NSArray *parts=[token isKindOfClass:NSString.class]?[token componentsSeparatedByString:@":"]:nil;
    if(parts.count!=3||![[parts objectAtIndex:0]isEqual:@"z"])return NO;
    NSInteger n=[[parts objectAtIndex:1]integerValue];long long value=[[parts objectAtIndex:2]longLongValue];
    if(n<=0||value<=0)return NO;
    for(NSDictionary *plan in _nativeOrder)if([[plan objectForKey:@"number"]integerValue]==n){
        if(entity)*entity=[plan objectForKey:@"name"];
        if(number)*number=[plan objectForKey:@"number"];
        if(pk)*pk=value;
        return YES;
    }
    return NO;
}
- (BOOL)commitNativeRecords:(NSDictionary *)next previous:(NSDictionary *)previous error:(NSError **)error {
    for(NSString *token in previous)if(![next objectForKey:token]){
        NSString *entity=nil;NSNumber *number=nil;long long pk=0;
        if(![self nativeIdentity:token entity:&entity number:&number pk:&pk])continue;
        NSDictionary *plan=[_nativePlan objectForKey:entity];if(!plan)continue;
        NSString *query=[NSString stringWithFormat:@"DELETE FROM %@ WHERE Z_PK=?",[plan objectForKey:@"table"]];
        sqlite3_stmt *s=statement(_db,query.UTF8String,error);if(!s)return NO;
        sqlite3_bind_int64(s,1,pk);if(!finish(_db,s,error))return NO;
        for(NSDictionary *r in [plan objectForKey:@"manyToMany"]){
            NSString *del=[NSString stringWithFormat:@"DELETE FROM %@ WHERE %@=?",[r objectForKey:@"table"],[r objectForKey:@"ownColumn"]];
            s=statement(_db,del.UTF8String,error);if(!s)return NO;sqlite3_bind_int64(s,1,pk);if(!finish(_db,s,error))return NO;
        }
    }
    for(NSString *token in next){
        NSDictionary *record=[next objectForKey:token];if([record isEqual:[previous objectForKey:token]])continue;
        NSString *entity=nil;NSNumber *number=nil;long long pk=0;
        if(![self nativeIdentity:token entity:&entity number:&number pk:&pk]){
            /* A non-native token can only be a brand-new object whose identity
             * was not reserved; allocate one now. */
            NSDictionary *plan=[_nativePlan objectForKey:[record objectForKey:@"entity"]];
            if(!plan)return dbError(_db,error,SQLITE_SCHEMA,@"Unknown entity for a new row");
            sqlite3_stmt *s=statement(_db,"UPDATE Z_PRIMARYKEY SET Z_MAX=Z_MAX+1 WHERE Z_ENT=?",error);if(!s)return NO;
            sqlite3_bind_int64(s,1,[[plan objectForKey:@"number"]longLongValue]);if(!finish(_db,s,error))return NO;
            s=statement(_db,"SELECT Z_MAX FROM Z_PRIMARYKEY WHERE Z_ENT=?",error);if(!s)return NO;
            sqlite3_bind_int64(s,1,[[plan objectForKey:@"number"]longLongValue]);
            if(sqlite3_step(s)==SQLITE_ROW)pk=sqlite3_column_int64(s,0);sqlite3_finalize(s);
            if(pk<=0)return dbError(_db,error,SQLITE_CORRUPT,@"Unable to allocate a primary key");
            entity=[plan objectForKey:@"name"];number=[plan objectForKey:@"number"];
        }
        NSDictionary *plan=[_nativePlan objectForKey:entity];if(!plan)continue;
        NSArray *attributes=[plan objectForKey:@"attributes"],*toOne=[plan objectForKey:@"toOne"];
        NSDictionary *values=[record objectForKey:@"values"],*rels=[record objectForKey:@"relationships"];
        NSMutableString *columns=[NSMutableString stringWithString:@"Z_PK, Z_ENT, Z_OPT"];
        NSMutableString *marks=[NSMutableString stringWithString:@"?, ?, ?"];
        for(NSDictionary *a in attributes){[columns appendFormat:@", %@",[a objectForKey:@"column"]];[marks appendString:@", ?"];}
        for(NSDictionary *r in toOne){[columns appendFormat:@", %@",[r objectForKey:@"column"]];[marks appendString:@", ?"];}
        NSMutableString *assignments=[NSMutableString string];
        for(NSDictionary *a in attributes){if(assignments.length)[assignments appendString:@","];[assignments appendFormat:@"%@=excluded.%@",[a objectForKey:@"column"],[a objectForKey:@"column"]];}
        for(NSDictionary *r in toOne){if(assignments.length)[assignments appendString:@","];[assignments appendFormat:@"%@=excluded.%@",[r objectForKey:@"column"],[r objectForKey:@"column"]];}
        NSString *upsert=[NSString stringWithFormat:@"INSERT INTO %@ (%@) VALUES (%@) ON CONFLICT(Z_PK) DO UPDATE SET %@",
            [plan objectForKey:@"table"],columns,marks,assignments];
        sqlite3_stmt *s=statement(_db,upsert.UTF8String,error);if(!s)return NO;
        int index=1;
        sqlite3_bind_int64(s,index++,pk);
        sqlite3_bind_int64(s,index++,[number longLongValue]);
        sqlite3_bind_int64(s,index++,[[record objectForKey:@"version"]longLongValue]);
        for(NSDictionary *a in attributes){
            id value=[values objectForKey:[a objectForKey:@"name"]];
            if(![self nativeBindValue:s index:index value:value type:[a objectForKey:@"type"] error:error]){sqlite3_finalize(s);return NO;}
            index++;
        }
        for(NSDictionary *r in toOne){
            long long target=0;NSString *dest=nil;
            NSArray *targets=[rels objectForKey:[r objectForKey:@"name"]];
            if([targets isKindOfClass:NSArray.class]&&targets.count){
                NSString *destEntity=nil;NSNumber *destNumber=nil;long long destPk=0;
                if([self nativeIdentity:targets.firstObject entity:&destEntity number:&destNumber pk:&destPk])target=destPk;
            }
            (void)dest;
            if(target)sqlite3_bind_int64(s,index,target);else sqlite3_bind_null(s,index);
            index++;
        }
        if(!finish(_db,s,error))return NO;
        for(NSDictionary *r in [plan objectForKey:@"manyToMany"]){
            NSString *table=[r objectForKey:@"table"],*own=[r objectForKey:@"ownColumn"],*other=[r objectForKey:@"otherColumn"];
            NSString *del=[NSString stringWithFormat:@"DELETE FROM %@ WHERE %@=?",table,own];
            s=statement(_db,del.UTF8String,error);if(!s)return NO;sqlite3_bind_int64(s,1,pk);if(!finish(_db,s,error))return NO;
            NSArray *targets=[rels objectForKey:[r objectForKey:@"name"]];
            for(NSString *target in targets){
                NSString *destEntity=nil;NSNumber *destNumber=nil;long long destPk=0;
                if(![self nativeIdentity:target entity:&destEntity number:&destNumber pk:&destPk])continue;
                NSString *ins=[NSString stringWithFormat:@"INSERT OR IGNORE INTO %@ (%@, %@) VALUES (?, ?)",table,own,other];
                s=statement(_db,ins.UTF8String,error);if(!s)return NO;
                sqlite3_bind_int64(s,1,pk);sqlite3_bind_int64(s,2,destPk);
                if(!finish(_db,s,error))return NO;
            }
        }
    }
    return YES;
}
- (BOOL)commitRecords:(NSDictionary *)next previous:(NSDictionary *)previous error:(NSError **)error {
    if(!_writing)return dbError(_db,error,SQLITE_MISUSE,@"No SQLite write transaction is active");
    if(_native){
        if(![self commitNativeRecords:next previous:previous error:error]){[self rollback];return NO;}
        if(!sql(_db,"COMMIT",error)){[self rollback];return NO;}_writing=NO;
        if(_pendingMetadata){[_metadata release];_metadata=_pendingMetadata;_pendingMetadata=nil;[_uuid release];_uuid=[[_metadata objectForKey:NSStoreUUIDKey]copy];}
        return YES;
    }
    for(NSString *token in previous)if(![next objectForKey:token]){sqlite3_stmt *s=statement(_db,"DELETE FROM mine_objects WHERE token=?",error);if(!s)goto failed;if(!bindText(_db,s,1,token,error)){sqlite3_finalize(s);goto failed;}if(!finish(_db,s,error))goto failed;}
    for(NSString *token in next){NSDictionary *rec=[next objectForKey:token];if([rec isEqual:[previous objectForKey:token]])continue;
        NSData *data=pack([rec objectForKey:@"values"],error);if(!data)goto failed;sqlite3_stmt *s=statement(_db,"INSERT INTO mine_objects(token,entity,version,attributes) VALUES(?,?,?,?) ON CONFLICT(token) DO UPDATE SET entity=excluded.entity,version=excluded.version,attributes=excluded.attributes",error);if(!s)goto failed;
        if(!bindText(_db,s,1,token,error)||!bindText(_db,s,2,[rec objectForKey:@"entity"],error)||sqlite3_bind_int64(s,3,[[rec objectForKey:@"version"]longLongValue])!=SQLITE_OK||!bindData(_db,s,4,data,error)){sqlite3_finalize(s);goto failed;}if(!finish(_db,s,error))goto failed;
        s=statement(_db,"DELETE FROM mine_relationships WHERE owner=?",error);if(!s)goto failed;if(!bindText(_db,s,1,token,error)){sqlite3_finalize(s);goto failed;}if(!finish(_db,s,error))goto failed;
        NSDictionary *rels=[rec objectForKey:@"relationships"];
        for(NSString *name in rels){NSUInteger position=0;for(NSString *target in [rels objectForKey:name]){s=statement(_db,_orderColumn?"INSERT INTO mine_relationships(owner,name,target,position) VALUES(?,?,?,?)":"INSERT INTO mine_relationships(owner,name,target) VALUES(?,?,?)",error);if(!s)goto failed;
            if(!bindText(_db,s,1,token,error)||!bindText(_db,s,2,name,error)||!bindText(_db,s,3,target,error)||(_orderColumn&&sqlite3_bind_int64(s,4,position)!=SQLITE_OK)){sqlite3_finalize(s);goto failed;}position++;if(!finish(_db,s,error))goto failed;}}
    }
    if(!sql(_db,"COMMIT",error))goto failed;_writing=NO;
    if(_pendingMetadata){[_metadata release];_metadata=_pendingMetadata;_pendingMetadata=nil;[_uuid release];_uuid=[[_metadata objectForKey:NSStoreUUIDKey]copy];}
    return YES;
failed:[self rollback];return NO;
}
- (void)rollback {if(_db&&_writing){sql(_db,"ROLLBACK",NULL);_writing=NO;}[_pendingMetadata release];_pendingMetadata=nil;}
- (void)close {if(_db){[self rollback];sqlite3_close_v2(_db);_db=NULL;}}
- (void)dealloc {[self close];[_uuid release];[_url release];[_model release];[_options release];[_metadata release];[_nativePlan release];[_nativeOrder release];[super dealloc];}
+ (NSDictionary *)metadataAtURL:(NSURL *)url error:(NSError **)error {
    if(!url.isFileURL){dbError(NULL,error,SQLITE_CANTOPEN,@"SQLite stores require a file URL");return nil;}
    sqlite3 *db=NULL;int rc=sqlite3_open_v2(url.path.fileSystemRepresentation,&db,SQLITE_OPEN_READONLY,NULL);
    if(rc!=SQLITE_OK){dbError(db,error,rc,@"Unable to open SQLite persistent store");sqlite3_close(db);return nil;}
    sqlite3_extended_result_codes(db,1);
    sqlite3_stmt *s=statement(db,"SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",error);
    if(!s){sqlite3_close(db);return nil;}
    NSMutableSet *tables=[NSMutableSet set];while((rc=sqlite3_step(s))==SQLITE_ROW)[tables addObject:columnText(s,0)?:@""];sqlite3_finalize(s);
    if(rc!=SQLITE_DONE){dbError(db,error,rc,@"Unable to inspect store schema");sqlite3_close(db);return nil;}
    if([tables containsObject:@"Z_PRIMARYKEY"]||[tables containsObject:@"Z_METADATA"]){
        s=statement(db,"SELECT Z_VERSION,Z_UUID,Z_PLIST FROM Z_METADATA ORDER BY Z_VERSION DESC LIMIT 1",error);
        if(!s){sqlite3_close(db);return nil;}
        NSString *uuid=nil;id stored=nil;
        if(sqlite3_step(s)==SQLITE_ROW){uuid=[columnText(s,1)copy];stored=unpack(s,2,error);[stored retain];}
        sqlite3_finalize(s);sqlite3_close(db);
        if(![uuid isKindOfClass:NSString.class]||![stored isKindOfClass:NSDictionary.class]){
            [uuid release];[stored release];
            dbError(NULL,error,SQLITE_CORRUPT,@"Core Data store metadata is missing or invalid");return nil;
        }
        NSMutableDictionary *metadata=[NSMutableDictionary dictionaryWithDictionary:stored];
        [metadata setObject:NSSQLiteStoreType forKey:NSStoreTypeKey];[metadata setObject:uuid forKey:NSStoreUUIDKey];
        [stored release];
        return @{@"uuid":uuid,@"metadata":metadata,@"native":@YES,@"model":[NSNull null]};
    }
    if(![tables containsObject:@"mine_metadata"]||![tables containsObject:@"mine_objects"]||![tables containsObject:@"mine_relationships"]){
        dbError(db,error,SQLITE_SCHEMA,@"Existing database is not a recognised Core Data SQLite store");sqlite3_close(db);return nil;}
    s=statement(db,"SELECT value FROM mine_metadata WHERE key='info'",error);
    if(!s){sqlite3_close(db);return nil;}
    rc=sqlite3_step(s);id info=rc==SQLITE_ROW?unpack(s,0,error):nil;[info retain];sqlite3_finalize(s);sqlite3_close(db);
    if(rc!=SQLITE_ROW||![info isKindOfClass:NSDictionary.class]||![[info objectForKey:@"format"]isEqual:@"MineCoreDataSQLite/1"]||![[info objectForKey:@"model"]isKindOfClass:NSDictionary.class]){
        dbError(NULL,error,SQLITE_SCHEMA,@"Store metadata is missing or is not a Mine CoreData SQLite store");[info release];return nil;}
    NSDictionary *metadata=metadataFromInfo(info,error);if(!metadata){[info release];return nil;}
    NSMutableDictionary *result=[NSMutableDictionary dictionaryWithDictionary:info];[result setObject:metadata forKey:@"metadata"];[info release];return result;
}
@end
