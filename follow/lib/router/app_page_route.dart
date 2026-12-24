import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';

/// Page route used for every screen without a transition of its own.
///
/// auto_route's built-in routes look the theme up through the standalone
/// `material_ui` package. The app is themed by `package:flutter/material.dart`,
/// so they would miss it and cross-fade over the default light surface, which
/// flashes white in dark mode. This route reads the app theme instead.
class AppPageRoute<T> extends PageRoute<T>
    with MaterialRouteTransitionMixin<T> {
  AppPageRoute({required AutoRoutePage<T> page})
    : super(settings: page, allowSnapshotting: page.allowSnapshotting);

  AutoRoutePage<T> get _page => settings as AutoRoutePage<T>;

  @override
  void install() {
    super.install();
    _page.routeData.setAnimation(animation);
  }

  @override
  Widget buildContent(BuildContext context) => _page.buildPage(context);

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  String get debugLabel => '${super.debugLabel}(${_page.name})';
}

Route<T> buildAppPageRoute<T>(
  BuildContext context,
  Widget child,
  AutoRoutePage<T> page,
) => AppPageRoute<T>(page: page);
