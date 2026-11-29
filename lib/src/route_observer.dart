import 'package:flutter/widgets.dart';

import 'client.dart';

class PeriscopiqRouteObserver extends NavigatorObserver {
  PeriscopiqRouteObserver({
    required this.client,
    this.routeViews = const {},
    this.defaultView = 'page.route',
  });

  final Periscopiq client;
  final Map<String, String> routeViews;
  final String defaultView;
  String? _lastView;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _record(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (previousRoute != null) _record(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute != null) _record(newRoute);
  }

  void _record(Route<dynamic> route) {
    final viewName = routeViews[route.settings.name] ?? defaultView;
    if (viewName == _lastView) return;
    _lastView = viewName;
    client.view(viewName);
  }
}
