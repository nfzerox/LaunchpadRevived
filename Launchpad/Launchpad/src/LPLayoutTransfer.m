#import "LPLayoutTransfer.h"
#import <sqlite3.h>
#import <unistd.h>

static void fail(NSError **error, NSString *key) {
    NSString *message = [NSBundle.mainBundle localizedStringForKey:key value:nil table:@"LaunchpadRevived"];
    if (error) *error = [NSError errorWithDomain:@"LaunchpadLayout" code:1
        userInfo:@{NSLocalizedDescriptionKey:message}];
}

static BOOL openDB(NSString *path, int flags, sqlite3 **db, NSError **error) {
    if (!path.length || sqlite3_open_v2(path.fileSystemRepresentation, db, flags, NULL) != SQLITE_OK) {
        fail(error, @"layout.invalid");
        sqlite3_close(*db);
        return NO;
    }
    sqlite3_busy_timeout(*db, 2000);
    sqlite3_db_config(*db, SQLITE_DBCONFIG_TRUSTED_SCHEMA, 0, NULL);
    return YES;
}

@implementation LPLayoutTransfer
+ (NSString *)database {
    return [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)
        .firstObject stringByAppendingPathComponent:@"LaunchpadRevived/db"];
}
+ (NSString *)backup { return [[self database] stringByAppendingString:@".previous"]; }
+ (NSString *)systemDatabase {
    char dir[4096];
    size_t n = confstr(_CS_DARWIN_USER_DIR, dir, sizeof(dir));
    return n && n <= sizeof(dir) ? [[NSString stringWithUTF8String:dir] stringByAppendingPathComponent:@"com.apple.dock.launchpad/db/db"] : nil;
}

+ (BOOL)exportDatabase:(NSString *)source to:(NSString *)destination error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dest = destination.stringByStandardizingPath.stringByResolvingSymlinksInPath;
    if ([fm fileExistsAtPath:[dest stringByAppendingString:@"-wal"]] ||
        [fm fileExistsAtPath:[dest stringByAppendingString:@"-shm"]]) {
        fail(error, @"layout.saveError");
        return NO;
    }
    for (NSString *base in @[source, self.systemDatabase ?: @""]) {
        if (!base.length) continue;
        NSString *resolved = base.stringByStandardizingPath.stringByResolvingSymlinksInPath;
        if ([dest isEqual:resolved] || [dest isEqual:[resolved stringByAppendingString:@"-wal"]] ||
            [dest isEqual:[resolved stringByAppendingString:@"-shm"]]) {
            fail(error, @"layout.saveError");
            return NO;
        }
    }
    sqlite3 *src = NULL, *out = NULL;
    if (!openDB(source, SQLITE_OPEN_READONLY, &src, error)) return NO;
    NSString *tmp = [destination.stringByDeletingLastPathComponent stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    BOOL ok = openDB(tmp, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, &out, error);
    if (ok) {
        sqlite3_backup *copy = sqlite3_backup_init(out, "main", src, "main");
        int rc = copy ? sqlite3_backup_step(copy, -1) : SQLITE_ERROR;
        int finish = copy ? sqlite3_backup_finish(copy) : SQLITE_ERROR;
        ok = rc == SQLITE_DONE && finish == SQLITE_OK &&
            sqlite3_exec(out, "PRAGMA journal_mode=DELETE", NULL, NULL, NULL) == SQLITE_OK;
        if (!ok) fail(error, @"layout.saveError");
        sqlite3_close(out);
    }
    sqlite3_close(src);
    if (ok) {
        NSURL *url = [NSURL fileURLWithPath:destination];
        NSURL *file = [NSURL fileURLWithPath:tmp];
        ok = [fm fileExistsAtPath:destination] ?
            [fm replaceItemAtURL:url withItemAtURL:file backupItemName:nil options:0 resultingItemURL:NULL error:error] :
            [fm moveItemAtURL:file toURL:url error:error];
    }
    if (!ok) [fm removeItemAtPath:tmp error:nil];
    return ok;
}

// Only read visible apps. Holding pages, executable bookmarks, icons and
// database triggers always stay local. Each row describes one app's ancestry.
+ (NSArray *)readLayout:(NSString *)path error:(NSError **)error {
    sqlite3 *db = NULL;
    if (!openDB(path, SQLITE_OPEN_READONLY, &db, error)) return nil;
    const char *query =
        "SELECT a.item_id,a.bundleid,ifnull(a.title,''),p.rowid,ifnull(f.rowid,0),"
        "ifnull(g.title,''),q.rowid,ifnull(f.flags,0) FROM apps a "
        "JOIN items i ON i.rowid=a.item_id AND i.type=4 "
        "JOIN items q ON q.rowid=i.parent_id AND q.type=3 "
        "LEFT JOIN items f ON f.rowid=q.parent_id AND f.type=2 "
        "LEFT JOIN groups g ON g.item_id=f.rowid "
        "JOIN items p ON p.rowid=ifnull(f.parent_id,q.rowid) AND p.type=3 "
        "WHERE p.parent_id=1 AND p.uuid!='HOLDINGPAGE' AND a.bundleid IS NOT NULL "
        "AND EXISTS(SELECT 1 FROM items WHERE rowid=1 AND uuid='ROOTPAGE') "
        "ORDER BY p.ordering,p.rowid,ifnull(f.ordering,i.ordering),ifnull(f.rowid,i.rowid),q.ordering,i.ordering";
    sqlite3_stmt *s = NULL;
    NSMutableArray *rows = [NSMutableArray array];
    int rc = sqlite3_prepare_v2(db, query, -1, &s, NULL);
    if (rc == SQLITE_OK) {
        while ((rc = sqlite3_step(s)) == SQLITE_ROW && rows.count < 50000) {
            NSMutableArray *row = [NSMutableArray array];
            for (int j=0; j<8; j++) {
                if (j==1 || j==2 || j==5) {
                    const char *text = (const char *)sqlite3_column_text(s,j);
                    [row addObject:(text ? [NSString stringWithUTF8String:text] : nil) ?: @""];
                } else [row addObject:@(sqlite3_column_int64(s,j))];
            }
            [rows addObject:row];
        }
    }
    sqlite3_finalize(s);
    sqlite3_close(db);
    if (rc != SQLITE_DONE || !rows.count) {
        fail(error, @"layout.invalid");
        return nil;
    }
    return rows;
}

static BOOL runSQL(sqlite3 *db, const char *sql) {
    return sqlite3_exec(db,sql,NULL,NULL,NULL)==SQLITE_OK;
}
static long long makeGroup(sqlite3 *db, long long parent, NSUInteger position, NSString *title, int flags) {
    char *sql = sqlite3_mprintf("INSERT INTO items(uuid,flags,type,parent_id,ordering) VALUES(%Q,%d,%d,%lld,%lld);"
        "INSERT INTO groups(item_id,title) VALUES(last_insert_rowid(),%Q)",
        NSUUID.UUID.UUIDString.UTF8String,flags,title ? 2 : 3,parent,(long long)position,title.UTF8String);
    BOOL ok = runSQL(db,sql);
    sqlite3_free(sql);
    return ok ? sqlite3_last_insert_rowid(db) : 0;
}

+ (NSUInteger)apply:(NSArray *)rows database:(NSString *)path capacity:(NSUInteger)capacity error:(NSError **)error {
    sqlite3 *db = NULL;
    if (!capacity || !openDB(path,SQLITE_OPEN_READWRITE,&db,error)) return 0;
    NSUInteger matched = 0;
    @try {
        if (!runSQL(db,"BEGIN IMMEDIATE")) { fail(error, @"layout.saveError"); return 0; }
        NSArray *local = [self readLayout:path error:error];
        if (!local) return 0;
        // Refuse to drop pages containing unexpected item types or apps that
        // could not be read. Never leave their children without a parent.
        sqlite3_stmt *check = NULL;
        const char *countSQL =
            "WITH RECURSIVE tree(id,type) AS (SELECT rowid,type FROM items "
            "WHERE parent_id=1 AND type=3 AND uuid!='HOLDINGPAGE' UNION "
            "SELECT i.rowid,i.type FROM items i JOIN tree t ON i.parent_id=t.id) "
            "SELECT count(*) FROM tree WHERE type NOT IN (2,3)";
        BOOL complete = sqlite3_prepare_v2(db,countSQL,-1,&check,NULL)==SQLITE_OK &&
            sqlite3_step(check)==SQLITE_ROW && sqlite3_column_int64(check,0)==(long long)local.count;
        sqlite3_finalize(check);
        if (!complete) { fail(error, @"layout.invalid"); return 0; }
        NSMutableArray *remaining = local.mutableCopy;
        NSMutableArray *placements = [NSMutableArray array];
        // Reserve exact title matches first when several apps share a bundle ID.
        for (int pass=0; pass<2; pass++) {
            for (NSUInteger idx=0; idx<rows.count; idx++) {
                NSArray *row = rows[idx];
                if (!pass) [placements addObject:NSNull.null];
                if (placements[idx] != NSNull.null) continue;
                for (NSUInteger j=0; j<remaining.count; j++) {
                    NSArray *candidate = remaining[j];
                    if (![candidate[1] isEqual:row[1]] || (!pass && ![candidate[2] isEqual:row[2]])) continue;
                    placements[idx] = candidate[0];
                    [remaining removeObjectAtIndex:j];
                    matched++;
                    break;
                }
            }
        }
        if (!matched) { fail(error, @"layout.noMatch"); return 0; }
        if (![self exportDatabase:path to:[path stringByAppendingString:@".previous"] error:error]) return 0;
        BOOL ok = runSQL(db,
            "CREATE TEMP TABLE old_layout AS SELECT rowid AS id FROM items WHERE type=3 AND parent_id=1 AND uuid!='HOLDINGPAGE';"
            "INSERT INTO old_layout SELECT rowid FROM items WHERE type=2 AND parent_id IN (SELECT id FROM old_layout);"
            "INSERT INTO old_layout SELECT rowid FROM items WHERE type=3 AND parent_id IN (SELECT id FROM old_layout);"
            "DELETE FROM items WHERE rowid IN (SELECT id FROM old_layout);"
            "UPDATE dbinfo SET value=1 WHERE key='ignore_items_update_triggers'");
        long long page=0, folder=0, inner=0;
        NSUInteger pageIndex=0, slot=0, innerIndex=0, innerSlot=0;
        NSNumber *lastPage=nil, *lastFolder=nil, *lastInner=nil;
        for (NSUInteger j=0; ok && j<rows.count+remaining.count; j++) {
            NSArray *r = j<rows.count ? rows[j] : nil;
            id app = r ? placements[j] : remaining[j-rows.count][0];
            if (app==NSNull.null) continue;
            BOOL grouped = [r[4] longLongValue]!=0;
            BOOL newPage = !page || (r && ![lastPage isEqual:r[3]]);
            BOOL newFolder = grouped && (newPage || ![lastFolder isEqual:r[4]]);
            if (newPage || (slot>=capacity && (!grouped || newFolder))) {
                page=makeGroup(db,1,++pageIndex,nil,0);
                slot=0;
                if (!page) { ok=NO; break; }
            }
            if (newFolder) {
                folder=makeGroup(db,page,slot++,r[5],[r[7] intValue]&15);
                innerIndex=0;
                if (!folder) { ok=NO; break; }
            }
            if (grouped && (newFolder || ![lastInner isEqual:r[6]] || innerSlot>=capacity)) {
                inner=makeGroup(db,folder,innerIndex++,nil,0);
                innerSlot=0;
                if (!inner) { ok=NO; break; }
            }
            char *sql=sqlite3_mprintf("UPDATE items SET parent_id=%lld,ordering=%lld WHERE rowid=%lld AND type=4",
                grouped ? inner : page,(long long)(grouped ? innerSlot++ : slot++),[app longLongValue]);
            ok=runSQL(db,sql) && sqlite3_changes(db)==1;
            sqlite3_free(sql);
            lastPage=r[3]; lastFolder=r[4]; lastInner=r[6];
        }
        if (!ok || !runSQL(db,"UPDATE dbinfo SET value=0 WHERE key='ignore_items_update_triggers'; COMMIT")) {
            fail(error, @"layout.saveError");
            return 0;
        }
        return matched;
    } @finally {
        if (!sqlite3_get_autocommit(db)) runSQL(db,"ROLLBACK");
        sqlite3_close(db);
    }
}
@end
