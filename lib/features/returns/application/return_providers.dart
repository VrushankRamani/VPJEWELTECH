import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/core_providers.dart';
import '../data/sqlite_return_repository.dart';
import '../domain/return_models.dart';
import '../domain/return_repository.dart';

final returnRepositoryProvider = Provider<ReturnRepository>((ref) {
  final db = ref.watch(appDatabaseProvider).db;
  return SqliteReturnRepository(db);
});

final salesReturnsListProvider =
    FutureProvider.family<List<SalesReturnRecord>, ReturnStatus?>((
      ref,
      status,
    ) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(returnRepositoryProvider)
          .listReturns(businessId: active.business.id, statusFilter: status);
    });

final invoiceReturnsProvider =
    FutureProvider.family<List<SalesReturnRecord>, String>((
      ref,
      invoiceId,
    ) async {
      final active = await ref.watch(activeBusinessProvider.future);
      if (active == null) return const [];
      return ref
          .watch(returnRepositoryProvider)
          .listReturns(businessId: active.business.id, invoiceId: invoiceId);
    });
