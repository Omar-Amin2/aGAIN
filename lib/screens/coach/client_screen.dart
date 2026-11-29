import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_routes.dart';
import '../../l10n/l10n.dart';
import '../../models/public_profile.dart';
import '../../services/cloud/client_data.dart';
import '../../state/client_data_store.dart';
import '../../state/coach_streams.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../widgets/contact_buttons.dart';
import '../../widgets/glass.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/route_guard.dart';
import 'chart_date.dart';
import 'client_body_tab.dart';
import 'client_checkins_tab.dart';
import 'client_plan_tab.dart';
import 'client_progress_tab.dart';
import 'client_workouts_tab.dart';

/// Opens the client page of the coach's link [linkId] ([AppRoutes.coachClient]).
Future<void> openClient(BuildContext context, String linkId) =>
    Navigator.of(context).pushNamed(AppRoutes.coachClient, arguments: {'linkId': linkId});

/// One client on the coach's phone: who they are, a way to reach them, and
/// their Workouts, Progress, Body, Check-ins and Plan, live from one [ClientFeed].
/// Behind a [ClientLinkGate]; a feed that ends leaves the same way.
class ClientScreen extends StatefulWidget {
  const ClientScreen({super.key, required this.client, this.tab});

  final ClientSummary client;

  /// The tab to open on: `'checkins'` ([AppRoutes.coachClient]'s `tab`);
  /// anything else, or none, is the first.
  final String? tab;

  /// Wide enough for a chart, narrow enough to read on a tablet.
  static const maxWidth = 960.0;

  @override
  State<ClientScreen> createState() => _ClientScreenState();
}

class _ClientScreenState extends State<ClientScreen> {
  static const _needs = {
    ClientCollection.sessions,
    ClientCollection.sets,
    ClientCollection.routines,
    ClientCollection.programs,
    ClientCollection.exercises,
  };

  late final ClientFeed _feed;

  @override
  void initState() {
    super.initState();
    // The gate builds a page per link, and a link is one client: the feed
    // stays this one for the page's life.
    _feed = context.read<ClientDataStore>().watch(widget.client.link.clientUid, _needs)..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool _retrying = false;

  Future<void> _retry() async {
    setState(() => _retrying = true);
    try {
      await _feed.refresh();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  void dispose() {
    _feed
      ..removeListener(_changed)
      ..release();
    super.dispose();
  }

  String get _name {
    final name = (widget.client.profile?.name ?? '').trim();
    return name.isEmpty ? tr('Lifter') : name;
  }

  static bool _hasContact(PublicProfile p) =>
      ContactButtons.whatsappUri(p.whatsapp) != null ||
      ContactButtons.phoneUri(p.phone) != null ||
      ContactButtons.instagramUri(p.instagram) != null;

  @override
  Widget build(BuildContext context) {
    if (_feed.state == ClientFeedState.ended) return const ClientLinkEnded();
    final p = context.palette;
    final tabs = [tr('Workouts'), tr('Progress'), tr('Body'), tr('Check-ins'), tr('Plan')];
    return DefaultTabController(
      length: 5,
      initialIndex: widget.tab == 'checkins' ? 3 : 0,
      child: GlassScaffold(
        maxWidth: ClientScreen.maxWidth,
        appBar: AppBar(),
        body: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            SliverToBoxAdapter(child: _header(context)),
            if (_feed.state == ClientFeedState.offline)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.cloud_off_rounded, size: 18, color: p.textSecondary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          tr('Offline: showing what loaded before.'),
                          style: TextStyle(color: p.textSecondary),
                        ),
                      ),
                      // Firestore's listeners don't hear a reconnect when
                      // nothing changed: this reads again now.
                      TextButton(
                        onPressed: _retrying ? null : _retry,
                        child: Text(tr('Try again')),
                      ),
                    ],
                  ),
                ),
              ),
            SliverPersistentHeader(pinned: true, delegate: _TabsHeader(tabs, p.base)),
          ],
          body: TabBarView(
            children: [
              ClientWorkoutsTab(feed: _feed),
              ClientProgressTab(feed: _feed),
              ClientBodyTab(feed: _feed, link: widget.client.link, name: _name),
              ClientCheckinsTab(client: widget.client, name: _name),
              ClientPlanTab(feed: _feed, client: widget.client, name: _name),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final c = widget.client;
    final profile = c.profile;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ProfileAvatar(uid: c.link.clientUid, version: profile?.photoVersion, name: _name, size: 56),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      tr('Since {0}', [shortDate(c.link.createdAt)]),
                      style: context.secondaryText,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (profile != null && _hasContact(profile)) ...[
            const SizedBox(height: AppSpacing.md),
            ContactButtons(profile),
          ],
        ],
      ),
    );
  }
}

/// The tabs, pinned under the header as it scrolls away, on the page's own
/// colour so the list doesn't show through.
///
/// All five share the width when their labels fit; otherwise (a small phone,
/// large text, a longer language) they scroll from the start, so no label is
/// ever cut short (29 Nov: "Workou…", "Check-…").
class _TabsHeader extends SliverPersistentHeaderDelegate {
  _TabsHeader(this.labels, this.background);

  final List<String> labels;
  final Color background;

  /// Each side of a label: a fixed tab's least, and a scrolling tab's.
  static const _tight = 6.0, _loose = 14.0;

  static final _height = TabBar(tabs: [Tab(text: '')]).preferredSize.height;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  /// Whether every label fits in [width] with [_tight] each side, in the
  /// selected (bold) style, which is the wider one.
  bool _fit(BuildContext context, double width) {
    final style = Theme.of(context).tabBarTheme.labelStyle ?? DefaultTextStyle.of(context).style;
    var total = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
        maxLines: 1,
      )..layout();
      total += painter.width + 2 * _tight;
      painter.dispose();
    }
    return total <= width;
  }

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => ColoredBox(
        color: background,
        child: LayoutBuilder(builder: (context, box) {
          final fit = _fit(context, box.maxWidth);
          return TabBar(
            isScrollable: !fit,
            tabAlignment: fit ? TabAlignment.fill : TabAlignment.start,
            labelPadding: EdgeInsets.symmetric(horizontal: fit ? _tight : _loose),
            tabs: [for (final l in labels) Tab(text: l)],
          );
        }),
      );

  @override
  bool shouldRebuild(_TabsHeader old) => !listEquals(old.labels, labels) || old.background != background;
}
