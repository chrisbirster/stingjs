#include "quickjs.h"
#include "sting_quickjs_android.h"

// Clang resolves SDK headers before Zig sees them. Expose the macro values
// used by both native hosts as declarations that survive preprocessing.
typedef JSValueConst StingJSValueConst;
enum { STING_JS_EVAL_TYPE_GLOBAL = JS_EVAL_TYPE_GLOBAL };
