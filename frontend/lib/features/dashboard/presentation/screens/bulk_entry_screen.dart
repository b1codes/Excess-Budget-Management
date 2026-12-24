import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/api/api_client.dart';
import '../../../../core/navigation.dart';
import '../../../accounts/bloc/account_bloc.dart';
import '../../../budget/bloc/budget_bloc.dart';
import '../../../budget/bloc/bulk_expenses_bloc.dart';
import '../../../budget/repositories/budget_repository.dart';
import '../../../income/bloc/bulk_income_bloc.dart';
import '../../../income/repositories/income_repository.dart';
import '../../../budget/presentation/widgets/bulk_expense_tab.dart';
import '../../../income/presentation/widgets/bulk_income_tab.dart';
import '../widgets/projected_balance_summary.dart';

class BulkEntryScreen extends StatefulWidget {
  const BulkEntryScreen({super.key});

  @override
  State<BulkEntryScreen> createState() => _BulkEntryScreenState();
}

class _BulkEntryScreenState extends State<BulkEntryScreen>
    with SingleTickerProviderStateMixin {
  // Not a DefaultTabController: see TransactionsScreen.
  late final _tabs = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // The category and account dropdowns read the app-wide blocs, which
    // only load when their tabs are opened.
    //
    // Regression: only the budget was loaded (and from build(), so again on
    // every rebuild). Unless the Accounts tab had been opened first, the
    // account dropdown offered only "No Account". Found by the E2E suite.
    context.read<BudgetBloc>().add(LoadBudgets());
    context.read<AccountBloc>().add(LoadAccounts());
  }

  @override
  Widget build(BuildContext context) {
    final apiClient = context.read<ApiClient>();
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (context) =>
              BulkExpensesBloc(repository: BudgetRepository(client: apiClient)),
        ),
        BlocProvider(
          create: (context) =>
              BulkIncomeBloc(repository: IncomeRepository(client: apiClient)),
        ),
      ],
      // Regression: these were in the tabs. A tab that isn't showing is
      // disposed, so switching tabs while saving lost the result: no message,
      // and the saved rows still there to be saved again.
      child: MultiBlocListener(
        listeners: [
          BlocListener<BulkExpensesBloc, BulkExpensesState>(
            listener: (context, state) => _onSaved(
              context,
              success: state.isSuccess ? 'Expenses saved successfully' : null,
              error: state.submissionError,
            ),
          ),
          BlocListener<BulkIncomeBloc, BulkIncomeState>(
            listener: (context, state) => _onSaved(
              context,
              success: state.isSuccess ? 'Income saved successfully' : null,
              error: state.submissionError,
            ),
          ),
        ],
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Bulk Entry'),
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
            children: const [BulkExpenseTab(), BulkIncomeTab()],
          ),
          bottomNavigationBar: const ProjectedBalanceSummary(),
        ),
      ),
    );
  }

  void _onSaved(BuildContext context, {String? success, String? error}) {
    if (success != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(success)));
      context.popOnce();
    }
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }
}
