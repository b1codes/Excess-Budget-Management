import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';

import '../../../../core/widgets/trailing_amount.dart';
import '../../../../core/theme/llc_theme.dart';
import '../../../../core/theme/refractive_glass.dart';

class TransactionCard extends StatelessWidget {
  /// The transaction's id. Keys the swipe-to-delete, so it must be unique:
  /// two identical entries (same title, date and amount) are common.
  final String id;
  final String title;
  final double amount;
  final DateTime date;
  final bool isExpense;
  final VoidCallback onDelete;
  final String? accountId;

  const TransactionCard({
    super.key,
    required this.id,
    required this.title,
    required this.amount,
    required this.date,
    required this.isExpense,
    required this.onDelete,
    this.accountId,
  });

  @override
  Widget build(BuildContext context) {
    final formatCurrency = NumberFormat.simpleCurrency();
    final formatDate = DateFormat.yMMMd();
    final colorScheme = Theme.of(context).colorScheme;
    final statusColor = isExpense ? colorScheme.error : colorScheme.tertiary;
    final sign = isExpense ? '-' : '+';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Dismissible(
        key: ValueKey(id),
        direction: DismissDirection.endToStart,
        onDismissed: (_) => onDelete(),
        background: Container(
          decoration: BoxDecoration(
            color: colorScheme.error,
            borderRadius: BorderRadius.circular(16),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20.0),
          child: Icon(Icons.delete, color: LLCColors.chromeWhite),
        ),
        // Swiping isn't possible with a screen reader, so offer the same thing
        // in its actions menu.
        child: Semantics(
          customSemanticsActions: {
            const CustomSemanticsAction(label: 'Delete'): onDelete,
          },
          child: RefractiveGlass(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: statusColor.withValues(alpha: 0.15),
                child: Icon(
                  isExpense ? Icons.arrow_downward : Icons.arrow_upward,
                  color: statusColor,
                ),
              ),
              title: Text(
                title.isNotEmpty ? title : (isExpense ? 'Expense' : 'Income'),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(formatDate.format(date)),
                  if (accountId != null)
                    Text(
                      'Account Linked',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.primary,
                      ),
                    ),
                ],
              ),
              trailing: TrailingAmount(
                '$sign${formatCurrency.format(amount)}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.bold,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
