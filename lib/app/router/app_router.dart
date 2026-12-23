import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/local_pin_lock_service.dart';
import '../../core/sync/sync_providers.dart';
import '../../core/widgets/app_shell.dart';
import '../../core/widgets/planned_module_screen.dart';
import '../../features/auth/presentation/auth_screen.dart';
import '../../features/billing/presentation/billing_screen.dart';
import '../../features/business_setup/application/business_providers.dart';
import '../../features/business_setup/presentation/business_setup_screen.dart';
import '../../features/customers/presentation/customer_detail_screen.dart';
import '../../features/customers/presentation/customers_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/fine_silver/presentation/fine_silver_screen.dart';
import '../../features/inventory/presentation/inventory_screen.dart';
import '../../features/ledger/presentation/customer_dues_screen.dart';
import '../../features/manufacturing/presentation/manufacturing_screen.dart';
import '../../features/orders/presentation/orders_screen.dart';
import '../../features/packing/presentation/packing_screen.dart';
import '../../features/payments/presentation/payments_screen.dart';
import '../../features/products/presentation/products_screen.dart';
import '../../features/reports/presentation/reports_screen.dart';
import '../../features/returns/presentation/returns_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/settings/presentation/sync_conflicts_screen.dart';
import '../../features/silver_rates/presentation/silver_rates_screen.dart';
import 'nav_destinations.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final businessesAsync = ref.watch(businessesProvider);
  final pinEnabledAsync = ref.watch(localPinEnabledProvider);
  final pinUnlocked = ref.watch(localPinUnlockedProvider);
  final offlineBypass = ref.watch(offlineBypassProvider);
  final supabaseInitialized = ref.watch(supabaseInitializedProvider);
  final client = ref.watch(supabaseClientProvider);
  final user =
      ref.watch(supabaseAuthUserProvider).value ?? client?.auth.currentUser;

  return GoRouter(
    initialLocation: '/dashboard',
    redirect: (context, state) {
      if (businessesAsync.isLoading || pinEnabledAsync.isLoading) return null;

      final businesses = businessesAsync.value ?? const [];
      final pinEnabled = pinEnabledAsync.value ?? false;
      final isAuthRoute = state.matchedLocation == '/auth';
      final isSetupRoute = state.matchedLocation == '/setup';
      final isAddingAnother = state.uri.queryParameters['add'] == '1';

      // Optional launch gate:
      // 1. Always show /auth when a local offline PIN lock is enabled & locked.
      // 2. When Supabase is configured and signed out, show /auth first until
      //    the user signs in or explicitly taps "Continue Offline".
      final pinLocked = pinEnabled && !pinUnlocked;
      final needsAuthChoice =
          supabaseInitialized && user == null && !offlineBypass;

      if (pinLocked || needsAuthChoice) {
        return isAuthRoute ? null : '/auth';
      }

      if (isAuthRoute) return null;

      if (businesses.isEmpty && !isSetupRoute) {
        return '/setup';
      }
      if (businesses.isNotEmpty && isSetupRoute && !isAddingAnother) {
        return '/dashboard';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/setup',
        builder: (context, state) => BusinessSetupScreen(
          isAdditionalBusiness: state.uri.queryParameters['add'] == '1',
        ),
      ),
      GoRoute(path: '/auth', builder: (context, state) => const AuthScreen()),
      ShellRoute(
        builder: (context, state, child) {
          return AppShell(location: state.matchedLocation, child: child);
        },
        routes: [
          for (final item in appNavDestinations)
            GoRoute(
              path: item.path,
              builder: (context, state) {
                switch (item.id) {
                  case 'dashboard':
                    return const DashboardScreen();
                  case 'customers':
                    return const CustomersScreen();
                  case 'products':
                    return const ProductsScreen();
                  case 'orders':
                    return const OrdersScreen();
                  case 'manufacturing':
                    return const ManufacturingScreen();
                  case 'inventory':
                    return const InventoryScreen();
                  case 'packing':
                    return const PackingScreen();
                  case 'billing':
                    return const BillingScreen();
                  case 'returns':
                    return const ReturnsScreen();
                  case 'customer_dues':
                    return const CustomerDuesScreen();
                  case 'payments':
                    return const PaymentsScreen();
                  case 'reports':
                    return const ReportsScreen();
                  case 'fine_silver':
                    return const FineSilverScreen();
                  case 'silver_rates':
                    return const SilverRatesScreen();
                  case 'settings':
                    return const SettingsScreen();
                  default:
                    return PlannedModuleScreen(destination: item);
                }
              },
              routes: [
                if (item.id == 'customers')
                  GoRoute(
                    path: ':customerId',
                    builder: (context, state) => CustomerDetailScreen(
                      customerId: state.pathParameters['customerId']!,
                    ),
                  ),
                if (item.id == 'settings')
                  GoRoute(
                    path: 'sync-conflicts',
                    builder: (context, state) => const SyncConflictsScreen(),
                  ),
              ],
            ),
        ],
      ),
    ],
  );
});
