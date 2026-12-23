import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/core_providers.dart';
import '../../features/billing/presentation/billing_screen.dart';
import '../../features/billing/presentation/invoice_detail_screen.dart';
import '../../features/billing/presentation/invoice_form_screen.dart';
import '../../features/business_setup/presentation/business_setup_screen.dart';
import '../../features/customers/presentation/customer_detail_screen.dart';
import '../../features/customers/presentation/customer_form_screen.dart';
import '../../features/customers/presentation/customers_list_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/fine_silver/presentation/fine_silver_screen.dart';
import '../../features/inventory/presentation/inventory_screen.dart';
import '../../features/manufacturing/presentation/batch_detail_screen.dart';
import '../../features/manufacturing/presentation/manufacturing_screen.dart';
import '../../features/orders/presentation/order_detail_screen.dart';
import '../../features/orders/presentation/order_form_screen.dart';
import '../../features/orders/presentation/orders_list_screen.dart';
import '../../features/packing/presentation/packing_screen.dart';
import '../../features/payments/presentation/customer_dues_screen.dart';
import '../../features/payments/presentation/payments_screen.dart';
import '../../features/products/presentation/product_form_screen.dart';
import '../../features/products/presentation/products_screen.dart';
import '../../features/reports/presentation/reports_screen.dart';
import '../../features/returns/presentation/returns_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/silver_rates/presentation/silver_rates_screen.dart';
import 'app_routes.dart';
import 'app_shell.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final activeBusinessAsync = ref.watch(activeBusinessProvider);

  return GoRouter(
    initialLocation: AppModule.dashboard.path,
    redirect: (context, state) {
      if (activeBusinessAsync.isLoading) return null;
      final hasBusiness = activeBusinessAsync.value != null;
      final goingToSetup = state.matchedLocation == '/setup';
      final addingAdditional = state.uri.queryParameters['add'] == 'true';

      if (!hasBusiness && !goingToSetup) {
        return '/setup';
      }
      if (hasBusiness && goingToSetup && !addingAdditional) {
        return AppModule.dashboard.path;
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/setup',
        builder: (context, state) => BusinessSetupScreen(
          isAddingAdditional: state.uri.queryParameters['add'] == 'true',
        ),
      ),
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(currentPath: state.uri.path, child: child),
        routes: [
          for (final module in AppModule.values)
            GoRoute(
              path: module.path,
              builder: (context, state) => _buildModuleScreen(module),
              routes: _buildSubRoutes(module),
            ),
        ],
      ),
    ],
  );
});

List<RouteBase> _buildSubRoutes(AppModule module) {
  switch (module) {
    case AppModule.customers:
      return [
        GoRoute(
          path: 'new',
          builder: (context, state) => const CustomerFormScreen(),
        ),
        GoRoute(
          path: ':id',
          builder: (context, state) =>
              CustomerDetailScreen(customerId: state.pathParameters['id']!),
          routes: [
            GoRoute(
              path: 'edit',
              builder: (context, state) =>
                  CustomerFormScreen(customerId: state.pathParameters['id']!),
            ),
          ],
        ),
      ];
    case AppModule.orders:
      return [
        GoRoute(
          path: 'new',
          builder: (context, state) => const OrderFormScreen(),
        ),
        GoRoute(
          path: ':id',
          builder: (context, state) =>
              OrderDetailScreen(orderId: state.pathParameters['id']!),
          routes: [
            GoRoute(
              path: 'edit',
              builder: (context, state) =>
                  OrderFormScreen(orderId: state.pathParameters['id']!),
            ),
          ],
        ),
      ];
    case AppModule.billing:
      return [
        GoRoute(
          path: 'new',
          builder: (context, state) => const InvoiceFormScreen(),
        ),
        GoRoute(
          path: ':id',
          builder: (context, state) =>
              InvoiceDetailScreen(invoiceId: state.pathParameters['id']!),
        ),
      ];
    case AppModule.manufacturing:
      return [
        GoRoute(
          path: ':id',
          builder: (context, state) =>
              BatchDetailScreen(batchId: state.pathParameters['id']!),
        ),
      ];
    case AppModule.products:
      return [
        GoRoute(
          path: 'new',
          builder: (context, state) => const ProductFormScreen(),
        ),
        GoRoute(
          path: ':id/edit',
          builder: (context, state) =>
              ProductFormScreen(productId: state.pathParameters['id']!),
        ),
      ];
    default:
      return const [];
  }
}

Widget _buildModuleScreen(AppModule module) {
  switch (module) {
    case AppModule.dashboard:
      return const DashboardScreen();
    case AppModule.customers:
      return const CustomersListScreen();
    case AppModule.products:
      return const ProductsScreen();
    case AppModule.silverRates:
      return const SilverRatesScreen();
    case AppModule.orders:
      return const OrdersListScreen();
    case AppModule.manufacturing:
      return const ManufacturingScreen();
    case AppModule.inventory:
      return const InventoryScreen();
    case AppModule.packing:
      return const PackingScreen();
    case AppModule.billing:
      return const BillingScreen();
    case AppModule.customerDues:
      return const CustomerDuesScreen();
    case AppModule.payments:
      return const PaymentsScreen();
    case AppModule.settings:
      return const SettingsScreen();
    case AppModule.returns:
      return const ReturnsScreen();
    case AppModule.fineSilver:
      return const FineSilverScreen();
    case AppModule.reports:
      return const ReportsScreen();
  }
}
