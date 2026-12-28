#ifndef LEGION_CONTROL_GRAPHICS_MODE_H_
#define LEGION_CONTROL_GRAPHICS_MODE_H_

#include <atomic>
#include <functional>
#include <string>
#include <vector>

namespace legion_control {

enum class GraphicsBootAction { kEnable, kDisable, kCleanup };

struct GraphicsResult {
  // 0 = success, 1 = error, 2 = live switch blocked (desktop restored),
  // 3 = live switch incomplete (firmware changed or rollback failed).
  int exit_code = 0;
  std::string message;
};

// Filesystem roots, timings, and external callbacks used by graphics-mode
// operations. Tests override these fields to run without root or hardware.
struct GraphicsPaths {
  std::vector<std::string> legion_roots = {
      "/sys/module/legion_laptop/drivers/platform:legion/legion",
      "/sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00"};
  std::string sys_root = "/sys";
  std::string dev_root = "/dev";
  std::string state_dir = "/var/lib/legion-graphics";
  std::string mounts_path = "/proc/self/mounts";
  std::string boot_id_path = "/proc/sys/kernel/random/boot_id";
  std::string local_units_dir = "/etc/systemd/system.attached";
  std::vector<std::string> system_units_dirs = {
      "/etc/systemd/system", "/usr/local/lib/systemd/system",
      "/usr/lib/systemd/system", "/lib/systemd/system"};
  std::string nixos_marker_path = "/etc/NIXOS";
  std::string standard_sleep_hooks_dir = "/usr/lib/systemd/system-sleep";
  std::string nixos_sleep_hooks_dir = "/etc/systemd/system-sleep";
  std::string systemd_runtime_dir = "/run/systemd/system";
  std::string self_exe_path = "/proc/self/exe";
  std::string boot_path = "/run/current-system/sw/bin:/usr/local/bin:/usr/bin:/bin";

  bool require_root = true;
  bool check_root_ownership = true;
  int idle_wait_attempts = 30;
  int idle_wait_ms = 1000;
  int detach_attempts = 5;
  int detach_wait_ms = 5000;
  int live_release_wait_ms = 1000;
  int resync_wait_attempts = 5;
  int resync_wait_ms = 1000;

  std::function<int(const std::vector<std::string> &argv, std::string *out,
                    std::string *err)>
      run_lsof;
  std::function<bool(std::string *error)> reload_systemd;
  std::function<void(const std::string &attr, int value)> on_attr_write;
  std::string apply_trigger_override;
  const std::atomic<bool> *cancel_flag = nullptr;
};

GraphicsResult SetGraphicsMode(const std::string &mode,
                               const GraphicsPaths &paths = {});
GraphicsResult SwitchIntegratedLive(const GraphicsPaths &paths = {});
GraphicsResult ApplyGraphicsMode(const GraphicsPaths &paths = {});
GraphicsResult ConfigureGraphicsBootSupport(GraphicsBootAction action,
                                            const GraphicsPaths &paths = {});
GraphicsResult SetGraphicsBootDefault(bool always_igpu_only,
                                      const GraphicsPaths &paths = {});

}  // namespace legion_control

#endif  // LEGION_CONTROL_GRAPHICS_MODE_H_
