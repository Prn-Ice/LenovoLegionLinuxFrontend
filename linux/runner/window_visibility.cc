#include "window_visibility.h"

namespace {

struct WindowVisibility {
  GtkWidget *window;
  FlEventChannel *channel;
  bool listening = false;
  bool obscured = false;
};

void SendVisibility(WindowVisibility *watch) {
  if (!watch->listening)
    return;
  GdkWindow *surface = gtk_widget_get_window(watch->window);
  bool visible =
      gtk_widget_get_mapped(watch->window) && surface &&
      !(gdk_window_get_state(surface) & GDK_WINDOW_STATE_ICONIFIED) &&
      !watch->obscured;
  g_autoptr(FlValue) event = fl_value_new_bool(visible);
  fl_event_channel_send(watch->channel, event, nullptr, nullptr);
}

FlMethodErrorResponse *Listen(FlEventChannel *, FlValue *, gpointer data) {
  auto *watch = static_cast<WindowVisibility *>(data);
  watch->listening = true;
  SendVisibility(watch);
  return nullptr;
}

FlMethodErrorResponse *Cancel(FlEventChannel *, FlValue *, gpointer data) {
  static_cast<WindowVisibility *>(data)->listening = false;
  return nullptr;
}

void OnMapChanged(GtkWidget *window, WindowVisibility *watch) {
  if (!gtk_widget_get_mapped(window))
    watch->obscured = false;
  SendVisibility(watch);
}

gboolean OnWindowState(GtkWidget *, GdkEventWindowState *event,
                       WindowVisibility *watch) {
  if (event->changed_mask & GDK_WINDOW_STATE_ICONIFIED)
    SendVisibility(watch);
  return FALSE;
}

gboolean OnVisibility(GtkWidget *window, GdkEventVisibility *event,
                      WindowVisibility *watch) {
  if (event->window == gtk_widget_get_window(window)) {
    // On Plasma Wayland, GTK reports a minimized window as fully obscured.
    watch->obscured = event->state == GDK_VISIBILITY_FULLY_OBSCURED;
    SendVisibility(watch);
  }
  return FALSE;
}

void Destroy(gpointer data) {
  auto *watch = static_cast<WindowVisibility *>(data);
  fl_event_channel_set_stream_handlers(watch->channel, nullptr, nullptr,
                                       nullptr, nullptr);
  g_object_unref(watch->channel);
  delete watch;
}

}  // namespace

void RegisterWindowVisibility(GtkWindow *window, FlView *view) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto *channel = fl_event_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "io.github.prnice.legion/window_visibility", FL_METHOD_CODEC(codec));
  auto *watch = new WindowVisibility{GTK_WIDGET(window), channel};
  fl_event_channel_set_stream_handlers(channel, Listen, Cancel, watch, nullptr);
  gtk_widget_add_events(watch->window, GDK_VISIBILITY_NOTIFY_MASK);
  g_signal_connect_after(window, "map", G_CALLBACK(OnMapChanged), watch);
  g_signal_connect_after(window, "unmap", G_CALLBACK(OnMapChanged), watch);
  g_signal_connect(window, "window-state-event", G_CALLBACK(OnWindowState),
                   watch);
  g_signal_connect(window, "visibility-notify-event", G_CALLBACK(OnVisibility),
                   watch);
  g_object_set_data_full(G_OBJECT(window), "window-visibility", watch, Destroy);
}
