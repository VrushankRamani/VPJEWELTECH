import 'order_models.dart';

/// Repository interface for Phase 3 wholesale orders (`draft`, `confirmed`, `cancelled`).
abstract interface class OrderRepository {
  Future<List<WholesaleOrder>> listOrders({
    required String businessId,
    String searchQuery = '',
    OrderStatusFilter statusFilter = OrderStatusFilter.all,
    OrderSortOption sortOption = OrderSortOption.dateDesc,
    DateTime? fromDate,
    DateTime? toDate,
  });

  Future<WholesaleOrder?> getOrderById({
    required String businessId,
    required String orderId,
  });

  Future<WholesaleOrder> createOrder({
    required String businessId,
    required String deviceCode,
    required bool includeFiscalYear,
    required OrderInput input,
    required bool confirmImmediately,
    String? actorProfileId,
    String? deviceId,
  });

  Future<WholesaleOrder> updateDraftOrder({
    required String businessId,
    required String orderId,
    required OrderInput input,
    String? actorProfileId,
    String? deviceId,
  });

  Future<WholesaleOrder> confirmOrder({
    required String businessId,
    required String orderId,
    required String deviceCode,
    required bool includeFiscalYear,
    String? actorProfileId,
    String? deviceId,
  });

  Future<WholesaleOrder> cancelOrder({
    required String businessId,
    required String orderId,
    required String reason,
    String? actorProfileId,
    String? deviceId,
  });
}
