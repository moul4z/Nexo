# Paridade entre o app Nexo e o conector Claude (MCP)

Matriz central do pedido "o Claude tem o app na mão" (29/10/2026, versão **1.13.0+52**,
schema **27**). Cada linha é uma tela ou ação do app, a ferramenta MCP equivalente e o
estado. O inventário inicial, antes da implementação, está no fim.

**Estado:** implementado e testado localmente. **Não publicado:** falta aplicar a
migration `202610290001_mcp_parity.sql` no `nexo-sync`, republicar a Edge Function
`nexo-mcp` e instalar a 1.13.0 no celular e no PC (ver "Publicação").

## Resumo

| Medida | Antes | Depois |
|---|---|---|
| Ferramentas do conector | 64 | 98 |
| Ações de tela cobertas por completo (linhas da tabela "Depois") | 19 de 67 (28%) | 67 de 67 (**100%**) |
| Escritas do app sem ferramenta nem motivo registrado | não medido | 0 (teste falha se surgir uma) |
| Desfazer pedido do Claude | não | sim, pelo Claude e pelo app |
| Pedido repetido duplica | podia | não (chave por pedido e janela de 10 min) |
| Dois aparelhos gravando pedidos ao mesmo tempo | podia | não (um de cada vez, na ordem) |

"Aplicáveis" exclui o que não é decisão de tela (sincronização, segurança do aparelho,
arquivos), listado em "Fora do conector, e por quê".

## Depois

Legenda: **ok** cobre o que a tela faz, com os mesmos números e as mesmas regras.

| Tela / ação do app | Ferramenta MCP | Estado | Observação |
|---|---|---|---|
| Hoje: resumo do mês, saldos, cartões | get_financial_summary, get_accounts, get_card_invoices | ok | |
| Hoje: resumo do dia | get_daily_digest | ok | |
| Panorama numa chamada | get_overview (só leitura) | ok | 1.20: contas, faturas, recorrentes do mês, próximos 7 e 30 dias, objetivos, banco e fila |
| Hoje: personalizar cartões | set_setting (`homeCards`) | ok | vale no aparelho que gravar |
| Hoje: "é a renda do mês?" | update_transaction (`recurring_income_id`) | ok | só metadado; saldo igual |
| Hoje: objetivos travados | set_setting (`lockedGoalIds`) | ok | compartilhada |
| Extrato: listar, buscar, filtrar | list_transactions, get_transaction | ok | situação, subcategoria, faixa de valor, "conta como consumo", paginação |
| Lançar (como o formulário) | add_transaction | ok | subcategoria, pendente com vencimento, gasto pontual, parcelas |
| Editar qualquer campo | update_transaction | ok | tipo, subcategoria, situação, vencimento, gasto pontual |
| Apagar | delete_transaction | ok | transferência nas duas pontas |
| Marcar pago / pendente | settle_transaction, update_transaction | ok | |
| Duplicar | duplicate_transaction | ok | |
| Dividir em parcelas | split_transaction | ok | total preservado; centavos na 1ª |
| Dividir conta entre pessoas | split_bill, settle_lended | ok | sua parte fica como gasto; o resto vira a receber, sem mudar saldo nem fatura |
| Alterar em lote por filtro | update_transactions | ok | dry_run; com filtro exige expected_count |
| Apagar em lote por filtro | delete_transactions | ok | dry_run; estorna saldos |
| Acertos antigos como receita → ajuste neutro | convert_to_balance_adjustment | ok | saldo igual; deixa de ser receita |
| Transferir | add_transfer | ok | |
| Câmbio entre contas de moedas diferentes | add_transfer (`received_amount`) | ok | obrigatório o valor que chegou; não é gasto nem receita |
| Orçamentos: ver | get_budgets | ok | semana da configuração compartilhada; limite cheio e proporcional |
| Orçamentos: criar, alterar | set_budget, update_budget | ok | `full_period`: cheio ou proporcional no mês de criação |
| Orçamentos: apagar | delete_budget | ok | |
| Por tipo de gasto: ver | get_spending_types | ok | ressalva: sem renda de referência, a meta em R$ vem da renda do ciclo, que só o app calcula |
| Por tipo de gasto: Classificar | set_category_type | ok | uma ou várias categorias |
| Por tipo de gasto: Ajustar | set_spending_targets | ok | renda e %; soma 100 |
| Objetivos: ver | get_goals | ok | |
| Objetivos: criar, alterar, concluir, excluir | add_goal, update_goal, delete_goal | ok | cor, prazo, concluído |
| Objetivos: guardar, retirar | move_goal | ok | `move_money: false` = só contábil, sem mexer em conta |
| Contas: ver | get_accounts | ok | |
| Contas: criar, alterar, excluir | add_account, update_account, delete_account | ok | conta de pagamento, mínimo, lembrete, total dos bancos, cor |
| Conferir saldo com o banco | get_bank_accounts, adjust_account_balance | ok | soma várias contas do banco vinculadas à mesma do Nexo |
| Conferir com o banco, item a item | reconcile_account | ok | o que está no banco e não no Nexo, e o contrário; quanto da diferença isso explica |
| Filtrar empresas | screen_companies (só leitura) | ok | 1.21: balanços da CVM e fechamento da B3, por critérios de Graham, Greenblatt, Bazin e rentabilidade; nunca recomenda |
| Comparar renda fixa | compare_fixed_income (só leitura) | ok | 1.21: CDB, LCI/LCA, CRI/CRA e Tesouro do dia, líquidos, com o equivalente em % do CDI |
| Panorama e onde economizar | get_overview, find_savings (só leitura) | ok | 1.21: reserva em meses, dívidas, desejos, juros e tarifas, contas fixas por ano, acima do costume, custo da conversão |
| Faturamento do ano contra o teto do MEI | get_yearly_revenue (só leitura) | ok | 1.20: recebido, previsto pelas recorrentes e teto proporcional no ano da abertura |
| "No banco está X": conferir vários saldos e a fatura | check_balances (só leitura) | ok | 1.20: diferença por conta, o que explica e o que sobra |
| Vincular conta do banco | link_bank_account | ok | não mexe em saldo |
| Comparar a carteira com os bancos | compare_bank_investments | ok | posições do Open Finance; só leitura |
| Compras, vendas e proventos da corretora que faltam | compare_bank_trades | ok | 1.21: Open Finance, 13 meses; só leitura, registrar é record_investment_operation |
| Deixar de fora um movimento da corretora | ignore_bank_trade | ok | não mexe na carteira |
| Ligar ou deixar de fora uma posição do banco | decide_bank_investment | ok | não cria investimento; trazer é add_investment sem conta |
| Fatura do cartão com extrato | get_card_invoices (`include_transactions`) | ok | compra no dia do fechamento vai para a seguinte |
| Fatura oficial do banco ao lado | get_bank_accounts | ok | |
| Pagar fatura | pay_card_invoice | ok | transferência ligada ao ciclo |
| Reabrir fatura (apagar pagamento) | delete_transaction | ok | id do pagamento no extrato da fatura |
| Categorias: ver | get_categories | ok | tipo de gasto, cor, ícone, uso |
| Categorias: criar, renomear, editar, excluir | add_category, rename_category, update_category, delete_category | ok | |
| Categorias: juntar | merge_categories | ok | dry_run |
| Subcategorias | update_transaction, update_transactions | ok | no app a subcategoria é texto do lançamento |
| Recorrentes: ver, efetivar, pular | get_recurring, pay_recurring, skip_recurring | ok | valor real diferente do previsto; 1.19: `transaction_id` liga a ocorrência a um lançamento que já existe ("Já foi paga") |
| Recorrentes: criar, alterar, excluir | add_recurring, update_recurring, delete_recurring | ok | frequência, tipo, observação, lembrete, sem fim, IOF de compra internacional (`iof_percent`, 1.19), divisão com pessoas (`split_with`, 1.19) |
| Agenda: contas a vencer | get_upcoming_bills, get_cash_projection | ok | 1.19: `safe_per_day` (quanto dá por dia sem ficar negativo) e `daily_spending` (média de 4 semanas ou valor por dia), iguais à Agenda; casos em `test/fixtures/forecast_cases.json` |
| Investir: carteira | get_investment_summary, get_investments | ok | operações com id; em reais, com `by_institution`, `by_currency`, `by_country` |
| Investir: cadastrar, operar, preço, corrigir dados | add_investment, record_investment_operation, update_investment_price, update_investment | ok | 1.19: nome, código e corretora; a corretora vem da conta do tipo Corretora usada na compra |
| Investir: desdobramento, grupamento, bonificação | record_investment_event | ok | 1.19 (schema 31): a quantidade sai do que havia no fim da data com; nenhuma conta muda; bonificação soma o custo informado, sem contar como aporte |
| Investir: ação dos EUA (dólar) | add_investment (`currency` USD, `fx_rate`), record_investment_operation (`fx_rate`, `tax_withheld`) | ok | custo em dólar e em reais da data; conta em dólar; efeito do preço e do câmbio em get_investments |
| Investir: retirar da carteira | archive_investment | ok | só posição zerada |
| Investir: apagar operação | delete_investment_operation | ok | estorna a conta |
| Investir: vincular operação antiga a conta | link_investment_operation | ok | |
| Empréstimos: ver, pagar, pular | get_loans, pay_loan_installment, skip_loan_installment | ok | |
| Empréstimos: criar, alterar, excluir | add_loan, update_loan, delete_loan | ok | |
| Empréstimos: apagar pagamento | delete_loan_payment | ok | |
| Emprestado e devido: ver, registrar, quitar | get_lended, add_lended, settle_lended | ok | |
| Emprestado e devido: alterar, excluir | update_lended, delete_lended | ok | conta corrigida pela diferença |
| Pessoas | update_person, delete_person | ok | |
| Bens | get_assets, add_asset, update_asset, delete_asset | ok | |
| Desejos | get_wishlist, add_wishlist_item, record_wish_prices, update_wishlist_item, delete_wishlist_item | ok | |
| Para revisar: listar | list_suggestions | ok | |
| Para revisar: confirmar com edição | confirm_suggestion | ok | conta, categoria, tipo, descrição, subcategoria, observação |
| Para revisar: como transferência | confirm_suggestion_as_transfer | ok | |
| Para revisar: é o mesmo lançamento / somar o IOF à compra | link_suggestion | ok | 1.18: vincula a um lançamento que já existe; `add_amount` soma o valor (IOF) |
| Para revisar: é a cobrança de uma recorrente ("Pagar a recorrente") | confirm_suggestion com `recurring_id` | ok | 1.19: paga a ocorrência em aberto com o valor e o dia do banco; `list_suggestions` mostra `resolution: recurring` |
| Para revisar: ignorar, por filtro | ignore_suggestions | ok | prévia |
| Regras automáticas de categoria | get_import_rules, save_import_rule, delete_import_rule | ok | |
| Dados do banco até quando | get_bank_sync_status | ok | |
| Pedir leitura dos bancos | refresh_bank_data | ok | servidor lê no máximo 1×/hora |
| Configurações | get_settings, set_setting | ok | semana, alertas, lembrete diário, tema, cor, fonte, vibração, nome, moeda, esconder valores |
| Análises: por categoria, agrupado | get_spending_by_category, get_spending_breakdown | ok | conta, subcategoria, dia da semana, tipo de gasto, estabelecimento |
| Análises: tendência, patrimônio, projeção | get_monthly_trend, get_net_worth, get_cash_projection | ok | taxa de poupança, menor saldo previsto |
| Simular (Mais e Ctrl+K) | simulate_cash (só leitura) | ok | 1.19: entrada, saída, venda de bem, venda de investimento na liquidação, pagamento parcial de fatura com juros do rotativo (`interest_monthly_percent` em update_account); nada é gravado |
| Plano de aportes | plan_contribution (só leitura), set_setting (allocationTargets) | ok | 1.20: divide o aporte pelas metas da pessoa, só comprando |
| Comparar formas de comprar | compare_purchase (só leitura) | ok | 1.20: à vista, parcelado, Price, SAC e consórcio, com o custo de ter o bem e o peso na renda |
| Pedidos do Claude: situação, lista | get_request_status, list_requests | ok | |
| Desfazer pedido | undo_request; botão Desfazer no app | ok | recusa se algo mudou depois; 1.20: cancela o que ainda espera na fila |
| Vários pedidos com um sim | run_batch | ok | 1.20: confere tudo antes; um passo errado não envia nada; reenviar não duplica |
| Registro "feito pelo Claude" no app | Sincronizar dispositivos › Feito pelo Claude | ok | |
| O que dá para fazer | describe_app_capabilities | ok | gerado do código; o teste confere com a lista de ferramentas |

## Acréscimos da 1.14.0

- Pedidos encadeados: `new_id` de lançamento, empréstimo pessoal, investimento, bem e desejo vale antes de sincronizar. Recorrentes e empréstimos ficam de fora: suas ferramentas calculam com valores que o registro provisório não tem.
- `update_transaction` e `update_transactions` aceitam movimentação de investimento só para categoria, descrição e observação.
- `split_bill` e `settle_lended` com `account_id`; `pay_card_invoice` com `date`.
- `get_goals` traz `movements` e `auto_target`; `get_budgets` traz `variable_limit`; `get_upcoming_bills` e `get_daily_digest` trazem `card_limit_alerts`; `get_spending_types` traz `alerts`; `list_suggestions` traz `probably_recorded`.
- Novas configurações compartilhadas: `budgetRules` e `emergencyPlan`.

## Acréscimos da 1.16.0 (ações dos EUA)

- Ativo com moeda (`BRL` ou `USD`). Cada operação em dólar guarda também o valor em reais do dia
  (`brl_cents`, do `fx_rate`), e o ativo guarda o câmbio do último preço (`fx_micros`). Toda soma
  da carteira e do patrimônio fica em reais, sem contar duas vezes. Regra única em
  `lib/investments/investment_models.dart` e `supabase/functions/nexo-mcp/portfolio.ts`.
- `get_net_worth` converte as contas em dólar pelo câmbio que o app guardou nos ativos em dólar
  (`rates_used`); sem ativo em dólar, elas continuam em `not_converted`.
- `add_transfer` entre moedas diferentes exige `received_amount`; o app lança "Câmbio enviado" e
  "Câmbio recebido".
- Cotação dos EUA pela função `market-quotes` (Finnhub, chave no servidor). Câmbio diário da
  função interna `investment.fx`, como a cotação: cada aparelho lê o seu.

## Acréscimos da 1.17.0 (fila com o app fechado)

| Tela ou caso | Ferramenta | Situação |
|---|---|---|
| Vários lançamentos de um print ou extrato | `add_transactions` (até 20; `dry_run`; tudo conferido antes; reenviar o mesmo lote não duplica) | ok |
| Lançamento que parece já existir | `add_transaction` e `add_transactions` devolvem `possible_duplicates` (mesmo tipo e valor em até 3 dias, qualquer conta) | ok |
| Confirmar sugestão do banco já lançada à mão | `confirm_suggestion` não envia e explica; `allow_duplicate: true` para gastos diferentes | ok |
| Corrigir um lançamento ainda pendente | `update_transaction` com o `new_id` do pedido (já existia; agora com teste) | ok |
| Fila do Claude (tela nova) | `get_request_status`: `last_queue_check` e `wakes_on_request` por aparelho, `waiting_for_app_update` | ok |
| Ler print do iFood no app | fora do conector: o Claude lê o print sozinho e usa `add_transactions` | n/a |

- Pedidos com campos em dólar levam `min_build` 58. Um aparelho com versão menor, ou que nunca
  informou aquele tipo de pedido, não pega o pedido. Ele espera na fila, na ordem, até um
  aparelho que saiba gravar (`202611130001_claude_queue.sql`).
- Depois de cada pedido novo, a função manda um aviso silencioso (FCM) aos celulares do acervo,
  quando o segredo `FCM_SERVICE_ACCOUNT` existe. Sem ele, o celular confere a cada 15 minutos.
  Detalhes e medidas em `docs/FILA_DO_CLAUDE_2026_11.md`.
- Endereço recusado: a resposta 401 diz se o endereço foi desconectado no app, e em que dia, ou
  se está incompleto, e como gerar outro sem perder o histórico.

## Fora do conector, e por quê

| Ação do app | Motivo |
|---|---|
| PIN, biometria, bloqueio | segurança do aparelho; não deve ser mudada de fora |
| Login, sincronização, conflitos de sync, conectar o Claude | credenciais e consentimento da pessoa |
| Conectar ou reconectar banco no Meu Pluggy | feito pela pessoa no site do Pluggy, com o login do banco |
| Backup, restaurar, exportar arquivo, importar extrato/B3/.ics | arquivo no aparelho; restaurar substitui o acervo inteiro |
| Cupom pela câmera, lançar por texto, paleta | atalhos de entrada que terminam em add_transaction, que o Claude já usa |
| Cotações e índices (brapi, IPCA, Selic, PTAX) | dados públicos de mercado; o Claude consulta a web; preço manual por update_investment_price |
| Anexos, etiquetas, pausar recorrente | o app não tem (pausar: end_date ou skip_recurring) |
| Ajuda, diagnóstico | leitura local, sem dado financeiro |

As escritas internas (aplicar sync, ouro pela cotação, normalização de abertura, restaurar,
importação de outro app, semear configurações) estão listadas com o motivo em
`lib/sync/app_actions.dart`.

## Como funciona

- **Um registro de ações.** `lib/sync/app_actions.dart` liga cada nome de operação gravada
  pelo app (toda escrita passa por `ledgerTransaction`/`DBHelper.operation`) às ferramentas
  que fazem o mesmo. `test/mcp_app_parity_test.dart` lê o código e **falha** se surgir uma
  escrita sem ferramenta nem motivo, se uma ferramenta citada não existir, se uma
  configuração do app ficar sem acesso, se o app e o servidor discordarem dos tipos de pedido
  ou se esta matriz não citar uma ferramenta.
- **Mesmo caminho da tela.** O servidor só valida e enfileira. O app aplica cada pedido pelos
  mesmos métodos das telas (`AssistantCommands`, `AssistantMoreCommands`,
  `AssistantParityCommands`), com as mesmas regras de saldo, fatura e consumo.
- **Ordem.** O servidor entrega um pedido por vez por acervo, do mais antigo ao mais novo; o
  PC espera enquanto o celular grava. Um pedido pode usar o `new_id` de algo criado num pedido
  anterior ainda pendente (categoria, conta, objetivo).
- **Idempotência.** `idempotency_key` em toda ferramenta de escrita; sem chave, o mesmo pedido
  repetido em 10 minutos devolve o primeiro. No aparelho, um pedido entregue de novo não é
  aplicado duas vezes.
- **Desfazer.** O app guarda, no resultado do pedido, o que ele mudou: valor anterior e
  posterior de cada linha e o delta de saldo, tirados do journal de sincronização. Desfazer é
  outro pedido (ou o botão do app), que só aplica se tudo estiver como o pedido deixou e
  sincroniza como qualquer operação. Pedidos que mexem em mais de 200 KB de dados e pedidos
  feitos sem sincronização ativa não guardam como desfazer e dizem isso.
- **Lotes.** `dry_run` mostra quantos e quais; com filtro, aplicar exige `expected_count`
  igual ao da prévia. Transferências e investimentos ficam fora de lotes.
- **Tipos novos não exigem migration.** O servidor aceita qualquer tipo no formato
  `entidade.acao` que algum aparelho tenha informado saber aplicar. Campos novos de
  ferramentas antigas viajam num tipo novo (`transaction.edit`, `budget.save`,
  `account.edit`…), para que um app antigo recuse em vez de ignorar o campo.
- **Configurações.** Renda de referência, % por tipo de gasto, início da semana e objetivos
  travados ficam na tabela sincronizada `shared_settings` (schema 27): iguais no celular e no
  PC. As demais são de cada aparelho, que as informa ao servidor.

## Regras de negócio preservadas

- Fatura do cartão: compra no dia do fechamento entra na fatura seguinte; pagamento depois do
  fechamento abate a fatura fechada (`pay_card_invoice`, invoice `closed`). Conferido no
  cenário sintético com fechamento 19, vencimento 26 e limite R$ 650.
- Acerto com o extrato é sempre `adjust_account_balance`; acertos antigos lançados como receita
  viram ajuste neutro (`convert_to_balance_adjustment`), sem mudar o saldo.
- Retirar de objetivo devolve à conta; reserva só contábil usa `move_goal` com
  `move_money: false`.
- Orçamento criado no meio do período continua proporcional por padrão (como no app);
  `full_period: true` o torna cheio desde o 1º dia.
- Transferência, reserva, aporte, pagamento de fatura e ajuste não contam como consumo; pendente
  não sai do saldo.

## Avaliado e não implementado: resgate com liquidação futura (D+2)

Hoje o app recusa operação de investimento com data futura. Para um resgate D+2 sem bagunçar
o saldo, a proposta é: a venda entra na data do pregão (a posição cai), e o dinheiro entra na
conta como **receita pendente** com vencimento na data de liquidação, ligada à operação; a
pessoa ou o Claude confirma quando cair. Exige mexer em `InvestmentRepository._cash`, na
exclusão e no vínculo de operações e numa forma de "efetivar" o caixa de uma operação, que hoje
o Extrato bloqueia. É caminho de dinheiro em uso real: fica como próximo lote, com testes
próprios. Enquanto isso, o Claude registra o resgate na data em que o dinheiro cai.

## Evidências (29/10/2026)

| Verificação | Resultado |
|---|---|
| Servidor (Node, `tool/test_nexo_mcp.mjs`) | 53/53, incluindo as 37 anteriores sem mudança |
| SQL (PGlite, `tool/validate_sync_sql.mjs`) | 53/53, 5 novos da migration |
| App (Flutter, `test/assistant_parity_test.dart`) | 18 cenários, a maioria com captura de sync, incluindo desfazer |
| Regressão de paridade (`test/mcp_app_parity_test.dart`) | 5/5 |
| Cópia local do acervo real, leitura (`test/real_parity`, `tool/real_parity/check.mjs`) | 53/53 números iguais entre app e servidor (meses, orçamentos, tipos de gasto, faturas); nenhum valor impresso |
| Cópia local do acervo real, escrita | 4 pedidos aplicados e desfeitos; banco idêntico ao original. Achou e corrigiu um defeito de reversão em linhas gravadas antes do schema 26 |

O cenário dos testes é sintético, montado com as regras do caso relatado (cartão com
fechamento 19, vencimento 26 e limite R$ 650; renda de referência; orçamento criado no meio
do mês; objetivo só contábil; ajuste antigo como receita). A cópia real ficou só em `build/` e foi
apagada depois.

## Publicação (precisa do dono, nesta ordem)

1. Aplicar `supabase/migrations/202610290001_mcp_parity.sql` no `nexo-sync` (SQL Editor). Não
   apaga nada; muda restrições da fila e cria funções.
2. Republicar a Edge Function `nexo-mcp` (verify JWT desligado, como hoje). Ela usa as funções
   novas e cai para as antigas se a migration ainda não estiver aplicada.
3. Instalar a 1.13.0+52 **no celular e no PC**. Um aparelho com app antigo para de
   sincronizar quando receber a primeira configuração compartilhada (tabela nova), até ser
   atualizado; nada se perde.

## Antes (inventário de 29/10/2026)

| Tela / ação do app | Ferramenta MCP | Estado | Observação |
|---|---|---|---|
| Hoje: resumo do mês, saldos, cartões | get_financial_summary, get_accounts, get_card_invoices | ok | |
| Hoje: personalizar cartões | — | ausente | preferência do aparelho |
| Hoje: "é a renda do mês?" | — | ausente | |
| Extrato: listar e buscar | list_transactions, get_transaction | parcial | sem filtro por situação, valor, subcategoria |
| Lançamento: criar | add_transaction | parcial | sem subcategoria, pendente, vencimento, parcelas, gasto pontual |
| Lançamento: editar | update_transaction | parcial | só valor, descrição, categoria, conta, data, observação |
| Lançamento: apagar | delete_transaction | ok | |
| Lançamento: marcar pago | settle_transaction | ok | |
| Lançamento: marcar pendente | — | ausente | |
| Lançamento: duplicar / dividir em parcelas | — | ausente | |
| Lançamentos em lote | — | ausente | |
| Transferir | add_transfer | ok | |
| Orçamento: listar | get_budgets | parcial | semana assumida no domingo |
| Orçamento: criar/alterar | set_budget | parcial | sem limite cheio no mês de criação |
| Orçamento: apagar | delete_budget | ok | |
| Por tipo de gasto: ver, Classificar, Ajustar | — | ausente | lacuna do caso real; valores só no aparelho |
| Objetivos: listar, guardar/retirar, criar/alterar/excluir | get_goals, move_goal, add_goal, update_goal, delete_goal | parcial | sem retirada só contábil, sem concluir |
| Contas: listar, criar, excluir, conferir saldo | get_accounts, add_account, delete_account, adjust_account_balance | ok | |
| Contas: alterar | update_account | parcial | sem conta de pagamento, mínimo, lembrete |
| Cartão: fatura | get_card_invoices | parcial | sem os lançamentos |
| Cartão: pagar fatura | pay_card_invoice | ok | |
| Saldo do banco × Nexo, fatura oficial | — | ausente | |
| Categorias | get_categories, add_category, rename_category, delete_category | parcial | sem tipo de gasto, cor, ícone, mesclar |
| Ajustes antigos como receita → neutro | — | ausente | |
| Recorrentes | get_recurring, pay_recurring, skip_recurring, add_recurring, update_recurring, delete_recurring | parcial | sem frequência/tipo/observação na alteração |
| Investir | get_investment_summary, get_investments, add_investment, record_investment_operation, update_investment_price | parcial | sem retirar da carteira, apagar e vincular operação |
| Empréstimos | get_loans, pay_loan_installment, skip_loan_installment | parcial | sem criar, alterar, excluir |
| Emprestado | get_lended, add_lended, settle_lended | parcial | sem alterar, excluir, pessoas |
| Bens, desejos | get_assets, add_asset, update_asset, delete_asset, get_wishlist, add_wishlist_item, record_wish_prices, update_wishlist_item, delete_wishlist_item | ok | |
| Para revisar | list_suggestions, confirm_suggestion, ignore_suggestions | parcial | sem transferência, sem subcategoria |
| Regras de categoria | — | ausente | |
| Dados do banco até quando | get_bank_sync_status | ok | |
| Configurações | — | ausente | |
| Análises | get_spending_by_category | parcial | sem tendência, patrimônio, projeção, agrupamentos |
| Desfazer, registro no app | — | ausente | |
