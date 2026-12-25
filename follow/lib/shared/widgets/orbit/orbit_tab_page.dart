import 'package:flutter/material.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/shared/widgets/orbit/orbit_header_actions.dart';
import 'package:follow/shared/widgets/orbit/record_shelf.dart';

/// One of the main pages on phones, with its content on a few tabs.
class OrbitTabPage extends StatelessWidget {
  const OrbitTabPage({
    super.key,
    required this.title,
    required this.tabs,
    this.actions = const [],
  });

  final String title;
  final List<({String label, Widget child})> tabs;

  /// Buttons before the ring in the header.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.followTokens;
    final textTheme = Theme.of(context).textTheme;
    final tabStyle = textTheme.titleMedium?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w500,
    );
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        backgroundColor: tokens.background,
        body: SafeArea(
          // The lists run on behind the dock.
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OrbitPageHeader(title: title, actions: actions),
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: const EdgeInsets.only(left: recordShelfPadding - 14),
                labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                indicator: const BoxDecoration(),
                dividerColor: Colors.transparent,
                labelColor: tokens.brandPrimary,
                unselectedLabelColor: tokens.textSecondary,
                labelStyle: tabStyle,
                unselectedLabelStyle: tabStyle,
                tabs: [
                  for (final tab in tabs) Tab(height: 48, text: tab.label),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    for (final tab in tabs) _KeepAlive(child: tab.child),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The title of a main page, with the way to the player and to search.
class OrbitPageHeader extends StatelessWidget {
  const OrbitPageHeader({
    super.key,
    required this.title,
    this.actions = const [],
  });

  final String title;

  /// Buttons before the ring.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 56),
    child: Row(
      children: [
        const SizedBox(width: recordShelfPadding),
        Expanded(
          child: Semantics(
            container: true,
            header: true,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontSize: 26,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        ...actions,
        const OrbitHeaderActions(),
      ],
    ),
  );
}

/// Keeps a tab's place in its list while another one shows.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
