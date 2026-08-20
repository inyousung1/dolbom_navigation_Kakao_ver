import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/route_info.dart';
import '../../features/auth/presentation/pages/login_page.dart';
import '../../features/splash/presentation/pages/db_loading_page.dart';
import '../../features/home/presentation/pages/home_page.dart';
import '../../features/search/presentation/pages/search_page.dart';
import '../../features/route/presentation/pages/route_selection_page.dart';
import '../../features/navigation/presentation/pages/navigation_page.dart';
import '../../features/settings/presentation/pages/settings_page.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        name: 'login',
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: '/loading',
        name: 'dbLoading',
        builder: (context, state) => const DbLoadingPage(),
      ),
      GoRoute(
        path: '/home',
        name: 'home',
        builder: (context, state) => const HomePage(),
      ),
      GoRoute(
        path: '/search',
        name: 'search',
        builder: (context, state) => const SearchPage(),
      ),
      GoRoute(
        path: '/route-selection',
        name: 'routeSelection',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>?;
          return RouteSelectionPage(
            startLat: extra?['startLat'] as double? ?? 0,
            startLng: extra?['startLng'] as double? ?? 0,
            endLat: extra?['endLat'] as double? ?? 0,
            endLng: extra?['endLng'] as double? ?? 0,
            destinationName: extra?['destinationName'] as String? ?? '',
          );
        },
      ),
      GoRoute(
        path: '/navigation',
        name: 'navigation',
        builder: (context, state) {
          // 폴리라인·방지턱을 쓰려면 RouteInfo 전체가 필요하다.
          // extra는 {routeInfo, simulationMode} 형태의 Map이다.
          final extra = state.extra;
          if (extra is! Map) return const HomePage(); // 잘못된 접근
          final routeInfo = extra['routeInfo'];
          if (routeInfo is! RouteInfo) return const HomePage();
          return NavigationPage(
            routeInfo: routeInfo,
            simulationMode: extra['simulationMode'] as bool? ?? false,
          );
        },
      ),
      GoRoute(
        path: '/settings',
        name: 'settings',
        builder: (context, state) => const SettingsPage(),
      ),
    ],
  );
});
