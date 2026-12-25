import 'package:command/src/binding/app_binding.dart';
import 'package:command/core/core.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/call_audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import 'src/pages/splash/splash_page.dart';
import 'src/home/home_page.dart';
import 'src/config/config_page.dart';
import 'src/welcome/welcome_page.dart';
import 'src/remote_input/presenter_page.dart';
import 'src/remote_input/trackpad_page.dart';
import 'src/messages/sms_inbox_page.dart';

export 'src/services/android_background_bridge.dart'
    show commandBackgroundEntryPoint;

SemanticsHandle? _webSemanticsHandle;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    _webSemanticsHandle ??= SemanticsBinding.instance.ensureSemantics();
  }
  // Carrega o tema antes do primeiro frame para não piscar o padrão.
  await ThemeController.instance.load();
  await AppLanguage.load();
  await BiometricGuardService.instance.load();
  await CallAudioService.instance.load();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return CommandAppConfig(
      title: 'Command',
      bindings: AppBinding(),
      pageBuilders: [
        FlutterGetItPageBuilder(page: (_) => const SplashPage(), path: '/'),
        FlutterGetItPageBuilder(page: (_) => const HomePage(), path: '/home'),
        FlutterGetItPageBuilder(
          page: (_) => const ConfigPage(),
          path: '/config',
        ),
        FlutterGetItPageBuilder(
          page: (_) => const WelcomePage(),
          path: '/welcome',
        ),
        FlutterGetItPageBuilder(
          page: (_) => const TrackpadPage(),
          path: '/trackpad',
        ),
        FlutterGetItPageBuilder(
          page: (_) => const PresenterPage(),
          path: '/presenter',
        ),
        FlutterGetItPageBuilder(
          page: (_) => const SmsInboxPage(),
          path: '/messages',
        ),
      ],
    );
  }
}
