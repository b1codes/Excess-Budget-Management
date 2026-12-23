// An in-memory stand-in for the whole API that remembers what it's told, for
// tests that use the app rather than assert on single requests: what the UI
// creates, edits and deletes really changes what it shows next.
//
// Requests are validated against backend/openapi.json and answered with a 422
// when they break it, and every response is checked against it too, so the fake
// can't drift from the real API. Rollups (balances, spending, goal progress)
// mirror backend/apps/common/rollups.py.

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../contract/openapi_contract.dart';
import 'api_fixtures.dart';

typedef Json = Map<String, dynamic>;

/// How the network behaves. Set [StatefulApi.weather] at any time.
class Weather {
  const Weather({
    this.name = 'good',
    this.maxLatency = Duration.zero,
    this.failureRate = 0,
    this.offline = false,
  });

  static const good = Weather();
  static const slow = Weather(name: 'slow', maxLatency: Duration(seconds: 8));
  static const flaky = Weather(
    name: 'flaky',
    maxLatency: Duration(seconds: 2),
    failureRate: 0.4,
  );
  static const down = Weather(name: 'offline', offline: true);
  static const all = [good, slow, flaky, down];

  final String name;

  /// Each response takes a random time up to this long.
  final Duration maxLatency;

  /// The share of requests that get a 500, a 502 or a dropped connection.
  final double failureRate;
  final bool offline;
}

class StatefulApi implements HttpClientAdapter {
  StatefulApi(this.contract, {int seed = 0}) : _random = Random(seed);

  final OpenApiContract contract;
  final Random _random;

  Weather weather = Weather.good;

  /// While set, requests wait for it to complete before being handled.
  Completer<void>? held;

  /// Whether the session is valid. While false, secured endpoints and
  /// /auth/refresh answer 401.
  bool signedIn = true;

  /// Every request, as `METHOD /path`, in order.
  final requests = <String>[];

  /// Requests the real API would have rejected (422 or 404 route), with why.
  final rejected = <String>[];

  final _accounts = <Json>[];
  final _categories = <Json>[];
  final _expenses = <Json>[];
  final _income = <Json>[];
  final _goals = <Json>[];
  final _allocations = <Json>[];
  final Json _settings = overtimeSettingsJson();
  Json _user = userJson();
  int _nextId = 0;

  List<Json> get accounts => _accounts;
  List<Json> get categories => _categories;
  List<Json> get expenses => _expenses;
  List<Json> get income => _income;
  List<Json> get goals => _goals;
  List<Json> get allocations => _allocations;
  Json get user => _user;

  /// Fills the account with a bit of everything, long and odd names included.
  void seedSampleData() {
    final checking = _send('POST', '/accounts', {
      'name': 'Checking',
      'balance': '1500.00',
    })['id'];
    final joint = _send('POST', '/accounts', {
      'name': 'Joint household savings account for the long-planned move 🏡',
      'balance': '9999999999.99',
    })['id'];
    _send('POST', '/accounts', {'name': 'محفظة 👨‍👩‍👧‍👦', 'balance': '0'});
    final groceries = _send('POST', '/budget/categories', {
      'name': 'Groceries',
      'limit_amount': '400.00',
      'icon_code': 0xe59c,
      'color_hex': '#FF4CAF50',
    })['id'];
    _send('POST', '/budget/categories', {
      'name': 'Averylongcategorynamewithoutasinglespacetobreaktheline',
      'limit_amount': '0',
    });
    final salary = _send('POST', '/budget/categories', {
      'name': 'Side income',
      'limit_amount': '1000',
      'category_type': 'income',
    })['id'];
    final fund = _send('POST', '/goals', {
      'name': 'Emergency fund',
      'target_amount': '5000.00',
      'type': 'short_term',
      'target_date': '2026-12-31',
    })['id'];
    final laptop = _send('POST', '/goals', {
      'name': 'A new laptop, a stand, two monitors and a comfortable chair',
      'target_amount': '3000.00',
      'type': 'long_term',
      'category': 'purchase',
    })['id'];
    _send('POST', '/goals', {
      'name': 'House deposit',
      'target_amount': '0',
      'type': 'long_term',
    });
    final linked = _goals.last['id'];
    _send('POST', '/goals/$linked/accounts', {'account_id': joint});
    for (final name in ['Laptop', 'Monitors', 'Chair']) {
      _send('POST', '/goals/$laptop/subgoals', {
        'name': name,
        'target_amount': '1000.00',
        'current_amount': '250.00',
      });
    }
    for (final (amount, description) in [
      ('42.50', 'Weekly shop'),
      ('600.00', ''),
      ('9999999999.99', 'A description that goes on for quite a while 🛒🛒🛒'),
    ]) {
      _send('POST', '/expenses', {
        'budget_category_id': groceries,
        'account_id': checking,
        'amount': amount,
        'description': description,
        'date': '2026-01-14',
      });
    }
    _send('POST', '/income/extra', {
      'amount': '250.00',
      'description': 'Freelance',
      'date_received': '2026-01-10',
      'account_id': checking,
      'budget_category_id': salary,
    });
    _send('POST', '/allocations', {'goal_id': fund, 'amount': '100.00'});
    requests.clear();
  }

  /// Fills the account with [n] of everything, for performance tests. The first
  /// account and category have all the transactions, the first goal all the
  /// subgoals and allocations.
  void seedMany(int n) {
    for (var i = 0; i < n; i++) {
      _send('POST', '/accounts', {'name': 'Account $i', 'balance': '100.00'});
      _send('POST', '/budget/categories', {
        'name': 'Category $i',
        'limit_amount': '400.00',
      });
      _send('POST', '/goals', {
        'name': 'Goal $i',
        'target_amount': '5000.00',
        'type': 'short_term',
      });
      _send('POST', '/goals/${_goals.first['id']}/subgoals', {
        'name': 'Subgoal $i',
        'target_amount': '100.00',
      });
      _send('POST', '/expenses', {
        'budget_category_id': _categories.first['id'],
        'account_id': _accounts.first['id'],
        'amount': '1.00',
        'description': 'Expense $i',
        'date': '2026-01-14',
      });
      _send('POST', '/income/extra', {
        'amount': '1.00',
        'description': 'Income $i',
        'date_received': '2026-01-10',
        'account_id': _accounts.first['id'],
      });
      _send('POST', '/allocations', {
        'goal_id': _goals.first['id'],
        'amount': '1.00',
      });
    }
    requests.clear();
  }

  /// Adds an account, a category, a goal and an expense called [name].
  void addNamed(String name) {
    final account = _send('POST', '/accounts', {
      'name': name,
      'balance': '9999999999.99',
    })['id'];
    final category = _send('POST', '/budget/categories', {
      'name': name,
      'limit_amount': '9999999999.99',
    })['id'];
    _send('POST', '/goals', {
      'name': name,
      'target_amount': '9999999999.99',
      'type': 'short_term',
    });
    _send('POST', '/expenses', {
      'budget_category_id': category,
      'account_id': account,
      'amount': '9999999999.99',
      'description': name,
      'date': '2026-01-15',
    });
  }

  /// Answers the next secured request with a 401, once, as when the access
  /// token has run out but the refresh token still works.
  void expireAccessToken({bool thenGoOffline = false}) {
    _accessExpired = true;
    _offlineAfterRefresh = thenGoOffline;
  }

  bool _accessExpired = false;
  bool _offlineAfterRefresh = false;

  Json _send(String method, String path, Json body) {
    final (status, reply) = _handle(method, path, const {}, body);
    if (status != 201) throw StateError('$method $path -> $status $reply');
    return reply! as Json;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add('${options.method} ${options.path}');
    final weather = this.weather;
    if (weather.maxLatency > Duration.zero) {
      await Future<void>.delayed(
        Duration(
          milliseconds: _random.nextInt(weather.maxLatency.inMilliseconds),
        ),
      );
    }
    await held?.future;
    if (this.weather.offline) _drop(options);

    (int, Object?) result = (500, null);
    if (_random.nextDouble() < weather.failureRate) {
      switch (_random.nextInt(3)) {
        case 0:
          _drop(options);
        case 1:
          result = (502, _error('upstream_error', 'Upstream is unavailable'));
      }
    } else {
      result = _handle(
        options.method,
        options.path,
        options.queryParameters,
        options.data,
      );
    }
    final (status, body) = result;
    // A plain 500 is Django's HTML error page.
    return ResponseBody.fromString(
      status == 500
          ? '<h1>Server Error (500)</h1>'
          : body == null
          ? ''
          : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [
          status == 500 ? 'text/html' : Headers.jsonContentType,
        ],
      },
    );
  }

  Never _drop(RequestOptions options) => throw DioException(
    requestOptions: options,
    type: DioExceptionType.connectionError,
    message: 'Connection failed',
  );

  @override
  void close({bool force = false}) {}

  static Json _error(String code, String message) => {
    'error': {'code': code, 'message': message, 'details': null},
  };

  /// For documented operations this fake doesn't do, such as signing in with a
  /// third party: to the app, that provider is having an outage.
  static final _unavailable = (
    502,
    _error('upstream_error', 'Upstream is unavailable'),
  );

  static final _notFound = (404, _error('not_found', 'Not found.'));

  (int, Object?) _handle(
    String method,
    String path,
    Map<String, dynamic> query,
    Object? data,
  ) {
    final operation = contract.match(method, path);
    if (operation == null) {
      rejected.add('$method $path: no such operation');
      return (404, {'detail': 'Not Found'});
    }
    if (operation.requiresAuth && _accessExpired) {
      _accessExpired = false;
      return (401, {'detail': 'Unauthorized'});
    }
    if (operation.requiresAuth && !signedIn) {
      return (401, {'detail': 'Unauthorized'});
    }
    // Through JSON, as on the wire: catches values that can't be encoded, and
    // stops the client and the fake from sharing objects.
    final Object? body = jsonDecode(jsonEncode(data));
    final schema = operation.requestSchema;
    if (schema != null) {
      final problems = [
        ...contract.validate(
          body,
          schema,
          direction: Direction.request,
          opaqueIds: true,
        ),
        ..._tooBig(body),
      ];
      if (problems.isNotEmpty) {
        rejected.add('$method $path: ${problems.first}');
        return (
          422,
          {
            'detail': [
              {
                'type': 'value_error',
                'loc': ['body', 'payload'],
                'msg': problems.first,
              },
            ],
          },
        );
      }
    }

    final (status, reply) = _route(
      method,
      path.substring(1).split('/'),
      query,
      body is Json ? body : const {},
    );
    if (status >= 300) return (status, reply);
    final (documented, responseSchema) = operation.success;
    final problems = responseSchema == null
        ? const <String>[]
        : contract.validate(reply, responseSchema, opaqueIds: true);
    if (status != documented || problems.isNotEmpty) {
      throw StateError(
        'StatefulApi broke the contract on $method $path ($status): $problems',
      );
    }
    return (status, jsonDecode(jsonEncode(reply)));
  }

  /// The API takes at most ten digits before the decimal point, which the
  /// schema only says with a pattern that OpenApiContract doesn't read.
  static Iterable<String> _tooBig(Object? body) sync* {
    if (body is! Json) return;
    for (final MapEntry(:key, :value) in body.entries) {
      if (value is! String || !_moneyFields.contains(key)) continue;
      final amount = double.parse(value);
      if (amount.abs() >= 1e10) yield '$key: too many digits';
      if (key == 'excess_funds' && amount <= 0) yield '$key: must be positive';
      if (key == 'balance' && amount < 0) yield '$key: must not be negative';
    }
  }

  static const _moneyFields = {
    'balance',
    'limit_amount',
    'target_amount',
    'current_amount',
    'amount',
    'excess_funds',
    'standard_contribution',
    'hourly_base_rate',
  };

  (int, Object?) _route(
    String method,
    List<String> path,
    Map<String, dynamic> query,
    Json body,
  ) {
    switch ((method, path)) {
      case ('POST', ['auth', 'signup']):
        signedIn = true;
        _user = userJson(email: body['email'] as String);
        return (201, authResultJson(user: _user));
      case ('POST', ['auth', 'login']):
        // Any password works but this one, so both outcomes can be reached.
        if (body['password'] == 'wrong') {
          return (401, _error('auth_error', 'Invalid email or password.'));
        }
        signedIn = true;
        return (200, authResultJson(user: _user));
      case ('POST', ['auth', 'refresh']):
        if (_offlineAfterRefresh) weather = Weather.down;
        _offlineAfterRefresh = false;
        return signedIn
            ? (200, {'access': 'access-2', 'refresh': 'refresh-2'})
            : (401, _error('auth_error', 'Invalid or expired refresh token.'));
      case ('POST', ['auth', 'password-reset', 'request']):
        return (204, null);
      case ('POST', ['auth', 'password-reset', 'confirm']):
        signedIn = false;
        return (204, null);
      case ('GET', ['auth', 'me']):
        return (200, _user);
      case ('PATCH', ['auth', 'me']):
        _update(_user, body);
        return (200, _user);

      case ('GET', ['accounts']):
        return (200, _accounts);
      case ('POST', ['accounts']):
        return _create(
          _accounts,
          accountJson(
            id: _id('acc'),
            name: body['name'] as String,
            balance: _money(body['balance']),
          ),
        );
      case ('PATCH', ['accounts', final id]):
        final account = _find(_accounts, id);
        if (account == null) return _notFound;
        _update(account, body);
        _recomputeLinkedGoals(id);
        return (200, account);
      case ('DELETE', ['accounts', final id]):
        if (_find(_accounts, id) == null) return _notFound;
        _remove(_accounts, id);
        for (final row in [..._expenses, ..._income, ..._allocations]) {
          if (row['account_id'] == id) row['account_id'] = null;
        }
        for (final goal in _goals) {
          if ((goal['account_ids'] as List).remove(id)) {
            _recomputeFromAccounts(goal);
          }
        }
        return (204, null);

      case ('GET', ['budget', 'categories']):
        return (200, _categories);
      case ('POST', ['budget', 'categories']):
        return _create(
          _categories,
          budgetCategoryJson(
            id: _id('cat'),
            name: body['name'] as String,
            limitAmount: _money(body['limit_amount']),
            spentAmount: '0.00',
            categoryType: body['category_type'] as String? ?? 'expense',
            iconCode: body['icon_code'] as int?,
            colorHex: body['color_hex'] as String?,
          ),
        );
      case ('PATCH', ['budget', 'categories', final id]):
        final category = _find(_categories, id);
        if (category == null) return _notFound;
        _update(category, body);
        return (200, category);
      case ('DELETE', ['budget', 'categories', final id]):
        if (_find(_categories, id) == null) return _notFound;
        for (final expense in _expenses.toList()) {
          if (expense['budget_category_id'] != id) continue;
          _apply(expense, -1);
          _expenses.remove(expense);
        }
        for (final row in _income) {
          if (row['budget_category_id'] == id) row['budget_category_id'] = null;
        }
        _remove(_categories, id);
        return (204, null);

      case ('GET', ['expenses']):
        return (200, _filtered(_expenses, query, 'date'));
      case ('POST', ['expenses']):
        if (!_refersToRealRecords(body)) return _notFound;
        final expense = expenseJson(
          id: _id('exp'),
          budgetCategoryId: body['budget_category_id'] as String,
          accountId: body['account_id'] as String?,
          amount: _money(body['amount']),
          description: body['description'] as String? ?? '',
          date: body['date'] as String,
        );
        _apply(expense, 1);
        return _create(_expenses, expense);
      case ('DELETE', ['expenses', final id]):
        final expense = _find(_expenses, id);
        if (expense == null) return _notFound;
        _apply(expense, -1);
        _remove(_expenses, id);
        return (204, null);

      case ('GET', ['income', 'extra']):
        return (200, _filtered(_income, query, 'date_received'));
      case ('POST', ['income', 'extra']):
        if (!_refersToRealRecords(body)) return _notFound;
        final income = extraIncomeJson(
          id: _id('inc'),
          amount: _money(body['amount']),
          description: body['description'] as String? ?? '',
          dateReceived: body['date_received'] as String,
          accountId: body['account_id'] as String?,
          budgetCategoryId: body['budget_category_id'] as String?,
        );
        _apply(income, -1);
        return _create(_income, income);
      case ('DELETE', ['income', 'extra', final id]):
        final income = _find(_income, id);
        if (income == null) return _notFound;
        _apply(income, 1);
        _remove(_income, id);
        return (204, null);

      case ('GET', ['income', 'overtime', 'settings']):
        return (200, _settings);
      case ('PATCH', ['income', 'overtime', 'settings']):
        _update(_settings, body);
        return (200, _settings);
      case ('POST', ['income', 'overtime', 'projections']):
        return _project(body);

      case ('GET', ['goals']):
        return (200, _goals);
      case ('POST', ['goals']):
        return _create(
          _goals,
          goalJson(
            id: _id('goal'),
            name: body['name'] as String,
            targetAmount: _money(body['target_amount']),
            currentAmount: '0.00',
            targetDate: body['target_date'] as String?,
            type: body['type'] as String,
            category: body['category'] as String? ?? 'savings',
            subGoals: [],
            accountIds: [],
          ),
        );
      case (_, ['goals', final id, ...final rest]):
        final goal = _find(_goals, id);
        if (goal == null) return _notFound;
        return _routeGoal(method, goal, rest, body);

      case ('GET', ['allocations', 'summary']):
        double total(String category) => _allocations
            .where(
              (a) =>
                  _find(_goals, a['goal_id'] as String?)?['category'] ==
                  category,
            )
            .fold(0, (sum, a) => sum + _cents(a['amount']) / 100);
        return (
          200,
          {
            'totalSavings': total('savings'),
            'totalPurchases': total('purchase'),
          },
        );
      case ('GET', ['allocations']):
        return (200, _allocations.reversed.toList());
      case ('POST', ['allocations']):
        final goal = _find(_goals, body['goal_id'] as String?);
        if (goal == null || !_refersToRealRecords(body)) return _notFound;
        final allocation = allocationJson(
          id: _id('alloc'),
          goalId: goal['id'] as String,
          subGoalId: body['sub_goal_id'] as String?,
          accountId: body['account_id'] as String?,
          amount: _money(body['amount']),
        );
        final cents = _cents(allocation['amount']);
        _addTo(_find(_accounts, allocation['account_id']), 'balance', -cents);
        final subGoal = _find(
          (goal['sub_goals'] as List).cast(),
          allocation['sub_goal_id'],
        );
        if (subGoal != null) {
          _addTo(subGoal, 'current_amount', cents);
          _recomputeFromSubGoals(goal);
        } else {
          _addTo(goal, 'current_amount', cents);
        }
        return _create(_allocations, allocation);

      case ('POST', ['suggestions', 'generate']):
        return (200, _suggest(_cents(body['excess_funds'])));
    }
    return _unavailable;
  }

  (int, Object?) _routeGoal(
    String method,
    Json goal,
    List<String> path,
    Json body,
  ) {
    final subGoals = (goal['sub_goals'] as List).cast<Json>();
    final accountIds = (goal['account_ids'] as List).cast<String>();
    switch ((method, path)) {
      case ('GET', []):
        return (200, goal);
      case ('DELETE', []):
        for (final allocation in _allocations.toList()) {
          if (allocation['goal_id'] != goal['id']) continue;
          final account = _find(_accounts, allocation['account_id']);
          _addTo(account, 'balance', _cents(allocation['amount']));
          _allocations.remove(allocation);
        }
        _goals.remove(goal);
        return (204, null);
      case ('POST', ['subgoals']):
        final created = subGoalJson(
          id: _id('sub'),
          goalId: goal['id'] as String,
          name: body['name'] as String,
          targetAmount: _money(body['target_amount']),
          currentAmount: _money(body['current_amount']),
        );
        (goal['sub_goals'] as List).add(created);
        _recomputeFromSubGoals(goal);
        return (201, created);
      case ('PATCH', ['subgoals', final id]):
        final subGoal = _find(subGoals, id);
        if (subGoal == null) return _notFound;
        _update(subGoal, body);
        _recomputeFromSubGoals(goal);
        return (200, subGoal);
      case ('DELETE', ['subgoals', final id]):
        if (_find(subGoals, id) == null) return _notFound;
        (goal['sub_goals'] as List).removeWhere((s) => (s as Map)['id'] == id);
        for (final allocation in _allocations) {
          if (allocation['sub_goal_id'] == id) allocation['sub_goal_id'] = null;
        }
        _recomputeFromSubGoals(goal);
        return (204, null);
      case ('POST', ['accounts']):
        final id = body['account_id'] as String;
        if (_find(_accounts, id) == null) return _notFound;
        if (!accountIds.contains(id)) (goal['account_ids'] as List).add(id);
        _recomputeFromAccounts(goal);
        return (
          201,
          {'goal_id': goal['id'], 'account_id': id, 'created_at': kCreatedAt},
        );
      case ('DELETE', ['accounts', final id]):
        if (_find(_accounts, id) == null) return _notFound;
        (goal['account_ids'] as List).remove(id);
        _recomputeFromAccounts(goal);
        return (204, null);
    }
    return _unavailable;
  }

  (int, Object?) _project(Json body) {
    double number(String key, [double fallback = 0]) =>
        double.parse('${body[key] ?? _settings[key] ?? fallback}');
    final net =
        number('hourly_base_rate') *
        number('overtime_multiplier') *
        (1 - number('estimated_tax_rate'));
    final weekly = net * number('overtime_hours_per_week');
    final monthly = weekly * 52 / 12;
    final contribution = number('standard_contribution');

    Json? target = _find(_goals, body['goal_id'] as String?);
    if (body['goal_id'] != null && target == null) return _notFound;
    if (body['subgoal_id'] != null) {
      target = _find([
        for (final goal in _goals) ...(goal['sub_goals'] as List).cast<Json>(),
      ], body['subgoal_id'] as String?);
      if (target == null) return _notFound;
    }
    String? monthsAt(double rate) => target == null || rate <= 0
        ? null
        : (max(
                    0,
                    _cents(target['target_amount']) -
                        _cents(target['current_amount']),
                  ) /
                  100 /
                  rate)
              .toStringAsFixed(2);
    final standard = monthsAt(contribution);
    final withOvertime = monthsAt(contribution + monthly);
    return (
      200,
      overtimeProjectionJson(
        netHourlyRate: net.toStringAsFixed(2),
        weekly: weekly.toStringAsFixed(2),
        monthly: monthly.toStringAsFixed(2),
        totalHoursNeeded: monthsAt(net),
        monthsStandard: standard,
        monthsWithOvertime: withOvertime,
        monthsSaved: standard == null || withOvertime == null
            ? null
            : (double.parse(standard) - double.parse(withOvertime))
                  .toStringAsFixed(2),
      ),
    );
  }

  /// Splits the money over up to three goals and accounts, as Gemini might.
  Json _suggest(int cents) {
    final targets = [
      for (final goal in _goals.take(2)) ('goal', goal),
      for (final account in _accounts.take(1)) ('account', account),
    ];
    final share = targets.isEmpty ? 0 : cents ~/ targets.length;
    return suggestResultJson(
      allocations: [
        if (share > 0)
          for (final (type, record) in targets)
            suggestionJson(
              type: type,
              id: record['id'] as String,
              name: record['name'] as String,
              amount: _format(share),
            ),
      ],
      totalAllocated: _format(share * targets.length),
    );
  }

  // ── Records ───────────────────────────────────────────────────────────────

  String _id(String prefix) => '$prefix-${++_nextId}';

  (int, Json) _create(List<Json> rows, Json row) {
    rows.add(row);
    return (201, row);
  }

  Json? _find(List<Json> rows, Object? id) =>
      rows.where((r) => r['id'] == id).firstOrNull;

  void _remove(List<Json> rows, String id) =>
      rows.removeWhere((r) => r['id'] == id);

  /// Applies a PATCH: null means "leave alone", and money is normalized.
  void _update(Json row, Json changes) {
    for (final MapEntry(:key, :value) in changes.entries) {
      if (value == null) continue;
      row[key] = _moneyFields.contains(key) ? _money(value) : value;
    }
  }

  bool _refersToRealRecords(Json body) =>
      (body['account_id'] == null ||
          _find(_accounts, body['account_id']) != null) &&
      (body['budget_category_id'] == null ||
          _find(_categories, body['budget_category_id']) != null);

  /// [query]'s filters, newest [dateField] first.
  List<Json> _filtered(
    List<Json> rows,
    Map<String, dynamic> query,
    String dateField,
  ) =>
      rows
          .where((r) => query.entries.every((q) => r[q.key] == q.value))
          .toList()
        ..sort(
          (a, b) => (b[dateField] as String).compareTo(a[dateField] as String),
        );

  // ── Money ─────────────────────────────────────────────────────────────────

  static int _cents(Object? value) =>
      (double.parse('${value ?? 0}') * 100).round();
  static String _format(int cents) => (cents / 100).toStringAsFixed(2);
  static String _money(Object? value) => _format(_cents(value));

  void _addTo(Json? row, String field, int cents) {
    if (row != null) row[field] = _format(_cents(row[field]) + cents);
  }

  /// Applies an expense to its account and category ([sign] 1), or undoes it
  /// (-1). Extra income is an expense with the sign flipped.
  void _apply(Json row, int sign) {
    final cents = _cents(row['amount']) * sign;
    _addTo(_find(_accounts, row['account_id']), 'balance', -cents);
    final category = _find(_categories, row['budget_category_id']);
    final isIncome = category?['category_type'] == 'income';
    _addTo(category, 'spent_amount', isIncome ? -cents : cents);
  }

  void _recomputeFromSubGoals(Json goal) {
    final subGoals = (goal['sub_goals'] as List).cast<Json>();
    if (subGoals.isEmpty) return;
    for (final field in ['target_amount', 'current_amount']) {
      goal[field] = _format(
        subGoals.fold(0, (sum, s) => sum + _cents(s[field])),
      );
    }
  }

  void _recomputeFromAccounts(Json goal) {
    final ids = goal['account_ids'] as List;
    goal['current_amount'] = _format(
      _accounts
          .where((a) => ids.contains(a['id']))
          .fold(0, (sum, a) => sum + _cents(a['balance'])),
    );
  }

  void _recomputeLinkedGoals(String accountId) {
    for (final goal in _goals) {
      if ((goal['account_ids'] as List).contains(accountId)) {
        _recomputeFromAccounts(goal);
      }
    }
  }
}
