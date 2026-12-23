import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/api/api_client.dart';
import '../../../../core/widgets/reload_when_shown.dart';
import '../../../budget/repositories/budget_repository.dart';
import '../../../income/repositories/income_repository.dart';
import '../../bloc/transaction_expenses_bloc.dart';
import '../../bloc/transaction_expenses_event.dart';
import '../../bloc/transaction_expenses_state.dart';
import '../../bloc/transaction_income_bloc.dart';
import '../../bloc/transaction_income_event.dart';
import '../../bloc/transaction_income_state.dart';
import '../widgets/transactions_expenses_tab.dart';
import '../widgets/transactions_income_tab.dart';

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen>
    with SingleTickerProviderStateMixin, ReloadWhenShown {
  // Regression: a DefaultTabController rebuilds its TabBarView when the screen
  // is hidden. Going to another section mid-swipe then threw, because the
  // interrupted swipe changes the tab during that build.
  late final _tabs = TabController(length: 2, vsync: this);

  late final _expenses = TransactionExpensesBloc(
    budgetRepository: BudgetRepository(client: context.read<ApiClient>()),
  );
  late final _income = TransactionIncomeBloc(
    incomeRepository: IncomeRepository(client: context.read<ApiClient>()),
  );

  // Regression: transactions added elsewhere, such as in a bulk entry, were
  // missing until the app was restarted. A list that was never opened loads
  // when it is.
  @override
  void onShownAgain() {
    if (_expenses.state is! TransactionExpensesInitial) {
      _expenses.add(FetchTransactionExpenses());
    }
    if (_income.state is! TransactionIncomeInitial) {
      _income.add(FetchTransactionIncome());
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _expenses.close();
    _income.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: _expenses),
        BlocProvider.value(value: _income),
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
