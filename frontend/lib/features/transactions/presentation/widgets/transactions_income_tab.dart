import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/widgets/load_error.dart';
import '../../bloc/transaction_income_bloc.dart';
import '../../bloc/transaction_income_event.dart';
import '../../bloc/transaction_income_state.dart';
import 'transaction_card.dart';

class TransactionsIncomeTab extends StatelessWidget {
  const TransactionsIncomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TransactionIncomeBloc, TransactionIncomeState>(
      builder: (context, state) {
        if (state is TransactionIncomeInitial) {
          context.read<TransactionIncomeBloc>().add(FetchTransactionIncome());
          return const Center(
            child: CircularProgressIndicator(semanticsLabel: 'Loading'),
          );
        }
        if (state is TransactionIncomeLoading) {
          return const Center(
            child: CircularProgressIndicator(semanticsLabel: 'Loading'),
          );
        }
        if (state is TransactionIncomeError) {
          return LoadError(
            message: state.message,
            onRetry: () => context.read<TransactionIncomeBloc>().add(
              FetchTransactionIncome(),
            ),
          );
        }
        if (state is TransactionIncomeLoaded) {
          final income = state.income;
          if (income.isEmpty) {
            return const Center(child: Text('No income found.'));
          }
          return RefreshIndicator(
            onRefresh: () async {
              context.read<TransactionIncomeBloc>().add(
                FetchTransactionIncome(),
              );
            },
            child: ListView.builder(
              // Keeps the scroll position when the list reloads.
              key: const PageStorageKey('transactions-income'),
              itemCount: income.length,
              itemBuilder: (context, index) {
                final inc = income[index];
                return TransactionCard(
                  id: inc.id,
                  title: inc.description ?? 'Income',
                  amount: inc.amount,
                  date: inc.dateReceived,
                  isExpense: false,
                  accountId: inc.accountId,
                  onDelete: () {
                    context.read<TransactionIncomeBloc>().add(
                      DeleteTransactionIncome(inc.id),
                    );
                  },
                );
              },
            ),
          );
        }
        return const SizedBox.shrink();
      },
    );
  }
}
