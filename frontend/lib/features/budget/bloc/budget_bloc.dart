import 'package:equatable/equatable.dart';
import '../models/budget_category.dart';
import '../repositories/budget_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'dart:async';

// States
abstract class BudgetState extends Equatable {
  const BudgetState();
  @override
  List<Object?> get props => [];
}

class BudgetInitial extends BudgetState {}

class BudgetLoading extends BudgetState {}

class BudgetLoaded extends BudgetState {
  final List<BudgetCategory> categories;
  const BudgetLoaded(this.categories);
  @override
  List<Object?> get props => [categories];
}

class BudgetError extends BudgetState {
  final String message;
  const BudgetError(this.message);
  @override
  List<Object?> get props => [message];
}

// Events
abstract class BudgetEvent extends Equatable {
  const BudgetEvent();
  @override
  List<Object?> get props => [];
}

class LoadBudgets extends BudgetEvent {}

/// Stops polling and forgets the categories, e.g. on sign-out, so the next
/// user never sees the previous user's budget.
class ClearBudgets extends BudgetEvent {}

class AddBudgetCategory extends BudgetEvent {
  final String name;
  final double limitAmount;
  final int? iconCode;
  final String? colorHex;
  final BudgetCategoryType type;

  const AddBudgetCategory(
    this.name,
    this.limitAmount, {
    this.iconCode,
    this.colorHex,
    this.type = BudgetCategoryType.expense,
  });
  @override
  List<Object?> get props => [name, limitAmount, iconCode, colorHex, type];
}

class UpdateBudgetCategory extends BudgetEvent {
  final String id;
  final String name;
  final double limitAmount;
  final int? iconCode;
  final String? colorHex;
  final BudgetCategoryType? type;

  const UpdateBudgetCategory(
    this.id,
    this.name,
    this.limitAmount, {
    this.iconCode,
    this.colorHex,
    this.type,
  });
  @override
  List<Object?> get props => [id, name, limitAmount, iconCode, colorHex, type];
}

class DeleteBudgetCategory extends BudgetEvent {
  final String id;
  const DeleteBudgetCategory(this.id);
  @override
  List<Object?> get props => [id];
}

class _UpdateBudgets extends BudgetEvent {
  final List<BudgetCategory> categories;
  const _UpdateBudgets(this.categories);
  @override
  List<Object?> get props => [categories];
}

class _HandleBudgetError extends BudgetEvent {
  final String message;
  const _HandleBudgetError(this.message);
  @override
  List<Object?> get props => [message];
}

// Bloc
class BudgetBloc extends Bloc<BudgetEvent, BudgetState> {
  final BudgetRepository repository;
  StreamSubscription<List<BudgetCategory>>? _subscription;

  // Writes refetch the list right away instead of waiting up to 30 seconds
  // for the next poll, so the change shows as soon as it's saved.
  BudgetBloc({required this.repository}) : super(BudgetInitial()) {
    on<LoadBudgets>((event, emit) async {
      emit(BudgetLoading());
      _stopPolling();
      _subscription = repository.getBudgetCategoriesStream().listen(
        (categories) {
          add(_UpdateBudgets(categories));
        },
        onError: (e) {
          add(_HandleBudgetError(e.toString()));
        },
      );
    });

    on<ClearBudgets>((event, emit) {
      _generation++;
      _stopPolling();
      emit(BudgetInitial());
    });

    on<_UpdateBudgets>((event, emit) {
      // A poll that was already in flight when the budget was cleared.
      if (state is BudgetInitial) return;
      emit(BudgetLoaded(event.categories));
    });

    on<_HandleBudgetError>((event, emit) {
      if (state is BudgetInitial) return;
      emit(BudgetError(event.message));
    });

    on<AddBudgetCategory>(
      (event, emit) => _save(
        emit,
        () => repository.addBudgetCategory(
          event.name,
          event.limitAmount,
          iconCode: event.iconCode,
          colorHex: event.colorHex,
          type: event.type,
        ),
      ),
    );

    on<UpdateBudgetCategory>(
      (event, emit) => _save(
        emit,
        () => repository.updateBudgetCategory(
          event.id,
          event.name,
          event.limitAmount,
          iconCode: event.iconCode,
          colorHex: event.colorHex,
          type: event.type,
        ),
      ),
    );

    on<DeleteBudgetCategory>(
      (event, emit) =>
          _save(emit, () => repository.deleteBudgetCategory(event.id)),
    );
  }

  /// Bumped by [ClearBudgets]. A write that started before it (for the previous
  /// user) checks it and drops its result.
  int _generation = 0;

  /// Runs [write], then shows the list as it is afterwards.
  Future<void> _save(
    Emitter<BudgetState> emit,
    Future<void> Function() write,
  ) async {
    final generation = _generation;
    try {
      await write();
      if (generation != _generation) return;
      final categories = await repository.getBudgetCategories();
      if (generation != _generation) return;
      emit(BudgetLoaded(categories));
    } catch (e) {
      if (generation != _generation) return;
      emit(BudgetError(e.toString()));
    }
  }

  /// Stops the current poll without waiting for it.
  ///
  /// Regression: handlers awaited cancel(), which waits for a request already
  /// in flight. When that request failed, its error was rethrown from the
  /// handler, so a second load during a failing one crashed (Widgetbook's
  /// error mode, once bulk entry loaded accounts too). A superseded poll's
  /// result no longer matters, so it's dropped.
  void _stopPolling() {
    _subscription?.cancel().ignore();
    _subscription = null;
  }

  @override
  Future<void> close() {
    _stopPolling();
    return super.close();
  }
}
