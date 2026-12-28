// Hardware-free tests for graphics_mode orchestration, live 82Y4 switch/rollback,
// hibernate PG00 power resync, and AppImage boot-support path handling.
#include "graphics_mode.h"

#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <fstream>
#include <glib.h>
#include <sstream>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

using namespace legion_control;

namespace {

void EnsureDir(const std::string &path) {
  g_assert_cmpint(g_mkdir_with_parents(path.c_str(), 0755), ==, 0);
}

void WriteFile(const std::string &path, const std::string &content,
               mode_t mode = 0644) {
  const auto slash = path.find_last_of('/');
  if (slash != std::string::npos)
    EnsureDir(path.substr(0, slash));
  const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, mode);
  g_assert_cmpint(fd, >=, 0);
  const ssize_t n = write(fd, content.data(), content.size());
  g_assert_cmpint(n, ==, static_cast<ssize_t>(content.size()));
  close(fd);
}

std::string ReadFile(const std::string &path) {
  std::ifstream in(path, std::ios::in | std::ios::binary);
  g_assert_true(in.is_open());
  std::ostringstream ss;
  ss << in.rdbuf();
  return ss.str();
}

bool Exists(const std::string &path) {
  struct stat st{};
  return lstat(path.c_str(), &st) == 0;
}

void AssertFileEquals(const std::string &path, const char *expected) {
  const std::string actual = ReadFile(path);
  g_assert_cmpstr(actual.c_str(), ==, expected);
}

void AssertOk(const GraphicsResult &r) {
  if (r.exit_code != 0)
    g_test_message("Unexpected exit %d: %s", r.exit_code, r.message.c_str());
  g_assert_cmpint(r.exit_code, ==, 0);
}

void MakeSymlink(const std::string &target, const std::string &link_path) {
  const auto slash = link_path.find_last_of('/');
  if (slash != std::string::npos)
    EnsureDir(link_path.substr(0, slash));
  unlink(link_path.c_str());
  g_assert_cmpint(symlink(target.c_str(), link_path.c_str()), ==, 0);
}

void RemoveTree(const std::string &path) {
  gchar *quoted = g_shell_quote(path.c_str());
  const std::string cmd = std::string("rm -rf ") + quoted;
  g_free(quoted);
  const int rc = system(cmd.c_str());
  g_assert_cmpint(rc, ==, 0);
}

struct Fixture {
  std::string root;
  GraphicsPaths paths;
  std::string legion;
  std::string gpu_dir;
  std::string audio_dir;
  std::string igpu_dir;
  std::string bin_dir;
  int reload_calls = 0;

  Fixture() {
    char tmpl[] = "/tmp/legion-gfx-test-XXXXXX";
    g_assert_nonnull(mkdtemp(tmpl));
    root = tmpl;

    legion = root + "/sys/module/legion_laptop/drivers/platform:legion/legion";
    paths.legion_roots = {
        legion,
        root + "/sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00"};
    paths.sys_root = root + "/sys";
    paths.dev_root = root + "/dev";
    paths.state_dir = root + "/var/lib/legion-graphics";
    paths.mounts_path = root + "/proc/self/mounts";
    paths.boot_id_path = root + "/proc/sys/kernel/random/boot_id";
    paths.local_units_dir = root + "/etc/systemd/system.attached";
    paths.system_units_dirs = {root + "/etc/systemd/system",
                               root + "/usr/lib/systemd/system"};
    paths.nixos_marker_path = root + "/etc/NIXOS";
    paths.standard_sleep_hooks_dir = root + "/usr/lib/systemd/system-sleep";
    paths.nixos_sleep_hooks_dir = root + "/etc/systemd/system-sleep";
    paths.systemd_runtime_dir = root + "/run/systemd/system";
    paths.self_exe_path = root + "/fake-helper";
    bin_dir = root + "/bin";
    paths.boot_path = bin_dir;
    paths.require_root = false;
    paths.check_root_ownership = false;
    paths.idle_wait_attempts = 2;
    paths.idle_wait_ms = 0;
    paths.detach_attempts = 2;
    paths.detach_wait_ms = 0;
    paths.live_release_wait_ms = 0;
    paths.resync_wait_attempts = 2;
    paths.resync_wait_ms = 0;
    paths.reload_systemd = [this](std::string *) {
      ++reload_calls;
      return true;
    };

    EnsureDir(paths.state_dir);
    EnsureDir(paths.systemd_runtime_dir);
    EnsureDir(bin_dir);
    WriteFile(paths.self_exe_path, "#!/bin/sh\nexit 0\n", 0755);
    WriteFile(paths.boot_id_path, "boot-1111\n");
    WriteFile(paths.mounts_path,
              "portal /run/user/1000/doc fuse.portal rw 0 0\n"
              "sshfs /mnt/my\\040share fuse.sshfs rw 0 0\n"
              "devfuse /dev/ignore fuse rw 0 0\n"
              "ext4 / ext4 rw 0 0\n");

    // 82Y4 M1CN48WW with full MUX + iGPU policy support.
    WriteFile(paths.sys_root + "/class/dmi/id/product_name", "82Y4\n");
    WriteFile(paths.sys_root + "/class/dmi/id/bios_version", "M1CN48WW\n");
    WriteFile(legion + "/issupportgsync", "1\n");
    WriteFile(legion + "/gsync", "1\n");
    WriteFile(legion + "/issupportigpumode", "1\n");
    WriteFile(legion + "/igpumode", "0\n");
    WriteFile(legion + "/notify_dgpu", "0\n");

    SetupPciAndDevices();
  }

  ~Fixture() { RemoveTree(root); }

  void SetupPciAndDevices() {
    gpu_dir = root + "/sys/devices/pci0000:00/0000:01:00.0";
    audio_dir = root + "/sys/devices/pci0000:00/0000:01:00.1";
    igpu_dir = root + "/sys/devices/pci0000:00/0000:05:00.0";

    WriteFile(gpu_dir + "/vendor", "0x10de\n");
    WriteFile(gpu_dir + "/class", "0x030000\n");
    WriteFile(gpu_dir + "/power_state", "D3cold\n");
    WriteFile(gpu_dir + "/power/runtime_status", "suspended\n");
    WriteFile(gpu_dir + "/power/runtime_usage", "0\n");
    WriteFile(gpu_dir + "/power/control", "auto\n");
    MakeSymlink(root + "/fake-driver-nv", gpu_dir + "/driver");

    struct stat null_st{};
    g_assert_cmpint(stat("/dev/null", &null_st), ==, 0);
    const std::string null_dev = std::to_string(major(null_st.st_rdev)) + ":" +
                                 std::to_string(minor(null_st.st_rdev)) + "\n";

    WriteFile(gpu_dir + "/drm/card1/dev", null_dev);
    WriteFile(gpu_dir + "/drm/card1/uevent", "");
    WriteFile(gpu_dir + "/drm/renderD128/dev", null_dev);
    WriteFile(gpu_dir + "/drm/renderD128/uevent", "");

    WriteFile(audio_dir + "/vendor", "0x10de\n");
    WriteFile(audio_dir + "/class", "0x040300\n");
    WriteFile(audio_dir + "/sound/card1/uevent", "");
    WriteFile(audio_dir + "/sound/card1/controlC1/dev", null_dev);
    MakeSymlink(root + "/fake-driver-hda", audio_dir + "/driver");
    MakeSymlink(audio_dir + "/sound/card1/controlC1",
                paths.sys_root + "/class/sound/controlC1");

    WriteFile(igpu_dir + "/vendor", "0x1002\n");
    WriteFile(igpu_dir + "/class", "0x030000\n");

    MakeSymlink(gpu_dir, paths.sys_root + "/bus/pci/devices/0000:01:00.0");
    MakeSymlink(audio_dir, paths.sys_root + "/bus/pci/devices/0000:01:00.1");
    MakeSymlink(igpu_dir, paths.sys_root + "/bus/pci/devices/0000:05:00.0");

    // Non-NVIDIA display enabled; NVIDIA display disabled.
    MakeSymlink(igpu_dir, paths.sys_root + "/class/drm/card0/device");
    WriteFile(paths.sys_root + "/class/drm/card0-eDP-1/enabled", "enabled\n");
    MakeSymlink(gpu_dir, paths.sys_root + "/class/drm/card1/device");
    WriteFile(paths.sys_root + "/class/drm/card1-HDMI-A-1/enabled",
              "disabled\n");

    // Symlink /dev/null as char devices for hardware-free testing.
    MakeSymlink("/dev/null", paths.dev_root + "/dri/card1");
    MakeSymlink("/dev/null", paths.dev_root + "/dri/renderD128");
    MakeSymlink("/dev/null", paths.dev_root + "/snd/controlC1");
    MakeSymlink("/dev/null", paths.dev_root + "/nvidia0");
    MakeSymlink("/dev/null", paths.dev_root + "/nvidiactl");
  }

  void DetachNvidia() {
    unlink((paths.sys_root + "/bus/pci/devices/0000:01:00.0").c_str());
    unlink((paths.sys_root + "/bus/pci/devices/0000:01:00.1").c_str());
  }

  void EnableFakeLsofBinary() { WriteFile(bin_dir + "/lsof", "#!/bin/sh\n", 0755); }
};

void test_set_modes_and_scheduling() {
  Fixture f;
  // Schedule hybrid-igpu-only for next boot.
  auto r = SetGraphicsMode("hybrid-igpu-only", f.paths);
  AssertOk(r);
  AssertFileEquals(f.paths.state_dir + "/igpu-only-request", "boot-1111\n");

  // Reject hybrid-auto.
  r = SetGraphicsMode("hybrid-auto", f.paths);
  g_assert_cmpint(r.exit_code, ==, 1);

  // Cancel pending request by selecting hybrid.
  r = SetGraphicsMode("hybrid", f.paths);
  AssertOk(r);
  g_assert_false(Exists(f.paths.state_dir + "/igpu-only-request"));

  // Switch to discrete writes gsync=0 without requiring immediate readback change.
  r = SetGraphicsMode("discrete", f.paths);
  AssertOk(r);
  AssertFileEquals(f.legion + "/gsync", "0\n");

  // Reject unsupported model for iGPU-only.
  WriteFile(f.legion + "/gsync", "1\n");
  WriteFile(f.paths.sys_root + "/class/dmi/id/product_name", "82XX\n");
  r = SetGraphicsMode("hybrid-igpu-only", f.paths);
  g_assert_cmpint(r.exit_code, ==, 1);
}

void test_boot_default() {
  Fixture f;
  auto r = SetGraphicsBootDefault(true, f.paths);
  AssertOk(r);
  AssertFileEquals(f.paths.state_dir + "/boot-default", "hybrid-igpu-only\n");

  r = SetGraphicsBootDefault(false, f.paths);
  AssertOk(r);
  g_assert_false(Exists(f.paths.state_dir + "/boot-default"));

  WriteFile(f.paths.sys_root + "/class/dmi/id/bios_version", "OTHER\n");
  r = SetGraphicsBootDefault(true, f.paths);
  g_assert_cmpint(r.exit_code, ==, 1);
}

void test_apply_same_boot_next_boot_and_boot_default() {
  Fixture f;
  f.paths.run_lsof = [](const std::vector<std::string> &, std::string *,
                        std::string *) { return 1; };

  // Same boot skips disconnection.
  WriteFile(f.paths.state_dir + "/igpu-only-request", "boot-1111\n");
  auto r = ApplyGraphicsMode(f.paths);
  AssertOk(r);
  g_assert_true(Exists(f.paths.state_dir + "/igpu-only-request"));

  // Next boot detaches NVIDIA and removes pending request.
  WriteFile(f.paths.boot_id_path, "boot-2222\n");
  f.paths.on_attr_write = [&f](const std::string &attr, int value) {
    if (attr == "igpumode" && value == 1)
      f.DetachNvidia();
  };
  r = ApplyGraphicsMode(f.paths);
  AssertOk(r);
  g_assert_false(Exists(f.paths.state_dir + "/igpu-only-request"));

  // boot-default applies on boot trigger only, not resume.
  f.SetupPciAndDevices();
  WriteFile(f.legion + "/igpumode", "0\n");
  WriteFile(f.paths.state_dir + "/boot-default", "hybrid-igpu-only\n");
  f.paths.apply_trigger_override = "resume";
  f.paths.on_attr_write = nullptr;
  f.paths.run_lsof = [](const std::vector<std::string> &, std::string *,
                        std::string *) {
    g_assert_not_reached();
    return 0;
  };
  r = ApplyGraphicsMode(f.paths);
  AssertOk(r);
  AssertFileEquals(f.legion + "/igpumode", "0\n");

  f.paths.apply_trigger_override = "boot";
  f.paths.run_lsof = [](const std::vector<std::string> &, std::string *,
                        std::string *) { return 1; };
  f.paths.on_attr_write = [&f](const std::string &attr, int value) {
    if (attr == "igpumode" && value == 1)
      f.DetachNvidia();
  };
  r = ApplyGraphicsMode(f.paths);
  AssertOk(r);
}

void test_apply_post_hibernate_power_resync() {
  Fixture f;
  WriteFile(f.legion + "/igpumode", "1\n");
  int notify_calls = 0;
  f.paths.run_lsof = [](const std::vector<std::string> &, std::string *,
                        std::string *) { return 1; };
  f.paths.on_attr_write = [&f, &notify_calls](const std::string &attr, int) {
    if (attr == "notify_dgpu") {
      ++notify_calls;
      // First attempt leaves NVIDIA present so power resync runs.
      if (notify_calls == 2)
        f.DetachNvidia();
    }
  };
  auto r = ApplyGraphicsMode(f.paths);
  AssertOk(r);
  g_assert_cmpint(notify_calls, ==, 2);
  AssertFileEquals(f.gpu_dir + "/power/control", "auto\n");
}

void test_live_switch_happy_path_and_lsof_args() {
  Fixture f;
  bool checked_lsof = false;
  f.paths.run_lsof = [&f, &checked_lsof](const std::vector<std::string> &argv,
                                         std::string *, std::string *) {
    checked_lsof = true;
    auto has = [&argv](const std::string &needle) {
      return std::find(argv.begin(), argv.end(), needle) != argv.end();
    };
    g_assert_true(has("-e"));
    g_assert_true(has("/run/user/1000/doc"));
    g_assert_true(has("/mnt/my share"));
    g_assert_false(has("/dev/ignore"));
    g_assert_true(has(f.paths.dev_root + "/nvidia0"));
    g_assert_false(has(f.paths.dev_root + "/nvidiactl"));
    g_assert_true(has(f.paths.dev_root + "/dri/card1"));
    g_assert_true(has(f.paths.dev_root + "/snd/controlC1"));

    // Verify the live switch emitted remove uevents before checking clients.
    AssertFileEquals(f.gpu_dir + "/drm/card1/uevent", "remove\n");
    AssertFileEquals(f.gpu_dir + "/drm/renderD128/uevent", "remove\n");
    AssertFileEquals(f.audio_dir + "/sound/card1/uevent", "remove\n");
    return 1;
  };
  f.paths.on_attr_write = [&f](const std::string &attr, int value) {
    if (attr == "igpumode" && value == 1)
      f.DetachNvidia();
  };
  auto r = SwitchIntegratedLive(f.paths);
  AssertOk(r);
  g_assert_true(checked_lsof);
  g_assert_false(Exists(f.paths.state_dir + "/igpu-only-request"));
}

void test_live_switch_blocked_rollback_and_fallback() {
  Fixture f;
  f.EnableFakeLsofBinary();
  AssertOk(
      ConfigureGraphicsBootSupport(GraphicsBootAction::kEnable, f.paths));
  f.paths.run_lsof = [](const std::vector<std::string> &, std::string *out,
                        std::string *) {
    *out = "COMMAND PID USER\ncompositor 100 user /dev/dri/renderD128\n";
    return 0;
  };
  auto r = SwitchIntegratedLive(f.paths);
  g_assert_cmpint(r.exit_code, ==, 2);
  g_assert_nonnull(strstr(r.message.c_str(), "scheduled for restart"));
  g_assert_true(Exists(f.paths.state_dir + "/igpu-only-request"));
  // Verify reverse restore uevents.
  AssertFileEquals(f.gpu_dir + "/drm/card1/uevent", "add\n");
  AssertFileEquals(f.gpu_dir + "/drm/renderD128/uevent", "add\n");
  AssertFileEquals(f.audio_dir + "/sound/card1/uevent", "change\n");
}

void test_live_switch_rejects_nvidia_display_and_missing_other_display() {
  Fixture f;
  f.paths.run_lsof = [](const std::vector<std::string> &, std::string *,
                        std::string *) { return 1; };

  WriteFile(f.paths.sys_root + "/class/drm/card1-HDMI-A-1/enabled",
            "enabled\n");
  auto r = SwitchIntegratedLive(f.paths);
  g_assert_cmpint(r.exit_code, ==, 2);
  g_assert_nonnull(strstr(r.message.c_str(), "Disconnect displays"));

  WriteFile(f.paths.sys_root + "/class/drm/card1-HDMI-A-1/enabled",
            "disabled\n");
  WriteFile(f.paths.sys_root + "/class/drm/card0-eDP-1/enabled", "disabled\n");
  r = SwitchIntegratedLive(f.paths);
  g_assert_cmpint(r.exit_code, ==, 2);
  g_assert_nonnull(strstr(r.message.c_str(), "another GPU"));
}

void test_live_switch_incomplete_when_firmware_changed() {
  Fixture f;
  f.paths.run_lsof = [&f](const std::vector<std::string> &, std::string *out,
                          std::string *) {
    WriteFile(f.legion + "/igpumode", "1\n");
    *out = "busy";
    return 0;
  };
  auto r = SwitchIntegratedLive(f.paths);
  g_assert_cmpint(r.exit_code, ==, 3);
}

void test_live_switch_rejects_changed_device_node() {
  Fixture f;
  f.paths.run_lsof = [](const std::vector<std::string> &, std::string *,
                        std::string *) { return 1; };
  // Point /dev/dri/card1 at /dev/zero so its major:minor mismatches sysfs.
  struct stat null_st{};
  g_assert_cmpint(stat("/dev/null", &null_st), ==, 0);
  MakeSymlink("/dev/zero", f.paths.dev_root + "/dri/card1");
  auto r = SwitchIntegratedLive(f.paths);
  g_assert_cmpint(r.exit_code, ==, 2);
}

void test_boot_support_non_nixos_and_legacy_cleanup() {
  Fixture f;
  f.EnableFakeLsofBinary();
  const std::string helper_log = f.root + "/helper-invoked.log";
  WriteFile(f.paths.self_exe_path,
            "#!/bin/sh\nprintf '%s|%s\\n' \"$LEGION_GRAPHICS_APPLY_TRIGGER\" \"$*\" > " +
                helper_log + "\n",
            0755);
  const std::string legacy_hook =
      f.paths.nixos_sleep_hooks_dir + "/legion-graphics";
  WriteFile(legacy_hook,
            "#!/bin/sh\n# Managed by legion_cli graphics-mode boot-support.\n",
            0755);

  auto r = ConfigureGraphicsBootSupport(GraphicsBootAction::kEnable, f.paths);
  g_assert_cmpint(r.exit_code, ==, 0);
  g_assert_cmpint(f.reload_calls, ==, 1);

  const std::string unit =
      f.paths.local_units_dir + "/legion-graphics.service";
  const std::string hook =
      f.paths.standard_sleep_hooks_dir + "/legion-graphics";
  const std::string helper = f.paths.state_dir + "/legion-control-helper";
  g_assert_true(Exists(unit));
  g_assert_true(Exists(hook));
  g_assert_true(Exists(helper));
  g_assert_false(Exists(legacy_hook));

  const std::string unit_text = ReadFile(unit);
  g_assert_nonnull(strstr(unit_text.c_str(), "--graphics-apply"));
  g_assert_nonnull(strstr(unit_text.c_str(), "PNP0C09:00/igpumode"));
  g_assert_null(strstr(unit_text.c_str(), "legion_cli"));

  // Check generated sleep hook syntax and confirm it invokes the installed helper.
  gchar *quoted_hook = g_shell_quote(hook.c_str());
  const std::string syntax_cmd = std::string("sh -n ") + quoted_hook;
  g_assert_cmpint(system(syntax_cmd.c_str()), ==, 0);
  gchar *quoted_igpu = g_shell_quote((f.legion + "/igpumode").c_str());
  gchar *quoted_vt = g_shell_quote((f.root + "/missing-vt").c_str());
  const std::string run_cmd =
      std::string("LEGION_IGPUMODE_PATH=") + quoted_igpu +
      " LEGION_SLEEP_VT_STATE=" + quoted_vt +
      " LEGION_SLEEP_PATH=/usr/bin:/bin:\"$PATH\" sh " + quoted_hook +
      " post hibernate";
  g_free(quoted_hook);
  g_free(quoted_igpu);
  g_free(quoted_vt);
  g_assert_cmpint(system(run_cmd.c_str()), ==, 0);
  AssertFileEquals(helper_log, "resume|--graphics-apply\n");

  WriteFile(f.paths.state_dir + "/igpu-only-request", "boot-1111\n");
  WriteFile(f.paths.state_dir + "/boot-default", "hybrid-igpu-only\n");
  r = ConfigureGraphicsBootSupport(GraphicsBootAction::kDisable, f.paths);
  g_assert_cmpint(r.exit_code, ==, 0);
  g_assert_false(Exists(unit));
  g_assert_false(Exists(hook));
  g_assert_false(Exists(helper));
  g_assert_false(Exists(f.paths.state_dir + "/igpu-only-request"));
  g_assert_false(Exists(f.paths.state_dir + "/boot-default"));
}

void test_boot_support_nixos_and_foreign_owner() {
  Fixture f;
  f.EnableFakeLsofBinary();
  WriteFile(f.paths.nixos_marker_path, "");

  auto r = ConfigureGraphicsBootSupport(GraphicsBootAction::kEnable, f.paths);
  g_assert_cmpint(r.exit_code, ==, 0);
  g_assert_true(Exists(f.paths.nixos_sleep_hooks_dir + "/legion-graphics"));
  g_assert_false(Exists(f.paths.standard_sleep_hooks_dir + "/legion-graphics"));

  r = ConfigureGraphicsBootSupport(GraphicsBootAction::kDisable, f.paths);
  g_assert_cmpint(r.exit_code, ==, 0);
  g_assert_false(Exists(f.paths.nixos_sleep_hooks_dir + "/legion-graphics"));

  // Refuse to overwrite a foreign-owned unit.
  WriteFile(f.paths.local_units_dir + "/legion-graphics.service",
            "[Unit]\nDescription=Admin unit\n");
  r = ConfigureGraphicsBootSupport(GraphicsBootAction::kEnable, f.paths);
  g_assert_cmpint(r.exit_code, ==, 1);
}

}  // namespace

int main(int argc, char **argv) {
  g_test_init(&argc, &argv, nullptr);
  g_test_add_func("/graphics-mode/set-and-schedule",
                  test_set_modes_and_scheduling);
  g_test_add_func("/graphics-mode/boot-default", test_boot_default);
  g_test_add_func("/graphics-mode/apply",
                  test_apply_same_boot_next_boot_and_boot_default);
  g_test_add_func("/graphics-mode/post-hibernate-power-resync",
                  test_apply_post_hibernate_power_resync);
  g_test_add_func("/graphics-mode/live-switch-happy",
                  test_live_switch_happy_path_and_lsof_args);
  g_test_add_func("/graphics-mode/live-switch-blocked-rollback",
                  test_live_switch_blocked_rollback_and_fallback);
  g_test_add_func("/graphics-mode/live-switch-displays",
                  test_live_switch_rejects_nvidia_display_and_missing_other_display);
  g_test_add_func("/graphics-mode/live-switch-incomplete",
                  test_live_switch_incomplete_when_firmware_changed);
  g_test_add_func("/graphics-mode/live-switch-node-mismatch",
                  test_live_switch_rejects_changed_device_node);
  g_test_add_func("/graphics-mode/boot-support-non-nixos",
                  test_boot_support_non_nixos_and_legacy_cleanup);
  g_test_add_func("/graphics-mode/boot-support-nixos-and-foreign",
                  test_boot_support_nixos_and_foreign_owner);
  return g_test_run();
}
