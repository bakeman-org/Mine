/* SPDX-License-Identifier: MIT */
#import "MetadataContent.h"
#import "MetadataCatalog.h"
#import <Foundation/NSComparisonPredicate.h>
#import <mine/document_text.h>
#include <mine/office_abi.h>
#include <sqlite3.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

static const NSUInteger maxDocumentBytes = 2 * 1024 * 1024;

typedef struct {
    int64_t device, inode, size, mtime, mtimeNS, ctime, ctimeNS;
} DocumentStamp;

static DocumentStamp documentStamp(const struct stat *status) {
    return (DocumentStamp){status->st_dev, status->st_ino, status->st_size,
        status->st_mtimespec.tv_sec, status->st_mtimespec.tv_nsec,
        status->st_ctimespec.tv_sec, status->st_ctimespec.tv_nsec};
}

static BOOL sameFile(const struct stat *status, const DocumentStamp *expected) {
    DocumentStamp actual = documentStamp(status);
    return S_ISREG(status->st_mode) && !memcmp(&actual,expected,sizeof(actual));
}

static int openDocument(const char *file, const DocumentStamp *stamp) {
    int fd = open(file,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    if (fd < 0) return -1;
    struct stat actual;
    if (!fstat(fd,&actual) && sameFile(&actual,stamp)) return fd;
    close(fd);
    return -1;
}

static BOOL documentUnchanged(int fd, const char *file, const DocumentStamp *stamp) {
    struct stat actual;
    return !fstat(fd,&actual) && sameFile(&actual,stamp) &&
           !lstat(file,&actual) && sameFile(&actual,stamp);
}

static NSData *readDocument(const char *file, const DocumentStamp *stamp) {
    int fd = openDocument(file,stamp);
    if (fd < 0) return nil;
    @try {
        NSMutableData *bytes = [NSMutableData dataWithLength:(NSUInteger)stamp->size];
        char *position = bytes.mutableBytes;
        size_t remaining = bytes.length;
        while (remaining) {
            ssize_t amount = read(fd,position,remaining);
            if (amount < 0 && errno == EINTR) continue;
            if (amount <= 0) return nil;
            remaining -= (size_t)amount;
            position += amount;
        }
        return documentUnchanged(fd,file,stamp) ? bytes : nil;
    } @finally { close(fd); }
}

static NSData *readOfficeDocument(const char *file, const DocumentStamp *stamp, int kind) {
    int source = openDocument(file,stamp);
    if (source < 0) return nil;
    @try {
        size_t length = 0;
        int result = mine_office_text(source,kind,maxDocumentBytes,&length);
        NSData *body = mine_read_text_descriptor(result,length);
        return body && documentUnchanged(source,file,stamp) ? body : nil;
    } @finally { close(source); }
}

static NSString *decodeDocument(NSData *bytes) {
    if (!bytes) return nil;
    if (!bytes.length) return @"";
    const unsigned char *raw = bytes.bytes;
    NSStringEncoding encoding = NSUTF8StringEncoding;
    NSUInteger bom = 0;
    if (bytes.length >= 3 && raw[0] == 0xef && raw[1] == 0xbb && raw[2] == 0xbf) bom = 3;
    if (bytes.length >= 2 && (raw[0] == 0xff && raw[1] == 0xfe)) {
        encoding = NSUTF16LittleEndianStringEncoding;
        bom = 2;
    } else if (bytes.length >= 2 && (raw[0] == 0xfe && raw[1] == 0xff)) {
        encoding = NSUTF16BigEndianStringEncoding;
        bom = 2;
    }
    return [[[NSString alloc] initWithBytes:raw + bom length:bytes.length - bom encoding:encoding] autorelease];
}

static BOOL isBlockElement(NSString *name) {
    return [@[@"address", @"article", @"aside", @"blockquote", @"br", @"dd", @"div", @"dl", @"dt", @"fieldset",
              @"figcaption", @"figure", @"footer", @"h1", @"h2", @"h3", @"h4", @"h5", @"h6", @"header", @"hr",
              @"li", @"main", @"nav", @"ol", @"p", @"pre", @"section", @"table", @"td", @"th", @"tr", @"ul"]
            containsObject:name];
}

static void appendHTMLText(NSXMLNode *node, NSMutableString *body) {
    if (node.kind == NSXMLTextKind) {
        NSString *text = node.stringValue;
        if (text) [body appendString:text];
        return;
    }
    if (node.kind != NSXMLElementKind) return;
    NSString *name = node.name;
    if ([name isEqual:@"head"] || [name isEqual:@"script"] || [name isEqual:@"style"] ||
        [name isEqual:@"template"] || [(NSXMLElement *)node attributeForName:@"hidden"]) return;
    BOOL block = isBlockElement(name);
    if (block) [body appendString:@"\n"];
    for (NSXMLNode *child in node.children) appendHTMLText(child,body);
    if (block) [body appendString:@"\n"];
}

typedef enum { PlainDocument, HTMLDocument, PDFDocumentText } DocumentKind;

static NSString *stringForBody(const void *bytes, NSUInteger length) {
    return length ? [[[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding] autorelease] : @"";
}

static NSData *indexedUTF8(NSData *body, NSString **text) {
    if (!body || (body.length && memchr(body.bytes,0,body.length))) return nil;
    *text = stringForBody(body.bytes,body.length);
    return *text ? body : nil;
}

static NSData *extractBody(NSData *bytes, DocumentKind kind, NSString **text) {
    if (kind == PDFDocumentText) {
        if (!bytes.length) return nil;
        int source = mine_pdf_source(bytes.bytes, bytes.length);
        if (source < 0) return nil;
        @try {
            return indexedUTF8(mine_pdf_read_text(source,-1,maxDocumentBytes),text);
        } @finally { mine_pdf_close(source); }
    }
    NSString *source = decodeDocument(bytes);
    if (!source) return nil;
    NSData *utf8 = [source dataUsingEncoding:NSUTF8StringEncoding];
    if (!utf8 || (utf8.length && memchr(utf8.bytes,0,utf8.length))) return nil;
    if (kind == PlainDocument || !utf8.length) {
        *text = source;
        return utf8;
    }
    NSXMLDocument *tree = [[[NSXMLDocument alloc] initWithXMLString:source
        options:NSXMLDocumentTidyHTML|NSXMLNodeLoadExternalEntitiesNever error:NULL] autorelease];
    if (!tree.rootElement) return nil;
    NSMutableString *body = [NSMutableString string];
    appendHTMLText(tree.rootElement,body);
    *text = body;
    return [body dataUsingEncoding:NSUTF8StringEncoding];
}

static BOOL textKey(NSExpression *expression) {
    return expression.expressionType == NSKeyPathExpressionType &&
           [expression.keyPath isEqual:(NSString *)kMDItemTextContent];
}

static BOOL expressionUsesText(NSExpression *expression) {
    if (textKey(expression)) return YES;
    if (expression.expressionType == NSAggregateExpressionType)
        for (NSExpression *member in expression.collection)
            if (expressionUsesText(member)) return YES;
    return NO;
}

BOOL mine_metadata_predicate_uses_text(NSPredicate *predicate) {
    if ([predicate isKindOfClass:NSCompoundPredicate.class]) {
        for (NSPredicate *part in ((NSCompoundPredicate *)predicate).subpredicates)
            if (mine_metadata_predicate_uses_text(part)) return YES;
        return NO;
    }
    if ([predicate isKindOfClass:NSComparisonPredicate.class]) {
        NSComparisonPredicate *comparison = (NSComparisonPredicate *)predicate;
        return expressionUsesText(comparison.leftExpression) || expressionUsesText(comparison.rightExpression);
    }
    NSString *format = predicate.predicateFormat;
    return format && [format rangeOfString:(NSString *)kMDItemTextContent].location != NSNotFound;
}

NSString *mine_metadata_trigram_phrase(NSPredicate *predicate) {
    if (![predicate isKindOfClass:NSComparisonPredicate.class]) return nil;
    NSComparisonPredicate *comparison = (NSComparisonPredicate *)predicate;
    if (comparison.comparisonPredicateModifier != NSDirectPredicateModifier || comparison.options ||
        comparison.predicateOperatorType != NSLikePredicateOperatorType || !textKey(comparison.leftExpression) ||
        comparison.rightExpression.expressionType != NSConstantValueExpressionType) return nil;
    NSString *pattern = comparison.rightExpression.constantValue;
    if (![pattern isKindOfClass:NSString.class] || pattern.length < 5 ||
        ![pattern hasPrefix:@"*"] || ![pattern hasSuffix:@"*"]) return nil;
    NSString *literal = [pattern substringWithRange:NSMakeRange(1,pattern.length - 2)];
    for (NSUInteger i = 0; i < literal.length; ++i) {
        unichar c = [literal characterAtIndex:i];
        if (!(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'z') && !(c >= 'A' && c <= 'Z') && c != '_')
            return nil;
    }
    return [NSString stringWithFormat:@"\"%@\"",literal];
}

@interface MineMetadataTextView : NSObject {
  @public
    id item;
    NSString *body;
}
@end
@implementation MineMetadataTextView
- (id)valueForKey:(NSString *)key {
    return [key isEqual:(NSString *)kMDItemTextContent] ? body : [item valueForKey:key];
}
@end

static int execute(sqlite3 *db, const char *sql) { return sqlite3_exec(db,sql,NULL,NULL,NULL); }

@implementation MineMetadataContent {
    sqlite3 *_db;
    sqlite3_stmt *_lookup, *_save;
    NSString *_phrase;
    NSMutableArray *_pending;
    NSUInteger _pendingBytes;
}
- (instancetype)initWithTrigramPhrase:(NSString *)phrase {
    if (!(self = [super init])) return nil;
    NSString *directory = mine_metadata_writable_catalog_directory();
    if (!directory) return self;
    NSString *path = [directory stringByAppendingPathComponent:@"content-v1.sqlite3"];
    if (sqlite3_open_v2(path.fileSystemRepresentation,&_db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|SQLITE_OPEN_NOFOLLOW,NULL)
        != SQLITE_OK) return self;
    sqlite3_busy_timeout(_db,80);
    if (execute(_db,"PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA max_page_count=16384;"
        "CREATE TABLE IF NOT EXISTS documents (id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, "
        "stamp BLOB NOT NULL, body TEXT NOT NULL, ascii INTEGER NOT NULL);"
        "CREATE VIRTUAL TABLE IF NOT EXISTS postings USING fts5(body, content='documents', content_rowid='id', "
        "tokenize='trigram case_sensitive 1');"
        "CREATE TRIGGER IF NOT EXISTS documents_insert AFTER INSERT ON documents BEGIN "
        "INSERT INTO postings(rowid,body) VALUES(new.id,new.body); END;"
        "CREATE TRIGGER IF NOT EXISTS documents_update AFTER UPDATE ON documents BEGIN "
        "INSERT INTO postings(postings,rowid,body) VALUES('delete',old.id,old.body); "
        "INSERT INTO postings(rowid,body) VALUES(new.id,new.body); END;"
        "CREATE TRIGGER IF NOT EXISTS documents_delete AFTER DELETE ON documents BEGIN "
        "INSERT INTO postings(postings,rowid,body) VALUES('delete',old.id,old.body); END;") != SQLITE_OK) return self;
    // Evaluate the posting and its file stamp in the same SQLite snapshot.
    // Non-ASCII bodies still use Foundation's Unicode comparison.
    const char *lookup = phrase
        ? "SELECT CASE WHEN ascii=0 OR EXISTS (SELECT 1 FROM postings WHERE postings MATCH ?3 AND rowid=documents.id) "
          "THEN body END FROM documents WHERE path=?1 AND stamp=?2"
        : "SELECT body FROM documents WHERE path=?1 AND stamp=?2";
    if (sqlite3_prepare_v2(_db,lookup,-1,&_lookup,NULL) != SQLITE_OK ||
        sqlite3_prepare_v2(_db,"INSERT INTO documents(path,stamp,body,ascii) VALUES(?1,?2,?3,?4) "
            "ON CONFLICT(path) DO UPDATE SET stamp=excluded.stamp, body=excluded.body, ascii=excluded.ascii "
            "WHERE documents.stamp<>excluded.stamp",-1,&_save,NULL) != SQLITE_OK) {
        sqlite3_finalize(_lookup);
        _lookup = NULL;
        return self;
    }
    _phrase = [phrase copy];
    _pending = [NSMutableArray new];
    return self;
}
- (NSString *)bodyAtPath:(NSString *)path item:(MDItemRef)item rejected:(BOOL *)rejected {
    struct stat status;
    mine_mditem_copy_file_status(item,&status);
    if (!S_ISREG(status.st_mode) || status.st_size < 0) return nil;
    NSString *ext = path.pathExtension.lowercaseString;
    int office = 0;
    DocumentKind kind = PlainDocument;
    if ([ext isEqual:@"docx"]) office = MINE_OFFICE_WORD;
    else if ([ext isEqual:@"xlsx"]) office = MINE_OFFICE_SHEET;
    else if ([ext isEqual:@"pptx"]) office = MINE_OFFICE_SLIDES;
    else if ([ext isEqual:@"pdf"]) kind = PDFDocumentText;
    else if ([ext isEqual:@"html"] || [ext isEqual:@"htm"]) kind = HTMLDocument;
    else if (![@[@"txt", @"text", @"md", @"markdown", @"csv", @"tsv", @"log", @"json", @"xml"] containsObject:ext])
        return nil;
    if ((uint64_t)status.st_size > (office ? MINE_OFFICE_MAX_BYTES : maxDocumentBytes)) return nil;
    DocumentStamp stamp = documentStamp(&status);
    const char *file = path.fileSystemRepresentation;
    if (!file || access(file,R_OK)) return nil;
    if (_lookup) {
        sqlite3_bind_text(_lookup,1,file,-1,SQLITE_TRANSIENT);
        sqlite3_bind_blob(_lookup,2,&stamp,sizeof(stamp),SQLITE_TRANSIENT);
        if (_phrase) sqlite3_bind_text(_lookup,3,_phrase.UTF8String,-1,SQLITE_TRANSIENT);
        NSString *cached = nil;
        if (sqlite3_step(_lookup) == SQLITE_ROW) {
            *rejected = sqlite3_column_type(_lookup,0) == SQLITE_NULL;
            if (!*rejected) {
                const unsigned char *text = sqlite3_column_text(_lookup,0);
                if (text) cached = stringForBody(text,(NSUInteger)sqlite3_column_bytes(_lookup,0));
            }
        }
        sqlite3_reset(_lookup);
        sqlite3_clear_bindings(_lookup);
        if (*rejected || cached) return cached;
    }
    NSString *text = nil;
    NSData *body = office ? indexedUTF8(readOfficeDocument(file,&stamp,office),&text)
                          : extractBody(readDocument(file,&stamp),kind,&text);
    if (!body) return nil;
    if (_pending && body.length <= maxDocumentBytes) {
        if (_pendingBytes + body.length > 4 * 1024 * 1024) [self flush];
        [_pending addObject:@[path,[NSData dataWithBytes:&stamp length:sizeof(stamp)],body,@(body.length == text.length)]];
        _pendingBytes += body.length;
        if (_pending.count >= 32) [self flush];
    }
    return text;
}
- (BOOL)evaluate:(NSPredicate *)predicate item:(MDItemRef)item path:(NSString *)path {
    BOOL rejected = NO;
    NSString *text = [self bodyAtPath:path item:item rejected:&rejected];
    if (rejected) return NO;
    if (!text) return [predicate evaluateWithObject:(id)item];
    MineMetadataTextView *view = [[[MineMetadataTextView alloc] init] autorelease];
    view->item = (id)item;
    view->body = text;
    return [predicate evaluateWithObject:view];
}
- (void)flush {
    if (!_pending.count) return;
    if (execute(_db,"BEGIN IMMEDIATE") == SQLITE_OK) {
        int status = SQLITE_DONE;
        for (NSArray *record in _pending) {
            NSString *path = record[0];
            NSData *stamp = record[1], *body = record[2];
            sqlite3_bind_text(_save,1,path.fileSystemRepresentation,-1,SQLITE_TRANSIENT);
            sqlite3_bind_blob(_save,2,stamp.bytes,(int)stamp.length,SQLITE_TRANSIENT);
            sqlite3_bind_text(_save,3,body.length ? body.bytes : "",(int)body.length,SQLITE_TRANSIENT);
            sqlite3_bind_int(_save,4,[record[3] boolValue]);
            status = sqlite3_step(_save);
            sqlite3_reset(_save);
            sqlite3_clear_bindings(_save);
            if (status != SQLITE_DONE) break;
        }
        if (status != SQLITE_DONE || execute(_db,"COMMIT") != SQLITE_OK) execute(_db,"ROLLBACK");
    }
    [_pending removeAllObjects];
    _pendingBytes = 0;
}
- (void)dealloc {
    [_phrase release];
    [_pending release];
    sqlite3_finalize(_lookup);
    sqlite3_finalize(_save);
    sqlite3_close(_db);
    [super dealloc];
}
@end
