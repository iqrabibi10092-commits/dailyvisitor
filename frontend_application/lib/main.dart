import 'dart:async';
import 'package:flutter/material.dart';
//import 'package:frontend_application/screens/signup_screen.dart';
import 'screens/login_screen.dart';
import 'services/app_clock_service.dart';
import 'services/offline_map_service.dart';
//import 'screens/provider/provider_service_setup.dart';
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Automatically initialize preloaded Punjab offline MBTiles in app-private storage
  unawaited(OfflineMapService.instance.ensureInitialized());
  // Initialize and keep shared App Date & Time synchronized
  unawaited(AppClockService.instance.fetchFromServer());
  AppClockService.instance.startAutoSync();
  runApp(const MyApp());
}


class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,

      // First screen when app starts
      home: const LoginScreen(),
    );
  }
}

// import 'package:flutter/material.dart';

// import 'screens/provider/provider_service_setup.dart';

// void main() {
//   runApp(const MyApp());
// }

// class MyApp extends StatelessWidget {
//   const MyApp({super.key});

//   @override
//   Widget build(BuildContext context) {
//     return MaterialApp(
//       debugShowCheckedModeBanner: false,

//       // First screen when app starts
//       home: const ProviderServiceSetup(),
//     );
//   }
// }

// import 'package:flutter/material.dart';

// import 'screens/login_screen.dart';

// void main() {
//   runApp(const DailyVisitorApp());
// }

// class DailyVisitorApp extends StatelessWidget {
//   const DailyVisitorApp({super.key});

//   @override
//   Widget build(BuildContext context) {
//     return MaterialApp(
//       debugShowCheckedModeBanner: false,

//       title: "Daily Visitor",

//       theme: ThemeData(
//         primaryColor: const Color(0xFF2196F3),
//         colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2196F3)),
//       ),

//       home: LoginScreen(),
//     );
//   }
// }
