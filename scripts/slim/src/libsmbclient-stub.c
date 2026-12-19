/* libsmbclient-stub.c - Ammonite no-op replacement for libsmbclient.so.0
 * (package libsmbclient0 -> samba-libs, libldb2).
 *
 * Exports exactly the 33 symbols imported (nm -D) by:
 *   /usr/bin/gnome-control-center (9: Printers panel SMB printer browsing)
 *   /usr/libexec/gvfsd-smb, /usr/libexec/gvfsd-smb-browse (gvfs-backends smb://)
 * with the same symbol versions (SMBCLIENT_0.1.0; ReaddirPlus2 @SMBCLIENT_0.6.0).
 *
 * smbc_new_context() returns a dummy context, smbc_init_context() always fails
 * (returns NULL), so every caller takes its "SMB unavailable" error path.
 * Every smbc_getFunction*() returns a function that fails with ENOSYS
 * (NULL for pointer results, -1 for integer results) so nothing can crash
 * even if a caller ignores the init failure.
 */
#include <errno.h>
#include <stddef.h>

#define EXPORT __attribute__((visibility("default")))

typedef struct { void *user_data; char pad[56]; } stub_ctx;
static stub_ctx the_ctx;

static void *fail_ptr(void) { errno = ENOSYS; return NULL; }
static long  fail_int(void) { errno = ENOSYS; return -1; }

typedef void *(*ptr_fn)(void);
typedef long  (*int_fn)(void);

EXPORT void *smbc_new_context(void) { the_ctx.user_data = NULL; return &the_ctx; }
EXPORT void *smbc_init_context(void *ctx) { (void)ctx; errno = ENOSYS; return NULL; }
EXPORT int   smbc_free_context(void *ctx, int shutdown_ctx) { (void)ctx; (void)shutdown_ctx; return 0; }

EXPORT void  smbc_setDebug(void *c, int d) { (void)c; (void)d; }
EXPORT void  smbc_setWorkgroup(void *c, const char *w) { (void)c; (void)w; }
EXPORT const char *smbc_getWorkgroup(void *c) { (void)c; return "WORKGROUP"; }
EXPORT void  smbc_setOptionUserData(void *c, void *u) { if (c) ((stub_ctx *)c)->user_data = u; }
EXPORT void *smbc_getOptionUserData(void *c) { return c ? ((stub_ctx *)c)->user_data : NULL; }
EXPORT void  smbc_setOptionUseKerberos(void *c, int b) { (void)c; (void)b; }
EXPORT void  smbc_setOptionFallbackAfterKerberos(void *c, int b) { (void)c; (void)b; }
EXPORT void  smbc_setOptionNoAutoAnonymousLogin(void *c, int b) { (void)c; (void)b; }
EXPORT void  smbc_setOptionUseCCache(void *c, int b) { (void)c; (void)b; }
EXPORT void  smbc_setFunctionAuthDataWithContext(void *c, void *fn) { (void)c; (void)fn; }

/* Pointer-returning operations: open, opendir, readdir, readdirplus2. */
EXPORT ptr_fn smbc_getFunctionOpen(void *c)         { (void)c; return fail_ptr; }
EXPORT ptr_fn smbc_getFunctionOpendir(void *c)      { (void)c; return fail_ptr; }
EXPORT ptr_fn smbc_getFunctionReaddir(void *c)      { (void)c; return fail_ptr; }
EXPORT ptr_fn smbc_getFunctionReaddirPlus2(void *c) { (void)c; return fail_ptr; }
/* Integer / ssize_t / off_t operations. */
EXPORT int_fn smbc_getFunctionClose(void *c)        { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionClosedir(void *c)     { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionFstat(void *c)        { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionFtruncate(void *c)    { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionGetdents(void *c)     { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionLseek(void *c)        { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionMkdir(void *c)        { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionPurgeCachedServers(void *c) { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionRead(void *c)         { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionRename(void *c)       { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionRmdir(void *c)        { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionStat(void *c)         { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionStatVFS(void *c)      { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionUnlink(void *c)       { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionUtimes(void *c)       { (void)c; return fail_int; }
EXPORT int_fn smbc_getFunctionWrite(void *c)        { (void)c; return fail_int; }
