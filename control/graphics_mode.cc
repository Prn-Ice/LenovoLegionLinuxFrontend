// Graphics-mode switching, live 82Y4 dGPU detach/rollback, boot/resume apply,
// and AppImage boot-support setup inside the privileged helper.
//
// Moving this orchestration out of legion_cli lets the frontend run against
// stock upstream LenovoLegionLinux. Only small, single-purpose sysfs
// attributes (gsync, igpumode, notify_dgpu) are touched on the kernel side.

#include "graphics_mode.h"

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <fstream>
#include <gio/gio.h>
#include <map>
#include <poll.h>
#include <set>
#include <signal.h>
#include <sstream>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <tuple>
#include <unistd.h>

namespace legion_control {
namespace {

constexpr const char *kModeHybrid = "hybrid";
constexpr const char *kModeIgpuOnly = "hybrid-igpu-only";
constexpr const char *kModeAuto = "hybrid-auto";
constexpr const char *kModeDiscrete = "discrete";

constexpr const char *kUnitName = "legion-graphics.service";
constexpr const char *kSleepHookName = "legion-graphics";
constexpr const char *kOwnerMarker =
    "# Managed by legion-control-helper graphics boot-support.\n";
constexpr const char *kLegacyOwnerMarker =
    "# Managed by legion_cli graphics-mode boot-support.\n";
constexpr const char *kOlderLegacyOwnerMarker =
    "# Installed by legion_cli for AppImage graphics boot support.\n";

constexpr int kExitOk = 0;
constexpr int kExitError = 1;
constexpr int kExitBlocked = 2;
constexpr int kExitIncomplete = 3;

constexpr size_t kMaxOutputBytes = 64 * 1024;
constexpr int kLsofTimeoutMs = 5000;

struct GraphicsError {
  int exit_code = kExitError;
  std::string message;
};

struct NodeId {
  dev_t dev = 0;
  ino_t ino = 0;
  dev_t rdev = 0;

  bool operator==(const NodeId &other) const {
    return dev == other.dev && ino == other.ino && rdev == other.rdev;
  }
  bool operator!=(const NodeId &other) const { return !(*this == other); }
};

class ScopedFd {
 public:
  explicit ScopedFd(int fd = -1) : fd_(fd) {}
  ~ScopedFd() {
    if (fd_ >= 0)
      close(fd_);
  }
  ScopedFd(const ScopedFd &) = delete;
  ScopedFd &operator=(const ScopedFd &) = delete;

  int get() const { return fd_; }
  void reset(int fd = -1) {
    if (fd_ >= 0)
      close(fd_);
    fd_ = fd;
  }
  int release() {
    const int fd = fd_;
    fd_ = -1;
    return fd;
  }

 private:
  int fd_;
};

std::string JoinPath(const std::string &a, const std::string &b) {
  if (a.empty())
    return b;
  if (a.back() == '/')
    return a + b;
  return a + "/" + b;
}

std::string Basename(const std::string &path) {
  const auto slash = path.find_last_of('/');
  return slash == std::string::npos ? path : path.substr(slash + 1);
}

std::string Dirname(const std::string &path) {
  const auto slash = path.find_last_of('/');
  if (slash == std::string::npos)
    return ".";
  if (slash == 0)
    return "/";
  return path.substr(0, slash);
}

std::string Trim(const std::string &value) {
  size_t begin = 0;
  while (begin < value.size() &&
         std::isspace(static_cast<unsigned char>(value[begin]))) {
    ++begin;
  }
  size_t end = value.size();
  while (end > begin &&
         std::isspace(static_cast<unsigned char>(value[end - 1]))) {
    --end;
  }
  return value.substr(begin, end - begin);
}

std::string ToLower(std::string value) {
  for (char &ch : value)
    ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
  return value;
}

bool StartsWith(const std::string &value, const std::string &prefix) {
  return value.size() >= prefix.size() &&
         value.compare(0, prefix.size(), prefix) == 0;
}

bool PathExists(const std::string &path) {
  struct stat st{};
  return lstat(path.c_str(), &st) == 0;
}

bool IsRegularFile(const std::string &path) {
  struct stat st{};
  return stat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

bool IsDirectory(const std::string &path) {
  struct stat st{};
  return stat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

bool IsSymlink(const std::string &path) {
  struct stat st{};
  return lstat(path.c_str(), &st) == 0 && S_ISLNK(st.st_mode);
}

bool IsCharDevice(const std::string &path) {
  struct stat st{};
  return stat(path.c_str(), &st) == 0 && S_ISCHR(st.st_mode);
}

bool RealPath(const std::string &path, std::string *resolved) {
  char buffer[PATH_MAX];
  if (!realpath(path.c_str(), buffer))
    return false;
  *resolved = buffer;
  return true;
}

bool ReadLinkTarget(const std::string &path, std::string *target) {
  std::string buffer(256, '\0');
  for (;;) {
    const ssize_t n = readlink(path.c_str(), &buffer[0], buffer.size());
    if (n < 0)
      return false;
    if (static_cast<size_t>(n) < buffer.size()) {
      buffer.resize(static_cast<size_t>(n));
      *target = buffer;
      return true;
    }
    if (buffer.size() >= 65536)
      return false;
    buffer.resize(buffer.size() * 2);
  }
}

bool ReadFile(const std::string &path, std::string *content, int *err_out = nullptr) {
  std::ifstream stream(path, std::ios::in | std::ios::binary);
  if (!stream.is_open()) {
    if (err_out)
      *err_out = errno;
    return false;
  }
  std::ostringstream buffer;
  buffer << stream.rdbuf();
  if (stream.bad()) {
    if (err_out)
      *err_out = EIO;
    return false;
  }
  *content = buffer.str();
  return true;
}

bool ReadTrimmed(const std::string &path, std::string *value,
                 int *err_out = nullptr) {
  std::string raw;
  if (!ReadFile(path, &raw, err_out))
    return false;
  *value = Trim(raw);
  return true;
}

bool WriteAll(int fd, const void *data, size_t size) {
  const char *bytes = static_cast<const char *>(data);
  size_t written = 0;
  while (written < size) {
    const ssize_t n = write(fd, bytes + written, size - written);
    if (n < 0 && errno == EINTR)
      continue;
    if (n <= 0)
      return false;
    written += static_cast<size_t>(n);
  }
  return true;
}

bool WriteFileDirect(const std::string &path, const std::string &content,
                     int *err_out = nullptr) {
  ScopedFd fd(open(path.c_str(), O_WRONLY | O_TRUNC | O_CLOEXEC));
  if (fd.get() < 0) {
    if (err_out)
      *err_out = errno;
    return false;
  }
  if (!WriteAll(fd.get(), content.data(), content.size())) {
    if (err_out)
      *err_out = errno;
    return false;
  }
  return true;
}

bool WriteFileAtomic(const std::string &path, const std::string &content,
                     mode_t mode, std::string *error) {
  const std::string parent = Dirname(path);
  std::string tmpl = JoinPath(parent, ".legion-tmp-XXXXXX");
  std::vector<char> buf(tmpl.begin(), tmpl.end());
  buf.push_back('\0');
  ScopedFd fd(mkstemp(buf.data()));
  if (fd.get() < 0) {
    *error = "Could not create temporary file in " + parent + ": " +
             std::strerror(errno);
    return false;
  }
  const std::string temp_path(buf.data());
  if (!WriteAll(fd.get(), content.data(), content.size()) ||
      fsync(fd.get()) != 0 || fchmod(fd.get(), mode) != 0) {
    const int saved_errno = errno;
    unlink(temp_path.c_str());
    *error = "Could not write " + path + ": " + std::strerror(saved_errno);
    return false;
  }
  if (rename(temp_path.c_str(), path.c_str()) != 0) {
    const int saved_errno = errno;
    unlink(temp_path.c_str());
    *error = "Could not replace " + path + ": " + std::strerror(saved_errno);
    return false;
  }
  return true;
}

bool CopyFileAtomic(const std::string &source, const std::string &dest,
                    mode_t mode, std::string *error) {
  ScopedFd src(open(source.c_str(), O_RDONLY | O_CLOEXEC));
  if (src.get() < 0) {
    *error = "Could not open " + source + ": " + std::strerror(errno);
    return false;
  }
  const std::string parent = Dirname(dest);
  std::string tmpl = JoinPath(parent, ".legion-helper-XXXXXX");
  std::vector<char> buf(tmpl.begin(), tmpl.end());
  buf.push_back('\0');
  ScopedFd dst(mkstemp(buf.data()));
  if (dst.get() < 0) {
    *error = "Could not create temporary file in " + parent + ": " +
             std::strerror(errno);
    return false;
  }
  const std::string temp_path(buf.data());
  char chunk[16384];
  for (;;) {
    const ssize_t n = read(src.get(), chunk, sizeof(chunk));
    if (n < 0 && errno == EINTR)
      continue;
    if (n < 0) {
      const int saved_errno = errno;
      unlink(temp_path.c_str());
      *error = "Could not read " + source + ": " + std::strerror(saved_errno);
      return false;
    }
    if (n == 0)
      break;
    if (!WriteAll(dst.get(), chunk, static_cast<size_t>(n))) {
      const int saved_errno = errno;
      unlink(temp_path.c_str());
      *error = "Could not write " + dest + ": " + std::strerror(saved_errno);
      return false;
    }
  }
  if (fsync(dst.get()) != 0 || fchmod(dst.get(), mode) != 0) {
    const int saved_errno = errno;
    unlink(temp_path.c_str());
    *error = "Could not finalize " + dest + ": " + std::strerror(saved_errno);
    return false;
  }
  if (rename(temp_path.c_str(), dest.c_str()) != 0) {
    const int saved_errno = errno;
    unlink(temp_path.c_str());
    *error = "Could not install " + dest + ": " + std::strerror(saved_errno);
    return false;
  }
  return true;
}

bool EnsureDirectory(const std::string &path, mode_t mode, std::string *error) {
  if (path.empty())
    return true;
  std::string current;
  size_t pos = 0;
  if (path[0] == '/') {
    current = "/";
    pos = 1;
  }
  while (pos <= path.size()) {
    const size_t next = path.find('/', pos);
    const std::string part = path.substr(
        pos, next == std::string::npos ? std::string::npos : next - pos);
    if (!part.empty()) {
      current = JoinPath(current, part);
      struct stat st{};
      if (lstat(current.c_str(), &st) != 0) {
        if (errno != ENOENT) {
          *error = "Could not inspect " + current + ": " + std::strerror(errno);
          return false;
        }
        if (mkdir(current.c_str(), mode) != 0 && errno != EEXIST) {
          *error = "Could not create " + current + ": " + std::strerror(errno);
          return false;
        }
      } else if (!S_ISDIR(st.st_mode)) {
        *error = "Path is not a directory: " + current;
        return false;
      }
    }
    if (next == std::string::npos)
      break;
    pos = next + 1;
  }
  return true;
}

std::vector<std::string> ListDir(const std::string &dir_path) {
  std::vector<std::string> entries;
  DIR *dir = opendir(dir_path.c_str());
  if (!dir)
    return entries;
  while (struct dirent *entry = readdir(dir)) {
    if (std::strcmp(entry->d_name, ".") == 0 ||
        std::strcmp(entry->d_name, "..") == 0) {
      continue;
    }
    entries.push_back(JoinPath(dir_path, entry->d_name));
  }
  closedir(dir);
  std::sort(entries.begin(), entries.end());
  return entries;
}

void UnlinkIgnoreMissing(const std::string &path) {
  unlink(path.c_str());
}

bool ParseStrictInt(const std::string &text, int *out) {
  if (text.empty())
    return false;
  char *end = nullptr;
  errno = 0;
  const long value = std::strtol(text.c_str(), &end, 10);
  if (errno != 0 || *end != '\0' || value < INT_MIN || value > INT_MAX)
    return false;
  *out = static_cast<int>(value);
  return true;
}

bool MatchesPrefixDigits(const std::string &name, const std::string &prefix) {
  if (!StartsWith(name, prefix) || name.size() <= prefix.size())
    return false;
  for (size_t i = prefix.size(); i < name.size(); ++i) {
    if (!std::isdigit(static_cast<unsigned char>(name[i])))
      return false;
  }
  return true;
}

bool IsDrmNodeName(const std::string &name) {
  return MatchesPrefixDigits(name, "card") ||
         MatchesPrefixDigits(name, "renderD");
}

std::string FindExecutable(const std::string &name,
                           const std::string &search_path) {
  size_t pos = 0;
  while (pos <= search_path.size()) {
    const size_t colon = search_path.find(':', pos);
    const std::string dir = search_path.substr(
        pos, colon == std::string::npos ? std::string::npos : colon - pos);
    if (!dir.empty()) {
      const std::string candidate = JoinPath(dir, name);
      if (access(candidate.c_str(), X_OK) == 0 && IsRegularFile(candidate))
        return candidate;
    }
    if (colon == std::string::npos)
      break;
    pos = colon + 1;
  }
  return {};
}

std::string EffectiveSearchPath(const GraphicsPaths &paths) {
  const char *env_path = std::getenv("PATH");
  if (env_path && *env_path)
    return env_path;
  return paths.boot_path;
}

bool IsOwnedMarkerLine(const std::string &line) {
  return line == kOwnerMarker || line == kLegacyOwnerMarker ||
         line == kOlderLegacyOwnerMarker;
}

bool HasOwnerMarker(const std::string &path, bool after_shebang) {
  if (IsSymlink(path) || !IsRegularFile(path))
    return false;
  std::ifstream stream(path, std::ios::in | std::ios::binary);
  if (!stream.is_open())
    return false;
  std::string line;
  if (after_shebang) {
    if (!std::getline(stream, line))
      return false;
    if (line + "\n" != "#!/bin/sh\n")
      return false;
  }
  if (!std::getline(stream, line))
    return false;
  return IsOwnedMarkerLine(line + "\n");
}

std::string ParseUnitPath(const std::string &unit_file,
                          const std::string &fallback) {
  std::string content;
  if (!ReadFile(unit_file, &content))
    return fallback;
  bool in_service = false;
  std::string configured;
  std::istringstream stream(content);
  std::string raw_line;
  while (std::getline(stream, raw_line)) {
    const std::string line = Trim(raw_line);
    if (line.empty() || line[0] == '#' || line[0] == ';')
      continue;
    if (line.front() == '[' && line.back() == ']') {
      in_service = (line == "[Service]");
      continue;
    }
    if (!in_service || !StartsWith(line, "Environment="))
      continue;
    const std::string value = Trim(line.substr(strlen("Environment=")));
    if (value.empty()) {
      configured.clear();
      continue;
    }
    gint argc = 0;
    gchar **argv = nullptr;
    if (!g_shell_parse_argv(value.c_str(), &argc, &argv, nullptr))
      continue;
    for (gint i = 0; i < argc; ++i) {
      const std::string token = argv[i];
      if (StartsWith(token, "PATH="))
        configured = token.substr(strlen("PATH="));
    }
    g_strfreev(argv);
  }
  return configured.empty() ? fallback : configured;
}

std::string ShellSingleQuote(const std::string &value) {
  std::string out = "'";
  for (char ch : value) {
    if (ch == '\'')
      out += "'\\''";
    else
      out.push_back(ch);
  }
  out.push_back('\'');
  return out;
}

std::string OctalUnescape(const std::string &input) {
  std::string out;
  out.reserve(input.size());
  for (size_t i = 0; i < input.size(); ++i) {
    if (input[i] == '\\' && i + 3 < input.size() &&
        input[i + 1] >= '0' && input[i + 1] <= '7' &&
        input[i + 2] >= '0' && input[i + 2] <= '7' &&
        input[i + 3] >= '0' && input[i + 3] <= '7') {
      const int code = (input[i + 1] - '0') * 64 +
                       (input[i + 2] - '0') * 8 + (input[i + 3] - '0');
      out.push_back(static_cast<char>(code));
      i += 3;
    } else {
      out.push_back(input[i]);
    }
  }
  return out;
}

std::string BuildUnitContent(const std::string &installed_helper,
                             const GraphicsPaths &paths) {
  std::ostringstream out;
  out << kOwnerMarker
      << "[Unit]\n"
      << "Description=Apply Lenovo iGPU-only graphics before sign-in\n"
      << "After=systemd-modules-load.service systemd-udev-trigger.service\n"
      << "Before=display-manager.service\n"
      << "ConditionPathExists=|"
      << "/sys/module/legion_laptop/drivers/platform:legion/legion/igpumode\n"
      << "ConditionPathExists=|"
      << "/sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00/igpumode\n"
      << "\n"
      << "[Service]\n"
      << "Type=oneshot\n"
      << "RemainAfterExit=yes\n"
      << "Environment=PATH=" << paths.boot_path << "\n"
      << "Environment=LEGION_GRAPHICS_APPLY_TRIGGER=boot\n"
      << "ExecStart=" << installed_helper << " --graphics-apply\n"
      << "TimeoutStartSec=90s\n"
      << "\n"
      << "[Install]\n"
      << "WantedBy=display-manager.service\n";
  return out.str();
}

std::string BuildSleepHookContent(const std::string &installed_helper,
                                  const GraphicsPaths &paths) {
  std::ostringstream out;
  out << "#!/bin/sh\n"
      << kOwnerMarker
      << "# Disconnect NVIDIA after hibernate before systemd thaws user sessions, use\n"
      << "# shutdown hibernation mode while the dGPU is detached to bypass firmware\n"
      << "# _PTS(4), and restore the active VT if a freshly enumerated GPU switched it.\n"
      << "set -eu\n"
      << "\n"
      << "sleep_mode_action=\"${SYSTEMD_SLEEP_ACTION:-${2:-}}\"\n"
      << "if [ -n \"${SYSTEMD_SLEEP_ACTION:-}\" ]; then\n"
      << "  case \"$SYSTEMD_SLEEP_ACTION\" in\n"
      << "    hibernate|hybrid-sleep) ;;\n"
      << "    *) exit 0 ;;\n"
      << "  esac\n"
      << "else\n"
      << "  case \"${2:-}\" in\n"
      << "    hibernate|hybrid-sleep|suspend-then-hibernate) ;;\n"
      << "    *) exit 0 ;;\n"
      << "  esac\n"
      << "fi\n"
      << "\n"
      << "if [ -n \"${LEGION_IGPUMODE_PATH:-}\" ]; then\n"
      << "  igpumode_path=\"$LEGION_IGPUMODE_PATH\"\n"
      << "elif [ -e /sys/module/legion_laptop/drivers/platform:legion/legion/igpumode ]; then\n"
      << "  igpumode_path=/sys/module/legion_laptop/drivers/platform:legion/legion/igpumode\n"
      << "else\n"
      << "  igpumode_path=/sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00/igpumode\n"
      << "fi\n"
      << "[ -e \"$igpumode_path\" ] || exit 0\n"
      << "\n"
      << "export PATH=\"${LEGION_SLEEP_PATH:-" << paths.boot_path << "}\"\n"
      << "pci_devices_dir=\"${LEGION_PCI_DEVICES_DIR:-/sys/bus/pci/devices}\"\n"
      << "power_disk_path=\"${LEGION_POWER_DISK_PATH:-/sys/power/disk}\"\n"
      << "tty_active=\"${LEGION_TTY_ACTIVE:-/sys/class/tty/tty0/active}\"\n"
      << "state_file=\"${LEGION_SLEEP_VT_STATE:-/run/legion-graphics-pre-sleep-vt}\"\n"
      << "default_helper=" << ShellSingleQuote(installed_helper) << "\n"
      << "helper=\"${LEGION_GRAPHICS_HELPER:-$default_helper}\"\n"
      << "\n"
      << "has_nvidia_gpu() {\n"
      << "  [ -d \"$pci_devices_dir\" ] || return 1\n"
      << "  for dev in \"$pci_devices_dir\"/*; do\n"
      << "    [ -r \"$dev/vendor\" ] && [ -r \"$dev/class\" ] || continue\n"
      << "    vendor=\"\"\n"
      << "    dev_class=\"\"\n"
      << "    IFS= read -r vendor < \"$dev/vendor\" || [ -n \"$vendor\" ] || continue\n"
      << "    IFS= read -r dev_class < \"$dev/class\" || [ -n \"$dev_class\" ] || continue\n"
      << "    case \"$vendor:$dev_class\" in\n"
      << "      0x10de:0x03*) return 0 ;;\n"
      << "    esac\n"
      << "  done\n"
      << "  return 1\n"
      << "}\n"
      << "\n"
      << "select_detached_hibernate_mode() {\n"
      << "  [ \"$sleep_mode_action\" != \"hybrid-sleep\" ] || return 0\n"
      << "  [ -r \"$igpumode_path\" ] && [ -w \"$power_disk_path\" ] || return 0\n"
      << "  igpu_mode=\"\"\n"
      << "  IFS= read -r igpu_mode < \"$igpumode_path\" || [ -n \"$igpu_mode\" ] || return 0\n"
      << "  [ \"$igpu_mode\" = \"1\" ] || return 0\n"
      << "  if has_nvidia_gpu; then\n"
      << "    return 0\n"
      << "  fi\n"
      << "  printf 'shutdown\\n' > \"$power_disk_path\" 2>/dev/null || true\n"
      << "}\n"
      << "\n"
      << "read_active_vt() {\n"
      << "  [ -r \"$tty_active\" ] || return 1\n"
      << "  active_tty=\"\"\n"
      << "  IFS= read -r active_tty < \"$tty_active\" || [ -n \"$active_tty\" ] || return 1\n"
      << "  case \"$active_tty\" in\n"
      << "    tty[0-9]*) vt=\"${active_tty#tty}\" ;;\n"
      << "    *) return 1 ;;\n"
      << "  esac\n"
      << "  case \"$vt\" in\n"
      << "    \"\"|*[!0-9]*|0) return 1 ;;\n"
      << "  esac\n"
      << "  printf '%s\\n' \"$vt\"\n"
      << "}\n"
      << "\n"
      << "restore_vt() {\n"
      << "  [ -r \"$state_file\" ] || return 0\n"
      << "  saved_vt=\"\"\n"
      << "  IFS= read -r saved_vt < \"$state_file\" || [ -n \"$saved_vt\" ] || true\n"
      << "  rm -f \"$state_file\"\n"
      << "  case \"$saved_vt\" in\n"
      << "    \"\"|*[!0-9]*|0) return 0 ;;\n"
      << "  esac\n"
      << "  cur_vt=\"$(read_active_vt || true)\"\n"
      << "  if [ -n \"$cur_vt\" ] && [ \"$cur_vt\" = \"$saved_vt\" ]; then\n"
      << "    return 0\n"
      << "  fi\n"
      << "  if command -v chvt >/dev/null 2>&1 && timeout 5s chvt \"$saved_vt\" >/dev/null 2>&1; then\n"
      << "    return 0\n"
      << "  fi\n"
      << "  if command -v busctl >/dev/null 2>&1; then\n"
      << "    timeout 5s busctl call org.freedesktop.login1 /org/freedesktop/login1/seat/seat0 org.freedesktop.login1.Seat SwitchTo u \"$saved_vt\" >/dev/null 2>&1 || true\n"
      << "  fi\n"
      << "}\n"
      << "\n"
      << "case \"${1:-}\" in\n"
      << "  pre)\n"
      << "    select_detached_hibernate_mode\n"
      << "    rm -f \"$state_file\"\n"
      << "    if vt=\"$(read_active_vt)\"; then\n"
      << "      printf '%s\\n' \"$vt\" > \"$state_file\"\n"
      << "    fi\n"
      << "    exit 0\n"
      << "    ;;\n"
      << "  post)\n"
      << "    ;;\n"
      << "  *)\n"
      << "    exit 0\n"
      << "    ;;\n"
      << "esac\n"
      << "\n"
      << "status=0\n"
      << "if [ -x \"$helper\" ]; then\n"
      << "  LEGION_GRAPHICS_APPLY_TRIGGER=resume timeout --kill-after=5s 90s \"$helper\" --graphics-apply || status=$?\n"
      << "fi\n"
      << "\n"
      << "restore_vt\n"
      << "exit \"$status\"\n";
  return out.str();
}

int RunLsofDefault(const GraphicsPaths &paths,
                   const std::vector<std::string> &argv, std::string *out,
                   std::string *err) {
  out->clear();
  err->clear();
  const std::string lsof_path =
      FindExecutable("lsof", EffectiveSearchPath(paths));
  if (lsof_path.empty()) {
    *err = "lsof not found";
    return 127;
  }

  int out_pipe[2];
  int err_pipe[2];
  if (pipe2(out_pipe, O_CLOEXEC | O_NONBLOCK) != 0) {
    *err = "Could not create stdout pipe.";
    return 127;
  }
  if (pipe2(err_pipe, O_CLOEXEC | O_NONBLOCK) != 0) {
    close(out_pipe[0]);
    close(out_pipe[1]);
    *err = "Could not create stderr pipe.";
    return 127;
  }

  std::vector<char *> c_argv;
  c_argv.reserve(argv.size() + 1);
  c_argv.push_back(const_cast<char *>(lsof_path.c_str()));
  for (size_t i = 1; i < argv.size(); ++i)
    c_argv.push_back(const_cast<char *>(argv[i].c_str()));
  c_argv.push_back(nullptr);

  const pid_t pid = fork();
  if (pid < 0) {
    close(out_pipe[0]);
    close(out_pipe[1]);
    close(err_pipe[0]);
    close(err_pipe[1]);
    *err = "Could not spawn lsof.";
    return 127;
  }
  if (pid == 0) {
    // Restore blocking mode on child write ends.
    fcntl(out_pipe[1], F_SETFL, 0);
    fcntl(err_pipe[1], F_SETFL, 0);
    dup2(out_pipe[1], STDOUT_FILENO);
    dup2(err_pipe[1], STDERR_FILENO);
    close(out_pipe[0]);
    close(out_pipe[1]);
    close(err_pipe[0]);
    close(err_pipe[1]);
    const int dev_null = open("/dev/null", O_RDONLY);
    if (dev_null >= 0) {
      dup2(dev_null, STDIN_FILENO);
      close(dev_null);
    }
    execv(lsof_path.c_str(), c_argv.data());
    _exit(127);
  }

  close(out_pipe[1]);
  close(err_pipe[1]);
  ScopedFd out_fd(out_pipe[0]);
  ScopedFd err_fd(err_pipe[0]);
  bool out_open = true;
  bool err_open = true;
  bool timed_out = false;
  const gint64 deadline = g_get_monotonic_time() + gint64(kLsofTimeoutMs) * 1000;

  while (out_open || err_open) {
    const gint64 remaining_us = deadline - g_get_monotonic_time();
    if (remaining_us <= 0) {
      timed_out = true;
      kill(pid, SIGKILL);
      break;
    }
    pollfd fds[2];
    nfds_t count = 0;
    if (out_open)
      fds[count++] = {out_fd.get(), POLLIN | POLLHUP | POLLERR, 0};
    if (err_open)
      fds[count++] = {err_fd.get(), POLLIN | POLLHUP | POLLERR, 0};
    const int timeout_ms =
        static_cast<int>(std::min<gint64>(remaining_us / 1000 + 1, 200));
    const int ready = poll(fds, count, timeout_ms);
    if (ready < 0 && errno == EINTR)
      continue;
    if (ready < 0)
      break;

    auto drain = [](int fd, bool *open_flag, std::string *target) {
      char buffer[4096];
      for (;;) {
        const ssize_t n = read(fd, buffer, sizeof(buffer));
        if (n > 0) {
          if (target->size() < kMaxOutputBytes) {
            const size_t avail = kMaxOutputBytes - target->size();
            target->append(buffer, std::min(static_cast<size_t>(n), avail));
          }
        } else if (n == 0) {
          *open_flag = false;
          break;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK) {
          break;
        } else if (errno == EINTR) {
          continue;
        } else {
          *open_flag = false;
          break;
        }
      }
    };

    nfds_t idx = 0;
    if (out_open) {
      if (fds[idx].revents)
        drain(out_fd.get(), &out_open, out);
      ++idx;
    }
    if (err_open) {
      if (fds[idx].revents)
        drain(err_fd.get(), &err_open, err);
    }
  }

  int status = 0;
  while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
  }
  if (timed_out) {
    *err = "lsof timed out";
    return 124;
  }
  if (WIFEXITED(status))
    return WEXITSTATUS(status);
  return 127;
}

bool ReloadSystemdDefault(const GraphicsPaths &paths, std::string *error) {
  if (!IsDirectory(paths.systemd_runtime_dir))
    return true;
  GError *gerror = nullptr;
  GDBusConnection *connection = g_dbus_connection_new_for_address_sync(
      "unix:path=/run/dbus/system_bus_socket",
      static_cast<GDBusConnectionFlags>(
          G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
          G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
      nullptr, nullptr, &gerror);
  if (!connection) {
    *error = gerror ? gerror->message : "Could not connect to system D-Bus.";
    g_clear_error(&gerror);
    return false;
  }
  GVariant *reply = g_dbus_connection_call_sync(
      connection, "org.freedesktop.systemd1", "/org/freedesktop/systemd1",
      "org.freedesktop.systemd1.Manager", "Reload", nullptr, nullptr,
      G_DBUS_CALL_FLAGS_NO_AUTO_START, 5000, nullptr, &gerror);
  const bool ok = reply != nullptr;
  if (reply)
    g_variant_unref(reply);
  if (!ok) {
    *error = gerror ? gerror->message : "systemd daemon-reload failed.";
    g_clear_error(&gerror);
  }
  g_dbus_connection_close_sync(connection, nullptr, nullptr);
  g_object_unref(connection);
  return ok;
}

class GraphicsManager {
 public:
  explicit GraphicsManager(const GraphicsPaths &paths)
      : paths_(paths),
        pending_path_(JoinPath(paths.state_dir, "igpu-only-request")),
        boot_default_path_(JoinPath(paths.state_dir, "boot-default")),
        installed_helper_path_(
            JoinPath(paths.state_dir, "legion-control-helper")),
        unit_path_(JoinPath(paths.local_units_dir, kUnitName)),
        wants_link_path_(JoinPath(
            JoinPath(paths.local_units_dir, "display-manager.service.wants"),
            kUnitName)),
        is_nixos_(PathExists(paths.nixos_marker_path)),
        target_sleep_hook_(JoinPath(is_nixos_ ? paths.nixos_sleep_hooks_dir
                                              : paths.standard_sleep_hooks_dir,
                                    kSleepHookName)),
        legacy_sleep_hook_(
            JoinPath(paths.nixos_sleep_hooks_dir, kSleepHookName)) {}

  bool Lock(std::string *error, ScopedFd *lock_fd) const {
    if (paths_.require_root && geteuid() != 0) {
      *error = "Run graphics mode changes as root.";
      return false;
    }
    if (!EnsureDirectory(paths_.state_dir, 0755, error))
      return false;
    const std::string lock_path = JoinPath(paths_.state_dir, "lock");
    ScopedFd fd(open(lock_path.c_str(), O_RDWR | O_CREAT | O_CLOEXEC, 0644));
    if (fd.get() < 0) {
      *error = "Could not open graphics lock: " + std::string(std::strerror(errno));
      return false;
    }
    while (flock(fd.get(), LOCK_EX) != 0) {
      if (errno == EINTR)
        continue;
      *error = "Could not acquire graphics lock: " +
               std::string(std::strerror(errno));
      return false;
    }
    lock_fd->reset(fd.release());
    return true;
  }

  std::string ResolveRoot(const std::string &attr) const {
    for (const auto &root : paths_.legion_roots) {
      if (IsRegularFile(JoinPath(root, attr)))
        return root;
    }
    for (const auto &root : paths_.legion_roots) {
      if (IsDirectory(root))
        return root;
    }
    return paths_.legion_roots.empty() ? std::string() : paths_.legion_roots[0];
  }

  bool ReadAttr(const std::string &attr, std::string *value,
                std::string *error = nullptr) const {
    const std::string root = ResolveRoot(attr);
    if (root.empty()) {
      if (error)
        *error = "No legion platform directory configured.";
      return false;
    }
    const std::string path = JoinPath(root, attr);
    int err = 0;
    if (!ReadTrimmed(path, value, &err)) {
      if (error)
        *error = "Could not read " + path + ": " + std::strerror(err);
      return false;
    }
    return true;
  }

  bool WriteAttr(const std::string &attr, int value, std::string *error) const {
    const std::string root = ResolveRoot(attr);
    const std::string path = JoinPath(root, attr);
    int err = 0;
    if (!WriteFileDirect(path, std::to_string(value) + "\n", &err)) {
      *error = "Could not write " + path + ": " + std::strerror(err);
      return false;
    }
    if (paths_.on_attr_write)
      paths_.on_attr_write(attr, value);
    if (attr != "notify_dgpu") {
      std::string readback;
      if (!ReadTrimmed(path, &readback, &err) ||
          readback != std::to_string(value)) {
        *error = "Firmware did not accept " + attr + "=" +
                 std::to_string(value) + ".";
        return false;
      }
    }
    return true;
  }

  // Firmware keeps reporting the current boot's MUX position until restart.
  bool WriteGsync(int value, std::string *error) const {
    const std::string root = ResolveRoot("gsync");
    const std::string path = JoinPath(root, "gsync");
    int err = 0;
    if (!WriteFileDirect(path, std::to_string(value) + "\n", &err)) {
      *error = "Could not write " + path + ": " + std::strerror(err);
      return false;
    }
    return true;
  }

  bool Supports(const std::string &attr) const {
    for (const auto &root : paths_.legion_roots) {
      std::string raw;
      int flag = 0;
      if (!ReadTrimmed(JoinPath(root, "issupport" + attr), &raw))
        continue;
      if (!ParseStrictInt(raw, &flag) || flag <= 0)
        return false;
      return IsRegularFile(JoinPath(root, attr));
    }
    return false;
  }

  std::vector<std::string> Choices() const {
    const bool mux = Supports("gsync");
    const bool policy = Supports("igpumode");
    std::vector<std::string> modes;
    if (policy) {
      modes = {kModeHybrid, kModeIgpuOnly, kModeAuto};
    } else if (mux) {
      modes = {kModeHybrid};
    }
    if (mux)
      modes.push_back(kModeDiscrete);
    return modes;
  }

  bool HasChoice(const std::vector<std::string> &choices,
                 const std::string &mode) const {
    return std::find(choices.begin(), choices.end(), mode) != choices.end();
  }

  bool Selected(std::string *mode, std::string *error) const {
    const auto choices = Choices();
    if (choices.empty()) {
      *error = "The firmware does not expose graphics modes.";
      return false;
    }
    if (HasChoice(choices, kModeDiscrete)) {
      std::string gsync;
      if (!ReadAttr("gsync", &gsync, error))
        return false;
      if (gsync == "0") {
        *mode = kModeDiscrete;
        return true;
      }
    }
    if (!HasChoice(choices, kModeIgpuOnly)) {
      *mode = kModeHybrid;
      return true;
    }
    std::string raw;
    if (!ReadAttr("igpumode", &raw, error))
      return false;
    int value = -1;
    if (!ParseStrictInt(raw, &value) || value < 0 || value > 2) {
      *error = "Unknown firmware iGPU mode " + raw + ".";
      return false;
    }
    static const char *const kModes[3] = {kModeHybrid, kModeIgpuOnly,
                                          kModeAuto};
    *mode = kModes[value];
    return true;
  }

  bool SupportsIgpuDisconnect() const {
    const std::string dmi = JoinPath(paths_.sys_root, "class/dmi/id");
    std::string model, bios;
    if (!ReadTrimmed(JoinPath(dmi, "product_name"), &model) ||
        !ReadTrimmed(JoinPath(dmi, "bios_version"), &bios)) {
      return false;
    }
    return model == "82Y4" && StartsWith(bios, "M1CN") && Supports("igpumode");
  }

  bool CheckModel(std::string *error) const {
    if (SupportsIgpuDisconnect())
      return true;
    *error =
        "iGPU-only disconnection has been verified on the Legion Slim 7 16APH8 (82Y4).";
    return false;
  }

  bool AlwaysStartIgpuOnly() const {
    std::string value;
    return ReadTrimmed(boot_default_path_, &value) && value == kModeIgpuOnly;
  }

  bool ReadBootId(std::string *boot_id, std::string *error) const {
    int err = 0;
    if (!ReadTrimmed(paths_.boot_id_path, boot_id, &err)) {
      *error = "Could not read boot ID: " + std::string(std::strerror(err));
      return false;
    }
    return true;
  }

  bool Schedule(std::string *error) const {
    std::string boot_id;
    if (!ReadBootId(&boot_id, error))
      return false;
    return WriteFileAtomic(pending_path_, boot_id + "\n", 0644, error);
  }

  bool SleepMs(int milliseconds) const {
    const int step_ms = 50;
    int remaining = milliseconds;
    while (remaining > 0) {
      if (Cancelled())
        return false;
      const int chunk = std::min(remaining, step_ms);
      usleep(static_cast<useconds_t>(chunk) * 1000);
      remaining -= chunk;
    }
    return !Cancelled();
  }

  bool Cancelled() const {
    return paths_.cancel_flag != nullptr && paths_.cancel_flag->load();
  }

  std::vector<std::string> NvidiaFunctions() const {
    std::vector<std::string> result;
    const auto devices =
        ListDir(JoinPath(paths_.sys_root, "bus/pci/devices"));
    for (const auto &entry : devices) {
      std::string vendor;
      if (ReadTrimmed(JoinPath(entry, "vendor"), &vendor) &&
          vendor == "0x10de") {
        result.push_back(entry);
      }
    }
    return result;
  }

  bool CheckAttached(const std::vector<std::string> &functions,
                     std::string *gpu, std::string *audio,
                     std::string *error) const {
    std::vector<std::string> graphics;
    std::vector<std::string> sound;
    for (const auto &device : functions) {
      std::string dev_class;
      if (!ReadTrimmed(JoinPath(device, "class"), &dev_class)) {
        *error =
            "NVIDIA graphics and audio must both be attached. Restart to recover an incomplete switch.";
        return false;
      }
      if (StartsWith(dev_class, "0x03"))
        graphics.push_back(device);
      else if (StartsWith(dev_class, "0x04"))
        sound.push_back(device);
    }
    auto slot_prefix = [](const std::string &path) {
      const std::string name = Basename(path);
      return name.empty() ? name : name.substr(0, name.size() - 1);
    };
    const bool all_bound = std::all_of(
        functions.begin(), functions.end(),
        [](const std::string &dev) { return IsSymlink(JoinPath(dev, "driver")); });
    if (functions.size() != 2 || graphics.size() != 1 || sound.size() != 1 ||
        slot_prefix(graphics[0]) != slot_prefix(sound[0]) || !all_bound) {
      *error =
          "NVIDIA graphics and audio must both be attached. Restart to recover an incomplete switch.";
      return false;
    }
    *gpu = graphics[0];
    *audio = sound[0];
    return true;
  }

  bool IsAsleep(const std::string &gpu) const {
    std::string power_state, runtime_status, runtime_usage;
    return ReadTrimmed(JoinPath(gpu, "power_state"), &power_state) &&
           power_state == "D3cold" &&
           ReadTrimmed(JoinPath(gpu, "power/runtime_status"), &runtime_status) &&
           runtime_status == "suspended" &&
           ReadTrimmed(JoinPath(gpu, "power/runtime_usage"), &runtime_usage) &&
           runtime_usage == "0";
  }

  bool ResyncPower(const std::string &gpu) const {
    const std::string control_path = JoinPath(gpu, "power/control");
    std::string previous;
    if (!ReadTrimmed(control_path, &previous) || previous != "auto")
      return false;
    int err = 0;
    if (!WriteFileDirect(control_path, "on\n", &err))
      return false;
    // Always restore power/control back to "auto" even if detach races.
    WriteFileDirect(control_path, previous + "\n");
    return true;
  }

  std::vector<std::string> WaitForIdle() const {
    for (int i = 0; i < paths_.idle_wait_attempts; ++i) {
      if (Cancelled())
        return NvidiaFunctions();
      const auto functions = NvidiaFunctions();
      if (functions.empty())
        return functions;
      if (functions.size() == 2 &&
          std::all_of(functions.begin(), functions.end(), [](const std::string &dev) {
            return IsSymlink(JoinPath(dev, "driver"));
          })) {
        std::string gpu, audio, ignore;
        if (CheckAttached(functions, &gpu, &audio, &ignore) && IsAsleep(gpu))
          return functions;
      }
      if (!SleepMs(paths_.idle_wait_ms))
        return NvidiaFunctions();
    }
    return NvidiaFunctions();
  }

  bool TryPowerResync(const std::vector<std::string> &functions) const {
    if (functions.size() != 2 ||
        !std::all_of(functions.begin(), functions.end(), [](const std::string &dev) {
          return IsSymlink(JoinPath(dev, "driver"));
        })) {
      return false;
    }
    std::string gpu, audio, ignore;
    if (!CheckAttached(functions, &gpu, &audio, &ignore) || !IsAsleep(gpu) ||
        !ResyncPower(gpu)) {
      return false;
    }
    if (WaitForIdle().empty())
      return true;
    for (int i = 0; i < paths_.resync_wait_attempts; ++i) {
      if (!SleepMs(paths_.resync_wait_ms))
        return NvidiaFunctions().empty();
      if (NvidiaFunctions().empty())
        return true;
    }
    return false;
  }

  std::vector<std::string> FuseMounts() const {
    std::string text;
    if (!ReadFile(paths_.mounts_path, &text))
      return {};
    std::set<std::string> mounts;
    std::istringstream stream(text);
    std::string line;
    while (std::getline(stream, line)) {
      std::istringstream fields(line);
      std::string source, target, fstype;
      if (!(fields >> source >> target >> fstype))
        continue;
      if (fstype != "fuse" && !StartsWith(fstype, "fuse."))
        continue;
      const std::string unescaped = OctalUnescape(target);
      if (unescaped == "/" || unescaped == "/dev" ||
          StartsWith(unescaped, "/dev/")) {
        continue;
      }
      mounts.insert(unescaped);
    }
    return std::vector<std::string>(mounts.begin(), mounts.end());
  }

  bool ClientNodes(const std::string &gpu, const std::string &audio,
                   std::vector<std::string> *nodes, std::string *error) const {
    std::set<std::string> found;

    for (const auto &entry : ListDir(JoinPath(gpu, "drm"))) {
      const std::string name = Basename(entry);
      if (IsDrmNodeName(name))
        found.insert(JoinPath(paths_.dev_root, "dri/" + name));
    }

    std::string audio_real;
    if (RealPath(audio, &audio_real)) {
      const std::string audio_prefix = audio_real + "/";
      for (const auto &entry :
           ListDir(JoinPath(paths_.sys_root, "class/sound"))) {
        std::string entry_real;
        if (RealPath(entry, &entry_real) &&
            StartsWith(entry_real, audio_prefix)) {
          found.insert(JoinPath(paths_.dev_root, "snd/" + Basename(entry)));
        }
      }
    }

    for (const auto &entry : ListDir(paths_.dev_root)) {
      const std::string name = Basename(entry);
      if (!StartsWith(name, "nvidia"))
        continue;
      // /dev/nvidiactl is a driver-global control node kept open by EGL/VA-API
      // probes even when no GPU is attached and holds no per-GPU reference.
      if (name == "nvidiactl")
        continue;
      if (IsDirectory(entry)) {
        for (const auto &child : ListDir(entry))
          found.insert(child);
      } else {
        found.insert(entry);
      }
    }

    nodes->clear();
    for (const auto &node : found) {
      if (IsCharDevice(node))
        nodes->push_back(node);
    }
    if (nodes->empty()) {
      *error = "Could not find NVIDIA device files to check.";
      return false;
    }
    return true;
  }

  bool ReadNodeIds(const std::vector<std::string> &nodes,
                   std::map<std::string, NodeId> *ids,
                   std::string *error) const {
    ids->clear();
    for (const auto &node : nodes) {
      struct stat st{};
      if (stat(node.c_str(), &st) != 0) {
        *error = "Could not inspect " + node + ": " + std::strerror(errno);
        return false;
      }
      (*ids)[node] = NodeId{st.st_dev, st.st_ino, st.st_rdev};
    }
    return true;
  }

  bool CheckClients(const std::string &gpu, const std::string &audio,
                    const std::map<std::string, NodeId> *expected,
                    std::string *error) const {
    std::vector<std::string> nodes;
    if (!ClientNodes(gpu, audio, &nodes, error))
      return false;
    if (expected) {
      std::map<std::string, NodeId> current;
      if (!ReadNodeIds(nodes, &current, error))
        return false;
      if (current != *expected) {
        *error = "NVIDIA device files changed during the switch. Try again.";
        return false;
      }
    }

    std::vector<std::string> argv = {"lsof", "-w"};
    for (const auto &mount : FuseMounts()) {
      argv.push_back("-e");
      argv.push_back(mount);
    }
    argv.push_back("-nP");
    argv.push_back("+c");
    argv.push_back("0");
    argv.push_back("-f");
    argv.push_back("--");
    for (const auto &node : nodes)
      argv.push_back(node);

    std::string out, err;
    const int rc = paths_.run_lsof ? paths_.run_lsof(argv, &out, &err)
                                   : RunLsofDefault(paths_, argv, &out, &err);
    if (rc == 124 || rc == 127) {
      *error =
          "Could not inspect NVIDIA clients. Install lsof and run before sign-in.";
      return false;
    }
    const std::string trimmed_out = Trim(out);
    if (!trimmed_out.empty()) {
      std::istringstream stream(trimmed_out);
      std::vector<std::string> lines;
      std::string line;
      while (std::getline(stream, line))
        lines.push_back(line);
      std::ostringstream holders;
      const size_t limit = std::min<size_t>(lines.size(), 17);
      for (size_t i = 0; i < limit; ++i) {
        if (i > 0)
          holders << "\n";
        holders << lines[i];
      }
      if (lines.size() > 17)
        holders << "\n" << (lines.size() - 17) << " more open handles.";
      *error = "NVIDIA device files are still open.\n" + holders.str();
      return false;
    }
    const std::string trimmed_err = Trim(err);
    // Older lsof versions return 1 with no output when no process matches.
    if ((rc != 0 && rc != 1) || !trimmed_err.empty()) {
      *error = "Could not inspect NVIDIA clients. " + trimmed_err;
      return false;
    }
    return true;
  }

  bool DrmNodes(const std::string &gpu, std::vector<std::string> *nodes,
                std::string *error) const {
    nodes->clear();
    for (const auto &entry : ListDir(JoinPath(gpu, "drm"))) {
      if (IsDrmNodeName(Basename(entry)))
        nodes->push_back(entry);
    }
    if (nodes->size() != 2 || !StartsWith(Basename((*nodes)[0]), "card") ||
        !StartsWith(Basename((*nodes)[1]), "renderD")) {
      *error =
          "Could not identify both NVIDIA display and render devices.";
      return false;
    }
    return true;
  }

  bool CheckLiveNodes(const std::string &gpu,
                      const std::vector<std::string> &expected,
                      std::string *error) const {
    std::vector<std::string> current;
    if (!DrmNodes(gpu, &current, error) || current != expected) {
      *error = "NVIDIA device identities changed.";
      return false;
    }
    for (const auto &node : expected) {
      const std::string dev_node =
          JoinPath(paths_.dev_root, "dri/" + Basename(node));
      struct stat st{};
      std::string number;
      if (stat(dev_node.c_str(), &st) != 0 || !S_ISCHR(st.st_mode) ||
          !ReadTrimmed(JoinPath(node, "dev"), &number)) {
        *error =
            "Could not verify the NVIDIA device files for client inspection.";
        return false;
      }
      const std::string expected_number =
          std::to_string(major(st.st_rdev)) + ":" +
          std::to_string(minor(st.st_rdev));
      if (number != expected_number) {
        *error =
            "Could not verify the NVIDIA device files for client inspection.";
        return false;
      }
    }
    return true;
  }

  bool CheckDisplayOutputs(const std::string &gpu, std::string *error) const {
    std::string gpu_real;
    if (!RealPath(gpu, &gpu_real)) {
      *error = "Could not verify which GPU drives the display.";
      return false;
    }
    const std::string drm_dir = JoinPath(paths_.sys_root, "class/drm");
    bool other_enabled = false;
    for (const auto &entry : ListDir(drm_dir)) {
      const std::string name = Basename(entry);
      const size_t dash = name.find('-');
      if (dash == std::string::npos || !MatchesPrefixDigits(name.substr(0, dash), "card"))
        continue;
      const std::string enabled_path = JoinPath(entry, "enabled");
      if (!PathExists(enabled_path))
        continue;
      std::string value;
      if (!ReadTrimmed(enabled_path, &value) ||
          (value != "enabled" && value != "disabled")) {
        *error = "Could not verify which GPU drives the display.";
        return false;
      }
      if (value == "enabled") {
        const std::string card = name.substr(0, dash);
        std::string device_real;
        if (!RealPath(JoinPath(drm_dir, card + "/device"), &device_real)) {
          *error = "Could not verify which GPU drives the display.";
          return false;
        }
        if (device_real == gpu_real) {
          *error = "Disconnect displays driven by NVIDIA and try again.";
          return false;
        }
        std::string dev_class;
        if (ReadTrimmed(JoinPath(device_real, "class"), &dev_class) &&
            StartsWith(dev_class, "0x03")) {
          other_enabled = true;
        }
      }
    }
    if (!other_enabled) {
      *error =
          "An active display on another GPU is required for a live switch.";
      return false;
    }
    return true;
  }

  bool VerifyDetachReady(const std::vector<std::string> &functions, bool select,
                         const std::vector<std::string> &live_nodes,
                         const std::map<std::string, NodeId> *client_ids,
                         std::string *error) const {
    std::string gpu, audio;
    if (!CheckAttached(functions, &gpu, &audio, error))
      return false;
    if (!live_nodes.empty()) {
      if (!CheckLiveNodes(gpu, live_nodes, error) ||
          !CheckDisplayOutputs(gpu, error)) {
        return false;
      }
    }
    if (!CheckClients(gpu, audio, client_ids, error))
      return false;
    if (!IsAsleep(gpu)) {
      *error = "NVIDIA must be in D3cold before requesting disconnection.";
      return false;
    }
    std::string selected;
    if (!Selected(&selected, error))
      return false;
    if (selected != (select ? kModeHybrid : kModeIgpuOnly)) {
      *error =
          "Graphics state changed during the device check. Try again before sign-in.";
      return false;
    }
    return true;
  }

  bool Detach(bool select, const std::vector<std::string> &live_nodes,
              const std::map<std::string, NodeId> *client_ids,
              std::string *error) const {
    if (!CheckModel(error))
      return false;
    auto functions = WaitForIdle();
    bool power_resynced = false;
    for (int attempt = 0; attempt < paths_.detach_attempts; ++attempt) {
      if (Cancelled()) {
        *error = "The live graphics switch was canceled.";
        return false;
      }
      if (functions.empty()) {
        if (select) {
          *error =
              "NVIDIA must be present to select iGPU-only from hybrid mode.";
          return false;
        }
        return true;
      }
      if (!VerifyDetachReady(functions, select, live_nodes, client_ids, error))
        return false;
      if (select) {
        if (!WriteAttr("igpumode", 1, error))
          return false;
        select = false;
      } else {
        if (!WriteAttr("notify_dgpu", 1, error))
          return false;
      }
      if (!SleepMs(paths_.detach_wait_ms)) {
        *error = "The live graphics switch was canceled.";
        return false;
      }
      functions = NvidiaFunctions();
      if (functions.empty())
        return true;
      // After shutdown-mode hibernation, ACPI PG00's cached on-state (M239)
      // can stay 0 while the GPU rail is still powered on, so PG00._OFF skips
      // cutting power. One D3cold -> D0 -> D3cold cycle runs PG00._ON and
      // PG00._OFF to cut rail power and fire the deferred eject.
      if (live_nodes.empty() && !power_resynced) {
        power_resynced = true;
        if (TryPowerResync(functions))
          return true;
        functions = NvidiaFunctions();
      }
    }
    if (!NvidiaFunctions().empty()) {
      *error = "The firmware request did not disconnect NVIDIA.";
      return false;
    }
    return true;
  }

  std::vector<std::string> EnabledUnitLinks() const {
    std::vector<std::string> links;
    auto dirs = paths_.system_units_dirs;
    dirs.push_back(paths_.local_units_dir);
    for (const auto &dir : dirs) {
      const std::string link =
          JoinPath(JoinPath(dir, "display-manager.service.wants"), kUnitName);
      if (IsSymlink(link) && IsRegularFile(link))
        links.push_back(link);
    }
    return links;
  }

  bool BootEnabled() const { return !EnabledUnitLinks().empty(); }

  bool BootHasLsof(bool require_system_lsof = false) const {
    if (require_system_lsof)
      return !FindExecutable("lsof", paths_.boot_path).empty();
    const auto links = EnabledUnitLinks();
    if (links.empty())
      return !FindExecutable("lsof", paths_.boot_path).empty();
    for (const auto &link : links) {
      const std::string search_path = ParseUnitPath(link, paths_.boot_path);
      if (!FindExecutable("lsof", search_path).empty())
        return true;
    }
    return false;
  }

  bool CheckRootOwnedDir(const std::string &dir, std::string *error) const {
    if (!paths_.check_root_ownership)
      return true;
    struct stat st{};
    if (lstat(dir.c_str(), &st) != 0)
      return true;
    if (S_ISLNK(st.st_mode) || !S_ISDIR(st.st_mode) || st.st_uid != 0 ||
        (st.st_mode & 0022) != 0) {
      *error = "Boot support requires an administrator-controlled directory: " +
               dir + ".";
      return false;
    }
    return true;
  }

  bool CheckLocalPaths(std::string *error) const {
    std::set<std::string> checked;
    const std::vector<std::string> leaves = {
        Dirname(wants_link_path_), Dirname(target_sleep_hook_),
        Dirname(installed_helper_path_)};
    for (const auto &leaf : leaves) {
      std::string current = leaf;
      std::vector<std::string> ancestors;
      while (true) {
        ancestors.push_back(current);
        const std::string parent = Dirname(current);
        if (parent == current)
          break;
        current = parent;
      }
      for (auto it = ancestors.rbegin(); it != ancestors.rend(); ++it) {
        if (!checked.insert(*it).second)
          continue;
        if (!CheckRootOwnedDir(*it, error))
          return false;
      }
    }
    if (PathExists(unit_path_) && !HasOwnerMarker(unit_path_, false)) {
      *error = "Another installation owns " + unit_path_ + ".";
      return false;
    }
    if (PathExists(target_sleep_hook_) &&
        !HasOwnerMarker(target_sleep_hook_, true)) {
      *error = "Another installation owns " + target_sleep_hook_ + ".";
      return false;
    }
    if (IsSymlink(installed_helper_path_)) {
      *error = "Another installation owns " + installed_helper_path_ + ".";
      return false;
    }
    if (IsSymlink(wants_link_path_)) {
      std::string target;
      if (ReadLinkTarget(wants_link_path_, &target) &&
          target == std::string("../") + kUnitName) {
        return true;
      }
      *error = "Another installation owns " + wants_link_path_ + ".";
      return false;
    }
    if (PathExists(wants_link_path_)) {
      *error = "Another installation owns " + wants_link_path_ + ".";
      return false;
    }
    return true;
  }

  bool RemoveLegacySleepHookIfOwned() const {
    if (is_nixos_)
      return true;
    if (HasOwnerMarker(legacy_sleep_hook_, true))
      unlink(legacy_sleep_hook_.c_str());
    return true;
  }

  bool ReloadSystemd(std::string *error) const {
    if (paths_.reload_systemd)
      return paths_.reload_systemd(error);
    return ReloadSystemdDefault(paths_, error);
  }

  GraphicsResult HandleLiveFailure(
      const std::vector<std::pair<std::string, std::string>> &notified,
      const std::string &recovery, const std::string &reason) const {
    std::string selected, sel_err;
    if (!Selected(&selected, &sel_err) || selected != kModeHybrid) {
      return {kExitIncomplete,
              "Live graphics switch incomplete. " + reason + recovery};
    }
    std::vector<std::string> restore_errors;
    for (auto it = notified.rbegin(); it != notified.rend(); ++it) {
      int err = 0;
      if (!WriteFileDirect(JoinPath(it->first, "uevent"), it->second + "\n",
                           &err)) {
        restore_errors.push_back(std::strerror(err));
      }
    }
    if (!restore_errors.empty()) {
      std::ostringstream msg;
      msg << "Live graphics switch incomplete. Could not restore desktop devices: ";
      for (size_t i = 0; i < restore_errors.size(); ++i) {
        if (i > 0)
          msg << ", ";
        msg << restore_errors[i];
      }
      msg << recovery;
      return {kExitIncomplete, msg.str()};
    }
    return {kExitBlocked, "Live switch blocked: " + reason +
                              "\nTry again after releasing NVIDIA." + recovery};
  }

  GraphicsResult SetMode(const std::string &mode) const {
    const auto choices = Choices();
    if (choices.empty())
      return {kExitError, "The firmware does not expose graphics modes."};
    if (!HasChoice(choices, mode))
      return {kExitError, "The firmware does not advertise " + mode + "."};
    if (mode == kModeAuto) {
      return {kExitError,
              "Hybrid Auto can eject NVIDIA after an AC power change. Automatic switching is pending."};
    }
    std::string error;
    ScopedFd lock;
    if (!Lock(&error, &lock))
      return {kExitError, error};

    std::string selected;
    if (!Selected(&selected, &error))
      return {kExitError, error};
    if (mode == kModeIgpuOnly) {
      if (!CheckModel(&error))
        return {kExitError, error};
      if (selected != kModeHybrid && selected != kModeIgpuOnly) {
        return {kExitError,
                "Select Hybrid and restart before switching to iGPU-only."};
      }
      if (!Schedule(&error))
        return {kExitError, error};
      return {kExitOk,
              "iGPU-only is scheduled. Restart to disconnect NVIDIA before sign-in."};
    }

    std::string result = mode + " is already selected.";
    if (mode != selected) {
      if (selected == kModeIgpuOnly || selected == kModeAuto) {
        if (!CheckModel(&error))
          return {kExitError, error};
        const auto functions = NvidiaFunctions();
        if (!functions.empty()) {
          std::string gpu, audio;
          if (!CheckAttached(functions, &gpu, &audio, &error))
            return {kExitError, error};
        }
        if (!WriteAttr("igpumode", 0, &error))
          return {kExitError, error};
      }
      if (mode == kModeDiscrete || selected == kModeDiscrete) {
        if (!WriteGsync(mode == kModeHybrid ? 1 : 0, &error))
          return {kExitError, error};
        result = "Requested " + mode +
                 ". Restart to apply the display routing.";
      } else {
        result = "Hybrid is selected.";
      }
    }

    if (IsRegularFile(pending_path_)) {
      UnlinkIgnoreMissing(pending_path_);
      return {kExitOk, "Canceled the scheduled iGPU-only switch. " + result};
    }
    return {kExitOk, result};
  }

  GraphicsResult SwitchLive() const {
    if (Choices().empty())
      return {kExitError, "The firmware does not expose graphics modes."};
    std::string error;
    ScopedFd lock;
    if (!Lock(&error, &lock))
      return {kExitError, error};
    if (!CheckModel(&error))
      return {kExitError, error};
    std::string selected;
    if (!Selected(&selected, &error))
      return {kExitError, error};
    if (selected != kModeHybrid)
      return {kExitError, "Select Hybrid before trying a live switch."};
    if (!paths_.run_lsof &&
        FindExecutable("lsof", EffectiveSearchPath(paths_)).empty()) {
      return {kExitError,
              "Install lsof system-wide to check which processes have NVIDIA open."};
    }

    const bool fallback = BootEnabled() && BootHasLsof();
    if (fallback) {
      if (!Schedule(&error))
        return {kExitError, error};
    } else {
      UnlinkIgnoreMissing(pending_path_);
    }
    const std::string recovery =
        fallback ? " Integrated graphics is scheduled for restart." : "";

    std::vector<std::pair<std::string, std::string>> notified;
    std::string gpu, audio;
    std::vector<std::string> client_nodes;
    std::map<std::string, NodeId> client_ids;
    std::vector<std::string> drm_nodes;

    const bool prepared =
        CheckAttached(NvidiaFunctions(), &gpu, &audio, &error) &&
        ClientNodes(gpu, audio, &client_nodes, &error) &&
        ReadNodeIds(client_nodes, &client_ids, &error) &&
        CheckDisplayOutputs(gpu, &error) &&
        DrmNodes(gpu, &drm_nodes, &error) &&
        CheckLiveNodes(gpu, drm_nodes, &error);
    if (!prepared)
      return HandleLiveFailure(notified, recovery, error);

    std::vector<std::pair<std::string, std::string>> devices;
    for (const auto &node : drm_nodes)
      devices.emplace_back(node, "add");
    // ALSA announces a ready card with a change event after its controls exist.
    for (const auto &card : ListDir(JoinPath(audio, "sound"))) {
      if (MatchesPrefixDigits(Basename(card), "card"))
        devices.emplace_back(card, "change");
    }

    for (const auto &device : devices) {
      if (Cancelled())
        return HandleLiveFailure(notified, recovery,
                                 "The live graphics switch was canceled.");
      int err = 0;
      if (!WriteFileDirect(JoinPath(device.first, "uevent"), "remove\n", &err)) {
        return HandleLiveFailure(
            notified, recovery,
            "Could not release " + device.first + ": " + std::strerror(err));
      }
      notified.push_back(device);
    }

    // Give display and audio services time to release their handles.
    if (!SleepMs(paths_.live_release_wait_ms)) {
      return HandleLiveFailure(notified, recovery,
                               "The live graphics switch was canceled.");
    }
    if (!Detach(true, drm_nodes, &client_ids, &error))
      return HandleLiveFailure(notified, recovery, error);

    UnlinkIgnoreMissing(pending_path_);
    return {kExitOk, "NVIDIA graphics and audio are disconnected."};
  }

  GraphicsResult Apply() const {
    if (Choices().empty())
      return {kExitOk, ""};
    std::string error;
    ScopedFd lock;
    if (!Lock(&error, &lock))
      return {kExitError, error};
    std::string selected;
    if (!Selected(&selected, &error))
      return {kExitError, error};

    std::string trigger = paths_.apply_trigger_override;
    if (trigger.empty()) {
      const char *env_trigger = std::getenv("LEGION_GRAPHICS_APPLY_TRIGGER");
      if (env_trigger)
        trigger = env_trigger;
    }
    trigger = ToLower(Trim(trigger));

    if (IsRegularFile(pending_path_)) {
      std::string pending_boot_id, current_boot_id;
      if (!ReadTrimmed(pending_path_, &pending_boot_id) ||
          !ReadBootId(&current_boot_id, &error)) {
        return {kExitError,
                error.empty() ? "Could not read pending graphics request."
                              : error};
      }
      if (pending_boot_id == current_boot_id)
        return {kExitOk, "iGPU-only is scheduled for the next boot."};
      if (selected != kModeHybrid && selected != kModeIgpuOnly) {
        return {kExitError,
                "iGPU-only requires Hybrid. Select Hybrid and restart."};
      }
      if (!Detach(selected == kModeHybrid, {}, nullptr, &error))
        return {kExitError, error};
      UnlinkIgnoreMissing(pending_path_);
      return {kExitOk, "NVIDIA graphics and audio are disconnected."};
    }

    if (selected == kModeIgpuOnly) {
      if (!Detach(false, {}, nullptr, &error))
        return {kExitError, error};
      return {kExitOk, "NVIDIA graphics and audio are disconnected."};
    }

    if (selected == kModeHybrid && trigger == "boot" && AlwaysStartIgpuOnly()) {
      if (!Detach(true, {}, nullptr, &error))
        return {kExitError, error};
      return {kExitOk, "NVIDIA graphics and audio are disconnected."};
    }

    return {kExitOk,
            "The selected graphics mode does not need a startup disconnect."};
  }

  GraphicsResult ConfigureBootSupport(GraphicsBootAction action) const {
    std::string error;
    ScopedFd lock;
    if (!Lock(&error, &lock))
      return {kExitError, error};

    if (action == GraphicsBootAction::kEnable) {
      if (!CheckModel(&error))
        return {kExitError, error};
      if (!IsDirectory(paths_.systemd_runtime_dir))
        return {kExitError, "Graphics boot support requires systemd."};
      if (!BootHasLsof(true)) {
        return {kExitError,
                "Install lsof system-wide before enabling graphics boot support."};
      }
      if (!CheckLocalPaths(&error))
        return {kExitError, error};
      if (!CopyFileAtomic(paths_.self_exe_path, installed_helper_path_, 0755,
                          &error)) {
        return {kExitError, error};
      }
      if (!EnsureDirectory(Dirname(wants_link_path_), 0755, &error) ||
          !EnsureDirectory(Dirname(target_sleep_hook_), 0755, &error)) {
        return {kExitError, error};
      }
      const std::string unit_content =
          BuildUnitContent(installed_helper_path_, paths_);
      std::string existing_unit;
      if (!HasOwnerMarker(unit_path_, false) ||
          !ReadFile(unit_path_, &existing_unit) ||
          existing_unit != unit_content) {
        if (!WriteFileAtomic(unit_path_, unit_content, 0644, &error))
          return {kExitError, error};
      }
      if (!IsSymlink(wants_link_path_)) {
        if (symlink((std::string("../") + kUnitName).c_str(),
                    wants_link_path_.c_str()) != 0) {
          return {kExitError, "Could not enable " + wants_link_path_ + ": " +
                                  std::strerror(errno)};
        }
      }
      const std::string hook_content =
          BuildSleepHookContent(installed_helper_path_, paths_);
      std::string existing_hook;
      if (!HasOwnerMarker(target_sleep_hook_, true) ||
          !ReadFile(target_sleep_hook_, &existing_hook) ||
          existing_hook != hook_content) {
        if (!WriteFileAtomic(target_sleep_hook_, hook_content, 0755, &error))
          return {kExitError, error};
      }
      RemoveLegacySleepHookIfOwned();
    } else if (action == GraphicsBootAction::kDisable) {
      if (!CheckLocalPaths(&error))
        return {kExitError, error};
      if (HasOwnerMarker(unit_path_, false)) {
        if (IsSymlink(wants_link_path_))
          UnlinkIgnoreMissing(wants_link_path_);
        UnlinkIgnoreMissing(unit_path_);
        if (IsRegularFile(installed_helper_path_))
          UnlinkIgnoreMissing(installed_helper_path_);
      }
      if (HasOwnerMarker(target_sleep_hook_, true))
        UnlinkIgnoreMissing(target_sleep_hook_);
      RemoveLegacySleepHookIfOwned();
    }

    if (!BootEnabled()) {
      UnlinkIgnoreMissing(pending_path_);
      UnlinkIgnoreMissing(boot_default_path_);
    }

    if (!ReloadSystemd(&error))
      return {kExitError, error};
    return {kExitOk, ""};
  }

  GraphicsResult SetBootDefault(bool always_igpu_only) const {
    std::string error;
    ScopedFd lock;
    if (!Lock(&error, &lock))
      return {kExitError, error};
    if (always_igpu_only) {
      if (!CheckModel(&error))
        return {kExitError, error};
      if (!WriteFileAtomic(boot_default_path_, std::string(kModeIgpuOnly) + "\n",
                           0644, &error)) {
        return {kExitError, error};
      }
      return {kExitOk, "Always start in iGPU-only mode is enabled."};
    }
    UnlinkIgnoreMissing(boot_default_path_);
    return {kExitOk, "Always start in iGPU-only mode is disabled."};
  }

 private:
  GraphicsPaths paths_;
  std::string pending_path_;
  std::string boot_default_path_;
  std::string installed_helper_path_;
  std::string unit_path_;
  std::string wants_link_path_;
  bool is_nixos_;
  std::string target_sleep_hook_;
  std::string legacy_sleep_hook_;
};

}  // namespace

GraphicsResult SetGraphicsMode(const std::string &mode,
                               const GraphicsPaths &paths) {
  return GraphicsManager(paths).SetMode(mode);
}

GraphicsResult SwitchIntegratedLive(const GraphicsPaths &paths) {
  return GraphicsManager(paths).SwitchLive();
}

GraphicsResult ApplyGraphicsMode(const GraphicsPaths &paths) {
  return GraphicsManager(paths).Apply();
}

GraphicsResult ConfigureGraphicsBootSupport(GraphicsBootAction action,
                                            const GraphicsPaths &paths) {
  return GraphicsManager(paths).ConfigureBootSupport(action);
}

GraphicsResult SetGraphicsBootDefault(bool always_igpu_only,
                                      const GraphicsPaths &paths) {
  return GraphicsManager(paths).SetBootDefault(always_igpu_only);
}

}  // namespace legion_control
