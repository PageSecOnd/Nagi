#include "NagiAria.h"
#include <sqlite3.h>
#include <arpa/inet.h>
#include <zlib.h>
#include <cstring>
#include <string>

static int key(const char *s, unsigned char *buf) {
    if (inet_pton(AF_INET,s,buf)==1) return 4;
    if (inet_pton(AF_INET6,s,buf)!=1) return 0;
    if (IN6_IS_ADDR_V4MAPPED((const struct in6_addr*)buf)) {
        memmove(buf,buf+12,4);
        return 4;
    }
    return 16;
}
int nagi_geo_build(const char *csv, const char *path) {
    sqlite3 *db=nullptr;
    sqlite3_stmt *stmt=nullptr;
    gzFile f=gzopen(csv,"rb");
    if (!f) return 0;
    int rows=0;
    bool ok=sqlite3_open(path,&db)==SQLITE_OK &&
        sqlite3_exec(db,"CREATE TABLE ranges(n INTEGER,a BLOB,b BLOB,v TEXT,PRIMARY KEY(n,a)) WITHOUT ROWID; BEGIN;",nullptr,nullptr,nullptr)==SQLITE_OK &&
        sqlite3_prepare_v2(db,"INSERT INTO ranges VALUES(?,?,?,?)",-1,&stmt,nullptr)==SQLITE_OK;
    char line[8192];
    while (ok && gzgets(f,line,sizeof line)) {
        char *p=strchr(line,','), *q=p?strchr(p+1,','):nullptr;
        if (!q || ++rows>12000000) { ok=false; break; }
        *p++=0; *q++=0; q[strcspn(q,"\r\n")]=0;
        unsigned char a[16],b[16];
        int n=key(line,a);
        if (!n || key(p,b)!=n || memcmp(a,b,n)>0 || !*q) { ok=false; break; }
        sqlite3_bind_int(stmt,1,n);
        sqlite3_bind_blob(stmt,2,a,n,SQLITE_TRANSIENT);
        sqlite3_bind_blob(stmt,3,b,n,SQLITE_TRANSIENT);
        sqlite3_bind_text(stmt,4,q,-1,SQLITE_TRANSIENT);
        ok=sqlite3_step(stmt)==SQLITE_DONE;
        sqlite3_reset(stmt);
    }
    ok=ok && gzeof(f) && rows>0;
    if (gzclose(f)!=Z_OK) ok=false;
    sqlite3_finalize(stmt);
    if (ok) ok=sqlite3_exec(db,"COMMIT",nullptr,nullptr,nullptr)==SQLITE_OK;
    sqlite3_close(db);
    return ok ? rows : 0;
}
char *nagi_geo_lookup(const char *path,const char *ip) {
    unsigned char a[16];
    int n=key(ip,a);
    if (!n) return nullptr;
    if (n==4 && (!a[0] || a[0]==10 || a[0]==127 || a[0]>=224 ||
        (a[0]==169 && a[1]==254) || (a[0]==172 && (a[1]>>4)==1) ||
        (a[0]==192 && a[1]==168) || (a[0]==100 && (a[1]>>6)==1))) return nullptr;
    if (n==16 && ((a[0]>>5)!=1 || (a[0]==32 && a[1]==1 && a[2]==13 && a[3]==184))) return nullptr;
    sqlite3 *db=nullptr;
    sqlite3_stmt *stmt=nullptr;
    char *result=nullptr;
    if (sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY,nullptr)==SQLITE_OK &&
        sqlite3_prepare_v2(db,"SELECT b,v FROM ranges WHERE n=? AND a<=? ORDER BY a DESC LIMIT 1",-1,&stmt,nullptr)==SQLITE_OK) {
        sqlite3_bind_int(stmt,1,n);
        sqlite3_bind_blob(stmt,2,a,n,SQLITE_TRANSIENT);
        if (sqlite3_step(stmt)==SQLITE_ROW && sqlite3_column_bytes(stmt,0)==n && memcmp(sqlite3_column_blob(stmt,0),a,n)>=0)
            result=strdup((const char*)sqlite3_column_text(stmt,1));
    }
    sqlite3_finalize(stmt);
    sqlite3_close(db);
    return result;
}
