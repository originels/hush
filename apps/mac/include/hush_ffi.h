// C interface of core/crates/hush-ffi. Every returned string is freed with hush_string_free.
#ifndef HUSH_FFI_H
#define HUSH_FFI_H

#include <stdbool.h>

typedef struct HushVault HushVault;

char *hush_version(void);
char *hush_last_error(void);
void hush_string_free(char *s);

char *hush_info(const char *path);
char *hush_update(const char *request, void (*on)(unsigned long long));
char *hush_streets(const char *request);
char *hush_map(const char *request);
char *hush_strength(const char *password);
char *hush_account(const char *request);

HushVault *hush_create(const char *path, const char *name, const char *password,
                       const char *keyfile_path, const char *author, bool paranoid, bool fast_kdf);
HushVault *hush_open(const char *path, const char *password, const char *keyfile_path, const char *author);
HushVault *hush_open_recovery(const char *path, const char *pieces_json, const char *author);
bool hush_close(HushVault *h);
char *hush_call(HushVault *h, const char *request);

#endif
