import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/core_providers.dart';
import '../../core/widgets/global_search_dialog.dart';
import '../../core/widgets/status_widgets.dart';
import '../../features/silver_rates/application/silver_rate_providers.dart';
import '../../features/silver_rates/domain/silver_rate_models.dart';
import '../../features/silver_rates/presentation/quick_rate_dialog.dart';
import '../../shared/models/business_models.dart';
import '../theme/app_theme.dart';
import 'app_routes.dart';

/// Responsive application shell:
/// - Windows / wide (`width >= 900`): deep navy luxury sidebar + ivory workspace.
/// - Android / compact (`width < 900`): clean app bar, navy drawer, bottom bar.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.currentPath, required this.child});

  final String currentPath;
  final Widget child;

  static const double desktopBreakpoint = 900;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeBusinessAsync = ref.watch(activeBusinessProvider);
    final businessesAsync = ref.watch(businessesListProvider);
    final pendingCount = ref.watch(pendingOutboxCountProvider).value ?? 0;
    final rateSummary = ref.watch(silverRateDashboardProvider).value;

    final activeModule = AppModule.values.firstWhere(
      (m) => currentPath.startsWith(m.path),
      orElse: () => AppModule.dashboard,
    );

    final isDesktop = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final activeBusiness = activeBusinessAsync.value;
    final businesses = businessesAsync.value ?? const <Business>[];

    if (isDesktop) {
      return Scaffold(
        body: Row(
          children: [
            _DesktopSidebar(
              activeModule: activeModule,
              activeBusiness: activeBusiness,
              businesses: businesses,
              onSelectModule: (m) => context.go(m.path),
              onSwitchBusiness: (id) async {
                await ref
                    .read(activeBusinessProvider.notifier)
                    .switchBusiness(id);
              },
              onAddBusiness: () => context.push('/setup?add=true'),
            ),
            Expanded(
              child: Column(
                children: [
                  _TopHeaderBar(
                    title: activeModule.label,
                    activeBusiness: activeBusiness,
                    rateSummary: rateSummary,
                    pendingCount: pendingCount,
                    compact: false,
                    onSearch: () => showGlobalSearchDialog(context, ref),
                    onUpdateRate: () => showQuickUpdateRateDialog(context, ref),
                  ),
                  const Divider(height: 1),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final primaryIndex = AppModule.mobilePrimaryTabs.indexOf(activeModule);
    return Scaffold(
      appBar: AppBar(
        title: Text(activeModule.label),
        actions: [
          IconButton(
            tooltip: 'Global Search',
            icon: const Icon(Icons.search, size: 20),
            onPressed: () => showGlobalSearchDialog(context, ref),
          ),
          IconButton(
            tooltip: 'Update Silver Rate',
            icon: const Icon(Icons.currency_rupee, size: 20),
            onPressed: () => showQuickUpdateRateDialog(context, ref),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: SyncStatusChip(pendingCount: pendingCount, compact: true),
          ),
        ],
      ),
      drawer: Drawer(
        backgroundColor: AppTheme.navy,
        child: SafeArea(
          child: Column(
            children: [
              _BusinessSwitcherHeader(
                activeBusiness: activeBusiness,
                businesses: businesses,
                onSwitchBusiness: (id) async {
                  Navigator.of(context).pop();
                  await ref
                      .read(activeBusinessProvider.notifier)
                      .switchBusiness(id);
                },
                onAddBusiness: () {
                  Navigator.of(context).pop();
                  context.push('/setup?add=true');
                },
              ),
              const Divider(height: 1, color: Color(0xFF28394E)),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  children: [
                    for (final group in AppNavGroup.values) ...[
                      _SidebarGroupHeader(group.label),
                      for (final module in AppModule.modulesInGroup(group))
                        _SidebarNavItem(
                          module: module,
                          selected: module == activeModule,
                          onTap: () {
                            Navigator.of(context).pop();
                            context.go(module.path);
                          },
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: child,
      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,
        indicatorColor: AppTheme.champagneGoldSoft,
        selectedIndex: primaryIndex >= 0 ? primaryIndex : 0,
        onDestinationSelected: (index) {
          context.go(AppModule.mobilePrimaryTabs[index].path);
        },
        destinations: [
          for (final module in AppModule.mobilePrimaryTabs)
            NavigationDestination(
              icon: Icon(module.icon),
              selectedIcon: Icon(module.selectedIcon, color: AppTheme.navy),
              label: module.label,
            ),
        ],
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.activeModule,
    required this.activeBusiness,
    required this.businesses,
    required this.onSelectModule,
    required this.onSwitchBusiness,
    required this.onAddBusiness,
  });

  final AppModule activeModule;
  final ActiveBusinessSummary? activeBusiness;
  final List<Business> businesses;
  final ValueChanged<AppModule> onSelectModule;
  final ValueChanged<String> onSwitchBusiness;
  final VoidCallback onAddBusiness;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 256,
      child: Material(
        color: AppTheme.navy,
        child: Column(
          children: [
            _BusinessSwitcherHeader(
              activeBusiness: activeBusiness,
              businesses: businesses,
              onSwitchBusiness: onSwitchBusiness,
              onAddBusiness: onAddBusiness,
            ),
            const Divider(height: 1, color: Color(0xFF28394E)),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                children: [
                  for (final group in AppNavGroup.values) ...[
                    _SidebarGroupHeader(group.label),
                    for (final module in AppModule.modulesInGroup(group))
                      _SidebarNavItem(
                        module: module,
                        selected: module == activeModule,
                        onTap: () => onSelectModule(module),
                      ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF28394E)),
            const Padding(
              padding: EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_outlined,
                    size: 14,
                    color: AppTheme.champagneGold,
                  ),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Offline-First SQLite • Phase 8 UX',
                      style: TextStyle(fontSize: 11, color: Color(0xFF9BA7B4)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BusinessSwitcherHeader extends StatelessWidget {
  const _BusinessSwitcherHeader({
    required this.activeBusiness,
    required this.businesses,
    required this.onSwitchBusiness,
    required this.onAddBusiness,
  });

  final ActiveBusinessSummary? activeBusiness;
  final List<Business> businesses;
  final ValueChanged<String> onSwitchBusiness;
  final VoidCallback onAddBusiness;

  @override
  Widget build(BuildContext context) {
    final active = activeBusiness;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF223449),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppTheme.champagneGold.withValues(alpha: 0.45),
                  ),
                ),
                child: const Icon(
                  Icons.diamond_outlined,
                  color: AppTheme.champagneGold,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  active?.business.name ?? 'No Business',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: Color(0xFFF6F3EC),
                  ),
                ),
              ),
            ],
          ),
          if (active != null) ...[
            const SizedBox(height: 6),
            Text(
              '${active.role.label} • Device ${active.device?.deviceCode ?? '-'}',
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF9BA7B4)),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              if (businesses.length > 1)
                Expanded(
                  child: PopupMenuButton<String>(
                    tooltip: 'Switch active business',
                    onSelected: onSwitchBusiness,
                    itemBuilder: (context) => [
                      for (final b in businesses)
                        PopupMenuItem<String>(
                          value: b.id,
                          child: Row(
                            children: [
                              Icon(
                                b.id == active?.business.id
                                    ? Icons.check_circle
                                    : Icons.business_outlined,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  b.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF223449),
                        border: Border.all(color: const Color(0xFF344B66)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.swap_horiz,
                            size: 14,
                            color: Color(0xFFE5DFD3),
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Switch',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFFE5DFD3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (businesses.length > 1) const SizedBox(width: 6),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.champagneGold,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onAddBusiness,
                icon: const Icon(Icons.add_business_outlined, size: 15),
                label: const Text('Add', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  const _SidebarNavItem({
    required this.module,
    required this.selected,
    required this.onTap,
  });

  final AppModule module;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: AppTheme.navyLight,
      selectedColor: AppTheme.champagneGold,
      iconColor: const Color(0xFF9BA7B4),
      textColor: const Color(0xFFDDE3EA),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      leading: Icon(selected ? module.selectedIcon : module.icon, size: 20),
      title: Text(
        module.label,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? Colors.white : const Color(0xFFDDE3EA),
        ),
      ),
      trailing: module.isPlannedOnly
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF203042),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                module.phase.replaceFirst('Phase ', 'P'),
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF9BA7B4),
                ),
              ),
            )
          : selected
          ? Container(
              width: 4,
              height: 18,
              decoration: BoxDecoration(
                color: AppTheme.champagneGold,
                borderRadius: BorderRadius.circular(999),
              ),
            )
          : null,
      onTap: onTap,
    );
  }
}

class _SidebarGroupHeader extends StatelessWidget {
  const _SidebarGroupHeader(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Text(
        label.toUpperCase(),
        style: const TextStyle(
          fontSize: 10,
          letterSpacing: 0.9,
          fontWeight: FontWeight.w700,
          color: Color(0xFF8393A7),
        ),
      ),
    );
  }
}

class _TopHeaderBar extends StatelessWidget {
  const _TopHeaderBar({
    required this.title,
    required this.activeBusiness,
    required this.rateSummary,
    required this.pendingCount,
    required this.compact,
    required this.onSearch,
    required this.onUpdateRate,
  });

  final String title;
  final ActiveBusinessSummary? activeBusiness;
  final SilverRateDashboardSummary? rateSummary;
  final int pendingCount;
  final bool compact;
  final VoidCallback onSearch;
  final VoidCallback onUpdateRate;

  @override
  Widget build(BuildContext context) {
    final currentRate = rateSummary?.currentRate;
    final isStale =
        rateSummary == null ||
        rateSummary!.freshness == RateFreshnessStatus.unavailable ||
        rateSummary!.freshness == RateFreshnessStatus.stale;
    final rateLabel = currentRate == null
        ? 'Silver Rate: Not Set'
        : 'Silver: ${currentRate.basePerKg.formatInrPerKg()} (${currentRate.basePerGram.formatInrPerGram()})'
              '${rateSummary?.freshness == RateFreshnessStatus.stale ? ' • STALE' : ''}';

    return Container(
      height: 60,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.navy,
                  ),
                ),
                if (activeBusiness != null)
                  Text(
                    activeBusiness!.business.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          // Always-visible live silver rate badge + Update button
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: isStale
                      ? const Color(0xFFFEF3C7)
                      : AppTheme.champagneGoldSoft,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isStale
                        ? const Color(0xFFF59E0B)
                        : AppTheme.champagneGold.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isStale
                          ? Icons.warning_amber_rounded
                          : Icons.trending_up_rounded,
                      size: 16,
                      color: isStale ? AppTheme.warningColor : AppTheme.navy,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        rateLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isStale
                              ? AppTheme.warningColor
                              : AppTheme.navy,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: AppTheme.navy,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: onUpdateRate,
                      child: const Text(
                        'Update',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            onPressed: onSearch,
            icon: const Icon(Icons.search, size: 16),
            label: const Text('Search', style: TextStyle(fontSize: 12.5)),
          ),
          const SizedBox(width: 10),
          SyncStatusChip(pendingCount: pendingCount, compact: compact),
        ],
      ),
    );
  }
}
