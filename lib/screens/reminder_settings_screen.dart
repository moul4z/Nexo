import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_provider.dart';
import '../services/bank_notices.dart';
import '../services/financial_reminders.dart';
import '../services/notification_service.dart';
import '../services/platform_capabilities.dart';
import '../sync/claude_queue.dart';
import '../utils/snackbar.dart';
import '../widgets/nexo_ui.dart';
import 'reminder_routes.dart';

/// What the app warns about, how much each notice tells, and the list of
/// what is coming. On Windows, which has no notifications, the list alone.
class ReminderSettingsScreen extends StatefulWidget {
  const ReminderSettingsScreen({super.key});
  @override
  State<ReminderSettingsScreen> createState() => _ReminderSettingsScreenState();
}

class _ReminderSettingsScreenState extends State<ReminderSettingsScreen> {
  static const _shown = 8;
  Map<String, dynamic>? prefs;
  bool busy = false;
  bool _allowed = true, _auto = true, _bank = true, _claude = true;
  String? error;
  Future<List<ReminderPlan>>? _upcoming;
  bool _all = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = await FinancialReminders.instance.preferences();
    final auto = await BankNotices.autoEnabled();
    final bank = await BankNotices.morningEnabled();
    final claude = await ClaudeQueue.notifies();
    var allowed = true;
    if (PlatformCapabilities.scheduledNotifications) {
      try {
        allowed = await NotificationService().hasPermission();
      } catch (_) {} // Unknown: no warning.
    }
    if (!mounted) return;
    setState(() {
      prefs = p;
      _auto = auto;
      _bank = bank;
      _claude = claude;
      _allowed = allowed;
      _upcoming = FinancialReminders.instance.upcoming(context.read());
    });
  }

  Future<void> save() async {
    setState(() => busy = true);
    final app = context.read<AppProvider>();
    try {
      await FinancialReminders.instance.save(prefs!, app);
      error = FinancialReminders.instance.lastError;
    } catch (_) {
      error = 'Não foi possível salvar os avisos.';
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      _upcoming = FinancialReminders.instance.upcoming(app);
    });
  }

  Future<void> _allow() async {
    final ok = await NotificationService().requestPermissions();
    if (!mounted) return;
    setState(() => _allowed = ok);
    showAppSnackbar(
        context,
        ok
            ? 'Notificações autorizadas.'
            : 'O Android não autorizou. Libere em Configurações › Apps › Nexo › Notificações.');
  }

  Widget _switch(String title, String? subtitle, bool value,
          Future<void> Function(bool) onChanged) =>
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          value: value,
          onChanged: busy ? null : (v) => onChanged(v));

  Widget _pref(String key, String title, [String? subtitle]) =>
      _switch(title, subtitle, prefs![key] == true, (v) {
        prefs![key] = v;
        return save();
      });

  Future<void> _weeklyTime() async {
    final parts = '${prefs!['weeklyTime'] ?? '22:00'}'.split(':');
    final picked = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(
            hour: int.tryParse(parts.first) ?? 22,
            minute: int.tryParse(parts.last) ?? 0));
    if (picked == null) return;
    prefs!['weeklyTime'] =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    await save();
  }

  Widget _next() => FutureBuilder<List<ReminderPlan>>(
      future: _upcoming,
      builder: (context, snapshot) {
        final plans = snapshot.data;
        if (snapshot.hasError) {
          return const Text('Não foi possível calcular os próximos avisos.');
        }
        if (plans == null) return const LinearProgressIndicator();
        if (plans.isEmpty) {
          return const Text('Nada previsto para os próximos 31 dias.');
        }
        final visible = _all ? plans : plans.take(_shown).toList();
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in visible)
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                        p.urgent
                            ? Icons.notifications_active_outlined
                            : Icons.notifications_outlined,
                        color: p.urgent
                            ? Theme.of(context).colorScheme.primary
                            : null),
                    title: Text(p.title),
                    subtitle: Text(
                        '${reminderDay(p.at)} às ${p.at.hour.toString().padLeft(2, '0')}:${p.at.minute.toString().padLeft(2, '0')}\n${p.body}'),
                    onTap: () {
                      final screen = p.route == null
                          ? null
                          : reminderScreen(p.route!, context.read());
                      if (screen == null) return;
                      Navigator.push(
                          context, MaterialPageRoute(builder: (_) => screen));
                    }),
              if (plans.length > visible.length)
                Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                        onPressed: () => setState(() => _all = true),
                        child: Text(
                            'Ver os outros ${plans.length - visible.length}'))),
            ]);
      });

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final phone = PlatformCapabilities.scheduledNotifications;
    return Scaffold(
        appBar: AppBar(title: const Text('Notificações')),
        body: ListView(padding: pagePadding(context), children: [
          if (!phone)
            const Text(
                'Quem avisa é o celular. Aqui você vê o que está chegando, calculado com os dados deste computador.'),
          if (phone && !_allowed) ...[
            const Text(
                'O Android está bloqueando as notificações do Nexo. Sem a autorização, nenhum aviso chega.'),
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    onPressed: _allow,
                    icon: const Icon(Icons.notifications_outlined),
                    label: const Text('Autorizar notificações'))),
          ],
          if (prefs == null)
            const LinearProgressIndicator()
          else ...[
            const NexoSectionTitle('Próximos avisos',
                subtitle: 'O que vence no mesmo horário chega junto'),
            _next(),
            if (phone) ...[
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => FinancialReminders.instance.showSample(app),
                      icon: const Icon(Icons.play_arrow_outlined),
                      label:
                          const Text('Mandar o próximo agora, para testar'))),
              const SizedBox(height: 12),
              const NexoSectionTitle('O que aparece no aviso'),
              _pref('amounts', 'Mostrar nomes e valores',
                  'Desligado, o aviso diz só que algo vence. Com os saldos ocultos no app, os valores não aparecem.'),
              const SizedBox(height: 12),
              const NexoSectionTitle('Vencimentos'),
              _pref('bills', 'Contas a vencer'),
              _pref('invoice', 'Fatura do cartão'),
              const SizedBox(height: 4),
              const Text('Contas e faturas, às 9h:'),
              Wrap(spacing: 8, children: [
                for (final days in [3, 1, 0])
                  FilterChip(
                      label: Text(days == 0
                          ? 'No dia'
                          : '$days dia${days == 1 ? '' : 's'} antes'),
                      selected: (prefs!['days'] as List).contains(days),
                      onSelected: busy
                          ? null
                          : (v) {
                              final list = List<int>.from(prefs!['days']);
                              v ? list.add(days) : list.remove(days);
                              prefs!['days'] = list;
                              save();
                            })
              ]),
              _pref('recurring', 'Recorrentes',
                  'Na véspera e no dia, às 9h. Com horário próprio no cadastro, vale o de lá.'),
              _pref('closing', 'Fechamento do cartão',
                  'Na véspera e no dia, com o valor da fatura.'),
              _pref('people', 'Emprestado e empréstimos',
                  'Quem ficou de pagar e as parcelas com lembrete.'),
              _pref('maturity', 'Vencimento de renda fixa'),
              _pref('wishes', 'Lista de desejos',
                  'Quando o preço chega no alvo e quando o prazo está acabando.'),
              const SizedBox(height: 12),
              const NexoSectionTitle('Dinheiro entrando'),
              _pref('income', 'Receitas previstas',
                  'No dia e, se não for confirmada, no dia seguinte.'),
              const SizedBox(height: 12),
              const NexoSectionTitle('Atenção'),
              _pref('forecast', 'Pode faltar dinheiro',
                  'Quando o previsto passa do que você tem, com o dia e o motivo.'),
              _pref('limit', 'Cobrança que não cabe no limite do cartão'),
              _switch(
                  'Orçamento, tipos de gasto e objetivos',
                  'Ao chegar a 80%, ao passar do limite e ao alcançar um objetivo.',
                  app.settings.budgetAlertsEnabled,
                  (v) => app.updateSetting('budgetAlertsEnabled', v)),
              const SizedBox(height: 12),
              const NexoSectionTitle('Com o app fechado'),
              _switch(
                  'Quando chegar do banco',
                  'O que ficou sem lançamento, entre 7h e 22h.',
                  _bank, (v) async {
                await BankNotices.setMorningEnabled(v);
                if (mounted) setState(() => _bank = v);
              }),
              _switch('Quando o Nexo lançar sozinho', null, _auto, (v) async {
                await BankNotices.setAutoEnabled(v);
                if (mounted) setState(() => _auto = v);
              }),
              _switch('Quando o Claude fizer um pedido', null, _claude,
                  (v) async {
                await ClaudeQueue.setNotifies(v);
                if (mounted) setState(() => _claude = v);
              }),
              _pref('weekly', 'Resumo da semana',
                  'Domingo às ${prefs!['weeklyTime'] ?? '22:00'}. Diz o que pede atenção e abre o Panorama.'),
              if (prefs!['weekly'] == true)
                Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                        icon: const Icon(Icons.schedule_outlined),
                        label: const Text('Alterar horário'),
                        onPressed: busy ? null : _weeklyTime)),
              const SizedBox(height: 12),
              const Text(
                  'O que você pagar, receber ou confirmar sai da lista na hora. O que fica em aberto é lembrado depois de 1, 3 e 7 dias, e então toda semana.'),
              if (busy) const LinearProgressIndicator(),
              if (error != null) Text(error!),
            ],
          ],
        ]));
  }
}
