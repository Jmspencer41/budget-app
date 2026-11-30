import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Build setting from `--dart-define=API_BASE=...`:
///   empty (the default)  local only mode, nothing is sent to a server
///   same-origin          web build served by the API itself (the Docker image);
///                        talks to whatever address the page was loaded from
///   a full URL           talks to that server, for example http://localhost:8080
const _apiBaseSetting = String.fromEnvironment('API_BASE', defaultValue: '');

/// The address every request starts with. Empty means local only mode.
final String apiBaseUrl = _resolveApiBase(_apiBaseSetting);

String _resolveApiBase(String setting) {
  if (setting != 'same-origin') return setting;
  // On the web, Uri.base is the page's own address. Anywhere else it is a
  // file path with no origin, so fall back to local only mode instead of crashing.
  final page = Uri.base;
  if (page.scheme == 'http' || page.scheme == 'https') return page.origin;
  return '';
}

class ApiException implements Exception {
  final String message;

  /// The HTTP status the server answered with, or null when there was no response to read.
  final int? statusCode;

  ApiException(this.message, [this.statusCode]);

  /// The saved token was rejected (expired, or the server's JWT_SECRET changed).
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

class BudgetApi {
  final String base;
  String? token;

  BudgetApi([String? base]) : base = base ?? apiBaseUrl;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  /// True while the server has no accounts yet (first run). Open, no token needed.
  Future<bool> needsSetup() async {
    final body = await _object('GET', '/api/users/setup');
    return body['needsSetup'] == true;
  }

  /// First run only: creates the server's admin account and signs it in.
  Future<Account> setupAdmin(Account account) async {
    try {
      final body = await _object('POST', '/api/users/setup', {
        'firstName': account.firstName,
        'lastName': account.lastName,
        'email': account.email,
        'password': account.password,
      });
      return _account(body, account.password);
    } on ApiException catch (error) {
      if (error.statusCode == 409) {
        throw ApiException('This server is already set up. Sign in instead.', 409);
      }
      rethrow;
    }
  }

  /// Admin only: adds an account for someone else. The admin stays signed in as themselves.
  Future<void> addAccount({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
  }) async {
    try {
      await _object('POST', '/api/users', {
        'firstName': firstName,
        'lastName': lastName,
        'email': email,
        'password': password,
      });
    } on ApiException catch (error) {
      if (error.statusCode == 409) {
        throw ApiException('An account with $email already exists.', 409);
      }
      if (error.statusCode == 403) {
        throw ApiException('Only the server admin can add accounts.', 403);
      }
      rethrow;
    }
  }

  Future<Account> login(String email, String password) async {
    final body = await _object('POST', '/api/users/login', {
      'email': email.trim(),
      'password': password,
    });
    return _account(body, password);
  }

  Future<String> createBudget({required String title}) async {
    final body = await _object('POST', '/api/budgets', {'title': title}); // the server makes the signed in user the owner
    return body['id'] as String;
  }

  Future<void> addMember({
    required String budgetId,
    required String name,
    required String email,
    required BudgetRole role,
  }) async {
    final userId = await _userIdFor(name, email);
    try {
      await _object('POST', '/api/budgetmembers', {
        'budgetId': budgetId,
        'userId': userId,
        'role': role.name.toUpperCase(),
      });
    } on ApiException catch (error) {
      if (error.statusCode == 409) {
        throw ApiException('That person is already on this budget.', 409);
      }
      rethrow;
    }
  }

  Future<void> addCategory({
    required String budgetId,
    required String name,
    required CategoryKind kind,
    required CategoryFrequency frequency,
    DateTime? anchorDate,
    required double target,
  }) async {
    final isGoal = kind == CategoryKind.goal;
    await _object('POST', '/api/categories', {
      'budgetId': budgetId,
      'name': name,
      'categoryType': isGoal ? 'GOAL' : 'RECURRING',
      'frequency': isGoal ? null : frequency.name.toUpperCase(),
      'amountCents': _cents(target),
      'anchorDate': isGoal || anchorDate == null ? null : _date(anchorDate),
    });
  }

  Future<void> addExpense({
    required String categoryId,
    String? merchant,
    required String label,
    required double amount,
    required DateTime date,
  }) async {
    await _object('POST', '/api/transactions', {
      'categoryId': categoryId,
      'merchantName': merchant, // null when no store; the server finds or creates the store by name
      'description': label,
      'amountCents': _cents(amount),
      'transactionDate': _date(date),
    });
  }

  /// Store names already used on this budget, for the suggestions under "Where was it from".
  Future<List<String>> loadMerchants(String budgetId) async {
    final rows = await _list('/api/merchants/budget/$budgetId');
    final names = <String>[];
    for (final row in rows) {
      final name = row['name'] as String?;
      if (name != null && name.isNotEmpty) names.add(name);
    }
    return names;
  }

  Future<void> addIncome(IncomeSource source) async {
    await _object('POST', '/api/incomesources', {
      'budgetId': source.budgetId,
      'autoGenerate': source.kind.isAutomatic,
      ..._incomeSchedule(source),
    });
  }

  Future<void> updateIncome(IncomeSource source) async {
    await _object('PUT', '/api/incomesources/${source.id}', _incomeSchedule(source));
  }

  /// The fields that POST and PUT share: name, amount, and the pay schedule.
  Map<String, dynamic> _incomeSchedule(IncomeSource source) {
    final automatic = source.kind.isAutomatic;
    final frequency = source.frequency ?? PayFrequency.monthly;
    return {
      'name': source.name,
      'amountCents': automatic ? _cents(source.paycheckAmount) : 0,
      'frequency': automatic ? _apiFrequency(frequency) : 'IRREGULAR',
      // Phase 6 adds a date picker. Until then a new paycheck starts today.
      'anchorDate': automatic ? _date(source.anchorDate ?? DateTime.now()) : null,
      'secondPayDay': automatic && frequency == PayFrequency.semimonthly ? source.secondPayDay : null,
    };
  }

  Future<void> logPayment({
    required String incomeSourceId,
    required double amount,
    required DateTime date,
  }) async {
    await _object('POST', '/api/incomeentries', {
      'incomeSourceId': incomeSourceId,
      'amountCents': _cents(amount),
      'receivedDate': _date(date),
    });
  }

  Future<void> deleteBudget(String budgetId) async {
    await _object('DELETE', '/api/budgets/$budgetId');
  }

  Future<void> deleteCategory(String categoryId) async {
    await _object('DELETE', '/api/categories/$categoryId');
  }

  Future<void> deleteExpense(String transactionId) async {
    await _object('DELETE', '/api/transactions/$transactionId');
  }

  Future<void> deleteMember(String memberId) async {
    await _object('DELETE', '/api/budgetmembers/$memberId');
  }

  Future<void> deleteIncome(String incomeSourceId) async {
    await _object('DELETE', '/api/incomesources/$incomeSourceId');
  }

  Future<void> deletePayment(String incomeEntryId) async {
    await _object('DELETE', '/api/incomeentries/$incomeEntryId');
  }

  Future<List<PeriodSummary>> loadHistory(String categoryId, {int periods = 12}) async {
    final rows = await _list('/api/categories/$categoryId/history?periods=$periods');
    final history = <PeriodSummary>[];
    for (final row in rows) {
      history.add(
        PeriodSummary(
          start: DateTime.parse(row['periodStart'] as String),
          end: DateTime.parse(row['periodEnd'] as String),
          limit: _dollars(row['limitCents']),
          spent: _dollars(row['spentCents']),
        ),
      );
    }
    return history;
  }

  Future<List<Expense>> loadExpenses(String categoryId, {DateTime? from, DateTime? to}) async {
    final params = <String>[];
    if (from != null) params.add('from=${_date(from)}');
    if (to != null) params.add('to=${_date(to)}');
    final query = params.isEmpty ? '' : '?${params.join('&')}';
    final rows = await _list('/api/transactions/category/$categoryId$query');
    final expenses = <Expense>[];
    for (final row in rows) {
      expenses.add(_expense(row));
    }
    return expenses;
  }

  /// Every budget the signed in user is a member of. The server knows who that is from the token.
  Future<List<Budget>> loadBudgets() async {
    final rows = await _list('/api/budgets');
    final budgets = <Budget>[];
    for (final row in rows) {
      final id = row['id'] as String;
      budgets.add(
        Budget(
          id: id,
          name: row['title'] as String? ?? '',
          members: await _members(id),
          categories: await _categories(id),
        ),
      );
    }
    return budgets;
  }

  Future<List<IncomeSource>> loadIncome(List<Budget> budgets) async {
    final sources = <IncomeSource>[];
    final asOf = _date(DateTime.now()); // the device's own date, so the server uses the user's timezone
    for (final budget in budgets) {
      final rows = await _list('/api/incomesources/budget/${budget.id}?asOf=$asOf');
      for (final row in rows) {
        final id = row['id'] as String;
        final automatic = row['autoGenerate'] == true;
        final entries = await _list('/api/incomeentries/source/$id');
        sources.add(
          IncomeSource(
            id: id,
            budgetId: budget.id,
            name: row['name'] as String? ?? '',
            kind: automatic ? IncomeKind.paycheck : IncomeKind.sideHustle,
            frequency: _payFrequency(row['frequency'] as String?),
            paycheckAmount: _dollars(row['amountCents']),
            anchorDate: DateTime.tryParse(row['anchorDate'] as String? ?? ''),
            secondPayDay: (row['secondPayDay'] as num?)?.toInt(),
            receivedThisMonth: _dollars(row['receivedThisMonthCents']),
            expectedThisMonth: _dollars(row['expectedThisMonthCents']),
            nextPayDate: DateTime.tryParse(row['nextPayDate'] as String? ?? ''),
            payments: [
              for (final entry in entries)
                IncomePayment(
                  id: entry['id'] as String? ?? '',
                  amount: _dollars(entry['amountCents']),
                  date: DateTime.tryParse(entry['receivedDate'] as String? ?? '') ?? DateTime.now(),
                ),
            ],
          ),
        );
      }
    }
    return sources;
  }

  Future<String> _userIdFor(String name, String email) async {
    try {
      final existing = await _object('GET', '/api/users/by-email?email=${Uri.encodeQueryComponent(email)}');
      return existing['id'] as String;
    } on ApiException catch (error) {
      if (error.statusCode == 404) {
      	throw ApiException('No account found for $email. Ask the server admin to create their account first.', 404);
      }
      rethrow;
    }
  }

  Future<List<Member>> _members(String budgetId) async {
    final rows = await _list('/api/budgetmembers/budget/$budgetId');
    return [
      for (final row in rows)
        Member(
          row['name'] as String? ?? 'Member',
          _role(row['role'] as String?),
          id: row['id'] as String?,
          userId: row['userId'] as String?,
        ),
    ];
  }

  Future<List<BudgetCategory>> _categories(String budgetId) async {
    final rows = await _list('/api/categories/budget/$budgetId');
    final categories = <BudgetCategory>[];
    // The category screens need the current period, and the Overview and budget
    // "this month" totals need the whole calendar month. Load the range that covers both.
    // BudgetCategory.periodExpenses still filters down to just the period.
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1);
    final monthEnd = DateTime(now.year, now.month + 1, 0); // day 0 = last day of this month
    for (final row in rows) {
      final id = row['id'] as String;
      final periodStart = DateTime.tryParse(row['periodStart'] as String? ?? '');
      final periodEnd = DateTime.tryParse(row['periodEnd'] as String? ?? '');
      DateTime? from; // stays null for goals, which load every transaction
      DateTime? to;
      if (periodStart != null && periodEnd != null) {
        from = periodStart.isBefore(monthStart) ? periodStart : monthStart;
        to = periodEnd.isAfter(monthEnd) ? periodEnd : monthEnd;
      }
      final expenses = await loadExpenses(id, from: from, to: to);
      categories.add(
        BudgetCategory(
          id: id,
          name: row['name'] as String? ?? '',
          kind: row['categoryType'] == 'GOAL' ? CategoryKind.goal : CategoryKind.recurring,
          frequency: _categoryFrequency(row['frequency'] as String?),
          anchorDate: DateTime.tryParse(row['anchorDate'] as String? ?? ''),
          periodStart: periodStart,
          periodEnd: periodEnd,
          target: _dollars(row['amountCents']),
          expenses: expenses,
        ),
      );
    }
    return categories;
  }

  Expense _expense(Map<String, dynamic> row) {
    final description = row['description'] as String?;
    final merchant = row['merchantName'] as String?;
    return Expense(
      id: row['id'] as String? ?? '',
      label: description != null && description.isNotEmpty ? description : 'Expense',
      merchant: merchant != null && merchant.isNotEmpty ? merchant : null,
      amount: _dollars(row['amountCents']),
      date: DateTime.tryParse(row['transactionDate'] as String? ?? '') ?? DateTime.now(),
    );
  }

  Future<List<Map<String, dynamic>>> _list(String path) async {
    final response = await http.get(Uri.parse('$base$path'), headers: _headers);
    _check(response, 'GET', path);
    final decoded = jsonDecode(response.body);
    if (decoded is! List) throw ApiException('Unexpected list from $path');
    return decoded.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
  }

  Future<Map<String, dynamic>> _object(String method, String path, [Object? body]) async {
    final uri = Uri.parse('$base$path');
    final response = switch (method) {
      'GET' => await http.get(uri, headers: _headers),
      'POST' => await http.post(uri, headers: _headers, body: jsonEncode(body)),
      'PUT' => await http.put(uri, headers: _headers, body: jsonEncode(body)),
      'DELETE' => await http.delete(uri, headers: _headers),
      _ => throw ApiException('Unsupported $method'),
    };
    _check(response, method, path);
    if (response.body.isEmpty) return {};
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) throw ApiException('Unexpected response from $path');
    return Map<String, dynamic>.from(decoded);
  }

  void _check(http.Response response, String method, String path) {
    if (response.statusCode < 400) return;
    var detail = '';
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['message'] is String) {
        detail = decoded['message'] as String;
      }
    } catch (_) {}
    final status = response.statusCode;
    // The server's own message when it sent one, e.g. "Invalid email or password". The status travels separately.
    throw ApiException(detail.isEmpty ? 'API $method $path failed ($status)' : detail, status);
  }

  Account _account(Map<String, dynamic> body, String password) {
    return Account(
      id: body['id'] as String?,
      firstName: body['firstName'] as String? ?? '',
      lastName: body['lastName'] as String? ?? '',
      email: body['email'] as String? ?? '',
      password: password,
      token: body['token'] as String?,
      isAdmin: body['admin'] == true,
    );
  }
}

int _cents(double amount) => (amount * 100).round();

double _dollars(Object? cents) => ((cents as num?) ?? 0) / 100;

String _date(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

String _apiFrequency(PayFrequency frequency) {
  switch (frequency) {
    case PayFrequency.weekly:
      return 'WEEKLY';
    case PayFrequency.biweekly:
      return 'BIWEEKLY';
    case PayFrequency.semimonthly:
      return 'SEMIMONTHLY';
    case PayFrequency.monthly:
      return 'MONTHLY';
  }
}

PayFrequency _payFrequency(String? raw) {
  switch (raw) {
    case 'WEEKLY':
      return PayFrequency.weekly;
    case 'BIWEEKLY':
      return PayFrequency.biweekly;
    case 'SEMIMONTHLY':
      return PayFrequency.semimonthly;
    default:
      return PayFrequency.monthly;
  }
}

CategoryFrequency _categoryFrequency(String? raw) {
  if (raw == null) return CategoryFrequency.monthly;
  return CategoryFrequency.values.asNameMap()[raw.toLowerCase()] ?? CategoryFrequency.monthly;
}

BudgetRole _role(String? raw) {
  switch (raw) {
    case 'OWNER':
      return BudgetRole.owner;
    case 'EDITOR':
      return BudgetRole.editor;
    default:
      return BudgetRole.viewer;
  }
}