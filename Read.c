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
#define IMAGE_LIMIT (8*LIMIT)
typedef struct {
    unsigned char *line;
    size_t size;
    size_t limit;
    int skip;
    int failed;
    void *ctx;
    void (*receive)(void *, const unsigned char *, size_t);
} Filter;
#define HAS(p,n,s) memmem((p),(n),(s),sizeof(s)-1)
static int image_call(const unsigned char *p, size_t n) {
    return HAS(p,n,"\"image_generation_call\"") && HAS(p,n,"\"response_item\"");
}
static int relevant(const unsigned char *p, size_t n, int include_messages) {
    if (HAS(p,n,"\"event_msg\"")) {
        if (HAS(p,n,"\"token_count\"")) return 1;
        if (include_messages && (HAS(p,n,"\"user_message\"") || HAS(p,n,"\"agent_message\""))) return 1;
        if (include_messages && HAS(p,n,"\"item_completed\"") &&
            (HAS(p,n,"\"UserMessage\"") || HAS(p,n,"\"AgentMessage\""))) return 1;
    }
    return HAS(p,n,"\"session_meta\"") || HAS(p,n,"\"turn_context\"") ||
           (HAS(p,n,"\"web_search_call\"") && HAS(p,n,"\"response_item\"")) ||
           image_call(p,n);
}
static void feed(Filter *f, const unsigned char *data, size_t n) {
    while (n) {
        const unsigned char *end=memchr(data,'\n',n);
        size_t count=end ? (size_t)(end-data) : n;
        if (!f->skip) {
            size_t take=count>f->limit-f->size ? f->limit-f->size:count;
            memcpy(f->line+f->size,data,take);
            f->size+=take;
            // Inline generation results can exceed the ordinary metadata cap.
            // Grow only for a recognized image record and still bound its size.
            if (take<count && f->limit==LIMIT && image_call(f->line,f->size)) {
                unsigned char *larger=realloc(f->line,IMAGE_LIMIT);
                if(larger) {
                    f->line=larger; f->limit=IMAGE_LIMIT;
                    memcpy(f->line+f->size,data+take,count-take);
                    f->size+=count-take; take=count;
                }
            }
            // JSON keys can appear in any order. Search the entire bounded
            // record instead of dropping counters after a long metadata prefix.
            if (take<count) {
                // A large message attachment alone does not invalidate prices.
                if (relevant(f->line,f->size,0)) f->failed=1;
                f->skip=1;
            }
            if (end && !f->skip && relevant(f->line,f->size,1))
                f->receive(f->ctx,f->line,f->size);
        }
        if(end){f->size=0;f->limit=LIMIT;f->skip=0;count++;}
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
    Filter f={calloc(1,LIMIT),0,LIMIT,0,0,ctx,receive};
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
