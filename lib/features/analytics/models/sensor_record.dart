import 'package:hive_ce/hive.dart';

part 'sensor_record.g.dart';

@HiveType(typeId: 1)
class SensorRecord extends HiveObject {
  SensorRecord({
    required this.timestamp,
    this.fan1Rpm,
    this.fan2Rpm,
    this.fan3Rpm,
    this.cpuTempC,
    this.gpuTempC,
    this.batteryPercent,
    this.batteryPowerDrawW,
    this.batteryTempC,
    this.gpuUtilPercent,
    this.gpuPowerDrawW,
    this.dgpuTempC,
    this.dgpuSampledAt,
    this.igpuTempC,
    this.igpuUtilPercent,
  });

  @HiveField(0)
  DateTime timestamp;

  @HiveField(1)
  int? fan1Rpm;

  @HiveField(2)
  int? fan2Rpm;

  @HiveField(11)
  int? fan3Rpm;

  @HiveField(3)
  double? cpuTempC;

  @HiveField(4)
  double? gpuTempC;

  @HiveField(5)
  int? batteryPercent;

  @HiveField(6)
  double? batteryPowerDrawW;

  @HiveField(7)
  double? batteryTempC;

  @HiveField(8)
  double? gpuUtilPercent;

  @HiveField(9)
  double? gpuPowerDrawW;

  // Older gpuTempC records may describe either GPU. Only this field is used
  // for discrete GPU temperature history.
  @HiveField(10)
  double? dgpuTempC;

  @HiveField(14)
  DateTime? dgpuSampledAt;

  @HiveField(12)
  double? igpuTempC;

  @HiveField(13)
  double? igpuUtilPercent;
}
