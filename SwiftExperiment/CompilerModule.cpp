// Native Swift frontend adapter for the unified ipmlxd application.
// The compiler is linked into a separate Mach-O framework, not a separate app.
#include "swift/Basic/InitializeSwiftModules.h"
#include "swift/FrontendTool/FrontendTool.h"
#include "llvm/ADT/ArrayRef.h"
#include "llvm/Support/raw_ostream.h"
#include <cstdio>
#include <fcntl.h>
#include <mutex>
#include <pthread.h>
#include <unistd.h>
#include <dlfcn.h>

namespace {
struct Request {
    int count;
    const char *const *args;
    int status;
};
void *compile(void *opaque) {
    Request &r=*static_cast<Request *>(opaque);
    static std::once_flag init;
    std::call_once(init, []{ initializeSwiftModules(); });
    Dl_info image={};
    const char *name="swift-frontend";
    if (dladdr(reinterpret_cast<void *>(&compile), &image) && image.dli_fname) name=image.dli_fname;
    r.status=swift::performFrontend(llvm::ArrayRef<const char *>(r.args,r.count),name,reinterpret_cast<void *>(&compile));
    return nullptr;
}
}
extern "C" __attribute__((visibility("default")))
int ipmlxd_swift_frontend(int argc,const char *const *argv,const char *log) {
    static std::mutex mutex;
    std::lock_guard<std::mutex> lock(mutex);
    int fd=open(log,O_WRONLY|O_CREAT|O_TRUNC,0600);
    if (fd<0) return 127;
    fflush(stdout); fflush(stderr);
    int out=dup(STDOUT_FILENO), err=dup(STDERR_FILENO);
    if (out<0 || err<0 || dup2(fd,STDOUT_FILENO)<0 || dup2(fd,STDERR_FILENO)<0) {
        if (out>=0) { dup2(out,STDOUT_FILENO); close(out); }
        if (err>=0) { dup2(err,STDERR_FILENO); close(err); }
        close(fd); return 127;
    }
    Request request={argc,argv,127};
    pthread_attr_t attr;
    if (pthread_attr_init(&attr)==0) {
        if (pthread_attr_setstacksize(&attr,32u*1024*1024)==0) {
            pthread_t thread;
            if (pthread_create(&thread,&attr,compile,&request)==0) pthread_join(thread,nullptr);
        }
        pthread_attr_destroy(&attr);
    }
    llvm::outs().flush(); llvm::errs().flush(); fflush(stdout); fflush(stderr);
    fsync(fd);
    dup2(out,STDOUT_FILENO); dup2(err,STDERR_FILENO);
    close(out); close(err); close(fd);
    return request.status;
}
