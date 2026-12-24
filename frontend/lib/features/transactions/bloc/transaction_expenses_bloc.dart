import 'package:flutter_bloc/flutter_bloc.dart';
import '../../budget/models/expense.dart';
import '../../budget/repositories/budget_repository.dart';
import 'transaction_expenses_event.dart';
import 'transaction_expenses_state.dart';

class TransactionExpensesBloc
    extends Bloc<TransactionExpensesEvent, TransactionExpensesState> {
  final BudgetRepository budgetRepository;

  TransactionExpensesBloc({required this.budgetRepository})
    : super(TransactionExpensesInitial()) {
    on<FetchTransactionExpenses>(_onFetchTransactionExpenses);
    on<DeleteTransactionExpense>(_onDeleteTransactionExpense);
  }

  /// Being deleted, or already gone.
  final _deleted = <String>{};

  List<Expense> _withoutDeleted(List<Expense> expenses) =>
      expenses.where((e) => !_deleted.contains(e.id)).toList();

  Future<void> _onFetchTransactionExpenses(
    FetchTransactionExpenses event,
    Emitter<TransactionExpensesState> emit,
  ) async {
    emit(TransactionExpensesLoading());
    try {
      final expenses = await budgetRepository.getExpenses();
      emit(TransactionExpensesLoaded(_withoutDeleted(expenses)));
    } catch (e) {
      emit(TransactionExpensesError(e.toString()));
    }
  }

  Future<void> _onDeleteTransactionExpense(
    DeleteTransactionExpense event,
    Emitter<TransactionExpensesState> emit,
  ) async {
    // Regression: a swiped-away row has to leave the list at once and stay out.
    // If the list reloaded before the delete was done, the app crashed.
    _deleted.add(event.id);
    final current = state;
    if (current is TransactionExpensesLoaded) {
      emit(TransactionExpensesLoaded(_withoutDeleted(current.expenses)));
    }
    try {
      await budgetRepository.deleteExpense(event.id);
      add(FetchTransactionExpenses()); // Refresh list
    } catch (e) {
      _deleted.remove(event.id);
      emit(TransactionExpensesError('Failed to delete: ${e.toString()}'));
    }
  }
}
