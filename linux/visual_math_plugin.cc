#include "include/visual_math/visual_math_plugin.h"

#include <dlfcn.h>
#include <elf.h>

#include <atomic>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {
std::atomic<bool> registered{false};
std::mutex probe_mutex;
int cached_status = -1;
// Resolve the GTK 3 ABI at runtime. Neither headers nor a linker dependency
// on WebKitGTK are needed by consumers that only use Flutter rendering.
void* library = nullptr;
template <typename T>
bool bind_symbol(void* handle, T& function, const char* name) {
  function = reinterpret_cast<T>(dlsym(handle, name));
  return function != nullptr;
}

GtkWidget* (*new_view)();
void (*load_html)(GtkWidget*, const char*, const char*);
void (*load_uri)(GtkWidget*, const char*);
void (*set_background)(GtkWidget*, const GdkRGBA*);
void (*ignore_decision)(void*);
void* (*get_manager)(GtkWidget*);
gboolean (*register_handler)(void*, const char*);
void* (*get_value)(void*);
char* (*to_string)(void*);
void (*evaluate)(GtkWidget*, const char*, gssize, const char*, const char*,
                 GCancellable*, GAsyncReadyCallback, gpointer);
GObject* (*finish)(GtkWidget*, GAsyncResult*, GError**);

struct WebKitFunctions {
  GtkWidget* (*new_view)();
  void (*load_html)(GtkWidget*, const char*, const char*);
  void (*load_uri)(GtkWidget*, const char*);
  void (*set_background)(GtkWidget*, const GdkRGBA*);
  void (*ignore_decision)(void*);
  void* (*get_manager)(GtkWidget*);
  gboolean (*register_handler)(void*, const char*);
  void* (*get_value)(void*);
  char* (*to_string)(void*);
  void (*evaluate)(GtkWidget*, const char*, gssize, const char*, const char*,
                   GCancellable*, GAsyncReadyCallback, gpointer);
  GObject* (*finish)(GtkWidget*, GAsyncResult*, GError**);
};

bool resolve_functions(void* handle, WebKitFunctions& functions) {
  return bind_symbol(handle, functions.new_view, "webkit_web_view_new") &&
         bind_symbol(handle, functions.load_html, "webkit_web_view_load_html") &&
         bind_symbol(handle, functions.load_uri, "webkit_web_view_load_uri") &&
         bind_symbol(handle, functions.set_background,
                     "webkit_web_view_set_background_color") &&
         bind_symbol(handle, functions.ignore_decision,
                     "webkit_policy_decision_ignore") &&
         bind_symbol(handle, functions.get_manager,
                     "webkit_web_view_get_user_content_manager") &&
         bind_symbol(handle, functions.register_handler,
                     "webkit_user_content_manager_register_script_message_handler") &&
         bind_symbol(handle, functions.get_value,
                     "webkit_javascript_result_get_js_value") &&
         bind_symbol(handle, functions.to_string, "jsc_value_to_string") &&
         bind_symbol(handle, functions.evaluate,
                     "webkit_web_view_evaluate_javascript") &&
         bind_symbol(handle, functions.finish,
                     "webkit_web_view_evaluate_javascript_finish");
}

enum WebKitStatus {
  kWebKitReady = 0,
  kWebKitHostUnavailable = 1,
  kWebKitMissing = 2,
  kWebKitIncompatibleAbi = 3,
  kWebKitSoupConflict = 4,
  kWebKitDependencyFailure = 5,
};
std::string find_webkit_library() {
  std::vector<std::string> directories;
  if (const char* search_path = std::getenv("LD_LIBRARY_PATH")) {
    std::string paths(search_path);
    size_t start = 0;
    while (start <= paths.size()) {
      const size_t end = paths.find(':', start);
      const std::string directory = paths.substr(start, end - start);
      directories.push_back(directory.empty() ? "." : directory);
      if (end == std::string::npos) break;
      start = end + 1;
    }
  }
  directories.insert(directories.end(), {"/lib", "/usr/lib", "/lib64",
                                          "/usr/lib64", "/usr/local/lib"});
#if defined(__x86_64__)
  constexpr const char* multiarch = "x86_64-linux-gnu";
#elif defined(__aarch64__)
  constexpr const char* multiarch = "aarch64-linux-gnu";
#elif defined(__i386__)
  constexpr const char* multiarch = "i386-linux-gnu";
#else
  constexpr const char* multiarch = nullptr;
#endif
  if (multiarch) {
    directories.push_back(std::string("/lib/") + multiarch);
    directories.push_back(std::string("/usr/lib/") + multiarch);
    directories.push_back(std::string("/usr/local/lib/") + multiarch);
  }
  constexpr const char* soname = "libwebkit2gtk-4.1.so.0";
  for (const auto& directory : directories) {
    const std::string path = directory + "/" + soname;
    if (std::FILE* file = std::fopen(path.c_str(), "rb")) {
      std::fclose(file);
      return path;
    }
  }
  return {};
}

bool compatible_elf(const std::string& path) {
  std::FILE* file = std::fopen(path.c_str(), "rb");
  if (!file) return true;
  unsigned char identification[EI_NIDENT];
  const bool read = std::fread(identification, 1, sizeof(identification), file) ==
                    sizeof(identification);
  std::fclose(file);
  if (!read || std::memcmp(identification, ELFMAG, SELFMAG) != 0) return false;
  if (identification[EI_CLASS] != (sizeof(void*) == 8 ? ELFCLASS64 : ELFCLASS32))
    return false;
#if defined(__x86_64__)
  constexpr uint16_t machine = EM_X86_64;
#elif defined(__aarch64__)
  constexpr uint16_t machine = EM_AARCH64;
#elif defined(__i386__)
  constexpr uint16_t machine = EM_386;
#else
  constexpr uint16_t machine = EM_NONE;
#endif
  if (machine == EM_NONE) return true;
  file = std::fopen(path.c_str(), "rb");
  if (!file) return true;
  uint16_t actual_machine = EM_NONE;
  if (identification[EI_CLASS] == ELFCLASS64) {
    Elf64_Ehdr header;
    const bool ok = std::fread(&header, 1, sizeof(header), file) == sizeof(header);
    if (ok) actual_machine = header.e_machine;
  } else {
    Elf32_Ehdr header;
    const bool ok = std::fread(&header, 1, sizeof(header), file) == sizeof(header);
    if (ok) actual_machine = header.e_machine;
  }
  std::fclose(file);
  return actual_machine == machine;
}

int probe_webkit() {
  if (!registered) return kWebKitHostUnavailable;
  // WebKitGTK 4.1 pulls in libsoup 3, which aborts during dlopen if the
  // application already linked libsoup 2 (for example via WebKitGTK 4.0).
  if (dlsym(RTLD_DEFAULT, "soup_uri_new")) return kWebKitSoupConflict;
  if (library) {
    WebKitFunctions verification{};
    return resolve_functions(library, verification) ? kWebKitReady
                                                    : kWebKitIncompatibleAbi;
  }
  dlerror();
  library = dlopen("libwebkit2gtk-4.1.so.0", RTLD_NOW | RTLD_LOCAL);
  if (!library) {
    const char* error = dlerror();
    constexpr const char* main_soname = "libwebkit2gtk-4.1.so.0";
    if (error) {
      const std::string loader_error(error);
      const auto separator = loader_error.find(':');
      if (separator != std::string::npos) {
        const auto object = loader_error.substr(0, separator);
        const auto slash = object.find_last_of('/');
        const auto basename = slash == std::string::npos
                                  ? object
                                  : object.substr(slash + 1);
        if (basename != main_soname) return kWebKitDependencyFailure;
      }
    }
    // Inspect the main soname independently of dlerror wording and locale.
    // A present library with an incompatible ELF header is different from a
    // missing soname; remaining loader failures indicate a dependency issue.
    const auto path = find_webkit_library();
    if (path.empty()) return kWebKitMissing;
    if (!compatible_elf(path)) return kWebKitIncompatibleAbi;
    return kWebKitDependencyFailure;
  }
  WebKitFunctions functions{};
  const bool complete = resolve_functions(library, functions);
  if (!complete) {
    dlclose(library);
    library = nullptr;
    return kWebKitIncompatibleAbi;
  }
  new_view = functions.new_view;
  load_html = functions.load_html;
  load_uri = functions.load_uri;
  set_background = functions.set_background;
  ignore_decision = functions.ignore_decision;
  get_manager = functions.get_manager;
  register_handler = functions.register_handler;
  get_value = functions.get_value;
  to_string = functions.to_string;
  evaluate = functions.evaluate;
  finish = functions.finish;
  return kWebKitReady;
}

struct Page {
  int64_t id;
  FlMethodChannel* channel;
  GtkWidget* view;
  GtkWidget* container;
  GObject* manager;
  bool loaded = false;
  bool focus_on_show = false;
  GdkRectangle bounds{0, 0, 1, 1};

  ~Page() {
    g_signal_handlers_disconnect_by_data(manager, this);
    g_object_unref(manager);
    g_signal_handlers_disconnect_by_data(view, this);
    gtk_widget_destroy(container);
    g_object_unref(container);
    g_object_unref(view);
  }

  void send(const char* event, const char* payload = nullptr) {
    g_autoptr(FlValue) args = fl_value_new_list();
    fl_value_append_take(args, fl_value_new_int(id));
    if (payload) fl_value_append_take(args, fl_value_new_string(payload));
    fl_method_channel_invoke_method(channel, event, args, nullptr, nullptr,
                                    nullptr);
  }
};

struct Host {
  GtkWidget* flutter;
  GtkWidget* renderer;
  GtkWidget* overlay = nullptr;
  std::map<int64_t, std::unique_ptr<Page>> pages;
};

gboolean position(GtkOverlay*, GtkWidget* child, GdkRectangle* allocation,
                  gpointer) {
  auto* page =
      static_cast<Page*>(g_object_get_data(G_OBJECT(child), "visual-math"));
  if (!page) return FALSE;
  *allocation = page->bounds;
  return TRUE;
}

void message(gpointer, gpointer result, Page* page) {
  g_autofree char* payload = to_string(get_value(result));
  if (payload) page->send("message", payload);
}

void loaded(GtkWidget*, int event, Page* page) {
  if (event == 3 && !page->loaded) {  // WEBKIT_LOAD_FINISHED
    page->loaded = true;
    page->send("loaded");
  }
}

// Each controller owns exactly one bundled document. A browser reload
// would reset its state without resetting Dart's revision or command queue.
gboolean decide_policy(GtkWidget*, gpointer decision, int type, Page* page) {
  // NAVIGATION_ACTION after the initial load, or NEW_WINDOW_ACTION.
  if ((type == 0 && page->loaded) || type == 1) {
    ignore_decision(decision);
    return TRUE;
  }
  return FALSE;
}

void terminated(GtkWidget*, int, Page* page) { page->send("failed"); }

void evaluated(GObject* view, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GObject) value = finish(GTK_WIDGET(view), result, &error);
  if (!value) {
    fl_method_call_respond_error(call, "javascript", error->message, nullptr,
                                 nullptr);
    return;
  }
  g_autofree char* json = to_string(value);
  g_autoptr(FlValue) reply = fl_value_new_string(json);
  fl_method_call_respond_success(call, reply, nullptr);
}

// The editor and Flutter event box are siblings. Route vertical wheel
// and touchpad gestures to the surrounding Flutter scrollable. Leave
// horizontal formula scrolling and the standalone plot's zoom in WebKit.
gboolean editor_scroll(GtkWidget* view, GdkEventScroll* event,
                       GtkWidget* renderer) {
  if (event->direction == GDK_SCROLL_LEFT ||
      event->direction == GDK_SCROLL_RIGHT ||
      (event->direction == GDK_SCROLL_SMOOTH && event->delta_y == 0 &&
       !event->is_stop))
    return FALSE;
  int x, y;
  if (!gtk_widget_translate_coordinates(view, renderer, 0, 0, &x, &y))
    return FALSE;
  GdkEvent* copy = gdk_event_copy(reinterpret_cast<GdkEvent*>(event));
  copy->scroll.x += x;
  copy->scroll.y += y;
  gboolean handled = FALSE;
  g_signal_emit_by_name(renderer, "scroll-event", copy, &handled);
  gdk_event_free(copy);
  return handled;
}

gboolean flutter_event(GtkWidget*, GdkEvent* event, GtkWidget* flutter) {
  if (event->type == GDK_BUTTON_PRESS || event->type == GDK_TOUCH_BEGIN)
    gtk_widget_grab_focus(flutter);
  return FALSE;
}

void handle(FlMethodChannel* channel, FlMethodCall* call, gpointer data) {
  auto* host = static_cast<Host*>(data);
  const char* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  auto arg = [args](int i) { return fl_value_get_list_value(args, i); };
  int64_t id = fl_value_get_int(arg(0));
  if (strcmp(method, "create") == 0) {
    if (!new_view) {
      fl_method_call_respond_error(call, "unavailable", "WebKitGTK unavailable",
                                   nullptr, nullptr);
      return;
    }
    if (!host->overlay) {
      host->overlay = gtk_overlay_new();
      g_signal_connect(host->overlay, "get-child-position",
                       G_CALLBACK(position), nullptr);
      gtk_box_pack_start(GTK_BOX(host->flutter), host->overlay, TRUE, TRUE, 0);
      gtk_widget_show(host->overlay);
      gtk_widget_realize(host->overlay);
      G_GNUC_BEGIN_IGNORE_DEPRECATIONS
      gtk_widget_reparent(host->renderer, host->overlay);
      G_GNUC_END_IGNORE_DEPRECATIONS

      g_signal_connect_object(host->renderer, "event",
                              G_CALLBACK(flutter_event), host->flutter,
                              G_CONNECT_DEFAULT);
    }
    auto page = std::make_unique<Page>();
    page->id = id;
    page->channel = channel;
    page->view = GTK_WIDGET(g_object_ref_sink(new_view()));
    GdkRGBA transparent{0, 0, 0, 0};
    set_background(page->view, &transparent);
    auto* manager = get_manager(page->view);
    page->manager = G_OBJECT(g_object_ref(manager));
    g_signal_connect(manager, "script-message-received::visualMath",
                     G_CALLBACK(message), page.get());
    register_handler(manager, "visualMath");
    g_signal_connect(page->view, "load-changed", G_CALLBACK(loaded),
                     page.get());
    g_signal_connect(page->view, "decide-policy", G_CALLBACK(decide_policy),
                     page.get());
    g_signal_connect(page->view, "web-process-terminated",
                     G_CALLBACK(terminated), page.get());
    // The event box provides a clipping window for partially scrolled rows.
    page->container = GTK_WIDGET(g_object_ref_sink(gtk_event_box_new()));
    gtk_widget_set_no_show_all(page->container, TRUE);
    g_object_set_data(G_OBJECT(page->container), "visual-math", page.get());
    GtkWidget* fixed = gtk_fixed_new();
    gtk_container_add(GTK_CONTAINER(page->container), fixed);
    gtk_fixed_put(GTK_FIXED(fixed), page->view, 0, 0);
    gtk_widget_show_all(fixed);
    gtk_overlay_add_overlay(GTK_OVERLAY(host->overlay), page->container);
    host->pages[id] = std::move(page);
  } else if (strcmp(method, "dispose") == 0) {
    host->pages.erase(id);
  } else if (!host->pages.count(id)) {
    fl_method_call_respond_error(call, "disposed", "View unavailable", nullptr,
                                 nullptr);
    return;
  } else {
    Page& page = *host->pages[id];
    if (strcmp(method, "bounds") == 0) {
      auto number = [arg](int i) {
        return static_cast<int>(fl_value_get_int(arg(i)));
      };
      page.bounds = {number(1), number(2), number(3), number(4)};
      gtk_widget_set_size_request(page.view, number(7), number(8));
      gtk_fixed_move(GTK_FIXED(gtk_bin_get_child(GTK_BIN(page.container))),
                     page.view, number(5), number(6));
      gtk_widget_show(page.container);
      gtk_widget_queue_resize(host->overlay);
      if (page.focus_on_show) {
        gtk_widget_grab_focus(page.view);
        page.focus_on_show = false;
      }
    } else if (strcmp(method, "focus") == 0) {
      const bool focus = fl_value_get_bool(arg(1));
      page.focus_on_show = focus && !gtk_widget_get_visible(page.container);
      if (focus && !page.focus_on_show) gtk_widget_grab_focus(page.view);
      if (!focus && gtk_widget_has_focus(page.view))
        gtk_widget_grab_focus(host->flutter);
    } else if (strcmp(method, "hide") == 0) {
      if (gtk_widget_has_focus(page.view)) gtk_widget_grab_focus(host->flutter);
      gtk_widget_hide(page.container);
    } else if (strcmp(method, "editor") == 0) {
      g_signal_connect_object(page.view, "scroll-event",
                              G_CALLBACK(editor_scroll), host->renderer,
                              G_CONNECT_DEFAULT);
      load_uri(page.view, fl_value_get_string(arg(1)));
    } else if (strcmp(method, "canvas") == 0) {
      load_html(page.view, fl_value_get_string(arg(1)), nullptr);
    } else if (strcmp(method, "evaluate") == 0) {
      evaluate(page.view, fl_value_get_string(arg(1)), -1, nullptr, nullptr,
               nullptr, evaluated, g_object_ref(call));
      return;
    } else {
      fl_method_call_respond_not_implemented(call, nullptr);
      return;
    }
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

void on_restart(FlEngine*, FlMethodChannel* channel) {
  // A new isolate starts with an empty page registry. The old isolate
  // never calls dispose, so retire its widgets before any IDs are reused.
  auto* host = static_cast<Host*>(g_object_get_data(G_OBJECT(channel), "host"));
  host->pages.clear();
}
}  // namespace

extern "C" G_MODULE_EXPORT bool visual_math_webkit_available() {
  return visual_math_webkit_status() == kWebKitReady;
}

extern "C" G_MODULE_EXPORT int visual_math_webkit_status() {
  std::lock_guard<std::mutex> lock(probe_mutex);
  if (cached_status < 0) cached_status = probe_webkit();
  return cached_status;
}

extern "C" G_MODULE_EXPORT int visual_math_webkit_refresh() {
  std::lock_guard<std::mutex> lock(probe_mutex);
  cached_status = probe_webkit();
  return cached_status;
}

void visual_math_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  GtkWidget* view = GTK_WIDGET(fl_plugin_registrar_get_view(registrar));
  if (!view || !GTK_IS_WINDOW(gtk_widget_get_parent(view))) return;
  // Only wrap the standard FlView hierarchy. Reparent the renderer event
  // box into a realized sibling on first use to preserve its GL context.
  g_autoptr(GList) children = gtk_container_get_children(GTK_CONTAINER(view));
  if (!children || children->next || !GTK_IS_EVENT_BOX(children->data)) return;
  auto* host = new Host();
  host->flutter = view;
  host->renderer = GTK_WIDGET(children->data);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel =
      fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
                            "visual_math/webkit", FL_METHOD_CODEC(codec));
  g_object_set_data_full(G_OBJECT(channel), "host", host, [](gpointer data) {
    delete static_cast<Host*>(data);
  });
  g_signal_connect_object(fl_view_get_engine(FL_VIEW(view)),
                          "on-pre-engine-restart", G_CALLBACK(on_restart),
                          channel, G_CONNECT_DEFAULT);
  fl_method_channel_set_method_call_handler(channel, handle, host, nullptr);
  registered = true;
}
