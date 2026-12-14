#include "Read.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zstd.h>
#define CHUNK (128*1024)
#define LIMIT (1024*1024)
typedef struct {
    unsigned char *line;
    size_t size;
    int skip;
    int failed;
    void *ctx;
    void (*receive)(void *, const unsigned char *, size_t);
} Filter;
static int relevant(const unsigned char *p, size_t n) {
    return memmem(p,n,"\"session_meta\"",14) || memmem(p,n,"\"turn_context\"",14) ||
           (memmem(p,n,"\"event_msg\"",11) && memmem(p,n,"\"token_count\"",13));
}
static void feed(Filter *f, const unsigned char *data, size_t n) {
    while (n) {
        const unsigned char *end=memchr(data,'\n',n);
        size_t count=end ? (size_t)(end-data) : n;
        if (!f->skip) {
            size_t take=count>LIMIT-f->size ? LIMIT-f->size:count;
            memcpy(f->line+f->size,data,take);
            f->size+=take;
            // JSON keys can appear in any order. Search the entire bounded
            // record instead of dropping counters after a long metadata prefix.
            if (take<count) {
                if (relevant(f->line,f->size)) f->failed=1;
                f->skip=1;
            }
            if (end && !f->skip && relevant(f->line,f->size))
                f->receive(f->ctx,f->line,f->size);
        }
        if(end){f->size=0;f->skip=0;count++;}
        data+=count;n-=count;
    }
}
int usage_read(const char *path, int compressed, void *ctx,
               void (*receive)(void *, const unsigned char *, size_t)) {
    int fd=open(path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    struct stat st;
    if (fd<0) return 1;
    if (fstat(fd,&st)!=0 || !S_ISREG(st.st_mode)){close(fd);return 1;}
    FILE *fp=fdopen(fd,"rb"); if (!fp){close(fd);return 1;}
    Filter f={calloc(1,LIMIT),0,0,0,ctx,receive};
    unsigned char *src=malloc(CHUNK), *out=malloc(CHUNK);
    ZSTD_DStream *stream=compressed?ZSTD_createDStream():NULL;
    size_t remaining=1;
    if (!src || !out || !f.line || (compressed && !stream)) {f.failed=1;goto done;}
    if (compressed && (ZSTD_isError(ZSTD_initDStream(stream)) ||
        ZSTD_isError(ZSTD_DCtx_setParameter(stream,ZSTD_d_windowLogMax,27)))) {f.failed=1;goto done;}
    for (;;) {
        size_t size=fread(src,1,CHUNK,fp); if(!size)break;
        if(!compressed){feed(&f,src,size);continue;}
        ZSTD_inBuffer in={src,size,0};
        while(in.pos<in.size){
            ZSTD_outBuffer dest={out,CHUNK,0};
            remaining=ZSTD_decompressStream(stream,&dest,&in);
            if(ZSTD_isError(remaining)){f.failed=1;goto done;}
            feed(&f,out,dest.pos);
        }
    }
    if(ferror(fp) || (compressed && remaining!=0))f.failed=1;
    if(compressed && f.size)feed(&f,(const unsigned char*)"\n",1);
done:
    fclose(fp);free(f.line);free(src);free(out);ZSTD_freeDStream(stream);
    return f.failed;
}
