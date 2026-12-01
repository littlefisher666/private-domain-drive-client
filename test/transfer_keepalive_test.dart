import 'package:flutter_test/flutter_test.dart';
import 'package:private_domain_drive_client/shared/transfer_keepalive.dart';

void main() {
  group('TransferNotificationThrottle', () {
    test('首次推送不节流', () {
      var now = Duration.zero;
      final throttle = TransferNotificationThrottle(clock: () => now);

      expect(throttle.shouldUpdate('2:0'), isTrue);
    });

    test('节流窗口内的进度更新被丢弃', () {
      var now = Duration.zero;
      final throttle = TransferNotificationThrottle(clock: () => now);

      expect(throttle.shouldUpdate('1:0'), isTrue);
      now = const Duration(milliseconds: 500);
      expect(throttle.shouldUpdate('1:30'), isFalse);
      now = const Duration(milliseconds: 999);
      expect(throttle.shouldUpdate('1:45'), isFalse);
    });

    test('超过最短间隔且内容变化时放行', () {
      var now = Duration.zero;
      final throttle = TransferNotificationThrottle(clock: () => now);

      expect(throttle.shouldUpdate('1:0'), isTrue);
      now = const Duration(seconds: 1);
      expect(throttle.shouldUpdate('1:60'), isTrue);
    });

    test('内容未变化时不更新', () {
      var now = Duration.zero;
      final throttle = TransferNotificationThrottle(clock: () => now);

      expect(throttle.shouldUpdate('5:45'), isTrue);
      now = const Duration(seconds: 5);
      expect(throttle.shouldUpdate('5:45'), isFalse);
    });

    test('reset 后首次推送不节流', () {
      var now = Duration.zero;
      final throttle = TransferNotificationThrottle(clock: () => now);

      expect(throttle.shouldUpdate('1:0'), isTrue);
      throttle.reset();
      expect(throttle.shouldUpdate('1:10'), isTrue);
    });
  });

  group('传输通知文案', () {
    test('formatKeepaliveBytes 紧凑分级展示', () {
      expect(formatKeepaliveBytes(999), '999B');
      expect(formatKeepaliveBytes(1024), '1.0KB');
      expect(formatKeepaliveBytes(523 * 1024), '523KB');
      expect(formatKeepaliveBytes(12 * 1024 * 1024 + 524288), '12.5MB');
      expect(formatKeepaliveBytes((8.5 * 1024 * 1024 * 1024).round()), '8.5GB');
    });

    test('formatKeepaliveSpeed 无有效速度时省略', () {
      expect(formatKeepaliveSpeed(0), isNull);
      expect(formatKeepaliveSpeed(-1), isNull);
      expect(formatKeepaliveSpeed(12.5 * 1024 * 1024), '12.5MB/s');
    });

    test('transferCapsuleText 按周期在视角列表间循环', () {
      const period = Duration(seconds: 4);
      const views = <String>['数量', '字节', '速度'];
      // 0–3999ms 第一视角，4000–7999ms 第二视角，12000ms 起回到第一视角。
      expect(transferCapsuleText(views, 0, period: period), '数量');
      expect(transferCapsuleText(views, 3999, period: period), '数量');
      expect(transferCapsuleText(views, 4000, period: period), '字节');
      expect(transferCapsuleText(views, 7999, period: period), '字节');
      expect(transferCapsuleText(views, 8000, period: period), '速度');
      expect(transferCapsuleText(views, 12000, period: period), '数量');
      // 非法周期回退第一视角，不抛错。
      expect(transferCapsuleText(views, 5000, period: Duration.zero), '数量');
      // 空列表安全返回空串。
      expect(transferCapsuleText(const <String>[], 5000, period: period), '');
    });

    test('transferNotificationText 全量展示数量、字节与速度', () {
      const summary = TransferProgressSummary(
        remainingCount: 5,
        completedCount: 3,
        totalCount: 8,
        percent: 37,
        transferredBytes: 1288490189,
        totalBytes: 9126805504,
        bytesPerSecond: 12.5 * 1024 * 1024,
      );
      expect(transferNotificationText(summary),
          '已完成 3/8 · 1.2GB/8.5GB · 12.5MB/s');
    });

    test('transferNotificationText 按可用信息省略字节或速度', () {
      const noBytes = TransferProgressSummary(
          remainingCount: 1, completedCount: 0, totalCount: 1, percent: 0);
      expect(transferNotificationText(noBytes), '已完成 0/1');

      const noSpeed = TransferProgressSummary(
          remainingCount: 1,
          completedCount: 0,
          totalCount: 1,
          percent: 0,
          transferredBytes: 100,
          totalBytes: 200);
      expect(transferNotificationText(noSpeed), '已完成 0/1 · 100B/200B');
    });

    test('胶囊三视角文案与 bytePercent 回退', () {
      const summary = TransferProgressSummary(
        remainingCount: 5,
        completedCount: 3,
        totalCount: 8,
        percent: 37,
        transferredBytes: 460 * 1024 * 1024,
        totalBytes: 1024 * 1024 * 1024,
        bytesPerSecond: 12.5 * 1024 * 1024,
      );
      // 各视角独立成段，保证在胶囊窄区域内完整显示。
      expect(transferCapsuleCountView(summary), '3/8');
      expect(transferCapsuleByteView(summary), '45%');
      expect(transferCapsuleSpeedView(summary), '12.5MB/s');
      expect(summary.bytePercent, 45);

      // 总字节不可知时字节视角回退文件数口径；速度缺失时不参与轮换。
      const unknown = TransferProgressSummary(
          remainingCount: 5, completedCount: 3, totalCount: 8, percent: 37);
      expect(unknown.bytePercent, 37);
      expect(transferCapsuleByteView(unknown), '37%');
      expect(transferCapsuleCountView(unknown), '3/8');
      expect(transferCapsuleSpeedView(unknown), isNull);
    });
  });

  group('createTransferKeepaliveService', () {
    test('非 Android 平台返回 no-op 实现', () {
      final service = createTransferKeepaliveService(isAndroid: false);
      expect(service, isA<NoopTransferKeepaliveService>());
    });

    test('Android 平台返回前台服务实现', () {
      final service = createTransferKeepaliveService(isAndroid: true);
      expect(service, isA<AndroidTransferKeepaliveService>());
    });
  });

  group('NoopTransferKeepaliveService', () {
    test('sync 与权限请求均可安全空转', () async {
      const service = NoopTransferKeepaliveService();

      await service.sync(
        active: true,
        summary: const TransferProgressSummary(
            remainingCount: 1, completedCount: 0, totalCount: 1, percent: 0),
      );
      await service.sync(active: false);
      await service.requestNotificationPermissionIfNeeded();
    });
  });
}
