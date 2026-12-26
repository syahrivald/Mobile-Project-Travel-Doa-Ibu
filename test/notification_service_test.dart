import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:mobile_project_doa_ibu/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('A-71: payload notifikasi saat cold start diteruskan ke callback', () async {
    final service = NotificationService.instance;
    service.launchDetailsOverride = () async => const NotificationAppLaunchDetails(
          true,
          notificationResponse: NotificationResponse(
            notificationResponseType: NotificationResponseType.selectedNotification,
            id: 1,
            payload: 'sos:8',
          ),
        );
    addTearDown(() => service.launchDetailsOverride = null);

    expect(await service.initialTapPayload(), 'sos:8');

    service.launchDetailsOverride = () async => const NotificationAppLaunchDetails(false);
    expect(await service.initialTapPayload(), isNull);
  });
}
