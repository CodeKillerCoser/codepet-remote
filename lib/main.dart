import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app/codepet_remote_app.dart';
import 'app/channel_preferences.dart';
import 'app/app_notifications.dart';
import 'diagnostics/app_log.dart';

Future<void> main() async {
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(
        const ['Orca'],
        await rootBundle.loadString('third_party/orca/LICENSE'),
      );
    });
    await AppLog.initialize();
    final log = AppLog.named('uncaught');
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      log.severe(
        'Uncaught Flutter framework error',
        error: details.exception,
        stackTrace: details.stack,
      );
    };
    PlatformDispatcher.instance.onError = (error, stackTrace) {
      log.severe(
        'Uncaught platform dispatcher error',
        error: error,
        stackTrace: stackTrace,
      );
      return true;
    };
    final webRtcEnabled = await ChannelPreferences.loadWebRtcEnabled();
      final signalingService = await ChannelPreferences.loadSignalingService();
      AppNotifications? notifications;
    try {
      notifications = await AppNotifications.create();
    } catch (error, stack) {
        log.warning(
          'Notifications unavailable', error: error, stackTrace: stack,
        );
      }
      runApp(
        CodePetRemoteApp(
          webRtcEnabled: webRtcEnabled, notifications: notifications,
          signalingService: signalingService,
        ),
      );
    }, (error, stackTrace) {
    AppLog.named('uncaught').severe(
      'Uncaught asynchronous error',
      error: error,
      stackTrace: stackTrace,
    );
  });
}
