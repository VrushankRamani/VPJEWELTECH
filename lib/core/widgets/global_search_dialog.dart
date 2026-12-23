import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/app_theme.dart';
import '../providers/core_providers.dart';

final class GlobalSearchHit {
  const GlobalSearchHit({
    required this.category,
    required this.title,
    required this.subtitle,
    required this.route,
    required this.icon,
  });

  final String category;
  final String title;
  final String subtitle;
  final String route;
  final IconData icon;
}

/// Offline SQLite global search across Customers, Products, Orders & Invoices
/// strictly partitioned by the active `business_id`.
Future<void> showGlobalSearchDialog(BuildContext context, WidgetRef ref) async {
  final active = await ref.read(activeBusinessProvider.future);
  if (active == null || !context.mounted) return;
  final db = ref.read(appDatabaseProvider).db;
  final businessId = active.business.id;

  final ctrl = TextEditingController();
  var hits = <GlobalSearchHit>[];
  var searching = false;

  Future<void> runSearch(String query, StateSetter setDialogState) async {
    final q = query.trim();
    if (q.length < 2) {
      setDialogState(() {
        hits = const [];
        searching = false;
      });
      return;
    }
    setDialogState(() => searching = true);
    final like = '%$q%';

    final results = <GlobalSearchHit>[];

    final customers = await db.rawQuery(
      '''
      SELECT id, name, phone, city
      FROM customers
      WHERE business_id = ? AND is_deleted = 0
        AND (name LIKE ? OR phone LIKE ? OR COALESCE(gstin, '') LIKE ?)
      ORDER BY name ASC LIMIT 5
      ''',
      [businessId, like, like, like],
    );
    for (final c in customers) {
      results.add(
        GlobalSearchHit(
          category: 'Customer',
          title: c['name'] as String,
          subtitle:
              '${c['phone']}${c['city'] != null ? ' • ${c['city']}' : ''}',
          route: '/customers/${c['id']}',
          icon: Icons.person_outline,
        ),
      );
    }

    final products = await db.rawQuery(
      '''
      SELECT id, name, sku
      FROM products
      WHERE business_id = ? AND is_deleted = 0
        AND (name LIKE ? OR sku LIKE ?)
      ORDER BY name ASC LIMIT 5
      ''',
      [businessId, like, like],
    );
    for (final p in products) {
      results.add(
        GlobalSearchHit(
          category: 'Product',
          title: p['name'] as String,
          subtitle: 'SKU: ${p['sku']}',
          route: '/products/${p['id']}/edit',
          icon: Icons.category_outlined,
        ),
      );
    }

    final orders = await db.rawQuery(
      '''
      SELECT o.id, o.order_number, o.status, c.name AS customer_name
      FROM orders o
      INNER JOIN customers c
        ON c.business_id = o.business_id AND c.id = o.customer_id
      WHERE o.business_id = ?
        AND (o.order_number LIKE ? OR c.name LIKE ?)
      ORDER BY o.order_date DESC LIMIT 5
      ''',
      [businessId, like, like],
    );
    for (final o in orders) {
      results.add(
        GlobalSearchHit(
          category: 'Order',
          title: o['order_number'] as String,
          subtitle:
              '${o['customer_name']} • ${(o['status'] as String).toUpperCase()}',
          route: '/orders/${o['id']}',
          icon: Icons.assignment_outlined,
        ),
      );
    }

    final invoices = await db.rawQuery(
      '''
      SELECT id, invoice_number, customer_name_snapshot, status
      FROM invoices
      WHERE business_id = ?
        AND (invoice_number LIKE ? OR customer_name_snapshot LIKE ?)
      ORDER BY invoice_date DESC LIMIT 5
      ''',
      [businessId, like, like],
    );
    for (final inv in invoices) {
      results.add(
        GlobalSearchHit(
          category: 'Invoice',
          title: inv['invoice_number'] as String,
          subtitle:
              '${inv['customer_name_snapshot']} • ${(inv['status'] as String).toUpperCase()}',
          route: '/billing/${inv['id']}',
          icon: Icons.receipt_long_outlined,
        ),
      );
    }

    setDialogState(() {
      hits = results;
      searching = false;
    });
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
        title: Row(
          children: [
            const Icon(Icons.search, color: AppTheme.navy, size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Global Search',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: 'Close search',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                onChanged: (v) => runSearch(v, setDialogState),
                decoration: const InputDecoration(
                  hintText: 'Search customers, SKUs, order # or invoice #...',
                  prefixIcon: Icon(Icons.search, size: 18),
                ),
              ),
              const SizedBox(height: 12),
              if (searching)
                const LinearProgressIndicator()
              else if (ctrl.text.trim().length < 2)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Type at least 2 characters to search across Customers, Products, Orders, and Invoices.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                )
              else if (hits.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No matching records in the active business.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: hits.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final hit = hits[i];
                      return ListTile(
                        dense: true,
                        leading: Icon(hit.icon, color: AppTheme.navy, size: 20),
                        title: Text(
                          hit.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(hit.subtitle),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.champagneGoldSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            hit.category,
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.navy,
                            ),
                          ),
                        ),
                        onTap: () {
                          Navigator.of(dialogContext).pop();
                          context.push(hit.route);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  ctrl.dispose();
}
