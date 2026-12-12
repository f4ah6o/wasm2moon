#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "quickjs.h"

__attribute__((import_module("env"), import_name("host_log")))
extern void host_log(const char* ptr, size_t len);

static JSRuntime *g_rt = NULL;
static JSContext *g_ctx = NULL;

static JSValue js_host_log(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    for (int i = 0; i < argc; i++) {
        size_t len = 0;
        const char *str = JS_ToCStringLen(ctx, &len, argv[i]);
        if (str) {
            host_log(str, len);
            JS_FreeCString(ctx, str);
        }
    }
    return JS_UNDEFINED;
}

__attribute__((export_name("qjs_alloc")))
void* qjs_alloc(size_t size) {
    return malloc(size);
}

__attribute__((export_name("qjs_free")))
void qjs_free(void* ptr) {
    free(ptr);
}

__attribute__((export_name("qjs_init")))
int32_t qjs_init(void) {
    if (g_ctx) return 0;
    g_rt = JS_NewRuntime();
    if (!g_rt) return -1;
    JS_SetMaxStackSize(g_rt, 0);
    g_ctx = JS_NewContext(g_rt);
    if (!g_ctx) return -2;
    JSValue global = JS_GetGlobalObject(g_ctx);
    JS_SetPropertyStr(g_ctx, global, "hostLog", JS_NewCFunction(g_ctx, js_host_log, "hostLog", 1));
    JS_FreeValue(g_ctx, global);
    return 0;
}

__attribute__((export_name("qjs_eval")))
int32_t qjs_eval(const char* code, size_t code_len, uint32_t* out_ptr, uint32_t* out_len) {
    if (!g_ctx) {
        if (qjs_init() != 0) return -1;
    }
    JSValue val = JS_Eval(g_ctx, code, code_len, "<eval>", JS_EVAL_TYPE_GLOBAL);
    int is_err = JS_IsException(val);
    JSValue target = is_err ? JS_GetException(g_ctx) : val;
    size_t len = 0;
    const char *str = JS_ToCStringLen(g_ctx, &len, target);
    if (str) {
        char *copy = (char*)malloc(len > 0 ? len : 1);
        if (copy && len > 0) memcpy(copy, str, len);
        *out_ptr = (uint32_t)(uintptr_t)copy;
        *out_len = (uint32_t)len;
        JS_FreeCString(g_ctx, str);
    } else {
        *out_ptr = 0;
        *out_len = 0;
    }
    if (is_err) JS_FreeValue(g_ctx, target);
    JS_FreeValue(g_ctx, val);
    return is_err ? 1 : 0;
}
