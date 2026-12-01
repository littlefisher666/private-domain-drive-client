import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 传输保活平台适配层：存在活跃传输任务时在 Android 上以前台服务保活
/// 进程并挂常驻进度通知。传输调度层只感知该抽象接口，
/// `Platform.isAndroid` 判断收敛在本文件内，其余平台为 no-op。
abstract class TransferKeepaliveService {
  const TransferKeepaliveService();

  /// 幂等推送传输队列活跃状态与进度摘要：
  /// 空闲转活跃时启动前台服务、活跃期间节流更新通知、
  /// 活跃转空闲时立即停止服务。活跃状态切换不节流。
  Future<void> sync({required bool active, TransferProgressSummary? summary});

  /// Android 13+ 首次发起传输前请求通知权限；每个应用会话内仅请求一次。
  /// 拒绝授权不影响传输与前台服务，仅通知不展示。
  Future<void> requestNotificationPermissionIfNeeded();
}

/// 传输队列进度摘要：剩余任务数（进行中 + 等待中）、当前批次已完成/
/// 总任务数与按文件数计的本批次完成百分比；附本批次字节口径进度与
/// 运行中任务汇总速度，供通知做数量/字节双视角展示。
class TransferProgressSummary {
  const TransferProgressSummary({
    required this.remainingCount,
    required this.completedCount,
    required this.totalCount,
    required this.percent,
    this.transferredBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
  });

  final int remainingCount;
  final int completedCount;
  final int totalCount;
  final int percent;

  /// 本批次已传输字节：已结算任务字节 + 运行中任务当前已传输字节。
  final int transferredBytes;

  /// 本批次已登记的任务总字节；存在未知大小任务时不计入，可能偏小。
  final int totalBytes;

  /// 运行中任务速度汇总（字节/秒），无运行中任务或暂无速率时为 0。
  final double bytesPerSecond;

  /// 字节口径完成百分比；总字节不可知（0）时回退按文件数计的百分比。
  int get bytePercent {
    if (totalBytes <= 0) return percent;
    return ((transferredBytes / totalBytes) * 100).round().clamp(0, 100);
  }

  @override
  bool operator ==(Object other) =>
      other is TransferProgressSummary &&
      other.remainingCount == remainingCount &&
      other.completedCount == completedCount &&
      other.totalCount == totalCount &&
      other.percent == percent &&
      other.transferredBytes == transferredBytes &&
      other.totalBytes == totalBytes &&
      other.bytesPerSecond == bytesPerSecond;

  @override
  int get hashCode => Object.hash(remainingCount, completedCount, totalCount,
      percent, transferredBytes, totalBytes, bytesPerSecond);
}

/// 胶囊短文本轮换周期：每个视角各展示约 4 秒。
const Duration transferCapsuleRotationPeriod = Duration(seconds: 4);

/// 胶囊短文本轮换：按 [epochMs]（任意单调毫秒时钟，如墙钟）与轮换周期
/// 在 [views] 间循环。胶囊区域宽度由系统模板固定，单段文本必须足够短，
/// 因此数量、字节、速度各占一个视角轮换展示，而不是拼接在同一段里。
String transferCapsuleText(
  List<String> views,
  int epochMs, {
  Duration period = transferCapsuleRotationPeriod,
}) {
  if (views.isEmpty) return '';
  final periodMs = period.inMilliseconds;
  if (periodMs <= 0) return views.first;
  return views[(epochMs ~/ periodMs) % views.length];
}

/// 紧凑字节文案（通知场景无空格分隔，与传输中心展示格式区分）：
/// 1023B → `1023B`、523KB → `523KB`、12.5MB → `12.5MB`、8.5GB → `8.5GB`。
String formatKeepaliveBytes(int bytes) {
  if (bytes < 1024) return '${bytes}B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${_compactUnit(kb)}KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${_compactUnit(mb)}MB';
  return '${_compactUnit(mb / 1024)}GB';
}

/// 汇总速度文案；无有效速度（0 或负数）时返回 null，由调用方决定省略。
String? formatKeepaliveSpeed(double bytesPerSecond) {
  if (bytesPerSecond <= 0) return null;
  return '${formatKeepaliveBytes(bytesPerSecond.round())}/s';
}

String _compactUnit(double value) =>
    value >= 100 ? value.round().toString() : value.toStringAsFixed(1);

/// 通知栏正文：数量、字节与速度全量展示（如
/// `已完成 3/8 · 1.2GB/8.5GB · 12.5MB/s`）。
String transferNotificationText(TransferProgressSummary summary) {
  final buffer =
      StringBuffer('已完成 ${summary.completedCount}/${summary.totalCount}');
  if (summary.totalBytes > 0) {
    buffer.write(
        ' · ${formatKeepaliveBytes(summary.transferredBytes)}/${formatKeepaliveBytes(summary.totalBytes)}');
  }
  final speed = formatKeepaliveSpeed(summary.bytesPerSecond);
  if (speed != null) buffer.write(' · $speed');
  return buffer.toString();
}

/// 胶囊数量视角：`3/8`（不含速度，保证在胶囊窄区域内完整显示）。
String transferCapsuleCountView(TransferProgressSummary summary) =>
    '${summary.completedCount}/${summary.totalCount}';

/// 胶囊字节视角：`45%`（字节口径不可知时回退数量口径百分比）。
String transferCapsuleByteView(TransferProgressSummary summary) =>
    '${summary.bytePercent}%';

/// 胶囊速度视角：`12.5MB/s`；无有效速度时返回 null（不参与轮换）。
String? transferCapsuleSpeedView(TransferProgressSummary summary) =>
    formatKeepaliveSpeed(summary.bytesPerSecond);

/// 非 Android 平台的空实现，macOS 传输行为不受任何影响。
class NoopTransferKeepaliveService extends TransferKeepaliveService {
  const NoopTransferKeepaliveService();

  @override
  Future<void> sync({required bool active, TransferProgressSummary? summary}) async {}

  @override
  Future<void> requestNotificationPermissionIfNeeded() async {}
}

/// 平台分支工厂：Android 走 MethodChannel 前台服务实现，其余平台 no-op。
TransferKeepaliveService createTransferKeepaliveService({bool? isAndroid}) {
  final android = isAndroid ?? Platform.isAndroid;
  return android
      ? AndroidTransferKeepaliveService()
      : const NoopTransferKeepaliveService();
}

/// 进度通知节流：内容变化且距上次更新不短于 [minInterval] 才允许更新。
/// 时钟可注入，便于用假时钟做单测。
class TransferNotificationThrottle {
  TransferNotificationThrottle({
    this.minInterval = const Duration(seconds: 1),
    Duration Function()? clock,
  }) : _clock = clock ?? _defaultClock {
    _origin = _clock();
  }

  static Duration _defaultClock() => DateTime.now().difference(_epoch);

  static final DateTime _epoch = DateTime.now();

  final Duration minInterval;
  final Duration Function() _clock;
  late Duration _origin;
  Duration? _lastUpdateAt;
  String? _lastKey;

  /// 内容未变化或处于节流窗口内时返回 false，否则记录并放行。
  bool shouldUpdate(String key) {
    if (key == _lastKey) return false;
    final elapsed = _clock() - _origin;
    final last = _lastUpdateAt;
    if (last != null && elapsed - last < minInterval) return false;
    _lastUpdateAt = elapsed;
    _lastKey = key;
    return true;
  }

  /// 服务启动/停止时重置：下次活跃首次推送不节流。
  void reset() {
    _lastUpdateAt = null;
    _lastKey = null;
  }
}

class AndroidTransferKeepaliveService extends TransferKeepaliveService {
  AndroidTransferKeepaliveService();

  static const _channel =
      MethodChannel('private_domain_drive/transfer_keepalive');

  bool _permissionRequested = false;
  bool _serviceRunning = false;
  final TransferNotificationThrottle _throttle = TransferNotificationThrottle();

  @override
  Future<void> sync({required bool active, TransferProgressSummary? summary}) async {
    try {
      if (active) {
        // 通知内容三件套：正文（数量+字节+速度全量）、胶囊轮换短文本、
        // 字节口径进度百分比。胶囊窄区域放不下拼接文案，短文本按
        // 数量/字节/速度三视角轮换（速度不可用时回退双视角）。
        final text = summary != null
            ? transferNotificationText(summary)
            : '正在传输';
        final short = summary != null
            ? transferCapsuleText(
                <String>[
                  transferCapsuleCountView(summary),
                  transferCapsuleByteView(summary),
                  if (transferCapsuleSpeedView(summary)
                      case final String speed)
                    speed,
                ],
                DateTime.now().millisecondsSinceEpoch,
              )
            : text;
        final payload = <String, Object?>{
          'text': text,
          'short': short,
          'progress': summary?.bytePercent ?? 0,
        };
        if (!_serviceRunning) {
          await _channel.invokeMethod<void>('start', payload);
          _serviceRunning = true;
          _throttle.reset();
        } else if (summary != null && _throttle.shouldUpdate('$short|$text')) {
          await _channel.invokeMethod<void>('update', payload);
        }
      } else if (_serviceRunning) {
        // 队列由活跃转空闲：先停止服务移除常驻通知，原生端随后以完成
        // 渠道弹出「传输完成」悬浮横幅。
        await _channel.invokeMethod<void>('stop', <String, Object?>{
          'completed': true,
        });
        _serviceRunning = false;
        _throttle.reset();
      }
    } on PlatformException catch (error) {
      debugPrint('[传输保活] 前台服务操作失败：${error.code} ${error.message}');
    } on MissingPluginException {
      debugPrint('[传输保活] 原生端未实现 transfer_keepalive 通道');
    }
  }

  @override
  Future<void> requestNotificationPermissionIfNeeded() async {
    if (_permissionRequested) return;
    _permissionRequested = true;
    try {
      await _channel.invokeMethod<void>('requestNotificationPermission');
    } on PlatformException catch (error) {
      debugPrint('[传输保活] 通知权限请求失败：${error.code} ${error.message}');
    } on MissingPluginException {
      debugPrint('[传输保活] 原生端未实现 transfer_keepalive 通道');
    }
  }
}
