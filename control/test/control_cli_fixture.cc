// Fake backend used by the lifecycle tests in the disposable test VM.
//
// It verifies the sandbox the control service provides (working directory,
// locale, safe environment) and then imitates a legion_cli command. Special
// modes make the command hang, flood output, fail with known exit codes, or
// leave detached descendants so cleanup can be tested.
#include "../test_support/cli_help_fixture.h"
#include "test_vm_guard.h"
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <fcntl.h>
#include <fstream>
#include <linux/magic.h>
#include <signal.h>
#include <string>
#include <sys/types.h>
#include <sys/vfs.h>
#include <sys/wait.h>
#include <unistd.h>

namespace {
constexpr char directory[] = "/tmp/legion-fixture";

// Write all bytes, retrying after EINTR. Returns false on any other error.
bool WriteAll(int fd, const void *data, size_t size) {
  const auto *bytes = static_cast<const char *>(data);
  size_t written = 0;
  while (written < size) {
    const ssize_t count = write(fd, bytes + written, size - written);
    if (count < 0 && errno == EINTR)
      continue;
    if (count <= 0)
      return false;
    written += static_cast<size_t>(count);
  }
  return true;
}

// Create a 0600 file under the fixture directory.
bool WriteFile(const char *name, const std::string &value) {
  const std::string path = std::string(directory) + "/" + name;
  const int fd =
      open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (fd < 0)
    return false;
  const bool written = WriteAll(fd, value.data(), value.size());
  const bool closed = close(fd) == 0;
  return written && closed;
}

[[noreturn]] void WaitForKill() {
  for (;;)
    pause();
}

// Both surviving descendants leave the original process group. The immediate
// child exits, so the grandchildren are also reparented away from the backend.
// The parent reports the two descendant PIDs through a pipe.
bool StartDetachedTree(bool resist_termination) {
  int ready[2];
  if (pipe2(ready, O_CLOEXEC) != 0)
    return false;
  signal(SIGTERM, resist_termination ? SIG_IGN : SIG_DFL);
  signal(SIGPIPE, SIG_IGN);
  const pid_t child = fork();
  if (child == -1) {
    close(ready[0]);
    close(ready[1]);
    return false;
  }
  if (child == 0) {
    close(ready[0]);
    if (setsid() == -1)
      _exit(70);
    const pid_t grandchild = fork();
    if (grandchild == -1)
      _exit(70);
    if (grandchild != 0)
      _exit(0);
    const pid_t leaf = fork();
    if (leaf == -1)
      _exit(70);
    const pid_t pid = getpid();
    if (!WriteAll(ready[1], &pid, sizeof(pid)))
      _exit(70);
    close(ready[1]);
    WaitForKill();
  }
  close(ready[1]);
  pid_t descendants[2] = {};
  size_t received = 0;
  while (received < sizeof(descendants)) {
    const ssize_t count =
        read(ready[0], reinterpret_cast<char *>(descendants) + received,
             sizeof(descendants) - received);
    if (count < 0 && errno == EINTR)
      continue;
    if (count <= 0)
      break;
    received += static_cast<size_t>(count);
  }
  close(ready[0]);
  int status = 0;
  while (waitpid(child, &status, 0) == -1 && errno == EINTR) {
  }
  if (received != sizeof(descendants) || !WIFEXITED(status) ||
      WEXITSTATUS(status) != 0)
    return false;
  const std::string pids = std::to_string(getpid()) + "\n" +
                           std::to_string(descendants[0]) + "\n" +
                           std::to_string(descendants[1]) + "\n";
  return WriteFile("pids", pids) && WriteFile("ready", "ready\n");
}
}  // namespace

int main(int argc, char **argv) {
  // The fixture can hang or leave processes behind, so it must never run on a
  // real host.
  if (!InControlTestVm()) {
    fprintf(stderr,
            "This backend runs only in the disposable control test VM.\n");
    return 2;
  }
  // `--help` proves the service launched the backend with the intended
  // sandbox before the test goes on to exercise a write.
  if (argc == 2 && std::string(argv[1]) == "--help") {
    char working_directory[4096];
    if (!getcwd(working_directory, sizeof(working_directory)) ||
        std::string(working_directory) != "/")
      return 78;
    for (const auto &setting :
         {std::pair<const char *, const char *>{"LC_ALL", "C"},
          {"HOME", "/var/empty"},
          {"PYTHONNOUSERSITE", "1"},
          {"PYTHONSAFEPATH", "1"}}) {
      const char *value = getenv(setting.first);
      if (!value || std::string(value) != setting.second)
        return 78;
    }
    for (const char *name :
         {"LD_PRELOAD", "LD_LIBRARY_PATH", "GIO_EXTRA_MODULES", "PYTHONPATH",
          "DBUS_SYSTEM_BUS_ADDRESS"})
      if (getenv(name))
        return 78;
    std::ifstream mode_file("/run/legion-cli-help-mode");
    std::string mode;
    std::getline(mode_file, mode);
    if (mode == "hang")
      WaitForKill();
    if (mode == "fail")
      return 69;
    if (mode == "flood") {
      for (unsigned i = 0; i < 128 * 1024; ++i)
        putchar('x');
      return 0;
    }
    if (mode == "missing")
      puts("usage: old_cli [--donotexpecthwmon] {set-feature}");
    else
      fputs(cli_help_fixture, stdout);
    return 0;
  }
  if (argc == 4 && std::string(argv[1]) == "--donotexpecthwmon" &&
      std::string(argv[2]) == "graphics-mode" &&
      std::string(argv[3]) == "switch-integrated-live") {
    execlp("lsof", "lsof", "-v", static_cast<char *>(nullptr));
    return 69;
  }
  const bool toggle = argc == 3 &&
                      std::string(argv[1]) == "--donotexpecthwmon" &&
                      (std::string(argv[2]) == "batteryconservation-enable" ||
                       std::string(argv[2]) == "batteryconservation-disable");
  const bool graphics = argc == 5 &&
                        std::string(argv[1]) == "--donotexpecthwmon" &&
                        std::string(argv[2]) == "graphics-mode" &&
                        std::string(argv[3]) == "set" &&
                        std::string(argv[4]) == "hybrid-igpu-only";
  const bool fan =
      argc == 3 && std::string(argv[1]) == "fancurve-write-file-to-hw";
  if (!toggle && !graphics && !fan)
    return 64;

  // The test writes the desired behavior into the fixture directory. The GUI
  // test uses a different marker because PrivateTmp hides this directory.
  std::ifstream mode_file(std::string(directory) + "/mode");
  std::string mode;
  std::getline(mode_file, mode);
  const bool gui = mode.empty();
  if (gui) {
    // The packaged GUI test has no fixture client to prepare PrivateTmp.
    std::ifstream gui_mode("/run/legion-gui-fixture-mode");
    std::getline(gui_mode, mode);
    if (mode == "success" && mkdir(directory, 0700) != 0 && errno != EEXIST)
      return 65;
  }
  if (fan) {
    // The payload file is created by the service with mode 0600 and owned by
    // root. Record its contents so the test can confirm they arrived intact.
    struct stat info{};
    if (stat(argv[2], &info) != 0 || info.st_uid != 0 ||
        (info.st_mode & 0777) != 0600)
      return 65;
    std::ifstream file(argv[2]);
    const std::string payload((std::istreambuf_iterator<char>(file)),
                              std::istreambuf_iterator<char>());
    if (payload != "synthetic fan data\n" ||
        !WriteFile("payload-read", payload))
      return 65;
    if (mode == "success")
      return 0;
  }
  if (mode == "success") {
    if (gui && toggle) {
      // Publish the simulated hardware state before the app checks the write.
      const int fd = open(
          "/sys/bus/platform/drivers/ideapad_acpi/VPC2004:00/conservation_mode",
          O_WRONLY | O_NOFOLLOW | O_CLOEXEC);
      struct statfs fs{};
      const bool enabled = std::string(argv[2]) == "batteryconservation-enable";
      if (fd < 0 || fstatfs(fd, &fs) != 0 || fs.f_type != TMPFS_MAGIC ||
          !WriteAll(fd, enabled ? "1\n" : "0\n", 2) || close(fd) != 0)
        return 65;
    }
    if (toggle &&
        !WriteFile("battery-conservation",
                   std::string(argv[2]) == "batteryconservation-enable"
                       ? "enabled\n"
                       : "disabled\n"))
      return 65;
    puts("synthetic backend completed");
    return 0;
  }
  // Known legion_cli failure contracts, used to check error mapping.
  if (mode == "graphics-blocked")
    return 2;
  if (mode == "graphics-pending")
    return 3;
  if (mode == "generic-unavailable")
    return 2;
  if (mode == "generic-feature-not-found")
    return 3;
  // These modes start a process tree that outlives the immediate child, then
  // wait for systemd cleanup.
  if (mode != "tree" && mode != "orphan-stdout" && mode != "flood")
    return 64;
  if (!StartDetachedTree(mode != "orphan-stdout"))
    return 70;
  if (mode == "orphan-stdout")
    return 0;
  if (mode == "flood") {
    const std::string output(4096, 'x');
    for (int index = 0; index < 64; ++index) {
      if (!WriteAll(STDOUT_FILENO, output.data(), output.size()))
        break;
    }
  }
  WaitForKill();
}
