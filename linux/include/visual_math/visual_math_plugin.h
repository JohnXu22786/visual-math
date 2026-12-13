#pragma once

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS
G_MODULE_EXPORT void visual_math_plugin_register_with_registrar(
    FlPluginRegistrar* registrar);
G_MODULE_EXPORT bool visual_math_webkit_available();
G_MODULE_EXPORT int visual_math_webkit_status();
G_MODULE_EXPORT int visual_math_webkit_refresh();
G_END_DECLS
