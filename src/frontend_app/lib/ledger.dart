import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

const ownerName = 'You';

/// On-device ledger. The home-lab API will replace [load] and [_touch]
/// once budgets, expenses, and income can be read back from Postgres.
class Ledger extends ChangeNotifier {
  static const storageKey = 'budget_buddy_ledger_v2';
  static const _legacyKey = 'budget_buddy_ledger_v1';

  final List<Budget> budgets = [];
  final List<IncomeSource> incomes = [];
  Account? account;
  bool signedIn = false;
  bool loaded = false;

  /// Remote mode only: the server has no accounts yet, so show the first run admin setup.
  bool needsSetup = false;
  String? error;
  final BudgetApi _api = BudgetApi();

  bool get _remote => apiBaseUrl.isNotEmpty;

  String get ownerLabel => account?.firstName.isNotEmpty == true ? account!.firstName : ownerName;

  Future<void> _tail = Future<void>.value();

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey) ?? prefs.getString(_legacyKey);
      budgets.clear();
      incomes.clear();
      account = null;
      signedIn = false;
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final data = Map<String, dynamic>.from(decoded);
          budgets.addAll(_mapList(data['budgets'], Budget.fromJson));
          incomes.addAll(_mapList(data['incomes'], IncomeSource.fromJson));
          final savedAccount = data['account'];
          if (savedAccount is Map) {
            account = Account.fromJson(Map<String, dynamic>.from(savedAccount));
            signedIn = data['signedIn'] == true;
          }
        }
      }
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
      budgets.clear();
      incomes.clear();
      account = null;
      signedIn = false;
    }
    if (_remote) {
      try {
        needsSetup = await _api.needsSetup();
      } catch (caught, stack) {
        FlutterError.reportError(FlutterErrorDetails(exception: caught, stack: stack));
        error = 'Could not reach the budget API.';
      }
    }
    if (_remote && needsSetup) {
      // A fresh server. Anything saved in this browser belongs to an old database, so drop it.
      account = null;
      signedIn = false;
      _api.token = null;
      budgets.clear();
      incomes.clear();
      _touch();
    } else if (_remote) {
      final token = account?.token;
      if (!signedIn || token == null || token.isEmpty) {
        signedIn = false;
        _api.token = null;
      } else {
        _api.token = token;
        try {
          await _refreshFromApi();
        } catch (caught, stack) {
          FlutterError.reportError(FlutterErrorDetails(exception: caught, stack: stack));
          if (caught is ApiException && caught.isUnauthorized) {
            _expireSession();
          } else {
            error = 'Could not reach the budget API.';
          }
        }
      }
    }
    loaded = true;
    notifyListeners();
  }

  /// Local only mode. On a server, accounts come from first run setup or from the admin.
  void createAccount(Account next) {
    if (_remote) return;
    account = next;
    signedIn = true;
    _touch();
  }

  /// First run on a fresh server: the first account becomes the admin and is signed in.
  void setupAdmin(Account next) {
    _remoteAction(() async {
      try {
        final created = await _api.setupAdmin(next);
        account = _withoutSecret(created);
        _api.token = created.token;
        signedIn = true;
        needsSetup = false;
      } on ApiException catch (error) {
        if (error.statusCode == 409) needsSetup = false; // someone else finished setup; show Sign in
        rethrow;
      }
    });
  }

  /// Admin only. Returns null when the account was created, otherwise a message to show.
  Future<String?> addAccount({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
  }) async {
    try {
      await _api.addAccount(firstName: firstName, lastName: lastName, email: email, password: password);
      return null;
    } catch (caught) {
      if (caught is ApiException && caught.isUnauthorized) {
        _expireSession();
        return 'Sign in again. The saved session is no longer valid.';
      }
      return caught.toString();
    }
  }

  bool signIn(String email, String password) {
    if (_remote) {
      _remoteAction(() async {
        final signed = await _api.login(email, password);
        account = _withoutSecret(signed);
        _api.token = signed.token;
        signedIn = true;
      });
      return true;
    }
    final saved = account;
    if (saved == null) return false;
    final matches = saved.email.toLowerCase() == email.trim().toLowerCase() && saved.password == password;
    if (!matches) return false;
    signedIn = true;
    _touch();
    return true;
  }

  void signOut() {
    signedIn = false;
    _api.token = null;
    error = null;
    if (_remote) {
      account = _withoutSecret(account, keepToken: false); // keeps the email for the sign in form
      budgets.clear(); // the next person at this browser shouldn't see these
      incomes.clear();
    }
    _touch();
  }

  /// The server rejected the saved token (expired, or JWT_SECRET changed). Same as signing out, with a message.
  void _expireSession() {
    signOut();
    error = 'Sign in again. The saved session is no longer valid.';
    _touch();
  }

  void addBudget(Budget budget) {
    if (_remote) {
      if (!signedIn) {
        error = 'Sign in before creating a budget.';
        notifyListeners();
        return;
      }
      _remoteAction(() async {
        final budgetId = await _api.createBudget(title: budget.name);
        for (final member in budget.members) {
          if (member.role == BudgetRole.owner) continue;
          final email = member.email?.trim() ?? '';
          if (email.isEmpty) continue;
          await _api.addMember(budgetId: budgetId, name: member.name, email: email, role: member.role);
        }
      });
      return;
    }
    budgets.insert(0, budget);
    _touch();
  }

  void deleteBudget(String budgetId) {
    if (_remote) {
      _remoteAction(() => _api.deleteBudget(budgetId));
      return;
    }
    budgets.removeWhere((budget) => budget.id == budgetId);
    incomes.removeWhere((income) => income.budgetId == budgetId);
    _touch();
  }

  void addMember(String budgetId, Member member) {
    if (_remote) {
      final email = member.email?.trim() ?? '';
      if (email.isEmpty) {
        error = 'Add an email so this person can be saved in the database.';
        notifyListeners();
        return;
      }
      _remoteAction(() => _api.addMember(
            budgetId: budgetId,
            name: member.name,
            email: email,
            role: member.role,
          ));
      return;
    }
    final budget = _budget(budgetId);
    if (budget == null) return;
    final taken = budget.members.any(
      (existing) => existing.name.toLowerCase() == member.name.toLowerCase(),
    );
    if (taken || member.name.trim().isEmpty) return;
    budget.members.add(member);
    _touch();
  }

  void removeMember(String budgetId, Member member) {
    if (member.role == BudgetRole.owner) return;
    if (_remote) {
      final memberId = member.id;
      if (memberId == null) return;
      _remoteAction(() => _api.deleteMember(memberId));
      return;
    }
    final budget = _budget(budgetId);
    budget?.members.remove(member);
    _touch();
  }

  void addCategory(String budgetId, BudgetCategory category) {
    if (_remote) {
      _remoteAction(() => _api.addCategory(
            budgetId: budgetId,
            name: category.name,
            kind: category.kind,
            frequency: category.frequency,
            anchorDate: category.anchorDate,
            target: category.target,
          ));
      return;
    }
    final budget = _budget(budgetId);
    if (budget == null) return;
    budget.categories.insert(0, category);
    _touch();
  }

  void removeCategory(String budgetId, String categoryId) {
    if (_remote) {
      _remoteAction(() => _api.deleteCategory(categoryId));
      return;
    }
    _budget(budgetId)?.categories.removeWhere((category) => category.id == categoryId);
    _touch();
  }

  void addExpense(String budgetId, String categoryId, Expense expense) {
    if (_remote) {
      _remoteAction(() => _api.addExpense(
            categoryId: categoryId,
            merchant: expense.merchant,
            label: expense.label,
            amount: expense.amount,
            date: expense.date,
          ));
      return;
    }
    final category = _category(budgetId, categoryId);
    if (category == null) return;
    category.expenses.insert(0, _withKnownMerchant(budgetId, expense));
    _touch();
  }

  /// Store names already used on a budget, for the suggestions in the expense dialog.
  /// Never throws: the dialog still works without suggestions.
  Future<List<String>> loadMerchants(String budgetId) async {
    if (!_remote) return _localMerchants(budgetId);
    try {
      return await _api.loadMerchants(budgetId);
    } catch (caught) {
      if (caught is ApiException && caught.isUnauthorized && signedIn) _expireSession();
      return [];
    }
  }

  /// Local only mode: every store name on the budget, one spelling per store, sorted.
  List<String> _localMerchants(String budgetId) {
    final names = <String>[];
    final budget = _budget(budgetId);
    if (budget == null) return names;
    final seen = <String>{};
    for (final category in budget.categories) {
      for (final expense in category.expenses) {
        final merchant = expense.merchant;
        if (merchant == null) continue;
        final key = merchantKey(merchant);
        if (key.isEmpty || seen.contains(key)) continue;
        seen.add(key);
        names.add(merchant);
      }
    }
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  /// Local only mode: reuse the spelling already on this budget, like the server does
  /// (typing "walmart" after "Wal-Mart" saves "Wal-Mart").
  Expense _withKnownMerchant(String budgetId, Expense expense) {
    final merchant = expense.merchant;
    if (merchant == null) return expense;
    final key = merchantKey(merchant);
    for (final known in _localMerchants(budgetId)) {
      if (merchantKey(known) == key) {
        return Expense(
          id: expense.id,
          label: expense.label,
          amount: expense.amount,
          date: expense.date,
          merchant: known,
        );
      }
    }
    return expense;
  }

  void removeExpense(String budgetId, String categoryId, String expenseId) {
    if (_remote) {
      _remoteAction(() => _api.deleteExpense(expenseId));
      return;
    }
    _category(budgetId, categoryId)?.expenses.removeWhere((expense) => expense.id == expenseId);
    _touch();
  }

  void addIncome(IncomeSource source) {
    if (_remote) {
      _remoteAction(() => _api.addIncome(source));
      return;
    }
    incomes.insert(0, source);
    _touch();
  }

  void updatePaycheck(
    IncomeSource source, {
    required String name,
    required double amount,
    required PayFrequency frequency,
    DateTime? anchorDate,
    int? secondPayDay,
  }) {
    source
      ..name = name
      ..paycheckAmount = amount
      ..frequency = frequency
      ..anchorDate = anchorDate ?? source.anchorDate
      ..secondPayDay = frequency == PayFrequency.semimonthly ? (secondPayDay ?? source.secondPayDay) : null;
    if (_remote) {
      _remoteAction(() => _api.updateIncome(source)); // saves to the server, then reloads the fresh numbers
      return;
    }
    _touch();
  }

  void logSideHustle(String incomeId, IncomePayment payment) {
    if (_remote) {
      _remoteAction(() => _api.logPayment(
            incomeSourceId: incomeId,
            amount: payment.amount,
            date: payment.date,
          ));
      return;
    }
    final source = _income(incomeId);
    if (source == null || source.kind.isAutomatic) return;
    source.payments.insert(0, payment);
    _touch();
  }

  void removePayment(String incomeId, String paymentId) {
    if (_remote) {
      _remoteAction(() => _api.deletePayment(paymentId));
      return;
    }
    _income(incomeId)?.payments.removeWhere((payment) => payment.id == paymentId);
    _touch();
  }

  void removeIncome(String incomeId) {
    if (_remote) {
      _remoteAction(() => _api.deleteIncome(incomeId));
      return;
    }
    incomes.removeWhere((income) => income.id == incomeId);
    _touch();
  }

  Future<List<PeriodSummary>> loadHistory(String categoryId, {int periods = 12}) async {
    if (!_remote) return [];
    return _api.loadHistory(categoryId, periods: periods);
  }

  Future<List<Expense>> loadExpenses(String categoryId, {DateTime? from, DateTime? to}) async {
    if (!_remote) return [];
    return _api.loadExpenses(categoryId, from: from, to: to);
  }

  List<IncomeSource> incomeFor(String budgetId) {
    return incomes.where((income) => income.budgetId == budgetId).toList();
  }

  double expectedIncomeDuring(DateTime month) {
    return incomes.fold(0, (sum, income) => sum + income.expectedDuring(month));
  }

  double receivedIncomeDuring(DateTime month) {
    return incomes.fold(0, (sum, income) => sum + income.receivedDuring(month));
  }

  double receivedIncomeFor(String budgetId, DateTime month) {
    return incomeFor(budgetId).fold(0, (sum, income) => sum + income.receivedDuring(month));
  }

  double expectedIncomeFor(String budgetId, DateTime month) {
    return incomeFor(budgetId).fold(0, (sum, income) => sum + income.expectedDuring(month));
  }

  double spentDuring(DateTime month) {
    return budgets.fold(0, (sum, budget) => sum + budget.spentDuring(month));
  }

  Budget? _budget(String id) {
    for (final budget in budgets) {
      if (budget.id == id) return budget;
    }
    return null;
  }

  BudgetCategory? _category(String budgetId, String categoryId) {
    final budget = _budget(budgetId);
    if (budget == null) return null;
    for (final category in budget.categories) {
      if (category.id == categoryId) return category;
    }
    return null;
  }

  IncomeSource? _income(String id) {
    for (final income in incomes) {
      if (income.id == id) return income;
    }
    return null;
  }

  Future<void> _refreshFromApi() async {
    if (account == null) return; // not signed in yet, nothing to load
    final nextBudgets = await _api.loadBudgets();
    final nextIncome = await _api.loadIncome(nextBudgets);
    budgets
      ..clear()
      ..addAll(nextBudgets);
    incomes
      ..clear()
      ..addAll(nextIncome);
    error = null;
  }

  void _remoteAction(Future<void> Function() action) {
    () async {
      try {
        error = null;
        await action();
        await _refreshFromApi();
        _touch();
      } catch (caught) {
        // A 401 while signed in means the token expired mid-session. While signing in, it just means a wrong password.
        if (caught is ApiException && caught.isUnauthorized && signedIn) {
          _expireSession();
          return;
        }
        error = caught.toString();
        notifyListeners();
      }
    }();
  }

  void _touch() {
    final snapshot = jsonEncode({
      'account': account?.toJson(),
      'signedIn': signedIn,
      'budgets': budgets.map((budget) => budget.toJson()).toList(),
      'incomes': incomes.map((income) => income.toJson()).toList(),
    });
    notifyListeners();
    _tail = _tail.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKey, snapshot);
    });
  }
}

Account? _withoutSecret(Account? account, {bool keepToken = true}) {
  if (account == null) return null;
  return Account(
    id: account.id,
    firstName: account.firstName,
    lastName: account.lastName,
    email: account.email,
    password: '',
    token: keepToken ? account.token : null,
    isAdmin: account.isAdmin,
  );
}

String newId() {
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
  final noise = Random().nextInt(0xFFFFFF).toRadixString(16);
  return '$time$noise';
}

List<T> _mapList<T>(Object? raw, T Function(Map<String, dynamic>) decode) {
  if (raw is! List) return [];
  return raw.whereType<Map>().map((item) => decode(Map<String, dynamic>.from(item))).toList();
}