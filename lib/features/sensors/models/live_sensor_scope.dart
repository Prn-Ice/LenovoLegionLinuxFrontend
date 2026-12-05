/// Selects the live sensor subset polled for the active page.
enum LiveSensorScope {
  /// Dashboard: all CPU, fan, temperature, battery, iGPU, and dGPU readings.
  full,

  /// Power page: average CPU clock and package power only.
  cpuPower,

  /// Fans page: CPU temperature, fan speeds and limits, and GPU temperatures.
  fans,

  /// GPU page: integrated and discrete GPU telemetry.
  gpu,
}
