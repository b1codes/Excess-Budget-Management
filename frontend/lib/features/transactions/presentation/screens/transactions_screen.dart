import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/api/api_client.dart';
import '../../../budget/repositories/budget_repository.dart';
import '../../../income/repositories/income_repository.dart';
import '../../bloc/transaction_expenses_bloc.dart';
import '../../bloc/transaction_income_bloc.dart';
import '../widgets/transactions_expenses_tab.dart';
import '../widgets/transactions_income_tab.dart';

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen>
    with SingleTickerProviderStateMixin {
  // Regression: a DefaultTabController rebuilds its TabBarView when the screen
  // is hidden. Going to another section mid-swipe then threw, because the
  // interrupted swipe changes the tab during that build.
  late final _tabs = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final apiClient = context.read<ApiClient>();

    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (context) => TransactionExpensesBloc(
            budgetRepository: BudgetRepository(client: apiClient),
          ),
        ),
        BlocProvider(
          create: (context) => TransactionIncomeBloc(
            incomeRepository: IncomeRepository(client: apiClient),
          ),
        ),
      ],
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Transactions Ledger'),
          bottom: TabBar(
            controller: _tabs,
            tabs: const [
              Tab(text: 'Expenses'),
              Tab(text: 'Income'),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabs,
          children: const [TransactionsExpensesTab(), TransactionsIncomeTab()],
        ),
      ),
    );
  }
}
