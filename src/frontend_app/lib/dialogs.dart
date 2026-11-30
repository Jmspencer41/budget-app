import 'package:flutter/material.dart';

import 'api.dart';
import 'format.dart';
import 'ledger.dart';
import 'models.dart';
import 'theme.dart';

Future<Budget?> showCreateBudgetDialog(BuildContext context, {required String ownerName}) {
  return showDialog<Budget>(
    context: context,
    builder: (_) => _CreateBudgetDialog(ownerName: ownerName),
  );
}

class _CreateBudgetDialog extends StatefulWidget {
  final String ownerName;

  const _CreateBudgetDialog({required this.ownerName});

  @override
  State<_CreateBudgetDialog> createState() => _CreateBudgetDialogState();
}

class _CreateBudgetDialogState extends State<_CreateBudgetDialog> {
  final _nameController = TextEditingController();
  final _memberController = TextEditingController();
  final _emailController = TextEditingController();
  final _members = <Member>[];
  BudgetRole _role = BudgetRole.editor;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _memberController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  void _addMember() {
    final name = _memberController.text.trim();
    final email = _emailController.text.trim();
    if (name.isEmpty) return;
    if (apiBaseUrl.isNotEmpty && !email.contains('@')) {
      setState(() => _error = 'Enter the email for their account.');
      return;
    }
    final taken = name.toLowerCase() == widget.ownerName.toLowerCase() ||
        _members.any((member) => member.name.toLowerCase() == name.toLowerCase());
    if (taken) {
      setState(() => _error = '$name is already on this budget.');
      return;
    }
    setState(() {
      _error = null;
      _members.add(Member(name, _role, email: email.isEmpty ? null : email));
      _memberController.clear();
      _emailController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create budget'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('budget-name-field'),
              controller: _nameController,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Budget name'),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            const Text('People', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 4),
            Text(
              '${widget.ownerName} is the owner. Add anyone else who should work on this budget.',
              style: const TextStyle(fontSize: 12, color: AppColors.inkFade),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _memberController,
                    decoration: const InputDecoration(labelText: 'Name'),
                    onSubmitted: (_) => _addMember(),
                  ),
                ),
                if (apiBaseUrl.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('budget-member-email'),
                      controller: _emailController,
                      decoration: const InputDecoration(labelText: 'Email'),
                      onSubmitted: (_) => _addMember(),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                DropdownButton<BudgetRole>(
                  value: _role,
                  items: const [BudgetRole.editor, BudgetRole.viewer]
                      .map((role) => DropdownMenuItem(value: role, child: Text(role.label)))
                      .toList(),
                  onChanged: (role) => setState(() => _role = role ?? _role),
                ),
                IconButton(
                  icon: const Icon(Icons.add, color: AppColors.moss),
                  onPressed: _addMember,
                ),
              ],
            ),
            if (_members.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final member in _members)
                    Chip(
                      label: Text('${member.name} · ${member.role.label}', style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      backgroundColor: AppColors.paper,
                      side: const BorderSide(color: AppColors.hairline),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                      onDeleted: () => setState(() => _members.remove(member)),
                    ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: AppColors.rust, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final name = _nameController.text.trim();
            if (name.isEmpty) {
              setState(() => _error = 'Give this budget a name.');
              return;
            }
            Navigator.of(context).pop(
              Budget(
                id: newId(),
                name: name,
                members: [Member(widget.ownerName, BudgetRole.owner), ..._members],
                categories: [],
              ),
            );
          },
          child: const Text('Create'),
        ),
      ],
    );
  }
}

Future<Member?> showAddMemberDialog(BuildContext context, Budget budget) {
  return showDialog<Member>(
    context: context,
    builder: (_) => _AddMemberDialog(budget: budget),
  );
}

class _AddMemberDialog extends StatefulWidget {
  final Budget budget;

  const _AddMemberDialog({required this.budget});

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  BudgetRole _role = BudgetRole.editor;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add person'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('member-name-field'),
            controller: _nameController,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('member-email-field'),
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<BudgetRole>(
            initialValue: _role,
            decoration: const InputDecoration(labelText: 'Role'),
            items: const [BudgetRole.editor, BudgetRole.viewer]
                .map((role) => DropdownMenuItem(value: role, child: Text(role.label)))
                .toList(),
            onChanged: (role) => setState(() => _role = role ?? _role),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: AppColors.rust, fontSize: 12)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final name = _nameController.text.trim();
            if (name.isEmpty) {
              setState(() => _error = 'Enter a name.');
              return;
            }
            final taken = widget.budget.members.any(
              (member) => member.name.toLowerCase() == name.toLowerCase(),
            );
            if (taken) {
              setState(() => _error = '$name is already on this budget.');
              return;
            }
            Navigator.of(context).pop(Member(name, _role, email: _emailController.text.trim()));
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}

Future<BudgetCategory?> showCategoryDialog(BuildContext context) {
  return showDialog<BudgetCategory>(
    context: context,
    builder: (_) => const _CategoryDialog(),
  );
}

class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog();

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

enum _StartMode { calendar, specific }

const _weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

DateTime _today() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

String _longDate(DateTime date) => '${dateShort(date)}, ${date.year}';

class _CategoryDialogState extends State<_CategoryDialog> {
  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  CategoryKind _kind = CategoryKind.recurring;
  CategoryFrequency _frequency = CategoryFrequency.monthly;
  _StartMode _startMode = _StartMode.calendar;
  int _weekday = DateTime.now().weekday;
  int _dayOfMonth = DateTime.now().day;
  DateTime _specificDate = _today();
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  DateTime? _anchorDate() {
    if (_kind == CategoryKind.goal) return null;
    final today = _today();
    switch (_frequency) {
      case CategoryFrequency.daily:
        return today;
      case CategoryFrequency.weekly:
        final daysBack = (today.weekday - _weekday + 7) % 7;
        return DateTime(today.year, today.month, today.day - daysBack);
      case CategoryFrequency.biweekly:
        return _specificDate;
      case CategoryFrequency.monthly:
        if (_startMode == _StartMode.calendar) return DateTime(today.year, today.month, 1);
        return _mostRecentDayOfMonth(today, _dayOfMonth);
      case CategoryFrequency.quarterly:
        if (_startMode == _StartMode.calendar) {
          return DateTime(today.year, ((today.month - 1) ~/ 3) * 3 + 1, 1);
        }
        return _specificDate;
      case CategoryFrequency.semiannually:
        if (_startMode == _StartMode.calendar) {
          return DateTime(today.year, today.month <= 6 ? 1 : 7, 1);
        }
        return _specificDate;
      case CategoryFrequency.yearly:
        if (_startMode == _StartMode.calendar) return DateTime(today.year, 1, 1);
        return _specificDate;
    }
  }

  DateTime _mostRecentDayOfMonth(DateTime today, int day) {
    var year = today.year;
    var month = today.month;
    for (var i = 0; i < 12; i++) {
      final daysInMonth = DateTime(year, month + 1, 0).day;
      if (day <= daysInMonth) {
        final candidate = DateTime(year, month, day);
        if (!candidate.isAfter(today)) return candidate;
      }
      month--;
      if (month == 0) {
        month = 12;
        year--;
      }
    }
    return DateTime(today.year, today.month, 1);
  }

  Future<void> _pickSpecificDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _specificDate,
      firstDate: DateTime(2000),
      lastDate: _today(),
    );
    if (picked != null) setState(() => _specificDate = picked);
  }

  String _calendarLabel() {
    switch (_frequency) {
      case CategoryFrequency.monthly:
        return '1st of the month';
      case CategoryFrequency.quarterly:
        return 'Calendar quarters';
      case CategoryFrequency.semiannually:
        return 'January and July';
      case CategoryFrequency.yearly:
        return 'January 1';
      default:
        return 'Calendar';
    }
  }

  Widget _startModeChips() {
    return Wrap(
      spacing: 8,
      children: [
        ChoiceChip(
          label: Text(_calendarLabel()),
          selected: _startMode == _StartMode.calendar,
          onSelected: (_) => setState(() => _startMode = _StartMode.calendar),
        ),
        ChoiceChip(
          label: Text(_frequency == CategoryFrequency.monthly ? 'Specific day' : 'Specific date'),
          selected: _startMode == _StartMode.specific,
          onSelected: (_) => setState(() => _startMode = _StartMode.specific),
        ),
      ],
    );
  }

  Widget _specificDateButton(String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.inkFade)),
        TextButton(onPressed: _pickSpecificDate, child: Text(_longDate(_specificDate))),
      ],
    );
  }

  List<Widget> _startOptions() {
    if (_kind == CategoryKind.goal) return [];
    switch (_frequency) {
      case CategoryFrequency.daily:
        return [];
      case CategoryFrequency.weekly:
        return [
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _weekday,
            decoration: const InputDecoration(labelText: 'Week starts on'),
            items: [
              for (var day = 1; day <= 7; day++)
                DropdownMenuItem(value: day, child: Text(_weekdayNames[day - 1])),
            ],
            onChanged: (day) => setState(() => _weekday = day ?? _weekday),
          ),
        ];
      case CategoryFrequency.biweekly:
        return [
          const SizedBox(height: 12),
          _specificDateButton('First day of a 2 week period'),
        ];
      case CategoryFrequency.monthly:
        return [
          const SizedBox(height: 12),
          _startModeChips(),
          if (_startMode == _StartMode.specific) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _dayOfMonth,
              decoration: const InputDecoration(labelText: 'Day of the month'),
              items: [
                for (var day = 1; day <= 31; day++)
                  DropdownMenuItem(value: day, child: Text('$day')),
              ],
              onChanged: (day) => setState(() => _dayOfMonth = day ?? _dayOfMonth),
            ),
            const SizedBox(height: 4),
            const Text(
              'In shorter months, days past the end use the last day.',
              style: TextStyle(fontSize: 12, color: AppColors.inkFade),
            ),
          ],
        ];
      case CategoryFrequency.quarterly:
      case CategoryFrequency.semiannually:
      case CategoryFrequency.yearly:
        return [
          const SizedBox(height: 12),
          _startModeChips(),
          if (_startMode == _StartMode.specific) ...[
            const SizedBox(height: 8),
            _specificDateButton('First day of a period'),
          ],
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final recurring = _kind == CategoryKind.recurring;
    final anchor = _anchorDate();
    return AlertDialog(
      title: const Text('Add category'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('category-name-field'),
              controller: _nameController,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Category name'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<CategoryKind>(
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Type'),
              items: CategoryKind.values
                  .map((kind) => DropdownMenuItem(value: kind, child: Text(kind.label)))
                  .toList(),
              onChanged: (kind) => setState(() => _kind = kind ?? _kind),
            ),
            if (recurring) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<CategoryFrequency>(
                initialValue: _frequency,
                decoration: const InputDecoration(labelText: 'Limit resets'),
                items: CategoryFrequency.values
                    .map((frequency) => DropdownMenuItem(value: frequency, child: Text(frequency.label)))
                    .toList(),
                onChanged: (frequency) => setState(() {
                  _frequency = frequency ?? _frequency;
                  _startMode = _StartMode.calendar;
                }),
              ),
            ],
            ..._startOptions(),
            if (anchor != null) ...[
              const SizedBox(height: 8),
              Text(
                'Current period starts ${_longDate(anchor)}.',
                style: const TextStyle(fontSize: 12, color: AppColors.inkFade),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('category-amount-field'),
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: _kind.targetLabel, prefixText: '\$'),
            ),
            const SizedBox(height: 8),
            Text(
              recurring
                  ? 'Expenses in this category count against the limit.'
                  : 'Amounts you add count toward the savings goal.',
              style: const TextStyle(fontSize: 12, color: AppColors.inkFade),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: AppColors.rust, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final name = _nameController.text.trim();
            final amount = parseMoney(_amountController.text);
            if (name.isEmpty || amount == null || amount <= 0) {
              setState(() => _error = 'Enter a name and an amount greater than zero.');
              return;
            }
            Navigator.of(context).pop(
              BudgetCategory(
                id: newId(),
                name: name,
                kind: _kind,
                frequency: _frequency,
                anchorDate: anchor,
                target: amount,
              ),
            );
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
} 

/// [merchants] are the store names already used on the budget, shown as tap-to-fill suggestions.
Future<Expense?> showExpenseDialog(BuildContext context, {List<String> merchants = const []}) {
  return showDialog<Expense>(
    context: context,
    builder: (_) => _ExpenseDialog(merchants: merchants),
  );
}

class _ExpenseDialog extends StatefulWidget {
  final List<String> merchants;

  const _ExpenseDialog({required this.merchants});

  @override
  State<_ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<_ExpenseDialog> {
  static const _maxSuggestions = 5;
  static const _maxMerchantLength = 100; // matches merchants.name on the server

  final _merchantController = TextEditingController();
  final _labelController = TextEditingController();
  final _amountController = TextEditingController();
  DateTime _date = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _merchantController.dispose();
    _labelController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  /// Known stores that match what has been typed so far. With nothing typed, the first few stores.
  List<String> _suggestions() {
    final typed = merchantKey(_merchantController.text);
    final matches = <String>[];
    for (final name in widget.merchants) {
      final key = merchantKey(name);
      if (key.isEmpty || key == typed) continue; // already typed exactly, nothing to suggest
      if (typed.isEmpty || key.contains(typed)) matches.add(name);
      if (matches.length == _maxSuggestions) break;
    }
    return matches;
  }

  void _useSuggestion(String name) {
    setState(() {
      _merchantController.text = name;
      _merchantController.selection = TextSelection.collapsed(offset: name.length);
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = _suggestions();
    return AlertDialog(
      title: const Text('Add expense'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('expense-merchant-field'),
            controller: _merchantController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Where was it from', hintText: 'Optional'),
            onChanged: (_) => setState(() {}), // refresh the suggestions
          ),
          if (suggestions.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final name in suggestions)
                  ActionChip(
                    label: Text(name, style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _useSuggestion(name),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('expense-label-field'),
            controller: _labelController,
            decoration: const InputDecoration(labelText: 'What was it'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('expense-amount-field'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount', prefixText: '\$'),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: _pickDate, child: Text(dateShort(_date))),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: AppColors.rust, fontSize: 12)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final merchantName = cleanMerchantName(_merchantController.text);
            final label = _labelController.text.trim();
            final amount = parseMoney(_amountController.text);
            if (label.isEmpty || amount == null || amount <= 0) {
              setState(() => _error = 'Enter what it was and an amount greater than zero.');
              return;
            }
            if (merchantName.length > _maxMerchantLength) {
              setState(() => _error = 'Store names can be up to $_maxMerchantLength characters.');
              return;
            }
            Navigator.of(context).pop(
              Expense(
                id: newId(),
                label: label,
                amount: amount,
                date: _date,
                merchant: merchantKey(merchantName).isEmpty ? null : merchantName, // blank or only symbols = no store
              ),
            );
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}

Future<IncomeSource?> showIncomeDialog(
  BuildContext context, {
  required List<Budget> budgets,
  Budget? lockedBudget,
  IncomeSource? existing,
}) {
  return showDialog<IncomeSource>(
    context: context,
    builder: (_) => _IncomeDialog(
      budgets: budgets,
      lockedBudget: lockedBudget,
      existing: existing,
    ),
  );
}

class _IncomeDialog extends StatefulWidget {
  final List<Budget> budgets;
  final Budget? lockedBudget;
  final IncomeSource? existing;

  const _IncomeDialog({
    required this.budgets,
    this.lockedBudget,
    this.existing,
  });

  @override
  State<_IncomeDialog> createState() => _IncomeDialogState();
}

class _IncomeDialogState extends State<_IncomeDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _amountController;
  late IncomeKind _kind;
  late PayFrequency _frequency;
  late String _budgetId;
  late DateTime _anchorDate;
  late int _secondPayDay;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    final startingAmount = existing?.paycheckAmount;
    _amountController = TextEditingController(
      text: startingAmount == null || startingAmount == 0 ? '' : startingAmount.toStringAsFixed(2),
    );
    _kind = existing?.kind ?? IncomeKind.paycheck;
    _frequency = existing?.frequency ?? PayFrequency.biweekly;
    _budgetId = existing?.budgetId ?? widget.lockedBudget?.id ?? widget.budgets.first.id;
    _anchorDate = existing?.anchorDate ?? _today();
    _secondPayDay = existing?.secondPayDay ?? (_anchorDate.day == 15 ? 31 : 15);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  bool get _isPaycheck => _kind == IncomeKind.paycheck;

  bool get _isSemimonthly => _frequency == PayFrequency.semimonthly;

  Future<void> _pickAnchorDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _anchorDate,
      firstDate: DateTime(2000),
      lastDate: _today().add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _anchorDate = picked);
  }

  /// The payday picker, plus the second day for twice-a-month pay.
  List<Widget> _scheduleFields() {
    return [
      const SizedBox(height: 12),
      Text(
        _isSemimonthly ? 'First payday' : 'Payday',
        style: const TextStyle(fontSize: 12, color: AppColors.inkFade),
      ),
      TextButton(
        key: const Key('income-payday-button'),
        onPressed: _pickAnchorDate,
        child: Text(_longDate(_anchorDate)),
      ),
      const Text(
        'Pick your most recent payday, or your first one if it has not happened yet.',
        style: TextStyle(fontSize: 12, color: AppColors.inkFade),
      ),
      if (_isSemimonthly) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          initialValue: _secondPayDay,
          decoration: const InputDecoration(labelText: 'Second payday each month'),
          items: [
            for (var day = 1; day <= 31; day++)
              DropdownMenuItem(value: day, child: Text(day == 31 ? '31 (last day)' : '$day')),
          ],
          onChanged: (day) => setState(() => _secondPayDay = day ?? _secondPayDay),
        ),
        const SizedBox(height: 4),
        Text(
          'Paid on day ${_anchorDate.day} and day $_secondPayDay. In shorter months, days past the end use the last day.',
          style: const TextStyle(fontSize: 12, color: AppColors.inkFade),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return AlertDialog(
      title: Text(editing ? 'Edit paycheck' : 'Add income'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!editing) ...[
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Automatic'),
                    selected: _isPaycheck,
                    onSelected: (_) => setState(() => _kind = IncomeKind.paycheck),
                  ),
                  ChoiceChip(
                    label: const Text('Manual'),
                    selected: !_isPaycheck,
                    onSelected: (_) => setState(() => _kind = IncomeKind.sideHustle),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _isPaycheck
                    ? 'A set amount that is counted automatically on each payday.'
                    : 'A side hustle or other income you update by logging what came in.',
                style: const TextStyle(fontSize: 12, color: AppColors.inkFade),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const Key('income-name-field'),
              controller: _nameController,
              autofocus: true,
              decoration: InputDecoration(labelText: _isPaycheck ? 'Paycheck name' : 'Side hustle name'),
            ),
            if (widget.lockedBudget == null && widget.existing == null) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _budgetId,
                decoration: const InputDecoration(labelText: 'Budget'),
                items: widget.budgets
                    .map((budget) => DropdownMenuItem(value: budget.id, child: Text(budget.name)))
                    .toList(),
                onChanged: (id) => setState(() => _budgetId = id ?? _budgetId),
              ),
            ],
            if (_isPaycheck) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('income-amount-field'),
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Payment amount', prefixText: '\$'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<PayFrequency>(
                initialValue: _frequency,
                decoration: const InputDecoration(labelText: 'How often'),
                items: PayFrequency.values
                    .map((frequency) => DropdownMenuItem(value: frequency, child: Text(frequency.label)))
                    .toList(),
                onChanged: (frequency) => setState(() => _frequency = frequency ?? _frequency),
              ),
              ..._scheduleFields(),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: AppColors.rust, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final name = _nameController.text.trim();
            if (name.isEmpty) {
              setState(() => _error = 'Give this income a name.');
              return;
            }
            if (_isPaycheck) {
              final amount = parseMoney(_amountController.text);
              if (amount == null || amount <= 0) {
                setState(() => _error = 'Enter the amount of each payment.');
                return;
              }
              if (_isSemimonthly && _secondPayDay == _anchorDate.day) {
                setState(() => _error = 'Pick a second payday that is different from the first.');
                return;
              }
              final secondPayDay = _isSemimonthly ? _secondPayDay : null;
              final existing = widget.existing;
              if (existing != null) {
                existing
                  ..name = name
                  ..paycheckAmount = amount
                  ..frequency = _frequency
                  ..anchorDate = _anchorDate
                  ..secondPayDay = secondPayDay;
                Navigator.of(context).pop(existing);
                return;
              }
              Navigator.of(context).pop(
                IncomeSource(
                  id: newId(),
                  budgetId: _budgetId,
                  name: name,
                  kind: IncomeKind.paycheck,
                  frequency: _frequency,
                  paycheckAmount: amount,
                  anchorDate: _anchorDate,
                  secondPayDay: secondPayDay,
                ),
              );
              return;
            }
            Navigator.of(context).pop(
              IncomeSource(
                id: newId(),
                budgetId: _budgetId,
                name: name,
                kind: IncomeKind.sideHustle,
              ),
            );
          },
          child: Text(editing ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}

Future<IncomePayment?> showLogIncomeDialog(BuildContext context) {
  return showDialog<IncomePayment>(
    context: context,
    builder: (_) => const _LogIncomeDialog(),
  );
}

class _LogIncomeDialog extends StatefulWidget {
  const _LogIncomeDialog();

  @override
  State<_LogIncomeDialog> createState() => _LogIncomeDialogState();
}

class _LogIncomeDialogState extends State<_LogIncomeDialog> {
  final _amountController = TextEditingController();
  DateTime _date = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Log money'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Enter what this side hustle brought in. It is added to the running total.',
            style: TextStyle(fontSize: 12, color: AppColors.inkFade),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('log-amount-field'),
            controller: _amountController,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount', prefixText: '\$'),
          ),
          TextButton(
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (picked != null) setState(() => _date = picked);
            },
            child: Text(dateShort(_date)),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: AppColors.rust, fontSize: 12)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final amount = parseMoney(_amountController.text);
            if (amount == null || amount <= 0) {
              setState(() => _error = 'Enter an amount greater than zero.');
              return;
            }
            Navigator.of(context).pop(
              IncomePayment(id: newId(), amount: amount, date: _date),
            );
          },
          child: const Text('Log'),
        ),
      ],
    );
  }
}
