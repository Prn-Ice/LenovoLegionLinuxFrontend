# Dashboard readings

Legion pauses display readings when the desktop reports the window as hidden or you close it to the
tray. Reopening refreshes the readings. To keep a history of fan
speeds, temperatures, and other available sensors, enable **Settings → Telemetry
→ Record telemetry in the background**. Legion then records a sample every
30 seconds while it is running. Background recording defaults to off.

Choose readings under **Settings → Dashboard readings**. The app saves each
choice and restores it on launch. Available readings are shown by default,
except **System temperature**, which starts off. Saved choices take precedence
over these defaults. Missing or unsupported readings stay hidden. A measured 0%
remains visible.

Battery status appears in the sidebar and on the Battery page, rather than
repeating it beneath the dashboard usage bars. System temperature comes from
a system/ACPI hwmon sensor, not the CPU temperature reader. Enable it in Settings
if you want that additional reading.

CPU, integrated GPU (iGPU), and discrete GPU (dGPU) usage have separate rows.
The two GPU temperatures also appear separately. A missing GPU reading never
uses a measurement from the other GPU.

Fan RPM updates on each sensor poll. The app reads the power profile and fan
limits when first displayed and refreshes them after Linux reports a profile
change, including a change made with Fn+Q. Repeated firmware reads of these
settings can keep the NVIDIA GPU awake on a hybrid laptop.

## Sources and support

- **CPU usage:** samples of `/proc/stat`, collected by the existing CPU reader.
- **AMD iGPU usage:** the driver's `gpu_busy_percent` in the identified APU's
  DRM device directory. Its temperature comes from the same device's `amdgpu`
  hwmon directory. The app recognizes the kernel's `gpu_metrics` format 2 and 3
  APU layouts. Other layouts, unreadable metrics, and ambiguous multiple-APU
  configurations stay hidden rather than guessing which GPU is integrated.
- **NVIDIA dGPU readings** come from a single `nvidia-smi` query to the
  display controller's PCI address. When usage reaches zero or the driver
  cannot report it, the dashboard keeps the last sample while the GPU is awake.
  The app waits at least 30 seconds before querying again so the GPU can
  sleep. A longer kernel autosuspend delay extends the wait. Every 30 seconds,
  history saves the last sample that showed GPU usage and the time it was taken.
  If only idle or unknown usage was measured, history saves the last sample.
  An interval without a measurement stays empty. While the GPU sleeps, the app
  checks its power state in sysfs. Readings return when the app sees it wake.
  Systems with multiple
  NVIDIA display controllers omit these readings.
- **Intel iGPU and other discrete GPU drivers:** usage is not supported yet.

AMD's firmware computes the usage percentage from GPU activity. We use its
device-wide reading rather than adding process counters, which can omit work
from processes the app cannot inspect. See the kernel's
[AMDGPU sysfs documentation](https://docs.kernel.org/gpu/amdgpu/thermal.html)
and [GPU metrics layouts](https://github.com/torvalds/linux/blob/master/drivers/gpu/drm/amd/include/kgd_pp_interface.h).

## Temperature history

Older `gpuTempC` history can contain either GPU's temperature. The GPU
page now uses an explicitly attributed `dgpuTempC` field, so those older samples
do not appear in its temperature chart. Existing records remain readable. CSV
exports append `dgpu_temp_c`; earlier columns retain their meaning and order.

## Process lists

The GPU page shows processes for the selected GPU card. When the user's systemd
session supplies an application or service description, the row shows it above
the process name. Helpers can share the same description. The PID identifies
the individual process.

- **Discrete GPU** lists processes with NVIDIA display, rendering, or
  GPU-specific driver devices open. The app matches the GPU's device paths
  against file descriptor links in procfs. Reading the links leaves the devices
  closed to the app. Linux permissions limit which processes appear, and a
  process can keep a device open while the GPU sleeps.
- **Integrated GPU:** the kernel's DRM client statistics in
  `/proc/<pid>/fdinfo`, matched to the APU's PCI address with `drm-pdev`. Only
  processes this user can inspect appear. Kernels that do not name the GPU for
  DRM clients show an unavailable message instead of an empty list. The app
  reuses each GPU's scan for 15 seconds to limit the cost of polling.

## Check the feature

1. Open the Dashboard on a supported AMD/NVIDIA hybrid laptop. Expect separate
   CPU, iGPU, and dGPU usage rows when their drivers provide readings.
2. Turn off **iGPU usage** in **Settings → Dashboard readings**. Return to the
   Dashboard: that row should be hidden while the other selected readings remain.
3. Close and reopen the app. The iGPU usage row should remain hidden.
4. Re-enable the row. It should return when the driver provides a reading.
5. Leave the Dashboard open and run a workload on the NVIDIA GPU. Expect
   usage, clocks, temperature, and other supported readings. Stop the workload.
   When the GPU suspends, its readings should disappear while CPU and iGPU
   updates continue. Start the workload again. Its readings should return.
6. Open the GPU page on a hybrid laptop. Switch between **Discrete GPU** and
   **Integrated GPU**. Each view shows that card's temperature history and
   process list.
7. Switch to iGPU-only and reboot. Expect the integrated card without the NVIDIA
   controls. When the discrete GPU reports an inactive runtime state, expect its
   status tag to read **Inactive**.
