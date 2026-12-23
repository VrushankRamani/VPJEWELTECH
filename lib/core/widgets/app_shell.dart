import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router/nav_destinations.dart';
import '../../app/theme/app_theme.dart';
import '../../core/sync/sync_providers.dart';
import '../../core/utils/precision.dart';
import '../../features/business_setup/application/business_providers.dart';
import '../../features/silver_rates/application/silver_rate_providers.dart';

/// Responsive application shell supporting:
/// - Windows / Desktop (`>= 1024 px`): Persistent grouped left sidebar
/// - Tablet (`600..1023 px`): Compact navigation rail in grouped order
/// - Android / Mobile (`< 600 px`): Grouped drawer + 5-tab bottom bar
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  static const double desktopBreakpoint = 1024;
  static const double tabletBreakpoint = 600;

  NavDestinationItem get _currentDestination {
    for (final item in appNavDestinations) {
      if (location.startsWith(item.path)) return item;
    }
    return appNavDestinations.first;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= desktopBreakpoint;
    final isTablet = width >= tabletBreakpoint && width < desktopBreakpoint;
    final current = _currentDestination;

    final mobileItems = appNavDestinations
        .where((item) => item.showInMobileBar)
        .toList();
    final mobileIndex = mobileItems.indexWhere((i) => i.id == current.id);
    final mobileBarSelected = mobileIndex >= 0 ? mobileIndex : 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          current.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(
            color: Theme.of(
              context,
            ).colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        actions: [
          if (isDesktop || isTablet) ...[
            const _RateStatusChip(),
            const SizedBox(width: 8),
            const _SyncStatusChip(compact: false),
            const SizedBox(width: 8),
            const _BusinessSwitcherMenu(compact: false),
            const SizedBox(width: 12),
          ] else ...[
            const _SyncStatusChip(compact: true),
            const SizedBox(width: 6),
            const _BusinessSwitcherMenu(compact: true),
            const SizedBox(width: 10),
          ],
        ],
      ),
      drawer: (!isDesktop && !isTablet)
          ? Drawer(
              child: SafeArea(
                child: _SidebarContent(
                  currentLocation: location,
                  closeDrawerOnTap: true,
                ),
              ),
            )
          : null,
      body: Row(
        children: [
          if (isDesktop)
            SizedBox(
              width: 248,
              child: Material(
                color: Colors.white,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(
                        color: Theme.of(
                          context,
                        ).colorScheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                  child: _SidebarContent(
                    currentLocation: location,
                    closeDrawerOnTap: false,
                  ),
                ),
              ),
            )
          else if (isTablet)
            Material(
              color: Colors.white,
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: MediaQuery.sizeOf(context).height - 56,
                  ),
                  child: IntrinsicHeight(
                    child: NavigationRail(
                      selectedIndex: appNavDestinations.indexOf(current),
                      onDestinationSelected: (idx) {
                        context.go(appNavDestinations[idx].path);
                      },
                      labelType: NavigationRailLabelType.none,
                      destinations: [
                        for (final item in appNavDestinations)
                          NavigationRailDestination(
                            icon: Tooltip(
                              message: item.label,
                              child: Icon(item.icon),
                            ),
                            selectedIcon: Tooltip(
                              message: item.label,
                              child: Icon(item.selectedIcon),
                            ),
                            label: Text(item.label),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Expanded(child: child),
        ],
      ),
      bottomNavigationBar: (!isDesktop && !isTablet)
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(
                    color: Theme.of(
                      context,
                    ).colorScheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
              ),
              child: NavigationBar(
                height: 64,
                selectedIndex: mobileBarSelected,
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                onDestinationSelected: (idx) =>
                    context.go(mobileItems[idx].path),
                destinations: [
                  for (final item in mobileItems)
                    NavigationDestination(
                      icon: Icon(item.icon, size: 22),
                      selectedIcon: Icon(item.selectedIcon, size: 22),
                      label: item.effectiveMobileLabel,
                      tooltip: item.label,
                    ),
                ],
              ),
            )
          : null,
    );
  }
}

class _SidebarContent extends ConsumerWidget {
  const _SidebarContent({
    required this.currentLocation,
    required this.closeDrawerOnTap,
  });

  final String currentLocation;
  final bool closeDrawerOnTap;

  static const List<NavSection> _scrollableSections = [
    NavSection.overview,
    NavSection.sales,
    NavSection.workshop,
    NavSection.metals,
    NavSection.accounts,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final activeBusiness = ref.watch(activeBusinessProvider);
    final systemItems = navItemsInSection(NavSection.system);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFF9F8F3),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset(
                  'assets/images/vp_jewel_tech_mark.png',
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'VP Jewel Tech',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      activeBusiness?.name ?? 'Local Setup',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            children: [
              for (var sIdx = 0; sIdx < _scrollableSections.length; sIdx++) ...[
                if (sIdx > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Divider(
                      color: scheme.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                  child: Text(
                    _scrollableSections[sIdx].label.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
                    ),
                  ),
                ),
                for (final item in navItemsInSection(_scrollableSections[sIdx]))
                  _NavTile(
                    item: item,
                    selected: currentLocation.startsWith(item.path),
                    onTap: () {
                      if (closeDrawerOnTap) Navigator.of(context).pop();
                      context.go(item.path);
                    },
                  ),
              ],
            ],
          ),
        ),
        const Divider(),
        // System section pinned cleanly at the bottom (Settings).
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
                child: Text(
                  NavSection.system.label.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.78),
                  ),
                ),
              ),
              for (final item in systemItems)
                _NavTile(
                  item: item,
                  selected: currentLocation.startsWith(item.path),
                  onTap: () {
                    if (closeDrawerOnTap) Navigator.of(context).pop();
                    context.go(item.path);
                  },
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Row(
            children: [
              Icon(Icons.offline_pin_outlined, size: 15, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Offline-first • Local SQLite',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final NavDestinationItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 0.5),
      child: ListTile(
        dense: true,
        minTileHeight: 36,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        horizontalTitleGap: 10,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        selected: selected,
        selectedTileColor: scheme.primary.withValues(alpha: 0.1),
        leading: Icon(
          selected ? item.selectedIcon : item.icon,
          size: 19,
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
        ),
        title: Text(
          item.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurface,
          ),
        ),
        onTap: onTap,
      ),
    );
  }
}

class _RateStatusChip extends ConsumerWidget {
  const _RateStatusChip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = ref.watch(latestSilverRateProvider).value;
    final settings = ref.watch(activeBusinessSettingsProvider).value;
    final threshold = settings?.staleRateThresholdMinutes ?? 1440;
    final isStale =
        latest == null || latest.isStale(thresholdMinutes: threshold);
    final color = isStale ? AppTheme.warning : AppTheme.success;
    final label = latest == null
        ? 'No silver rate'
        : isStale
        ? 'Stale: ₹${RatePerGram.fromE4(latest.effectiveSellingE4PerG).toRupeesPerGramDecimal()}/g'
        : 'Rate: ₹${RatePerGram.fromE4(latest.effectiveSellingE4PerG).toRupeesPerGramDecimal()}/g';

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => context.go('/silver-rates'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isStale ? Icons.warning_amber_rounded : Icons.trending_up,
              size: 14,
              color: color,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SyncStatusChip extends ConsumerWidget {
  const _SyncStatusChip({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(syncHealthProvider).value;
    final initialized = ref.watch(supabaseInitializedProvider);
    final client = ref.watch(supabaseClientProvider);
    final user =
        ref.watch(supabaseAuthUserProvider).value ?? client?.auth.currentUser;
    final cloudConnected = initialized && user != null;

    final pending = health?.pendingCount ?? 0;
    final failed = health?.failedCount ?? 0;
    final conflicts = health?.conflictCount ?? 0;

    final Color color;
    final String label;
    final IconData icon;
    final String tooltip;

    if (conflicts > 0) {
      color = AppTheme.danger;
      icon = Icons.sync_problem;
      label = 'Conflict ($conflicts)';
      tooltip =
          'Open Conflict Review to resolve $conflicts diverged record(s).';
    } else if (failed > 0) {
      color = AppTheme.warning;
      icon = Icons.cloud_off_outlined;
      label = 'Failed ($failed)';
      tooltip =
          '$failed mutation(s) failed to sync and will retry with backoff.';
    } else if (!cloudConnected) {
      color = Theme.of(context).colorScheme.primary;
      icon = Icons.cloud_off_outlined;
      label = pending > 0 ? 'Local only • $pending' : 'Local only';
      tooltip = 'Saving locally to SQLite. Tap for optional cloud account.';
    } else if (pending > 0) {
      color = AppTheme.warning;
      icon = Icons.sync;
      label = 'Pending ($pending)';
      tooltip = '$pending local change(s) queued to push to Supabase.';
    } else {
      color = AppTheme.success;
      icon = Icons.cloud_done_outlined;
      label = 'Synced';
      tooltip = 'All local changes confirmed synced with Supabase.';
    }

    return Tooltip(
      message: '$label — $tooltip',
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          if (conflicts > 0) {
            context.push('/settings/sync-conflicts');
          } else {
            context.push('/auth');
          }
        },
        child: compact
            ? Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                  border: Border.all(color: color.withValues(alpha: 0.25)),
                ),
                child: Icon(icon, size: 17, color: color),
              )
            : Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: 0.25)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: color),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _BusinessSwitcherMenu extends ConsumerWidget {
  const _BusinessSwitcherMenu({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final businesses = ref.watch(businessesProvider).value ?? const [];
    final active = ref.watch(activeBusinessProvider);

    return PopupMenuButton<String>(
      tooltip: 'Switch active business',
      onSelected: (value) async {
        if (value == '__new__') {
          context.push('/setup?add=1');
          return;
        }
        await ref.read(activeBusinessIdProvider.notifier).switchTo(value);
      },
      itemBuilder: (context) => [
        for (final business in businesses)
          PopupMenuItem<String>(
            value: business.id,
            child: Row(
              children: [
                Icon(
                  business.id == active?.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(business.name, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: '__new__',
          child: Row(
            children: [
              Icon(Icons.add_business_outlined, size: 18),
              SizedBox(width: 10),
              Text('Add another business'),
            ],
          ),
        ),
      ],
      child: compact
          ? Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: const Icon(Icons.storefront_outlined, size: 17),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.storefront_outlined, size: 16),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 130),
                    child: Text(
                      active?.name ?? 'Business',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ],
              ),
            ),
    );
  }
}
