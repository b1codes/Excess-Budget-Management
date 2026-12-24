import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:frontend/features/accounts/bloc/account_bloc.dart';
import 'package:frontend/features/accounts/models/account.dart';
import 'package:frontend/features/accounts/repositories/account_repository.dart';
import 'dart:async';

class MockAccountRepository extends Mock implements AccountRepository {}

void main() {
  late AccountRepository repository;
  late AccountBloc bloc;
  late StreamController<List<Account>> controller;

  setUp(() {
    repository = MockAccountRepository();
    controller = StreamController<List<Account>>.broadcast();
    when(
      () => repository.getAccountsStream(),
    ).thenAnswer((_) => controller.stream);
    bloc = AccountBloc(repository: repository);
  });

  tearDown(() {
    controller.close();
    bloc.close();
  });

  final tAccounts = [
    Account(
      id: '1',
      userId: 'user1',
      name: 'Checking',
      balance: 1000.0,
      createdAt: DateTime(2023, 1, 1),
    ),
  ];

  group('AccountBloc Reactive Tests', () {
    blocTest<AccountBloc, AccountState>(
      'emits [AccountLoading, AccountLoaded] when LoadAccounts is added and stream emits data',
      build: () => bloc,
      act: (bloc) async {
        bloc.add(LoadAccounts());
        await Future.delayed(Duration.zero);
        controller.add(tAccounts);
      },
      expect: () => [AccountLoading(), AccountLoaded(tAccounts)],
    );

    blocTest<AccountBloc, AccountState>(
      'emits [AccountLoaded] when stream emits new data after initial load',
      build: () => bloc,
      seed: () => AccountLoaded(tAccounts),
      act: (bloc) async {
        bloc.add(LoadAccounts());
        await Future.delayed(Duration.zero);
        controller.add(const []); // Emit new data
      },
      expect: () => [AccountLoading(), const AccountLoaded([])],
    );

    blocTest<AccountBloc, AccountState>(
      'emits [AccountError] when stream emits error',
      build: () => bloc,
      act: (bloc) async {
        bloc.add(LoadAccounts());
        await Future.delayed(Duration.zero);
        controller.addError('Error fetching accounts');
      },
      expect: () => [
        AccountLoading(),
        const AccountError('Error fetching accounts'),
      ],
    );

    blocTest<AccountBloc, AccountState>(
      'AddAccount calls repository.addAccount',
      build: () => bloc,
      setUp: () {
        when(
          () => repository.addAccount(any(), any()),
        ).thenAnswer((_) async => tAccounts.first);
      },
      act: (bloc) => bloc.add(const AddAccount('New Account', 100.0)),
      verify: (_) {
        verify(() => repository.addAccount('New Account', 100.0)).called(1);
      },
    );

    blocTest<AccountBloc, AccountState>(
      'UpdateAccount calls repository.updateAccount',
      build: () => bloc,
      setUp: () {
        when(
          () => repository.updateAccount(any(), any(), any()),
        ).thenAnswer((_) async => tAccounts.first);
      },
      act: (bloc) =>
          bloc.add(const UpdateAccount('1', 'Updated Account', 200.0)),
      verify: (_) {
        verify(
          () => repository.updateAccount('1', 'Updated Account', 200.0),
        ).called(1);
      },
    );

    blocTest<AccountBloc, AccountState>(
      'DeleteAccount calls repository.deleteAccount',
      build: () => bloc,
      setUp: () {
        when(
          () => repository.deleteAccount(any()),
        ).thenAnswer((_) async => Future.value());
      },
      act: (bloc) => bloc.add(const DeleteAccount('1')),
      verify: (_) {
        verify(() => repository.deleteAccount('1')).called(1);
      },
    );
  });

  // Regression: nothing stopped the poll on sign-out, so it kept requesting
  // the previous user's accounts (found by the E2E suite).
  group('ClearAccounts', () {
    blocTest<AccountBloc, AccountState>(
      'stops polling and forgets the accounts',
      build: () => bloc,
      act: (bloc) async {
        bloc.add(LoadAccounts());
        await Future.delayed(Duration.zero);
        controller.add(tAccounts);
        await Future.delayed(Duration.zero);
        bloc.add(ClearAccounts());
        await Future.delayed(Duration.zero);
        // The old subscription is gone, so this is never seen.
        controller.add(tAccounts);
      },
      expect: () => [
        AccountLoading(),
        AccountLoaded(tAccounts),
        AccountInitial(),
      ],
      verify: (_) => expect(controller.hasListener, isFalse),
    );

    blocTest<AccountBloc, AccountState>(
      'can load again afterwards',
      build: () => bloc,
      act: (bloc) async {
        bloc.add(ClearAccounts());
        bloc.add(LoadAccounts());
        await Future.delayed(Duration.zero);
        controller.add(tAccounts);
      },
      expect: () => [
        AccountInitial(),
        AccountLoading(),
        AccountLoaded(tAccounts),
      ],
    );

    // Regression: a change still being saved at sign-out put the previous
    // user's list (or an error) back afterwards.
    for (final failing in [false, true]) {
      test(
        'drops the ${failing ? 'failed' : 'finished'} refetch of an earlier change',
        () async {
          final pending = Completer<List<Account>>();
          when(() => repository.deleteAccount(any())).thenAnswer((_) async {});
          when(
            () => repository.getAccounts(),
          ).thenAnswer((_) => pending.future);

          bloc.add(const DeleteAccount('1'));
          await pumpEventQueue();
          bloc.add(ClearAccounts());
          await pumpEventQueue();
          if (failing) {
            pending.completeError(Exception('x'));
          } else {
            pending.complete(tAccounts);
          }
          await pumpEventQueue();

          expect(bloc.state, AccountInitial());
        },
      );
    }
  });

  late Completer<List<Account>> failing;

  // Regression: loading again while the previous poll's request was still in
  // flight awaited its cancellation, so when that request failed the error
  // was rethrown from the handler (Widgetbook's error mode crashed once bulk
  // entry loaded the list as well).
  blocTest<AccountBloc, AccountState>(
    'a second load while the first request fails drops that failure',
    build: () {
      // The completer and the bloc are created here, inside blocTest's
      // zone: a future can't deliver an error to a listener in another
      // error zone.
      failing = Completer<List<Account>>();
      var calls = 0;
      when(() => repository.getAccountsStream()).thenAnswer((_) {
        if (calls++ > 0) return controller.stream;
        return () async* {
          yield await failing.future;
        }();
      });
      return AccountBloc(repository: repository);
    },
    act: (bloc) async {
      bloc.add(LoadAccounts());
      // Let the first poll start its request.
      await Future<void>.delayed(const Duration(milliseconds: 1));
      bloc.add(LoadAccounts());
      await Future<void>.delayed(const Duration(milliseconds: 1));
      // The superseded request fails after the second load started.
      failing.completeError(Exception('server error'));
      await Future<void>.delayed(const Duration(milliseconds: 1));
      controller.add(tAccounts);
    },
    expect: () => [AccountLoading(), AccountLoaded(tAccounts)],
    errors: () => isEmpty,
  );
}
