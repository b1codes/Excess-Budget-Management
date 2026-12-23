import 'package:flutter_bloc/flutter_bloc.dart';
import '../../income/models/income.dart';
import '../../income/repositories/income_repository.dart';
import 'transaction_income_event.dart';
import 'transaction_income_state.dart';

class TransactionIncomeBloc
    extends Bloc<TransactionIncomeEvent, TransactionIncomeState> {
  final IncomeRepository incomeRepository;

  TransactionIncomeBloc({required this.incomeRepository})
    : super(TransactionIncomeInitial()) {
    on<FetchTransactionIncome>(_onFetchTransactionIncome);
    on<DeleteTransactionIncome>(_onDeleteTransactionIncome);
  }

  /// Being deleted, or already gone.
  final _deleted = <String>{};

  List<Income> _withoutDeleted(List<Income> income) =>
      income.where((e) => !_deleted.contains(e.id)).toList();

  Future<void> _onFetchTransactionIncome(
    FetchTransactionIncome event,
    Emitter<TransactionIncomeState> emit,
  ) async {
    emit(TransactionIncomeLoading());
    try {
      final income = await incomeRepository.getIncome();
      emit(TransactionIncomeLoaded(_withoutDeleted(income)));
    } catch (e) {
      emit(TransactionIncomeError(e.toString()));
    }
  }

  Future<void> _onDeleteTransactionIncome(
    DeleteTransactionIncome event,
    Emitter<TransactionIncomeState> emit,
  ) async {
    // Regression: a swiped-away row has to leave the list at once and stay out.
    // If the list reloaded before the delete was done, the app crashed.
    _deleted.add(event.id);
    final current = state;
    if (current is TransactionIncomeLoaded) {
      emit(TransactionIncomeLoaded(_withoutDeleted(current.income)));
    }
    try {
      await incomeRepository.deleteIncome(event.id);
      add(FetchTransactionIncome()); // Refresh list
    } catch (e) {
      _deleted.remove(event.id);
      emit(TransactionIncomeError('Failed to delete: ${e.toString()}'));
    }
  }
}
