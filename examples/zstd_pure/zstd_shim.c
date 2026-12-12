#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#define ZSTD_STATIC_LINKING_ONLY
#include "zstd.h"

__attribute__((export_name("zstd_alloc")))
void* zstd_alloc(size_t size) {
    return malloc(size);
}

__attribute__((export_name("zstd_free")))
void zstd_free(void* ptr) {
    free(ptr);
}

__attribute__((export_name("zstd_compress_bound")))
size_t zstd_compress_bound(size_t src_size) {
    return ZSTD_compressBound(src_size);
}

__attribute__((export_name("zstd_compress")))
size_t zstd_compress(void* dst, size_t dst_cap, const void* src, size_t src_size, int level) {
    return ZSTD_compress(dst, dst_cap, src, src_size, level);
}

__attribute__((export_name("zstd_decompress")))
size_t zstd_decompress(void* dst, size_t dst_cap, const void* src, size_t src_size) {
    return ZSTD_decompress(dst, dst_cap, src, src_size);
}

__attribute__((export_name("zstd_get_frame_content_size")))
int64_t zstd_get_frame_content_size(const void* src, size_t src_size) {
    unsigned long long sz = ZSTD_getFrameContentSize(src, src_size);
    if (sz == ZSTD_CONTENTSIZE_UNKNOWN) return -1;
    if (sz == ZSTD_CONTENTSIZE_ERROR) return -2;
    return (int64_t)sz;
}

__attribute__((export_name("zstd_is_error")))
uint32_t zstd_is_error(size_t code) {
    return (uint32_t)ZSTD_isError(code);
}

__attribute__((export_name("zstd_version_number")))
uint32_t zstd_version_number(void) {
    return (uint32_t)ZSTD_versionNumber();
}
