import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/app_provider.dart';
import '../services/subcategories.dart';
import '../services/transaction_metadata_service.dart';
import '../services/finance_rules.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../widgets/shared_widgets.dart'
    show AmountKeys, CategoryDot, showCurrencyPicker;
import '../services/entry_suggestions.dart';
import 'transfer_screen.dart';
import '../services/entry_defaults.dart';
import '../services/category_memory.dart';
import '../services/order_print_parser.dart';
import '../services/receipt_scan.dart';
import '../utils/snackbar.dart';
import '../widgets/nexo_brand.dart';

class AddTransactionScreen extends StatefulWidget {
  final AppTransaction? existing;
  final AppTransaction? template;
  final String initialType;

  /// Date for a new entry (text entry fills it); edits keep their own.
  final DateTime? initialDate;

  const AddTransactionScreen({
    super.key,
    this.existing,
    this.template,
    this.initialType = 'expense',
    this.initialDate,
  });

  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  final _amountCtrl = TextEditingController();

  /// What the history confirmed for a description; a manual pick wins.
  late final CategoryMemory _memory;
  bool _categoryTouched = false;
  final _descriptionCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final _installmentCurrentCtrl = TextEditingController();
  final _installmentTotalCtrl = TextEditingController();

  late String _type;
  String? _accountId;
  String? _categoryId;
  DateTime _date = DateTime.now();
  String _currency = '';

  String _status = 'paid';
  DateTime? _dueDate;
  String _subcategory = '';
  String _expenseClass = 'normal';
  bool _excludeFromSpending = false;
  bool _isInstallment = false;
  String _source = 'manual';

  bool _submitted = false;
  bool _saving = false;
  bool _duplicateAccepted = false;

  bool get isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _type =
        widget.existing?.type ?? widget.template?.type ?? widget.initialType;
    final app = context.read<AppProvider>();
    _memory = CategoryMemory.fromTransactions(app.transactions);
    final accounts = app.accounts.where((a) => !a.isGold).toList();
    if (accounts.isNotEmpty) {
      final recent = EntryDefaults.recentAccount(
              accounts, app.transactions, app.transactionMetadata, _type) ??
          accounts.first;
      _accountId = recent.id;
      _currency = recent.currency;
    }
    _selectFirstCategory(app, _type);

    final existing = widget.existing ?? widget.template;
    if (existing != null) {
      _amountCtrl.text =
          existing.amount.toStringAsFixed(2).replaceAll('.', ',');
      _descriptionCtrl.text = existing.description;
      _noteCtrl.text = existing.note;
      if (existing.accountId.isNotEmpty) _accountId = existing.accountId;
      if (existing.categoryId.isNotEmpty) {
        _categoryId = existing.categoryId;
        _categoryTouched = true;
      }
      _date = isEdit ? existing.date : (widget.initialDate ?? DateTime.now());
      final account = app.accountById(existing.accountId);
      _currency = existing.currency.isNotEmpty
          ? existing.currency
          : (account?.currency ?? app.settings.currency);
      if (isEdit) _loadMetadata(existing.id);
    }
    _initialText = _typed;
  }

  /// What was typed, to know whether leaving loses anything (UX-11).
  String get _typed =>
      '${_amountCtrl.text}|${_descriptionCtrl.text}|${_noteCtrl.text}';
  String _initialText = '';
  bool _leaving = false;

  /// Back, Esc or the arrow on a form with something typed asks first.
  Future<void> _leave() async {
    if (_saving) return;
    if (_typed != _initialText) {
      final discard = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
                  title: const Text('Descartar o que foi digitado?'),
                  content: const Text('O lançamento não foi salvo.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(d, false),
                        child: const Text('Continuar editando')),
                    FilledButton(
                        onPressed: () => Navigator.pop(d, true),
                        child: const Text('Descartar')),
                  ]));
      if (discard != true) return;
    }
    if (!mounted) return;
    setState(() => _leaving = true);
    Navigator.pop(context);
  }

  /// A photo of the receipt fills amount, date and merchant; the person
  /// still reviews and saves. Text is read on the device.
  Future<void> _scanReceipt() async {
    final reading = await ReceiptScan.scan();
    if (reading == null || !mounted) return;
    if (!reading.hasTotal && reading.merchant == null) {
      showAppSnackbar(context,
          'Não deu para ler o cupom. Tente com mais luz e o total visível.');
      return;
    }
    setState(() {
      if (reading.hasTotal) {
        _amountCtrl.text =
            reading.total!.toStringAsFixed(2).replaceAll('.', ',');
      }
      if (reading.merchant != null && _descriptionCtrl.text.trim().isEmpty) {
        _descriptionCtrl.text = reading.merchant!;
        if (!_categoryTouched) {
          final id = _memory.suggest(reading.merchant!, type: _type);
          if (id != null) _categoryId = id;
        }
      }
      if (reading.date != null) _date = reading.date!;
    });
    showAppSnackbar(context,
        'Lido do cupom${reading.hasTotal ? '' : ' (sem total)'}: confira e salve.');
  }

  /// What the last print said, shown above the form until saving.
  OrderPrint? _print;

  /// A screenshot (an iFood order, a transfer receipt) fills the form; the
  /// account follows how it was paid. Nothing is saved without the person.
  Future<void> _readPrint() async {
    final reading = await ReceiptScan.scanPrint();
    if (reading == null || !mounted) return;
    if (!reading.hasTotal) {
      showAppSnackbar(context,
          'Não achei um valor no print. Use o print da tela "Detalhes do pedido", com o total visível.');
      return;
    }
    final app = context.read<AppProvider>();
    final usable = app.accounts.where((a) => !a.isGold).toList();
    final byPayment = switch (reading.payment) {
      PrintPayment.credit => usable.where((a) => a.type == 'credit').toList(),
      PrintPayment.pix ||
      PrintPayment.debit =>
        usable.where((a) => a.type != 'credit').toList(),
      _ => <Account>[],
    };
    final account = byPayment.isEmpty
        ? null
        : EntryDefaults.recentAccount(byPayment, app.transactions,
                app.transactionMetadata, 'expense') ??
            byPayment.first;
    setState(() {
      _print = reading;
      _amountCtrl.text = reading.total!.toStringAsFixed(2).replaceAll('.', ',');
      final name = reading.merchant;
      final description = reading.app == 'ifood'
          ? (name == null ? 'iFood' : 'iFood · $name')
          : (name ?? '');
      if (description.isNotEmpty) {
        _descriptionCtrl.text = description.length > 60
            ? description.substring(0, 60)
            : description;
        if (!_categoryTouched) {
          final id = _memory.suggest(_descriptionCtrl.text, type: _type) ??
              (reading.app == 'ifood'
                  ? _memory.suggest('iFood', type: _type)
                  : null);
          if (id != null) _categoryId = id;
        }
      }
      if (reading.date != null) _date = reading.date!;
      if (account != null) {
        _accountId = account.id;
        _currency = account.currency;
      }
    });
  }

  Widget _printNote(BuildContext context) {
    final r = _print!;
    final unsure = !r.reliable;
    final tone = unsure ? NexoTones.warning(context) : NexoTones.info(context);
    final parts = [
      if (r.merchant != null) r.merchant!,
      if (r.date != null)
        '${r.date!.day.toString().padLeft(2, '0')}/${r.date!.month.toString().padLeft(2, '0')}',
      if (r.paymentLabel != null) 'pago com ${r.paymentLabel}',
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: tone.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(unsure ? Icons.help_outline : Icons.image_search_outlined,
            color: tone),
        const SizedBox(width: 10),
        Expanded(
            child: Text(
                [
                  '${r.app == 'ifood' ? 'Lido do print do iFood' : 'Lido do print'}${parts.isEmpty ? '' : ': ${parts.join(' · ')}'}.',
                  if (unsure) ...r.doubts,
                  unsure
                      ? 'Confira valor, data e conta antes de salvar.'
                      : 'Confira e salve.',
                ].join(' '),
                style: Theme.of(context).textTheme.bodyMedium)),
        IconButton(
            tooltip: 'Fechar aviso',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _print = null),
            icon: const Icon(Icons.close, size: 18)),
      ]),
    );
  }

  /// Categories the history confirmed for this description come first.
  List<AppCategory> _rankedCategories(List<AppCategory> all) {
    final ranked = _memory.ranked(_descriptionCtrl.text, type: _type);
    if (ranked.isEmpty) return all;
    int rank(AppCategory c) {
      final i = ranked.indexOf(c.id);
      return i < 0 ? ranked.length : i;
    }

    return [...all]..sort((a, b) => rank(a).compareTo(rank(b)));
  }

  void _selectFirstCategory(AppProvider app, String type) {
    final categories = app.categories.where((c) => c.type == type).toList();
    _categoryId = categories.firstOrNull?.id;
  }

  Future<void> _loadMetadata(String id) async {
    final metadata = await TransactionMetadataService.instance.getFor(id);
    if (!mounted) return;
    setState(() {
      _status = metadata.status;
      _dueDate = metadata.dueDate;
      _subcategory = metadata.subcategory;
      _expenseClass = metadata.expenseClass;
      _excludeFromSpending = metadata.excludeFromSpending;
      _source = metadata.source;
      if (metadata.installmentCurrent != null &&
          metadata.installmentTotal != null) {
        _isInstallment = true;
        _installmentCurrentCtrl.text = '${metadata.installmentCurrent}';
        _installmentTotalCtrl.text = '${metadata.installmentTotal}';
      }
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _descriptionCtrl.dispose();
    _noteCtrl.dispose();
    _installmentCurrentCtrl.dispose();
    _installmentTotalCtrl.dispose();
    super.dispose();
  }

  String _categoryLabel(AppCategory category) {
    const labels = {
      'food_exp': 'Alimentação',
      'transport': 'Transporte',
      'shopping': 'Compras',
      'bills': 'Moradia & Contas',
      'health': 'Saúde',
      'entertainment': 'Lazer',
      'education': 'Educação',
      'other_exp': 'Outros',
      'salary': 'Salário',
      'freelance': 'Freelancer',
      'business': 'Negócios',
      'investment': 'Investimentos',
      'gift': 'Presentes',
    };
    return labels[category.id] ?? category.name;
  }

  List<String> _subcategories(String? categoryId) =>
      defaultSubcategories(categoryId);

  void _usePast(AppProvider app, AppTransaction past) {
    final account = app.accountById(past.accountId);
    final sub = app.transactionMetadata[past.id]?.subcategory ?? '';
    setState(() {
      _descriptionCtrl.text = past.description;
      _descriptionCtrl.selection =
          TextSelection.collapsed(offset: past.description.length);
      if (app.categories
          .any((c) => c.id == past.categoryId && c.type == _type)) {
        _categoryId = past.categoryId;
        _subcategory = _subcategories(past.categoryId).contains(sub) ? sub : '';
      }
      if (account != null && !account.isGold) {
        _accountId = account.id;
        _currency = account.currency;
      }
    });
  }

  void _setType(String type) {
    if (type == 'transfer') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const TransferScreen()),
      );
      return;
    }
    final app = context.read<AppProvider>();
    setState(() {
      _type = type;
      // Money coming in rarely lands on a card: start from where it does.
      if (!isEdit && type == 'income') {
        final account = EntryDefaults.recentAccount(
            app.accounts.where((a) => !a.isGold).toList(),
            app.transactions,
            app.transactionMetadata,
            type);
        if (account != null) {
          _accountId = account.id;
          _currency = account.currency;
        }
      }
      _selectFirstCategory(app, type);
      _subcategory = '';
      _status = 'paid';
      _dueDate = null;
      if (type == 'income') {
        _expenseClass = 'normal';
        _excludeFromSpending = false;
        _isInstallment = false;
      }
    });
  }

  Future<bool> _confirmDuplicate(List<AppTransaction> duplicates) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Possível duplicidade'),
        content: Text(
          duplicates.length == 1
              ? 'Já existe um lançamento parecido. Deseja salvar mesmo assim?'
              : 'Existem ${duplicates.length} lançamentos parecidos. Deseja salvar mesmo assim?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Revisar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Salvar mesmo assim'),
          ),
        ],
      ),
    );
    return result == true;
  }

  /// A purchase above the limit may be real, so this asks and never blocks.
  Future<bool> _confirmLimit(Account card, double amount) async {
    final previous = widget.existing;
    final already = previous != null &&
            previous.accountId == card.id &&
            previous.type == 'expense'
        ? previous.amount
        : 0.0;
    final free = EntryDefaults.freeLimit(card);
    if (_type != 'expense' ||
        _status == 'pending' ||
        free == null ||
        amount - already <= free + .005) {
      return true;
    }
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Passa do limite do cartão'),
        content: Text(
            '${card.name} tem ${formatAmount(free < 0 ? 0 : free, card.currency)} de limite livre, e este lançamento é de ${formatAmount(amount - already, card.currency)}.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Revisar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Salvar mesmo assim'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _save({bool another = false}) async {
    if (_saving) return;
    setState(() => _submitted = true);
    final amount = parseMoney(_amountCtrl.text);
    final currentInstallment =
        int.tryParse(_installmentCurrentCtrl.text.trim());
    final totalInstallments = int.tryParse(_installmentTotalCtrl.text.trim());
    final installmentValid = !_isInstallment ||
        (currentInstallment != null &&
            totalInstallments != null &&
            currentInstallment > 0 &&
            totalInstallments > 0 &&
            currentInstallment <= totalInstallments);

    if (amount == null ||
        amount <= 0 ||
        _accountId == null ||
        _categoryId == null ||
        !installmentValid) {
      final errors = <String>[
        if (amount == null || amount <= 0) 'valor',
        if (_accountId == null) 'conta',
        if (_categoryId == null) 'categoria',
        if (!installmentValid) 'parcela atual e total de parcelas',
      ];
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Revise: ${errors.join(', ')}.')));
      return;
    }

    final app = context.read<AppProvider>();
    final account = app.accountById(_accountId!);
    if (account == null) return;
    if (!await _confirmLimit(account, amount) || !mounted) return;
    final txCurrency = _currency.isEmpty ? account.currency : _currency;
    final storedCurrency = txCurrency == account.currency ? '' : txCurrency;
    final id = widget.existing?.id ?? app.newId();

    final transaction = AppTransaction(
      id: id,
      type: _type,
      amount: amount,
      description: _descriptionCtrl.text.trim(),
      accountId: _accountId!,
      categoryId: _categoryId!,
      date: _date,
      note: _noteCtrl.text.trim(),
      currency: storedCurrency,
    );

    final duplicates = app.findPossibleDuplicates(
      transaction,
      excludeId: widget.existing?.id,
    );
    if (duplicates.isNotEmpty && !_duplicateAccepted) {
      if (!await _confirmDuplicate(duplicates)) return;
      _duplicateAccepted = true;
    }

    setState(() => _saving = true);
    final metadata = TransactionMetadata(
      transactionId: id,
      subcategory: _subcategory,
      status: _status,
      dueDate: _status == 'pending' ? (_dueDate ?? _date) : null,
      expenseClass: _type == 'expense' ? _expenseClass : 'normal',
      excludeFromSpending: _type == 'expense' && _excludeFromSpending,
      installmentCurrent:
          _type == 'expense' && _isInstallment ? currentInstallment : null,
      installmentTotal:
          _type == 'expense' && _isInstallment ? totalInstallments : null,
      source: _source,
      affectsBalance: isEdit
          ? (await TransactionMetadataService.instance.getFor(id))
              .affectsBalance
          : true,
    );
    try {
      if (isEdit) {
        await app.updateTransaction(transaction, widget.existing!,
            metadata: metadata);
      } else {
        await app.addTransaction(transaction, metadata: metadata);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        // What the app refuses with a reason is told with the reason.
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e is StateError
                ? e.message
                : 'Não foi possível salvar. Revise os campos. Para alterar uma transferência, exclua e registre novamente.')));
      }
      return;
    }

    if (!mounted) return;
    if (another) {
      // Same account, category and date; only what changes per entry clears.
      _amountCtrl.clear();
      _descriptionCtrl.clear();
      _noteCtrl.clear();
      setState(() {
        _submitted = false;
        _saving = false;
        // The next entry gets its own warnings.
        _duplicateAccepted = false;
        _isInstallment = false;
        _print = null;
        _initialText = _typed;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Lançamento salvo. Pode registrar o próximo.'),
          duration: Duration(seconds: 2)));
      return;
    }
    if (app.checkedAgain(transaction) case final warning?) {
      showAppSnackbar(context, 'Salvo. $warning');
    }
    Navigator.pop(context);
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir lançamento?'),
        content: const Text(
            'Essa ação desfaz o efeito no saldo. Em transferências ou pagamentos de fatura, os dois lados serão excluídos juntos. Em compras parceladas, só esta parcela será excluída.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final app = context.read<AppProvider>();
    final VoidCallback undo;
    try {
      undo = await app.deleteTransactionWithUndo(existing.id);
    } catch (e) {
      if (mounted) {
        showAppSnackbar(
            context, failureReason(e) ?? 'Não foi possível excluir.');
      }
      return;
    }
    if (!mounted) return;
    final warning = app.checkedAgain(existing);
    showAppSnackbar(
        context, warning == null ? 'Lançamento excluído' : 'Excluído. $warning',
        onUndo: undo);
    setState(() => _leaving = true);
    Navigator.pop(context);
  }

  /// Equal parts with the people named; yours stays as this entry.
  Future<void> _splitBill() async {
    final names = TextEditingController();
    final app = context.read<AppProvider>();
    final people = await showDialog<List<String>>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Dividir conta'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text(
                      'Partes iguais entre você e as pessoas abaixo. A sua continua como gasto; a dos outros vira a receber, sem mudar o saldo nem a fatura.'),
                  const SizedBox(height: 12),
                  TextField(
                      controller: names,
                      autofocus: true,
                      decoration: const InputDecoration(
                          labelText: 'Nomes, separados por vírgula')),
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () =>
                          Navigator.pop(context, names.text.split(',')),
                      child: const Text('Dividir')),
                ]));
    if (people == null || !mounted) return;
    try {
      await app.splitBill(widget.existing!.id, people);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e is StateError || e is ArgumentError
                ? '${e is StateError ? e.message : (e as ArgumentError).message}'
                : 'Não foi possível dividir a conta.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.existing?.id.startsWith('investment:') == true) {
      return Scaffold(
        appBar: AppBar(title: const Text('Movimentação de investimento')),
        body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.existing!.description,
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 16),
                const Text(
                    'Esta movimentação está vinculada à carteira. Revise ou exclua a operação em Investimentos para atualizar posição e saldo juntos.'),
                const SizedBox(height: 16),
                _InvestmentCashCategory(widget.existing!),
                const SizedBox(height: 16),
                FilledButton.icon(
                    icon: const Icon(Icons.trending_up),
                    label: const Text('Abrir Investimentos'),
                    onPressed: () {
                      context.read<AppProvider>().tabIndexNotifier.value = 11;
                      Navigator.pop(context);
                    }),
              ],
            )),
      );
    }
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accounts = app.accounts.where((a) => !a.isGold).toList();
    final categories = app.categories.where((c) => c.type == _type).toList();
    final subcategories = _subcategories(_categoryId);
    final amount = parseMoney(_amountCtrl.text);
    final currentInstallment =
        int.tryParse(_installmentCurrentCtrl.text.trim());
    final totalInstallments = int.tryParse(_installmentTotalCtrl.text.trim());

    final selectedAccount = app.accountById(_accountId ?? '');
    final effectiveCurrency = _currency.isNotEmpty
        ? _currency
        : (selectedAccount?.currency ?? app.settings.currency);

    final width = MediaQuery.sizeOf(context).width;
    final horizontal = width > 800 ? (width - 760) / 2 : 16.0;
    return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
            if (ModalRoute.of(context)?.isCurrent == true) _save();
          },
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_saving) Navigator.maybePop(context);
          },
        },
        child: PopScope(
            canPop: _leaving,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _leave();
            },
            child: Focus(
                autofocus: true,
                child: Scaffold(
                  appBar: AppBar(
                    title: Text(
                      isEdit
                          ? (_type == 'income'
                              ? 'Editar receita'
                              : 'Editar despesa')
                          : (_type == 'income'
                              ? 'Nova receita'
                              : 'Nova despesa'),
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    actions: [
                      if (!isEdit &&
                          _type == 'expense' &&
                          ReceiptScan.printAvailable)
                        IconButton(
                          tooltip: 'Ler print (pedido do iFood ou comprovante)',
                          onPressed: _saving ? null : _readPrint,
                          icon: const Icon(Icons.image_search_outlined),
                        ),
                      if (!isEdit && ReceiptScan.available)
                        IconButton(
                          tooltip: 'Fotografar cupom ou comprovante',
                          onPressed: _saving ? null : _scanReceipt,
                          icon: const Icon(Icons.photo_camera_outlined),
                        ),
                      if (isEdit && _type == 'expense')
                        IconButton(
                          tooltip: 'Dividir conta',
                          onPressed: _saving ? null : _splitBill,
                          icon: const Icon(Icons.group_outlined),
                        ),
                      if (isEdit && _source == 'manual' && !_isInstallment)
                        IconButton(
                          tooltip: 'Repetir como novo',
                          onPressed: _saving
                              ? null
                              : () => Navigator.pushReplacement(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => AddTransactionScreen(
                                          template: widget.existing,
                                          initialType: widget.existing!.type))),
                          icon: const Icon(Icons.copy_rounded),
                        ),
                      if (isEdit)
                        IconButton(
                          tooltip: 'Excluir lançamento',
                          onPressed: _delete,
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                    ],
                  ),
                  bottomNavigationBar: SafeArea(
                    minimum: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 12),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      if (!isEdit)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: OutlinedButton.icon(
                            onPressed:
                                _saving ? null : () => _save(another: true),
                            icon: const Icon(Icons.playlist_add_rounded),
                            label: const Text('Salvar e adicionar outro'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                          ),
                        ),
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.check_rounded),
                        label: Text(
                            isEdit ? 'Salvar alterações' : 'Salvar lançamento'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(54),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  body: ListView(
                    padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 32),
                    children: [
                      if (_print != null) _printNote(context),
                      LayoutBuilder(
                          builder: (context, c) => SegmentedButton<String>(
                                showSelectedIcon: false,
                                segments: [
                                  for (final (type, label, icon) in [
                                    ('expense', 'Despesa', Icons.north_east),
                                    ('income', 'Receita', Icons.south_west),
                                    if (!isEdit)
                                      (
                                        'transfer',
                                        'Transferir',
                                        Icons.swap_horiz
                                      ),
                                  ])
                                    ButtonSegment(
                                        value: type,
                                        // Shrinks before it cuts a label.
                                        label: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(label, maxLines: 1)),
                                        // Icons only where the labels still fit.
                                        icon: c.maxWidth >= 400
                                            ? Icon(icon)
                                            : null),
                                ],
                                selected: {_type},
                                onSelectionChanged: (v) => _setType(v.first),
                              )),
                      const SizedBox(height: 16),
                      NexoInkPanel(
                        padding:
                            const EdgeInsets.all(NexoSpace.lg + NexoSpace.xs),
                        child: Builder(builder: (context) {
                          final theme = Theme.of(context);
                          final cs = theme.colorScheme;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Valor', style: theme.textTheme.labelLarge),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Text(
                                    currencyInfo(effectiveCurrency).symbol,
                                    style:
                                        theme.textTheme.headlineSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: _amountCtrl,
                                      autofocus: !isEdit,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                              decimal: true),
                                      decoration: const InputDecoration(
                                        hintText: '0,00',
                                        filled: false,
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        contentPadding: EdgeInsets.zero,
                                      ),
                                      style: theme.textTheme.headlineMedium
                                          ?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: () async {
                                      final picked = await showCurrencyPicker(
                                        context,
                                        current: effectiveCurrency,
                                      );
                                      if (picked != null)
                                        setState(() => _currency = picked);
                                    },
                                    icon: const Icon(Icons.expand_more_rounded),
                                    iconAlignment: IconAlignment.end,
                                    label: Text(effectiveCurrency),
                                  ),
                                ],
                              ),
                              AmountKeys(
                                  controller: _amountCtrl,
                                  currency: effectiveCurrency,
                                  onChanged: () => setState(() {})),
                              if (_submitted && (amount == null || amount <= 0))
                                Text(
                                  'Informe um valor maior que zero.',
                                  style: TextStyle(
                                      color: cs.error,
                                      fontWeight: FontWeight.w600),
                                ),
                            ],
                          );
                        }),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _descriptionCtrl,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          labelText: 'Descrição',
                          hintText: _type == 'income'
                              ? 'Ex.: salário, reembolso, freelance...'
                              : 'Ex.: mercado, almoço, internet...',
                          prefixIcon: const Icon(Icons.edit_note_rounded),
                        ),
                        onChanged: (text) => setState(() {
                          if (!isEdit && !_categoryTouched) {
                            final id = _memory.suggest(text, type: _type);
                            if (id != null &&
                                categories.any((c) => c.id == id)) {
                              _categoryId = id;
                            }
                          }
                        }),
                      ),
                      if (!isEdit)
                        for (final past in [
                          similarEntries(
                              app.transactions,
                              app.transactionMetadata,
                              _descriptionCtrl.text,
                              _type)
                        ])
                          if (past.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Wrap(spacing: 8, runSpacing: 8, children: [
                                for (final t in past)
                                  ActionChip(
                                    avatar: CategoryDot(
                                        category:
                                            app.categoryById(t.categoryId),
                                        size: 22),
                                    label: Text(
                                        '${t.description} · ${app.categoryById(t.categoryId)?.name ?? 'Sem categoria'}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                    tooltip:
                                        'Usar categoria e conta deste lançamento',
                                    onPressed: () => _usePast(app, t),
                                  ),
                              ]),
                            ),
                      const SizedBox(height: 12),
                      _DateChips(
                        date: _date,
                        onChanged: (d) => setState(() {
                          _date = d;
                          if (_status == 'pending' && _dueDate == null) {
                            _dueDate = d;
                          }
                        }),
                      ),
                      const SizedBox(height: 20),
                      _SectionTitle(
                        icon: Icons.account_balance_wallet_outlined,
                        title: 'Conta',
                        subtitle: _type == 'income'
                            ? 'Onde o dinheiro entrou'
                            : 'De onde saiu o dinheiro',
                      ),
                      const SizedBox(height: 8),
                      if (accounts.isEmpty)
                        _WarningCard(
                          text:
                              'Cadastre uma conta antes de salvar um lançamento.',
                          icon: Icons.account_balance_wallet_outlined,
                        )
                      else
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: accounts.any((a) => a.id == _accountId)
                              ? _accountId
                              : null,
                          decoration: InputDecoration(
                            labelText: 'Conta ou cartão',
                            errorText: _submitted && _accountId == null
                                ? 'Escolha uma conta.'
                                : null,
                          ),
                          items: accounts.map((account) {
                            final type = switch (account.type) {
                              'bank' => 'Banco',
                              'cash' => 'Dinheiro',
                              'savings' => 'Poupança',
                              'wallet' => 'Carteira',
                              'broker' => 'Corretora',
                              'credit' => 'Cartão de crédito',
                              'debit' => 'Cartão de débito',
                              _ => 'Conta',
                            };
                            return DropdownMenuItem(
                              value: account.id,
                              child: Text('${account.name} • $type'),
                            );
                          }).toList(),
                          onChanged: (id) {
                            if (id == null) return;
                            final account = app.accountById(id);
                            setState(() {
                              _accountId = id;
                              _currency =
                                  account?.currency ?? app.settings.currency;
                            });
                          },
                        ),
                      const SizedBox(height: 20),
                      const _SectionTitle(
                        icon: Icons.category_outlined,
                        title: 'Categoria',
                        subtitle:
                            'Organize para entender para onde o dinheiro vai',
                      ),
                      const SizedBox(height: 8),
                      if (categories.isEmpty)
                        _WarningCard(
                          text: _type == 'income'
                              ? 'Cadastre uma categoria de receita.'
                              : 'Cadastre uma categoria de despesa.',
                          icon: Icons.category_outlined,
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children:
                              _rankedCategories(categories).map((category) {
                            return ChoiceChip(
                              selected: _categoryId == category.id,
                              label: Text(_categoryLabel(category)),
                              avatar: CategoryDot(category: category, size: 22),
                              onSelected: (_) {
                                setState(() {
                                  _categoryId = category.id;
                                  _categoryTouched = true;
                                  if (!_subcategories(category.id)
                                      .contains(_subcategory)) {
                                    _subcategory = '';
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      if (_submitted && _categoryId == null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('Escolha uma categoria.',
                              style: TextStyle(color: cs.error)),
                        ),
                      if (!isEdit &&
                          FinanceRules.isAdjustmentCategory(
                              app.categoryById(_categoryId ?? '')?.name ?? ''))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                              'Acerto de saldo: fica gravado como ajuste neutro. Mexe no saldo da conta e não conta como receita nem gasto.',
                              style: TextStyle(color: cs.onSurfaceVariant)),
                        ),
                      if (subcategories.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('Subcategoria',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: subcategories.map((value) {
                            return ChoiceChip(
                              label: Text(value),
                              selected: _subcategory == value,
                              onSelected: (selected) {
                                setState(
                                    () => _subcategory = selected ? value : '');
                              },
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 20),
                      _SectionTitle(
                        icon: Icons.fact_check_outlined,
                        title: _type == 'income'
                            ? 'Situação da receita'
                            : 'Situação da despesa',
                        subtitle: _type == 'income'
                            ? 'Separe o que já recebeu do que ainda está previsto'
                            : 'Separe o que já foi pago do que ainda está pendente',
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        segments: [
                          ButtonSegment(
                            value: 'paid',
                            label:
                                Text(_type == 'income' ? 'Recebida' : 'Paga'),
                            icon:
                                const Icon(Icons.check_circle_outline_rounded),
                          ),
                          ButtonSegment(
                            value: 'pending',
                            label: Text(
                                _type == 'income' ? 'Prevista' : 'Pendente'),
                            icon: const Icon(Icons.schedule_rounded),
                          ),
                        ],
                        selected: {_status},
                        onSelectionChanged: (selection) {
                          setState(() {
                            _status = selection.first;
                            if (_status == 'pending') _dueDate ??= _date;
                          });
                        },
                      ),
                      if (_status == 'pending') ...[
                        const SizedBox(height: 10),
                        _DateTile(
                          title: _type == 'income'
                              ? 'Data prevista'
                              : 'Vencimento',
                          date: _dueDate ?? _date,
                          icon: Icons.event_outlined,
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _dueDate ?? _date,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100),
                              cancelText: 'Cancelar',
                              confirmText: 'Selecionar',
                            );
                            if (picked != null)
                              setState(() => _dueDate = picked);
                          },
                        ),
                      ],
                      if (_type == 'expense') ...[
                        const SizedBox(height: 20),
                        const _SectionTitle(
                          icon: Icons.tune_rounded,
                          title: 'Classificação',
                          subtitle:
                              'Pontual fica fora das médias, do ritmo e das comparações; continua no saldo e no total do mês',
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                                value: 'normal', label: Text('Normal')),
                            ButtonSegment(
                                value: 'extraordinary', label: Text('Pontual')),
                          ],
                          selected: {_expenseClass},
                          onSelectionChanged: (selection) {
                            setState(() => _expenseClass = selection.first);
                          },
                        ),
                        const SizedBox(height: 6),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          value: _excludeFromSpending,
                          onChanged: (value) =>
                              setState(() => _excludeFromSpending = value),
                          title: const Text('Não contar como gasto'),
                          subtitle: const Text(
                            'Use para movimentos neutros, ajustes, reserva ou casos especiais. Para transferências entre contas, prefira “Transferir”.',
                          ),
                        ),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          value: _isInstallment,
                          onChanged: (value) =>
                              setState(() => _isInstallment = value),
                          title: const Text('Compra parcelada'),
                          subtitle: const Text(
                              'Informe o valor de cada parcela e a parcela atual (ex.: 3 de 12). As próximas serão criadas mensalmente. Ao editar ou excluir, só esta parcela será alterada.'),
                        ),
                        if (_isInstallment) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _installmentCurrentCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                      labelText: 'Parcela atual'),
                                ),
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: Text('de'),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: _installmentTotalCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration:
                                      const InputDecoration(labelText: 'Total'),
                                ),
                              ),
                            ],
                          ),
                          if (_submitted &&
                              (currentInstallment == null ||
                                  totalInstallments == null ||
                                  currentInstallment <= 0 ||
                                  totalInstallments <= 0 ||
                                  currentInstallment > totalInstallments))
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                'Informe uma parcela válida, como 3 de 12.',
                                style: TextStyle(color: cs.error),
                              ),
                            ),
                        ],
                      ],
                      const SizedBox(height: 16),
                      TextField(
                        controller: _noteCtrl,
                        minLines: 2,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Observação (opcional)',
                          prefixIcon: Icon(Icons.sticky_note_2_outlined),
                        ),
                      ),
                    ],
                  ),
                ))));
  }
}

class _SectionTitle extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _SectionTitle({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(icon, color: cs.onPrimaryContainer, size: 21),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

/// Today, yesterday or another day: most entries are one of the first two.
class _DateChips extends StatelessWidget {
  const _DateChips({required this.date, required this.onChanged});
  final DateTime date;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final other = day != today && day != yesterday;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      ChoiceChip(
          label: const Text('Hoje'),
          selected: day == today,
          onSelected: (_) => onChanged(now)),
      ChoiceChip(
          label: const Text('Ontem'),
          selected: day == yesterday,
          onSelected: (_) => onChanged(now.subtract(const Duration(days: 1)))),
      ChoiceChip(
          avatar: const Icon(Icons.event_outlined, size: 18),
          label: Text(other ? ptDate(date) : 'Outro dia'),
          selected: other,
          onSelected: (_) async {
            final picked = await showDatePicker(
              context: context,
              initialDate: date,
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
              cancelText: 'Cancelar',
              confirmText: 'Selecionar',
            );
            if (picked != null) onChanged(picked);
          }),
    ]);
  }
}

class _DateTile extends StatelessWidget {
  final String title;
  final DateTime date;
  final IconData icon;
  final VoidCallback onTap;

  const _DateTile({
    required this.title,
    required this.date,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(icon, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.labelSmall),
                  const SizedBox(height: 2),
                  Text(ptDate(date),
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}

class _WarningCard extends StatelessWidget {
  final String text;
  final IconData icon;

  const _WarningCard({required this.text, required this.icon});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, color: cs.error),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

/// Value, account and date belong to the portfolio; the category does not.
class _InvestmentCashCategory extends StatelessWidget {
  const _InvestmentCashCategory(this.entry);
  final AppTransaction entry;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final current =
        app.transactions.where((t) => t.id == entry.id).firstOrNull ?? entry;
    final options = app.categories.where((c) => c.type == entry.type).toList();
    return DropdownButtonFormField<String>(
        initialValue: options.any((c) => c.id == current.categoryId)
            ? current.categoryId
            : null,
        decoration: const InputDecoration(labelText: 'Categoria'),
        items: [
          for (final c in options)
            DropdownMenuItem(value: c.id, child: Text(c.name))
        ],
        onChanged: (id) {
          if (id == null || id == current.categoryId) return;
          app.updateTransaction(
              AppTransaction.fromMap({...current.toMap(), 'category_id': id}),
              current);
        });
  }
}
