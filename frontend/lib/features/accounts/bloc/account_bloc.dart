import 'dart:async';
import 'package:equatable/equatable.dart';
import '../models/account.dart';
import '../repositories/account_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

// States
abstract class AccountState extends Equatable {
  const AccountState();
  @override
  List<Object?> get props => [];
}

class AccountInitial extends AccountState {}

class AccountLoading extends AccountState {}

class AccountLoaded extends AccountState {
  final List<Account> accounts;
  const AccountLoaded(this.accounts);
  @override
  List<Object?> get props => [accounts];
}

class AccountError extends AccountState {
  final String message;
  const AccountError(this.message);
  @override
  List<Object?> get props => [message];
}

// Events
abstract class AccountEvent extends Equatable {
  const AccountEvent();
  @override
  List<Object?> get props => [];
}

class LoadAccounts extends AccountEvent {}

/// Stops polling and forgets the accounts, e.g. on sign-out, so the next
/// user never sees the previous user's list.
class ClearAccounts extends AccountEvent {}

class AddAccount extends AccountEvent {
  final String name;
  final double balance;
  const AddAccount(this.name, this.balance);
  @override
  List<Object?> get props => [name, balance];
}

class UpdateAccount extends AccountEvent {
  final String id;
  final String name;
  final double balance;
  const UpdateAccount(this.id, this.name, this.balance);
  @override
  List<Object?> get props => [id, name, balance];
}

class DeleteAccount extends AccountEvent {
  final String id;
  const DeleteAccount(this.id);
  @override
  List<Object?> get props => [id];
}

class _UpdateAccounts extends AccountEvent {
  final List<Account> accounts;
  const _UpdateAccounts(this.accounts);
  @override
  List<Object?> get props => [accounts];
}

class _HandleAccountError extends AccountEvent {
  final String message;
  const _HandleAccountError(this.message);
  @override
  List<Object?> get props => [message];
}

// Bloc
class AccountBloc extends Bloc<AccountEvent, AccountState> {
  final AccountRepository repository;
  StreamSubscription<List<Account>>? _subscription;

  // Writes refetch the list right away instead of waiting up to 30 seconds
  // for the next poll, so the change shows as soon as it's saved.
  AccountBloc({required this.repository}) : super(AccountInitial()) {
    on<LoadAccounts>((event, emit) async {
      emit(AccountLoading());
      _stopPolling();
      _subscription = repository.getAccountsStream().listen(
        (accounts) {
          add(_UpdateAccounts(accounts));
        },
        onError: (e) {
          add(_HandleAccountError(e.toString()));
        },
      );
    });

    on<ClearAccounts>((event, emit) {
      _generation++;
      _stopPolling();
      emit(AccountInitial());
    });

    on<_UpdateAccounts>((event, emit) {
      // A poll that was already in flight when the accounts were cleared.
      if (state is AccountInitial) return;
      emit(AccountLoaded(event.accounts));
    });

    on<_HandleAccountError>((event, emit) {
      if (state is AccountInitial) return;
      emit(AccountError(event.message));
    });

    on<AddAccount>(
      (event, emit) =>
          _save(emit, () => repository.addAccount(event.name, event.balance)),
    );

    on<UpdateAccount>(
      (event, emit) => _save(
        emit,
        () => repository.updateAccount(event.id, event.name, event.balance),
      ),
    );

    on<DeleteAccount>(
      (event, emit) => _save(emit, () => repository.deleteAccount(event.id)),
    );
  }

  /// Bumped by [ClearAccounts]. A write that started before it (for the previous
  /// user) checks it and drops its result.
  int _generation = 0;

  /// Runs [write], then shows the list as it is afterwards.
  Future<void> _save(
    Emitter<AccountState> emit,
    Future<void> Function() write,
  ) async {
    final generation = _generation;
    try {
      await write();
      if (generation != _generation) return;
      final accounts = await repository.getAccounts();
      if (generation != _generation) return;
      emit(AccountLoaded(accounts));
    } catch (e) {
      if (generation != _generation) return;
      emit(AccountError(e.toString()));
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
