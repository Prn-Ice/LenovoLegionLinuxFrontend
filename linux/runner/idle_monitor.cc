#include "idle_monitor.h"

#include <gdk/gdkwayland.h>
#include <wayland-client.h>

#include "idle-protocol.h"

namespace {
struct Monitor {
  GdkDisplay *display;
  FlMethodChannel *channel;
  ext_idle_notifier_v1 *notifier = nullptr;
  ext_idle_notification_v1 *watch = nullptr;
  int64_t generation = 0;
};

void BindNotifier(void *data, wl_registry *registry, uint32_t name,
                  const char *interface, uint32_t version) {
  auto *monitor = static_cast<Monitor *>(data);
  if (g_str_equal(interface, ext_idle_notifier_v1_interface.name)) {
    monitor->notifier = static_cast<ext_idle_notifier_v1 *>(wl_registry_bind(
        registry, name, &ext_idle_notifier_v1_interface,
        MIN(version,
            static_cast<uint32_t>(ext_idle_notifier_v1_interface.version))));
  }
}

void GlobalRemoved(void *, wl_registry *, uint32_t) {}

const wl_registry_listener registry_listener = {BindNotifier, GlobalRemoved};

void Notify(void *data, const char *method) {
  auto *monitor = static_cast<Monitor *>(data);
  g_autoptr(FlValue) generation = fl_value_new_int(monitor->generation);
  fl_method_channel_invoke_method(monitor->channel, method, generation, nullptr,
                                  nullptr, nullptr);
}

void Idled(void *data, ext_idle_notification_v1 *) {
  Notify(data, "idled");
}

void Resumed(void *data, ext_idle_notification_v1 *) {
  Notify(data, "resumed");
}

const ext_idle_notification_v1_listener listener = {Idled, Resumed};

void Cancel(Monitor *monitor) {
  if (monitor->watch)
    ext_idle_notification_v1_destroy(monitor->watch);
  monitor->watch = nullptr;
}

void Handle(FlMethodChannel *, FlMethodCall *call, gpointer data) {
  auto *monitor = static_cast<Monitor *>(data);
  GdkSeat *seat = gdk_display_get_default_seat(monitor->display);
  const bool available = monitor->notifier && seat;
  const char *method = fl_method_call_get_name(call);
  if (g_str_equal(method, "watch")) {
    FlValue *args = fl_method_call_get_args(call);
    FlValue *timeout = fl_value_lookup_string(args, "milliseconds");
    FlValue *generation = fl_value_lookup_string(args, "generation");
    if (!timeout || fl_value_get_type(timeout) != FL_VALUE_TYPE_INT ||
        fl_value_get_int(timeout) < 0 ||
        fl_value_get_int(timeout) > G_MAXUINT32 || !generation ||
        fl_value_get_type(generation) != FL_VALUE_TYPE_INT) {
      fl_method_call_respond_error(call, "arguments", "Invalid idle timeout.",
                                   nullptr, nullptr);
      return;
    }
    Cancel(monitor);
    monitor->generation = fl_value_get_int(generation);
    if (available && fl_value_get_int(timeout) > 0) {
      auto *wl_seat = gdk_wayland_seat_get_wl_seat(seat);
      const auto milliseconds =
          static_cast<uint32_t>(fl_value_get_int(timeout));
#ifdef EXT_IDLE_NOTIFIER_V1_GET_INPUT_IDLE_NOTIFICATION_SINCE_VERSION
      if (ext_idle_notifier_v1_get_version(monitor->notifier) >=
          EXT_IDLE_NOTIFIER_V1_GET_INPUT_IDLE_NOTIFICATION_SINCE_VERSION) {
        monitor->watch = ext_idle_notifier_v1_get_input_idle_notification(
            monitor->notifier, milliseconds, wl_seat);
      } else
#endif
      {
        monitor->watch = ext_idle_notifier_v1_get_idle_notification(
            monitor->notifier, milliseconds, wl_seat);
      }
      ext_idle_notification_v1_add_listener(monitor->watch, &listener, monitor);
    }
  } else if (!g_str_equal(method, "available")) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  g_autoptr(FlValue) result = fl_value_new_bool(available);
  fl_method_call_respond_success(call, result, nullptr);
}

void Destroy(gpointer data) {
  auto *monitor = static_cast<Monitor *>(data);
  fl_method_channel_set_method_call_handler(monitor->channel, nullptr, nullptr,
                                            nullptr);
  Cancel(monitor);
  if (monitor->notifier)
    ext_idle_notifier_v1_destroy(monitor->notifier);
  g_object_unref(monitor->channel);
  delete monitor;
}
}  // namespace

void RegisterIdleMonitor(FlView *view) {
  auto *monitor = new Monitor();
  monitor->display = gtk_widget_get_display(GTK_WIDGET(view));
  if (GDK_IS_WAYLAND_DISPLAY(monitor->display)) {
    auto *display = gdk_wayland_display_get_wl_display(monitor->display);
    auto *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, monitor);
    wl_display_roundtrip(display);
    wl_registry_destroy(registry);
  }
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  monitor->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "io.github.prnice.legion/desktop_idle", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(monitor->channel, Handle, monitor,
                                            nullptr);
  g_object_set_data_full(G_OBJECT(view), "desktop-idle", monitor, Destroy);
}
