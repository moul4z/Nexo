# Changelog

## [1.21.0] - 2026-12-17

- **Lista de desejos que guarda a pesquisa:** cada item tem preço alvo, prazo, o que precisa ter e os preços vistos em cada loja, com frete, cupom e link. O Nexo diz se o preço de hoje está no alvo, perto do menor já visto, no de costume ou acima dele, e só opina quando há histórico suficiente.
- **Melhor dia para pagar:** se a compra cabe na sobra do mês, em qual cartão cabe, quando ela vence comprando hoje e a partir de que dia cai na fatura seguinte.
- **Avisos dos desejos:** quando o preço chega no alvo e quando o prazo está acabando.
- **Panorama:** uma tela com cada parte do dinheiro (sobra do mês, caixa, contas em aberto, cartões, reserva de emergência em meses, dívidas, a receber, investimentos, objetivos, MEI, desejos, para revisar), primeiro o que precisa de você. Fica no topo do Hoje e em Mais.
- **Resumo da semana:** o aviso de domingo diz o que pede atenção e abre o Panorama.
- **Filtrar empresas:** 322 empresas da bolsa com os números dos balanços (CVM) e o fechamento do dia (B3), de graça. Quatro critérios conhecidos: preço baixo (Graham), fórmula mágica (Greenblatt), dividendos (Bazin) e lucrativas. Cada empresa mostra o que cada número quer dizer e avisa quando o lucro ou o dividendo é fora do comum. É filtro, não recomendação (`screen_companies`).
- **Comparar renda fixa:** CDB, LCI/LCA, CRI/CRA e Tesouro lado a lado para um valor e um prazo, já sem imposto, IOF e custódia, com o equivalente em % do CDI. Taxas do Tesouro do dia (Tesouro Transparente), CDI e IPCA do Banco Central; as dos bancos você digita ou o Claude pesquisa (`compare_fixed_income`). LCI e LCA emitidas a partir de 2027 pagam 5% (Lei 15.588/2026).
- **Compras, vendas e proventos da corretora:** o Nexo lê do Open Finance o que a corretora registrou nos últimos 13 meses e mostra em Carteira e bancos o que falta na carteira. O formulário abre preenchido, com quantidade, data, taxas e nota; você confere e escolhe a conta. Nada entra sozinho (`compare_bank_trades`, `ignore_bank_trade`). O servidor também aceita o aviso do Pluggy quando um banco atualiza, para os movimentos chegarem sem esperar você abrir o app.
- **Onde economizar:** contas fixas da maior para a menor, por mês e por ano; juros, IOF e tarifas pagos em 12 meses; categorias acima do seu costume; quanto custa converter o salário em outra moeda.
- **Claude pesquisa e registra:** `record_wish_prices` e o roteiro "Pesquisar a lista de desejos", que mostra só o que é novo. `get_overview` traz reserva em meses, dívidas, desejos e tarifas, e `find_savings` lista onde economizar.

## [1.20.1] - 2026-12-17
### Notificações
- **Dizem o que é:** nome, valor, conta e data em cada aviso ("Fatura Cartão vence amanhã", "R$ X a pagar"), e tocar abre a tela certa. Com os saldos ocultos no app, os valores não aparecem; dá para desligar nomes e valores.
- **Avisam mais:** falta de dinheiro prevista, com o dia e o motivo; recebimento que não foi confirmado no dia seguinte; cobrança que não cabe no limite do cartão; véspera do fechamento com o valor da fatura; orçamento e tipo de gasto a 80% e ao passar do limite; objetivo alcançado; quem ficou de pagar; vencimento de renda fixa; banco que parou de enviar dados.
- **O que chega do banco** é avisado quando chega (entre 7h e 22h), com a lista, e não só o que era de ontem. O que o Claude fez com o app fechado também aparece em lista.
- **Uma vez só:** o que cai no mesmo horário chega em um aviso. O que fica em aberto é lembrado depois de 1, 3 e 7 dias, e então toda semana.
- **Próximos avisos:** a tela de Notificações mostra o que vem nos próximos 31 dias, também no PC, e manda um de teste.
- Tudo vem ligado nesta versão, uma única vez; o que você desligar fica desligado.
### Investimentos
- **Preço da corretora:** a carteira usa o preço de fechamento que a corretora conectada informa, quando é mais novo que o do app, sem precisar de chave de cotações. Quantidade e custo não mudam.
### Sincronização
- A meta da reserva de emergência, que o app recalcula sozinho, não gera mais conflito entre os aparelhos.
- A leitura dos investimentos de cada banco guarda o resultado, para saber se o banco não informou nada ou se a leitura falhou.

## [1.20.0] - 2026-12-17
### Cartão
- **Fatura igual à do banco:** o pagamento abate primeiro a fatura mais antiga e o que sobra passa para a seguinte, mesmo quando o dia de fechamento do cartão mudou no meio. Antes ele era ligado à data exata de fechamento, e a troca do dia deixava faturas em aberto já pagas. A previsão de caixa usa a mesma conta e nunca cobra mais do que o cartão deve.
- **"A pagar" no lugar do total:** a fatura mostra o que falta pagar, com "Compras X · já pago Y" embaixo, e o botão de pagar sugere esse valor, com as faturas anteriores incluídas.
- **Ajuste de saldo do cartão** aparece como ajuste e não entra nas compras do dia.
### Recorrentes
- **Aba Mês:** tudo o que entra e sai no mês, pago, atrasado e previsto, com a sobra, por conta e por cartão, o dia da cobrança e o dia em que sai do caixa.
- **Recebo em outra moeda:** valor em dólar, euro ou libra, cotação estimada e taxa em % ou por unidade, inclusive a taxa que passa a valer depois de alguns recebimentos. O valor em reais é calculado e entra na previsão; tudo pode ser mudado a qualquer momento.
- **Mudar só a próxima:** outro dia ou outro valor para uma ocorrência, sem mexer na regra.
- **Recebimento que não chegou:** com o lembrete de receitas ligado, o app avisa no dia seguinte.
### Investir
- **Renda fixa que rende todo dia:** CDB, caixinha, LCI/LCA, Tesouro Selic e prefixado. O Nexo calcula bruto, imposto de renda, IOF, líquido e quanto rende por dia útil, com as taxas do Banco Central. Na aplicação e no resgate basta o valor. IPCA+ também, pela curva e com o último IPCA publicado.
- **Imposto do papel:** pelo prazo, isento ou alíquota única de 5% (a que o Congresso aprovou em 12/2026 para LCI, LCA, CRI e CRA emitidas a partir de 2027; virou a Lei 15.588/2026). Você escolhe em cada papel; nada muda sozinho.
- **Plano de aportes:** escolha a % desejada de cada classe e o Nexo divide o próximo aporte pelo que está abaixo da meta, só comprando. Mostra também quanto o aporte mensal vira em 1, 5, 10 e 20 anos, com o rendimento que você definir.
- **Carteira e bancos:** os investimentos que os bancos conectados informam (Open Finance), lado a lado com a carteira: o que bate, o que tem quantidade ou valor diferente, o que está só no banco e o que está só no Nexo. Cada posição entra, é ligada a um investimento ou fica de fora por escolha sua, e nenhuma conta muda de saldo.
- **Investimento que conta para um objetivo:** a reserva no CDB soma no progresso da meta.
### Planejar
- **Dividir a sobra:** quanto sobra por mês pelas recorrentes e pelo gasto do dia a dia, e quanto vai para cada objetivo.
- **Comparar compra:** à vista, parcelado, financiado (Price ou SAC) ou consórcio, com o custo de ter o bem e quanto sobra por mês.
- **Teto do MEI:** faturamento do ano contra o limite, com a previsão até dezembro (R$ 81 mil em 2026, R$ 110 mil em 2027, R$ 140 mil a partir de 2028).
### Lançar e conferir
- **Conta no campo de valor:** "12,50+8", "3x19,90" e "90/3", com as teclas + − × ÷ no celular.
- **Vários lançamentos de uma vez:** toque longo no Extrato seleciona, soma, muda a categoria ou exclui. No PC, caixas de seleção.
- **Extrato de uma conta:** tocar numa conta abre o extrato dela; a edição fica no lápis.
- **Compra na fatura errada:** o toque longo numa compra da fatura leva para a anterior ou a seguinte.
- **Conferida até:** a conta mostra o último dia em que bateu com o banco, e o app avisa se algo anterior mudar.
- **Repetir como novo** e **excluir com desfazer** no lançamento. Depois de "Salvar e adicionar outro", o aviso de repetido volta a funcionar.
- **Regra do banco também nos antigos:** ao salvar uma regra de categoria, o app oferece mudar os lançamentos que já têm aquele texto, com desfazer.
- A transferência também aceita conta no valor e não mostra saldos com "Ocultar saldo" ligado.
- Filtro "No banco" no Extrato: só o que o Open Finance viu, ou só o que ele não viu.
### Visual
- Contas, Cartões, Fatura, Agenda e Análises com o resumo em destaque no topo. As categorias das Análises viraram barras, com a diferença para o período anterior.
- Atalhos no ícone do app no Android: novo lançamento, Para revisar e Agenda.
- **Revisão de todas as telas**, no celular pequeno com letra grande, no claro, no escuro e no PC: Pessoa, Empréstimo e Objetivo refeitas (o texto do topo sumia no fundo colorido), textos cinza com mais contraste, calendário de gastos legível nos dias fortes, nomes que não quebram mais no meio da palavra e telas do PC numa coluna de leitura.
- Textos em português corrido, sem Maiúsculas No Meio e sem restos em inglês.
- "Conferir com o banco" e "Para revisar" sem conexão levam para Sincronizar dispositivos.
### Conector
- `get_overview` (panorama numa chamada), `check_balances` ("no banco está X"), `run_batch` (vários pedidos com um sim), `compare_purchase` (à vista, parcelado, financiado ou consórcio), `get_yearly_revenue` (teto do MEI) e `plan_contribution` (divide o aporte pelas metas).
- **Roteiros prontos** no menu do Claude: como estou, conferir com o banco, revisar sugestões, fechar o mês, dividir a sobra, rever assinaturas, posso comprar e lançar um print.
- Configurações novas: `leftoverPlan`, `goalInvestments`, `meiProfile`, `accountChecks` e `allocationTargets`.
- `compare_bank_investments` (carteira × posições dos bancos) e `decide_bank_investment` (liga uma posição a um investimento ou deixa de acompanhar).
- `undo_request` também cancela um pedido que ainda espera na fila.
- `pay_card_invoice` aceita `closing_date`; `get_recurring` aceita `month`; recorrentes aceitam `foreign` e `next_only`; investimentos aceitam `yield`.
### Banco de dados
- **Schema 32:** só acrescenta três colunas (`foreign_json`, `override_json` e `yield_json`). Celular e PC precisam ser atualizados juntos.

## [1.19.0] - 2026-11-20
### Conciliação com o Open Finance
- **Cobrança de recorrente vinda do banco paga a recorrente:** em "Para revisar", a cobrança da Netflix, do salário ou da academia aparece como a recorrente prevista, e "Pagar a recorrente" registra com o valor e o dia do banco e avança a próxima ocorrência, sem lançamento solto. Se o valor mudou mais de 5%, o app pergunta se o cadastro passa a usar o novo valor.
- **Assinatura paga no exterior:** a recorrente ganha "IOF de compra internacional (%)". A previsão de caixa, a fatura futura e os compromissos do mês somam o IOF a cada cobrança. A alíquota é a que você informa, porque ela muda por decreto. O Claude também cadastra e altera (`iof_percent`).
- **"Já foi paga":** ao pagar uma recorrente que já parece lançada (à mão ou do banco), o app oferece ligar a esse lançamento em vez de lançar de novo.
- **Compra pendente que some do banco:** se o banco deixa de mostrar uma compra pendente (cancelada, ou de volta depois com outro código), ela sai da lista com o motivo e nunca é apagada. Se volta com outro código, o app reconhece a mesma compra e liga ao lançamento que já existia. Na conferência com o banco, o lançamento de uma compra que sumiu aparece como "só no Nexo".
- **Resumo da manhã:** com o app fechado, a partir das 7h, se ontem chegaram movimentos do banco que ainda esperam você, uma notificação diz quantos. O toque abre Para revisar só naquele dia.
- **Confirmar todas:** em Para revisar, as novas que já têm categoria sugerida e conta ligada ao banco são confirmadas de uma vez, depois de mostrar quantas são e o total. O resto continua na lista. Repetir o toque não duplica.
- **Aviso quando o app lança sozinho com ele fechado** (rendimentos, transferências entre suas contas, regras "lançar sozinho"). Os dois avisos podem ser desligados em Para revisar › ⋮ › Avisos com o app fechado.
### Previsão de caixa
- **Quanto dá para gastar por dia:** a Agenda e previsão mostra até quanto por dia, a partir de amanhã, sem o saldo ficar negativo em nenhum dia até a data escolhida.
- **Gasto do dia a dia (opcional):** "Incluir o gasto do dia a dia" soma a média das últimas 4 semanas, sem recorrentes, parcelas, gastos pontuais e neutros. O que sai da conta entra todo dia; o do cartão entra na fatura do ciclo. Tudo aparece como estimativa.
- **Simular** (Mais e Ctrl+K): teste uma saída, uma entrada, a venda de um bem, a venda de um investimento (o dinheiro cai na liquidação: ações, FIIs e ETFs em 2 dias úteis, renda fixa no mesmo dia útil) ou pagar só parte da fatura. A tela mostra o menor saldo, quanto faltaria e a diferença no fim do período. Nada é gravado.
- **Juros do rotativo no cartão:** campo "Juros do rotativo (% ao mês)" no cadastro do cartão. No pagamento parcial simulado, o resto vai para a fatura seguinte com um mês de juros, marcado como estimativa. "Usar o pagamento mínimo" usa o número do banco quando o Open Finance traz, senão o mínimo cadastrado.
- Uma conta pendente já vencida entra na previsão de hoje, e a fatura paga por uma conta fora do total não sai do caixa, no app e no Claude. Os dois cálculos agora rodam contra os mesmos casos (`test/fixtures/forecast_cases.json`).
### Orçamento
- **Limite sugerido no formulário:** a mediana do gasto real dos 3 últimos meses fechados da categoria (sem gasto pontual, neutro ou pendente), arredondada para cima. Um toque preenche; nunca é aplicado sozinho. O Claude vê o mesmo número em `get_budgets` (`suggested`).
- **Orçamento por subcategoria:** um limite só para Delivery, por exemplo, que também conta no de Alimentação. Os totais não somam duas vezes. O Claude cria com `set_budget` e `subcategory`.
- **Delivery ou Mercado pelo nome do estabelecimento:** ao confirmar um movimento do banco em Alimentação sem subcategoria, o campo já vem preenchido quando o nome deixa claro (iFood, Rappi, supermercado, atacadão…; Mercado Pago e Mercado Livre não contam). "Classificar antigos" no orçamento de Alimentação mostra quantos e quais antes de mudar.
- **Assinatura dividida:** "Dividir com" na recorrente (despesa fixa). A cada pagamento, a sua parte fica como gasto e a de cada pessoa vira "a receber", na mesma gravação, em partes iguais (você fica com os centavos que sobram). Pagar duas vezes a mesma ocorrência não duplica nada. Parcelamento não se divide.
- **Parte quitada pelo Pix:** um Pix recebido de quem deve uma parte (nome e sobrenome, ou o nome que o Pix dela mostrou antes), com o valor exato, em até 40 dias, é registrado como recebimento dessa parte (não é renda), no dia do banco. Sozinho só no aparelho que grava e quando uma única pessoa se encaixa; aparece em "Resolvidas automaticamente" e pode ser desfeito. Sem conta do Nexo ligada ao banco, vira a seção "A receber" em Para revisar. Um primeiro nome sozinho não basta (casaria com qualquer xará): o nome que o banco mostra é aprendido quando um recebimento lançado à mão é ligado ao Pix. Apagar um recebimento volta a parte para "a receber" (antes ela continuava quitada).
### Investir
- **Liquidação na B3:** comprar ou vender ações, FIIs e ETFs em reais com conta vinculada cria o movimento de caixa como **pendente**, com vencimento no dia útil da liquidação (D+2, contando feriados). Pendente não mexe no saldo. No dia, ao abrir o app, ele vira pago sozinho e o saldo se move uma única vez, mesmo com dois aparelhos. A previsão de caixa já mostra o movimento no dia certo. Renda fixa, proventos e ativos no exterior continuam imediatos. Operação registrada depois da liquidação já entra paga.
- **Conta do tipo Corretora:** nasce fora do saldo total (dá para mudar), entra no patrimônio e aparece em Investir como "Caixa na corretora". Investir também mostra o que está aguardando liquidação.
- **Editar dados do ativo:** nome, código e corretora, sem mexer em quantidade nem dinheiro. Um ativo sem corretora comprado com uma conta do tipo Corretora passa a mostrar o nome dela.
- **Cotação do dia com o app fechado:** uma vez por dia, depois das 18h, a checagem em segundo plano busca o fechamento de cada ativo com código (B3 e EUA, quando configurados). Cada preço guarda a data da cotação, mostrada na carteira.
- Os feriados da B3 foram conferidos até 2026; um teste avisa quando o ano virar sem nova conferência. O prazo vigente é D+2; a B3 anunciou D+1 para fevereiro de 2028, ainda sem data final.
- **Desdobramento, grupamento e bonificação** ("Evento da empresa" no ativo): a quantidade sai do que havia no fim da data com e nenhuma conta muda. Desdobramento e grupamento mantêm o custo total (o preço médio se ajusta); a bonificação soma o custo por ação nova do fato relevante e não conta como aporte. A fração de um grupamento é registrada como venda quando o dinheiro cair. Bonificação, por enquanto, só em ativos em reais.
- **Schema 31:** a tabela de operações de investimento é reconstruída para aceitar os eventos (o SQLite não amplia uma regra existente). Mesmas colunas e linhas, comparadas linha a linha antes de a tabela antiga sair, com os gatilhos de sincronização de volta, tudo numa transação. Conferido numa cópia do banco real do PC (29 → 31, todas as linhas iguais, integridade ok). Um aparelho em versão anterior não aplica um evento vindo de outro: atualize os dois juntos.
### Conector
- As instruções do conector listam as novidades desta versão, para uma conversa que já usava o Nexo saber o que mudou.
- `record_investment_event`: desdobramento, grupamento ou bonificação (exige esta versão do app).
- `add_recurring` e `update_recurring` aceitam `split_with` (pessoas com quem a assinatura é dividida); `get_recurring` mostra quem divide (exige esta versão do app).
- `list_suggestions` reconhece a parte paga de volta pelo Pix (`receivable`, com a pessoa e o valor), pela mesma regra do app (casos P1–P9 em `reconcile_cases.json`).
- `get_cash_projection` devolve `safe_per_day` e aceita `daily_spending` (`"average"` ou um valor por dia).
- `update_investment`: corrige nome, código e corretora de um ativo. `add_account` aceita o tipo `broker` (Corretora).
- `simulate_cash` (só leitura): a mesma simulação da tela Simular. `update_account` aceita `interest_monthly_percent` (exige esta versão do app).
- `get_daily_digest` traz `unrecorded_yesterday`: os movimentos de ontem que ainda esperam você, sem o que o app resolve sozinho.
- `confirm_suggestion` com `recurring_id` paga a recorrente pela cobrança do banco; `pay_recurring` com `transaction_id` liga a ocorrência a um lançamento que já existe (exigem esta versão do app).
- `list_suggestions` deixa de mostrar o que o banco não mostra mais.
### Segurança do conector
- **O endereço do Claude vale 90 dias** e é renovado no app (Claude (IA) › ⋮ › Renovar por 90 dias), sem trocar o endereço no Claude. A lista mostra até quando vale e avisa nas duas últimas semanas. Os endereços que já existiam ganham 90 dias a partir da atualização do servidor.
- **Limite de 120 chamadas por minuto:** acima disso o servidor pede para esperar e não lê nada.
- Um pedido do acervo real não é lido por um conector de teste, nem o contrário.
### Cópias e conferências
- **Cópia automática diária:** ao abrir o app, uma vez por dia, o Nexo guarda uma cópia do banco no próprio aparelho (7 diárias e 4 semanais). Cada uma é conferida antes de ser guardada: abre, passa na verificação de integridade do SQLite e tem o mesmo número de lançamentos e contas. Backup › Cópias automáticas lista as cópias e salva uma onde você quiser.
- **Testar um backup sem restaurar:** o arquivo é restaurado numa cópia à parte, que é apagada depois, e o app diz o que ele traria. Seus dados não mudam.
- **Conferência interna dos saldos:** uma vez por dia, o app confere se o saldo guardado de cada conta mudou junto com os lançamentos. Se não mudou, registra em Ajuda › Diagnóstico e não corrige nada sozinho.
### Sincronização e fila do Claude
- O que a fila do Claude gravou sobe na mesma passada, sem esperar a próxima sincronização.
- Sem internet, a tela diz "sem conexão" em vez de um erro genérico; o login também desiste depois do tempo limite.
- Um pedido do Claude que gravou parte antes de falhar aparece como feito em parte, com o motivo e o desfazer (antes parecia não ter feito nada).
- Com o app fechado, a passada respeita o tempo que o sistema dá: se falta pouco, deixa a leitura do banco e as cotações para a próxima.
### Telas
- **"Ocultar saldo" vale em todas as telas:** Patrimônio (inclusive o toque no gráfico), Bens, Empréstimos, Dinheiro emprestado, Objetivos, Lista de desejos e os saldos das contas em Transferir.
- **Salvar uma vez só:** nos formulários de orçamento, bem, categoria, pessoa, dinheiro emprestado e desejo, o botão fica inativo enquanto grava (dois toques criavam dois registros), e uma gravação recusada diz o motivo.
- Busca do Extrato por valor ("55,90", "R$ 1.200") e o botão de filtro mostra quantos filtros estão ativos.
- Transferir mantém o valor ao trocar de conta e diz o motivo quando não conclui.
- Backup: o erro fica na tela até você sair; o texto do Windows não diz mais que não há sincronização com o celular.
- Um nome só para "Para revisar" no Mais.
- Fechar o formulário de lançamento com algo digitado pergunta antes de descartar.

## [1.18.0] - 2026-11-18
### Conciliação com o Open Finance
- **Uma regra só no app e no Claude:** o que o app decide em "Para revisar" é o que o conector mostra. Um arquivo de casos roda nos dois lados; se um divergir, o teste falha.
- **Pix entre contas suas** (mesmo valor, sentidos opostos, mesmo dia ou no seguinte): entre dois bancos da mesma conta do Nexo, sai da fila sem lançar; entre contas diferentes, vira transferência sozinho.
- **Pagamento de fatura dos dois lados:** a saída do banco e o "Pagamento recebido" do cartão formam um par. Já lançado, liga as duas pontas; não lançado, "Registrar pagamento da fatura" num toque.
- **Estorno:** pagamento e devolução com a mesma referência da operação se anulam. Sem referência, vale o mesmo estabelecimento e valor em até 30 dias.
- **Já lançado não fica na fila:** o app liga sozinho o movimento ao lançamento certo, um para um, do mesmo tipo.
- **Rendimentos:** lançados sozinhos como receita na conta do banco até R$ 100 (acima disso, pergunta), ou ignorados, à escolha.
- **IOF de compra internacional** que chega no dia seguinte é somado à compra.
- **Regras do banco** (antes "Regras de categoria"): além de sugerir categoria, uma regra pode dizer que o movimento é transferência para outra conta sua ou que não é lançamento, e pode "lançar sozinho". Tudo que o app lança sozinho aparece em Resolvidas automaticamente, com o motivo, e pode ser desfeito.
- **Conferir com o banco, item a item:** "Ver o que explica" mostra o que o banco tem e o Nexo não, o que só o Nexo tem, o que foi ignorado e quanto da diferença isso explica, antes de ajustar o saldo.
### Conector
- `reconcile_account`: a mesma conferência item a item, para entender a diferença antes de `adjust_account_balance`.
- `list_suggestions` com a classificação do app e o que ele já resolveu sozinho; `link_suggestion` só liga ao que pode ser o mesmo movimento.
- `save_import_rule` com transferência, movimento interno e lançar sozinho (exige esta versão do app).
- `get_card_invoices` e `get_cash_projection`: faturas futuras, recorrentes de cartão no ciclo certo, limite contando todas as parcelas. `get_bank_accounts` nunca devolve vencimento que já passou.
- Datas que não existem e filtros de tipo errado são recusados, nunca ignorados. Texto vindo do banco é tratado como dado.
### Dinheiro
- **Acerto de saldo nunca é receita nem despesa:** lançamento na categoria de ajuste vira ajuste neutro; Categorias oferece converter os antigos.
- Gasto com categoria não vira neutro pelo texto do banco ("Transferência enviada…" numa compra continua sendo gasto).
- Moedas sem cotação não são convertidas de 1 para 1: o app recusa e diz por quê.
- Contas do tipo Banco voltam a aparecer no seletor de conta de Transferir e dos formulários.
### Investir
- **Importação da B3** grava a quantidade inteira (gravava um milhão de vezes menor).
- Câmbio e cotação aceitam mais de duas casas.
### Sincronização
- Uma gravação recusada pelo servidor não trava mais a fila das seguintes.
- O mesmo pedido do Claude não é aplicado duas vezes por dois aparelhos (transferência, pagamento de fatura, movimento de objetivo, sugestão que vira transferência).
### Proteção dos dados
- **Cópia do banco antes de cada migração** (guarda as três últimas). Banco de uma versão mais nova que o app: o app avisa e não abre por cima.
- Build de desenvolvimento abre um perfil separado, nunca os dados reais.
- Erros fora de `try` vão para o diagnóstico.
### Servidor
- Migrations `202611180001_reconcile.sql` (aplicar antes do `pluggy-sync` novo) e `202611180002_audit.sql` (funções do banco e do conector só atendem o acervo real; apagar um acervo apaga o que depende dele). Schema local **29** (só acrescenta colunas).

## [1.17.0] - 2026-11-13
### Fila do Claude com o app fechado
- **O celular grava os pedidos do Claude com o app fechado:** confere a fila sozinho a cada 15 minutos e, com o Firebase configurado (grátis, opcional), na hora em que o servidor avisa. Medido num Xiaomi com a economia de bateria padrão: 9 min do pedido ao registro, passada de 8 s, e o agendamento continua depois de arrastar o app para fora dos recentes.
- **Uma só parte do app mexe no banco por vez:** com o app vivo, ele mesmo grava; sem ele, um motor sem tela grava, e o app que abrir nesse meio-tempo espera. Pedido gravado e não confirmado ao servidor nunca é gravado de novo.
- **Tela Fila do Claude** (Sincronizar dispositivos › Claude): o que espera no servidor, a última conferência de cada aparelho, os interruptores e os ajustes de bateria do Xiaomi. Notificação "Feito pelo Claude" sem valores.
- **PC:** "Iniciar com o Windows" liga sozinho uma vez, com a bandeja ligada; o Windows abrindo o Nexo de novo não mostra a janela.
### Versões diferentes nos aparelhos
- Um pedido com campos em dólar exige a 1.16.0. Um aparelho mais velho, ou que não conhece o tipo do pedido, não grava errado: deixa o pedido para outro, sem furar a fila.
- Dados de um aparelho mais novo que este não consegue guardar: a sincronização para com "Atualize o Nexo neste aparelho" (antes dizia "Sem conexão") e nada fica pela metade. Hoje mostra o aviso quando a sincronização precisa da pessoa.
### Conector
- `add_transactions`: até 20 lançamentos de uma vez, todos conferidos antes, com `dry_run` e reenvio sem duplicar.
- `possible_duplicates` em `add_transaction`. `confirm_suggestion` não cria um segundo lançamento para um gasto já lançado à mão (o lanche de R$ 37, o iFood no Pix lançado no cartão); `allow_duplicate` para gastos diferentes.
- `get_request_status` mostra a última conferência de cada aparelho e se o pedido espera uma atualização. Endereço recusado diz se foi desconectado (e quando) ou se está cortado.
- No app: uso de cada conector (última chamada, pedidos em 7 dias) e "Gerar outro endereço", que mantém o histórico. Cada acervo lista só os próprios conectores.
- "Pedido enviado ao Nexo (Despesa)" no lugar de "Despesa enviado".
### Ações dos EUA
- **Gráfico de preço em dólar:** cada cotação vira o fechamento do dia no servidor; com `ALPHAVANTAGE_API_KEY` (grátis, opcional), o primeiro gráfico vem com ~100 pregões. Todo gráfico mostra o preço médio pago como linha tracejada.
### Lançar
- **Ler print do iFood:** na despesa, "Ler print" lê no próprio celular o total, o restaurante, a data e a forma de pagamento. Pix escolhe a conta, crédito escolhe o cartão. Quando algo não fecha, o aviso diz o quê. Nada é salvo sem a pessoa.
- Apresentação inicial em português e sem supor o gênero: "Cartão de débito", "qual é o seu nome?". O app não se diz mais "100% offline".
### Segurança e privacidade
- Teste que tenta ler cada tabela do servidor como outra pessoa e como anônimo: nenhuma linha vaza, e nenhuma função do Nexo atende quem não entrou.
- O registro de diagnóstico não guarda os valores de uma gravação recusada pelo SQLite.
### Para testar
- `flutter build apk --profile` (ou `--debug`) gera o "Nexo teste" (`com.ma.expensy.teste`), ao lado do app de uso diário, só com acervos fictícios e sem Open Finance.
### Servidor
- Migrations `202611130001_claude_queue.sql` (fila, avisos, estado) e `202611130002_market_history.sql` (fechamentos dos EUA). Schema local continua 28.

## [1.16.0] - 2026-11-13
### Ações dos EUA
- **Moeda por ativo:** um investimento pode ser em reais (B3) ou em dólar (EUA). Cada operação em dólar guarda também o valor em reais do dia, e toda soma da carteira e do patrimônio continua em reais, sem contar duas vezes.
- **Detalhe em duas moedas:** custo e valor em dólar, câmbio médio pago, câmbio de hoje, e o resultado separado em efeito do preço e efeito do câmbio.
- **Proventos dos EUA:** líquido, imposto retido na fonte e valor em reais do dia. Só registro; o app não calcula imposto.
- **Carteira por corretora, moeda e país,** além de classe. Tocar num grupo filtra a lista.
- **Cotação dos EUA** pelo servidor do Nexo (função `market-quotes`, Finnhub). A chave fica no servidor; o app manda só os tickers. Sem a chave, o último preço fica, com a data.
- **Câmbio do dia:** o mesmo das contas em dólar, então conta e ação em dólar nunca discordam em reais.
- **Dólar em português:** valores em outra moeda usam vírgula e "US$" (antes: "$ 350.00"), em contas, transferências e na carteira.
- **Ticker:** o fracionário da B3 (BBAS3F) vira o ativo base também no formulário e na importação; tickers dos EUA de uma letra ou com ponto (F, BRK.B) passam a valer.
### Câmbio
- **Transferir entre moedas** pede o valor que chegou e mostra o câmbio efetivo e quanto ficou abaixo da cotação de referência (spread, IOF e tarifas). Os lançamentos se chamam "Câmbio enviado" e "Câmbio recebido" e não contam como gasto nem receita.
- **Compra em dólar** sai de uma conta em dólar; uma conta em reais é recusada com a explicação.
### Conector
- `add_investment` e `record_investment_operation` aceitam `currency`, `fx_rate` e `tax_withheld`; `get_investments` e `get_investment_summary` trazem moeda, corretora, país, totais por grupo e os dois efeitos.
- `add_transfer` entre moedas exige `received_amount`.
- `get_net_worth` converte contas em dólar pelo câmbio que o app guardou (`rates_used`).
- `get_request_status` mostra o último contato de cada aparelho enquanto o pedido espera.
### Banco
- Schema 28: só acrescenta quatro colunas (`investments.currency`, `investments.fx_micros`, `investment_operations.brl_cents`, `investment_operations.tax_cents`), com padrão em reais. Celular e PC precisam ir juntos para a 1.16.0.

## [1.15.1] - 2026-11-06
### Patrimônio
- **Investir:** o mês atual deixa de descontar uma receita recebida antes da data, como um salário adiantado. Ela já está no saldo.
- **Antes do primeiro registro:** o card não inventa mais meses. Ele começa no mês do primeiro lançamento.
- **Venda:** sai da carteira pelo custo do que foi vendido, não pelo valor recebido.
- **Mês negativo:** aparece com sinal e barra vermelha, em vez de barra vazia. O texto do card explica o que entra na conta e mostra o valor de hoje pela cotação.
- **Uma regra só:** Hoje, a tela de Patrimônio e o card agora somam contas, cartões, investimentos, bens, objetivos e dinheiro emprestado, menos dívidas. Antes, Hoje e Patrimônio ignoravam investimentos.
- **Objetivos:** aportar tira da conta, mas o dinheiro continua seu e agora conta no patrimônio, inclusive no conector.
- **Evolução:** os registros diários antigos ganham na leitura o que não guardavam, sem mudar o banco.
### Dinheiro
- **Fatura:** um crédito ainda previsto não reduz mais a fatura, no app e no conector.
- **Recorrente paga antes da data:** o lançamento fica com o dia em que foi pago. O salário adiantado agora entra no mês e no "Quanto posso gastar".
- **Cartão:** uma compra acima do limite livre pergunta antes de salvar, sem impedir.
- **Receita:** começa numa conta, nunca no cartão.
- **Transferir:** com uma só conta, a tela explica o que fazer. Ao terminar, volta para onde você estava.
### Telas
- **Excluir:** categoria, bem, desejo e pessoa pedem confirmação, e os botões têm nome.
- **Textos:** saíram "Quaresma", "MEDIUM", "deleted", "Undo" e o inglês dos empréstimos. "Ativos" virou "Bens", e os números usam vírgula.
- **Análises:** o gráfico de 1 ano mostra os 12 meses, e a média ignora meses sem registro.
- **Mês em revisão:** não compara com um mês só parcialmente registrado.
- **Orçamento:** o formulário permite valer pelo período inteiro.
### Abertura
- **Fusos horários:** carregados uma vez, e não em cada serviço de lembrete.

## [1.15.0] - 2026-11-06
### Identidade
- **Uma cara só:** o app ganha a tinta azul-escura e o teal do Engate, igual no celular e no Windows. Sai o preto com contornos; entram superfícies em camadas.
- **Painel de tinta:** o número principal de Hoje, Extrato, Orçamento, Investir e Lançar fica num painel escuro com a marca em marca-d'água, nos dois temas.
- **Ganho longe da marca:** o verde de ganho virou verde-lima, para não ser confundido com o teal. Cor de marca nunca fala de dinheiro.
- **Categorias:** as cores se ajustam a cada tema, e os ícones agora entendem nomes em português.
- **Inter nos dois aparelhos:** um só texto, com a rampa de tipos do Windows. O tema e a fonte novos entram sozinhos na primeira abertura.
### Gráficos
- **Uma paleta:** seis cores em ordem fixa, conferidas para daltonismo e contraste em cada tema. Da sétima série em diante, cinza de "outros".
- **Tooltip único** e ganho e perda com os mesmos tons do resto do app.
- **Ritmo de gastos:** a legenda agora tem a cor da linha.
### Windows
- **Extrato:** a tabela ocupa a janela, com sinal e cor nos valores, como no celular.
- **Mais:** grupos lado a lado e abertos em janela larga.
### Detalhes
- **Orçamento:** o painel do mês abre a tela.
- **Pedidos do Claude:** cada um mostra o estado com ícone e palavra: esperando o app, gravando, gravado, recusado ou desfeito.
- **Toque:** botões de ícone e segmentados têm pelo menos 44 px. O seletor de mês deixou de encolher no celular.
- **Movimento:** barras animadas respeitam o pedido do sistema por menos movimento.
### Sistema
- `docs/design-system.md`, tokens em `lib/theme/nexo_tokens.dart` e testes para contraste, cores escritas nas telas, área de toque e componentes.

## [1.14.0] - 2026-11-06
### Marca
- **Nova logo:** o Engate, dois ganchos que se prendem e formam o N. Troca o ícone do Android, a abertura, a notificação e o ícone do Windows.
### Pedidos do Claude
- **Em sequência:** corrigir um lançamento ou quitar um empréstimo recém-criado funciona na hora, mesmo com o primeiro pedido ainda pendente ou sem ter sincronizado.
- **Bandeja do Windows:** fechar a janela deixa o Nexo perto do relógio, gravando os pedidos a cada 20 segundos; ele também pode iniciar com o Windows. Para sair, use o ícone.
- **Investimentos:** movimentações nascem na categoria "Investimentos", e não mais na primeira da lista (era por isso que uma venda aparecia como "Salário"). Categoria, descrição e observação podem ser editadas, na tela e pelo conector.
- **Objetivos:** o conector mostra os movimentos de cada objetivo, para uma retirada não parecer um aporte perdido.
### Planejamento
- **Orçamento variável:** base mais uma % do lucro do mês na categoria, com a base como piso. A tela mostra base, lucro e limite.
- **Dividir conta:** sua parte fica como gasto; a dos outros vira a receber, sem mudar saldo nem fatura. O dinheiro recebido entra sem contar como receita.
- **Alerta de limite:** o Hoje e o conector avisam quando uma recorrente não vai caber no limite livre do cartão.
- **Meta automática:** um objetivo pode seguir os custos fixos (meses de recorrentes mais alimentação mínima).
- **Fatura com data:** `pay_card_invoice` aceita o dia do pagamento.
- **Tipos de gasto:** aviso quando um tipo passa de 150% da meta, e no conector quando há gasto em categoria sem tipo.
### Conciliação
- **Roda sozinha:** depois de sincronizar, não só ao abrir "Para revisar"; as decisões chegam ao servidor.
- **Pix para você mesmo:** reconhecido pelo nome do perfil, mesmo sem o outro lado à vista.
- **Pix ou cartão:** um movimento do banco contra um lançamento no cartão (ou o contrário) é apontado e nunca ligado sozinho.
- **Conector:** `list_suggestions` mostra o que provavelmente já está lançado. Código fracionário (BPAC11F) vale pelo ativo base.

## [1.13.2] - 2026-11-06
### Celular
- O celular volta ao visual anterior, com títulos pesados e rótulos compactos. A tipografia da 1.13.1 continua valendo só no Windows, que não muda nesta versão. As correções da 1.13.1 (cor do patrimônio, plurais, texto cortado) seguem valendo nos dois.

## [1.13.1] - 2026-11-06
### Leitura no Windows (e no resto do app)
- **Fonte própria:** o Windows passa a usar a Inter, incluída no app, em vez de depender da Segoe UI. Títulos deixaram de cair na Segoe UI Black, que era o que os deixava pesados e apertados.
- **Uma rampa de tipos:** tamanhos e pesos seguem a rampa do Windows (12/16, 14/20, 20/28, 28/36): nada abaixo de 12, regular para ler, semibold para títulos, nada acima de 700. O espaçamento do Material, calibrado para Roboto, saiu. Um teste falha se isso voltar.
- **Barra lateral:** item ativo com fundo, textos de 14 e atalhos em tom secundário. Títulos de seção sem caixa alta. Data do Hoje em tom secundário.
- **Fonte Inter no Android:** escolher Inter nas configurações não baixa mais nada da internet.
### Correções
- Patrimônio ao longo do tempo pintava o mês mais alto de vermelho e os próximos de âmbar, como se fosse orçamento estourado.
- Telas de Hoje, Contas e Configurações cortavam conteúdo com texto ampliado ou valores altos.
- Textos como "25 dia(s)" e "6 categoria(s)" agora usam singular e plural; "Resumo de novembro de 2026" no lugar de "Resumo de Novembro 2026".

## [1.13.0] - 2026-10-29
### Claude com o app na mão (paridade do conector)
- **Por tipo de gasto pelo Claude:** ler a visão do Orçamento (renda de referência, % e meta de cada tipo, usado, sobra, categorias sem tipo), **Classificar** categorias e **Ajustar** renda e porcentagens.
- **Configurações compartilhadas:** renda de referência, % por tipo, início da semana e objetivos travados passam a ser iguais no celular e no PC (sincronizados; antes cada aparelho tinha os seus). Schema **27** (`shared_settings`).
- **Tudo o que a tela faz:** editar qualquer campo do lançamento (tipo, subcategoria, situação, vencimento, gasto pontual, "é a renda do mês"), dividir em parcelas, duplicar, alterar e apagar em lote com prévia, transformar acertos antigos lançados como receita em **ajuste de saldo neutro**, juntar categorias, cor e ícone, orçamento **cheio ou proporcional** no mês em que começa, conta de pagamento e pagamento mínimo do cartão, extrato de cada fatura, objetivo **só contábil** (retirar sem devolver dinheiro à conta), concluir objetivo, frequência e lembrete de recorrente, retirar da carteira, apagar e vincular operação de investimento, cadastrar/alterar/excluir empréstimo e pagamento, alterar/excluir empréstimo pessoal e pessoas, regras automáticas de categoria, sugestão do banco como transferência, pedir leitura dos bancos, tendência mensal, patrimônio líquido, projeção de caixa e consumo agrupado.
- **Desfazer:** todo pedido gravado pelo Claude pode ser desfeito (pelo Claude ou pelo botão **Desfazer** em Sincronizar dispositivos › **Feito pelo Claude**), voltando dados e saldos; recusa se algo mudou depois.
- **Sem duplicar:** chave por pedido e o mesmo pedido repetido em 10 minutos devolvem o primeiro; pedidos são gravados um de cada vez, na ordem, mesmo com celular e PC abertos.
- **Catálogo:** `describe_app_capabilities` diz ao Claude o que dá para fazer; um teste falha quando uma ação nova do app não chega ao conector.
### Correções
- "Metas" em Por tipo de gasto contava retiradas de objetivo como uso (o tipo gravado é `withdrawal`); agora só depósitos.
- O espelho do servidor assumia semana começando no domingo para orçamentos semanais; o app usa segunda por padrão (agora a configuração compartilhada).
- Reverter uma operação em linhas gravadas antes de uma coluna existir (ex.: tipo de gasto da categoria, schema 26) deixava o valor novo dessa coluna; achado numa cópia do acervo real.

## [1.12.14] - 2026-10-28
### Novo
- **Cupom pela câmera (Android):** o botão de câmera no formulário de lançamento, e "Escanear cupom" na paleta, fotografam o cupom ou comprovante e preenchem valor, data e estabelecimento com reconhecimento de texto no próprio aparelho (Google ML Kit, sem enviar a imagem a lugar nenhum). Nada é salvo sem confirmar. No Windows o botão não aparece.
### Base
- Finais de linha padronizados em LF no repositório (`.gitattributes`).

## [1.12.13] - 2026-10-28
### Dinheiro
- **Até a próxima renda:** "quanto posso gastar" conta de uma renda à outra (a maior receita recorrente marca o ciclo), não até o fim do mês; mostra o que ainda sai até lá e avisa quando a renda do ciclo está prevista mas não registrada.
- **"É a renda do mês?":** uma entrada grande sem recorrente, enquanto a renda do ciclo falta, vira um aviso no Hoje; "É a renda" marca o lançamento como a renda e o plano passa a contar a partir dela.
- **Contas anuais provisionadas:** IPVA, seguro e matrícula cadastrados como recorrentes anuais ou semestrais entram no "posso gastar" como a parte de cada mês, até o mês em que vencem.
- **Objetivos travados:** o cadeado no objetivo tira o valor guardado do "saldo em contas" do Hoje.
### Entrada e revisão
- **Categoria aprendida** no formulário (a sugestão muda enquanto você digita a descrição; as mais usadas vêm primeiro) e na caixa "Para revisar".
- **Parece recorrente:** na revisão de uma cobrança que se repete, um toque abre o cadastro do recorrente já preenchido.
- **Banco lido em…:** a caixa "Para revisar" diz a hora da última leitura e quando a próxima costuma chegar.
### Telas
- **Agenda em grade:** o mês como calendário com entradas e saídas por dia; toque num dia filtra a lista. **Exportar .ics** leva os compromissos para o calendário do celular ou do PC.
- **Análises:** "De onde veio, para onde foi" (fluxo das receitas para as categorias) e "Por estabelecimento".
- **Investir:** patrimônio ao longo do tempo (contas + aportes ao custo, 6 meses) com proventos, índices do Banco Central (IPCA 12 meses, Selic, dólar PTAX) e **importação das negociações da B3** (Excel da área do investidor), sem duplicar o que já entrou.
- **Personalizar o Hoje:** ordem e visibilidade dos cartões, pela paleta ("Personalizar o Hoje").
- Listas vazias com o botão da ação (contas, cartões, orçamento, bens, desejos, dinheiro emprestado); rótulos de leitura de tela nos números do Hoje e nos pills.
### Base
- **Diagnóstico local:** falhas de sincronização, login e Open Finance deixam um registro sem valores em Ajuda › Diagnóstico.
- **Português único:** os 11 idiomas gerados saíram; o app é PT-BR. O seletor de idioma saiu das Configurações e do onboarding (que ficou com quatro passos).
- Leitor de cupom: parser pronto e testado (`receipt_parser.dart`); a câmera ainda não está ligada.

## [1.12.12] - 2026-10-28
### Projeto independente
- Últimas menções ao nome antigo fora do código: `docs/legacy` apagada, CHANGELOG começa na 1.11.0, README e LICENSE só com o crédito MIT exigido, link do GitHub nas Configurações apontando para o repositório do Nexo, mensagem de backup inválido e chave de boas-vindas do onboarding com o nome Nexo.
- Histórico do git publicado reescrito para começar no Nexo (commit raiz com a base MIT, depois só commits do dono); backup completo guardado localmente. Detalhes em `docs/NEXO_PROJETO_INDEPENDENTE_2026_10.md`.

## [1.12.11] - 2026-10-28
### Novo
- **Buscar ou fazer:** a lupa do Hoje e Ctrl+K no Windows abrem uma paleta que acha telas (Agenda, Orçamento, Mês em revisão…), ações (nova despesa, nova receita, transferir, Para revisar), contas e cartões e lançamentos pela descrição. Enter executa o primeiro resultado; no Windows os atalhos aparecem ao lado.
- **Lançar por texto:** uma linha como "mercado 45,90 ontem no roxo" vira o formulário já preenchido com valor, data, conta e categoria; nada é salvo sem confirmar. Entende "hoje/ontem/anteontem", "dia 5", dias da semana, datas "27/10", valores com vírgula ou ponto, "R$", "recebi/salário/reembolso" para receitas, o nome da conta ou do cartão, e a categoria pelo nome ou por palavras comuns (mercado, uber, farmácia, aluguel…).
- **Categoria aprendida:** o que você confirmou antes para a mesma descrição vira a sugestão (só com duas ou mais confirmações e maioria clara), com a segunda opção à mão. Por enquanto alimenta o lançamento por texto; a caixa "Para revisar" entra em seguida.
### Qualidade
- Teste que abre as nove telas principais a 412 px com texto 1,5× e falha em qualquer overflow.
- Documentos novos: auditoria do produto e do código, pesquisa de referências com fontes, plano de evolução P0–P3, relatório do projeto independente.

## [1.12.10] - 2026-10-28
### Projeto independente
- O pacote Dart chama-se `nexo` (405 imports reescritos); as classes do app, das rotas e da transição de subida passam a `NexoApp`, `NexoRoute` e `NexoSlideUpRoute`.
- O banco local passa a `nexo.db`: na primeira abertura o app dobra o write-ahead log no arquivo, fecha e renomeia o arquivo antigo e seus sidecars; se a renomeação falhar, o nome antigo continua valendo. Coberto por `test/database_rename_test.dart`.
- Canais nativos `nexo/quick_add`, `nexo/quick_add_stream` e `nexo/privacy`; projeto CMake `nexo`; sonda nativa do listener removida.
- `LICENSE` com o aviso do Nexo acima do aviso MIT da base de código (exigido pela licença); README e docs sem o nome antigo. Mantidos por decisão do dono: `applicationId` `com.ma.expensy` e os ids internos dos canais de notificação. Relatório em `docs/NEXO_PROJETO_INDEPENDENTE_2026_10.md`.

## [1.12.9] - 2026-10-27
### Removido
Depois do Open Finance e do conector MCP, estas partes faziam de novo o que outras já fazem (análise em `docs/REVISAO_SOBREPOSICOES_2026_10.md`):
- **Monitoramento de notificações:** o serviço Android que lia notificações dos bancos, a tela Configurações › Automação e a permissão de acesso a notificações. "Para revisar" passa a receber só o Open Finance; "Esquecer contas sugeridas" ficou no menu dessa caixa e as regras de categoria continuam em Importar extrato.
- **Revisão financeira** (arquivo de 3 ou 7 dias): o fechamento semanal e o cartão "Sua semana" abrem "Mês em revisão".
- **Previsão detalhada** e **Dívidas e compromissos:** o atalho "Dívidas" do Hoje virou "Agenda"; o pill "Cartões" e "Ver tudo" abrem Contas e cartões; o botão de empréstimos abre Empréstimos.
- Telas sem nenhum caminho de navegação apagadas do código: Estatísticas, Análise anual, Insights, Despesas v2 com Receitas e Conversor de moedas.

## [1.12.8] - 2026-10-27
### Visual
- **Mais:** grupos em cartões planos com divisórias entre os itens, ícones numa só cor e abertura animada; o item morto "Orçamentos e objetivos" saiu e o subtítulo de "Sincronizar dispositivos" deixou de dizer que a sincronização está inativa.
- **Windows:** a barra lateral usa os mesmos nomes da barra do celular (Extrato, Orçamento, Investir). `tool/screen_gallery.dart` agora também renderiza a aba Objetivos e o layout de 1280 px de cada aba.
- **Abertura:** a janela de abertura do Android mostra a marca (N dourado) centralizada em 96 dp, com um PNG por densidade; a cor de fundo do ícone no tema escuro passou a ser a da marca. A imagem antiga do splash saiu do app.

## [1.12.7] - 2026-10-27
### Marca
- **Ícone novo:** N dourado de traço único sobre fundo quase preto, no Android (adaptativo, com versão monocromática para ícones temáticos do Android 13+) e no Windows. Fonte em `docs/brand/nexo-mark.svg`.
### Visual
- **Passe pelo app inteiro:** as catorze telas que ainda tinham barra colorida (Categorias, Bens, Dinheiro emprestado, Empréstimos, Desejos, Patrimônio, Estatísticas, Análise anual, Transferir, Conversor, Backup, Configurações, pessoa e empréstimo) passam ao cabeçalho plano com título pesado.
- **"+" no cabeçalho** em Categorias, Bens, Dinheiro emprestado, Empréstimos e Desejos; nenhum botão flutuante cobre as listas.
- Resumos de Bens e Dinheiro emprestado em cartões planos com pills; cartão "Fluxo dos próximos 30 dias" sem tingimento; "Mês em revisão" plano com o seletor de mês no topo.
- Títulos e headlines vêm do tema (pesados, números tabulares); as linhas de chips da Agenda e dos Recorrentes rolam na horizontal em vez de quebrar; estados vazios com margem e texto centralizado; o formulário de importação respira entre o botão de regras e o campo da conta.
### Hoje
- **"Revisar"** (cobranças para conferir) no lugar de "Transferir" nas ações rápidas; transferências continuam em Contas e no "+".
### Segurança
- **Biometria abre sozinha:** ao abrir o app bloqueado, o pedido de digital/senha do aparelho aparece sem toque; o botão continua para repetir.

## [1.12.6] - 2026-10-27
### Visual
- **Extrato:** seletor de mês no topo (com "todos os meses"); a busca vale para todos os meses e diz isso; entradas, saídas e resultado do que está na tela em três pills planos.
- **Contas e Investir:** o botão "+" fica no cabeçalho, como no Orçamento; nenhum botão flutuante cobre as listas.
- Cartões das Análises no mesmo estilo plano.

## [1.12.5] - 2026-10-27
### Visual
- **Hoje redesenhada:** seletor de mês no topo; quatro números em cartões planos (saldo em contas, resultado, receitas, despesas); cartões, "após cartões" e previsão numa linha; **"Saídas por dia"** com o mês em calendário, média por dia, maior dia e dias sem saída. O cartão de resumo do mês perdeu as setas (o seletor do topo manda).
- **Cartões planos** com borda fina em todo o app, no lugar do preenchimento tingido.

## [1.12.4] - 2026-10-27
Referências: AUVP Minhas Finanças ([comparação](docs/REFERENCIA_AUVP_FINANCAS_2026_10.md)), Copilot, Monarch, Material 3. Direção visual em `docs/DESIGN_2026_10.md`; o que vem depois em `docs/ROADMAP_2026_11.md`.

### Adicionado
- **Barra inferior:** Hoje · Extrato · Orçamento · **Investir** · Mais. Contas e cartões abrem pelo cartão de saldo do Hoje e por Mais.
- **Tipos de gasto (envelopes) por % da renda**, no modelo dos 6 orçamentos da AUVP (Custos fixos 30, Conforto 15, Metas 15, Prazeres 10, Conhecimento 5, Liberdade financeira 25), editáveis; renda de referência = renda fixa do mês, ajustável. Cada categoria de despesa tem um tipo (sugestão pelo nome); aportes contam em Liberdade financeira e depósitos em objetivos contam em Metas. Só planejamento.
- **Cobrança para conferir:** descrições que parecem tarifa, seguro, anuidade, proteção, capitalização ou serviço do banco viram aviso no Hoje, para reconhecer ou conferir com o banco.
- **Ajuda** dentro do app (Mais → Ajuda), pesquisável no texto inteiro, com as regras do Nexo.
- Formulário: **"Salvar e adicionar outro"**. Análises: receitas × despesas em **6 meses ou 1 ano**.
- Conector do assistente: receitas para Claude Code, Cursor, VS Code, Gemini CLI e Codex.

### Visual
- Hoje: saudação com o dia no lugar do slogan; pills do saldo sem cortes; uma linha rolável de atalhos; no máximo 4 avisos; comparação com o mês anterior diz "sem base" em vez de milhares de por cento.
- Extrato: título igual ao da aba, filtros numa linha, busca com dica curta, "Pago" omitido nas linhas.
- Orçamento, Investir e Mais: cabeçalhos no mesmo padrão; o botão flutuante do Orçamento virou ação do cabeçalho.
- "R$ 1.234,56" com um espaço em todo o app.

### Banco de dados
- Schema **26**: coluna `envelope` em `categories`.

## [1.12.3] - 2026-10-27
### Adicionado
- **Gasto pontual:** marque uma despesa como "Pontual" (antes "Extraordinária") e ela fica fora do ritmo do mês, das comparações com o mês anterior, das sugestões de orçamento e da média que diz quantos meses a reserva cobre. Continua no saldo, no total do mês e no "quanto posso gastar". As telas avisam quando pontuais ficaram fora de uma comparação.
- **Dados do banco ao abrir o app:** o Nexo busca o que os bancos enviaram ao abrir ou voltar ao app (no máximo a cada 15 minutos), sem esperar "Para revisar". Só chegam sugestões; nada vira lançamento sozinho.

## [1.12.2] - 2026-10-23
### Adicionado
- **Conta principal com vários bancos:** contas do banco vinculadas à mesma conta do Nexo são somadas e comparadas de uma vez, com um único ajuste neutro.
- Na fatura do cartão, botão para vincular ao cartão do banco quando ainda não há vínculo.

### Corrigido
- Depois de vincular, a fatura e o limite do banco aparecem na hora (antes esperavam até 10 minutos).

## [1.12.1] - 2026-10-23
### Adicionado
- **Fatura do banco ao lado da fatura do Nexo** (Open Finance, hoje só o Nubank expõe): total oficial, vencimento, mínimo, encargos e a diferença para o Nexo. O banco é a referência final; a diferença indica compras a conferir. Nada é lançado ou pago a partir dela.

### Servidor
- Migration `202610230002_pluggy_bills.sql` e `pluggy-sync` guardando as faturas oficiais (só totais, datas e somas).

## [1.12.0] - 2026-10-23
Dados do banco (Meu Pluggy) usados para conferir, nunca para criar dinheiro sozinhos.

### Adicionado
- **Saldo do banco × saldo do Nexo:** por conta vinculada, com a diferença e um ajuste neutro em um toque (não vira receita nem gasto).
- **"Dados do banco até…":** última movimentação recebida de cada banco, no app e para o assistente; aviso quando o dia ainda não chegou (o Open Finance atualiza uma vez por dia).
- **Limite real do cartão** vindo do banco, com alerta perto do limite.
- **Resumo do dia:** "como foi meu dia?" no assistente (`get_daily_digest`) e o dia anterior no início.
- **Vencimento que o caixa não cobre:** aviso antes da data com opções reais, incluindo quanto dá para resgatar até lá (D+2 úteis em ações/FIIs/ETFs, D+0 em renda fixa, feriados de mercado).
- **Navegação:** Hoje · Extrato · Orçamento · Contas · Mais (investimentos em Mais) e **"Mês em revisão"**.

### Corrigido
- Frescor do banco calculado pela movimentação mais recente: a data do espelho do Meu Pluggy fica parada na criação.

### Servidor
- Migrations `202610210006` e `202610230001` aplicadas; `nexo-mcp` e `pluggy-sync` republicados em 23/10.

## [1.11.0] - 2026-10-23
Evolução guiada pela sessão de conciliação de outubro (`docs/PLAN.md`). Apostas ficaram fora por decisão do dono.

### Corrigido
- **Fatura do cartão:** compra feita no dia do fechamento ("melhor dia de compra") entra na fatura seguinte, como no banco. As chaves de pagamento continuam as mesmas. Cenário real: outubro R$ 420,92, novembro R$ 213,59, total R$ 634,51.
- **Transferências sem categoria de gasto:** as novas nascem sem categoria; as antigas aparecem como "Transferência" (e ajustes como "Ajuste de saldo") em listas, exportação e assistente, sem reescrever dados.
- **Orçamento criado no meio do mês:** conta a partir da criação, com limite proporcional; os meses seguintes são cheios.

### Adicionado
- **"Para revisar":** conciliação automática das sugestões do banco (vincula ao lançamento existente, separa estorno, reserva, rendimento pequeno e Pix entre contas próprias; "Na dúvida" com "É o mesmo"; ações em lote com desfazer; regra "sempre usar esta categoria").
- **"Quanto posso gastar"** no início: por dia e no mês (renda fixa − contas fixas − pendentes − metas − gasto variável).
- **Ritmo do mês** só com gasto variável e linha pontilhada do ritmo ideal.
- **Renda fixa × extra** no mês.
- **Alertas de cobrança:** recorrente com valor diferente do previsto e cobrança repetida em poucos dias.
- **"Não vou renovar":** lembrete para cancelar antes da próxima cobrança.
- **Assistente (MCP):** faturas dos cartões (`get_card_invoices`), recusa clara quando o app instalado não conhece o pedido, tempo de espera no status e prévia antes de ignorar sugestões em lote. O app informa ao servidor o que sabe fazer.

### Ficou para depois
- Despesa dividida com reembolso abatendo o orçamento.
- `billId` da Pluggy como fonte da verdade da fatura e webhooks em vez de leitura periódica.
- Processar pedidos do assistente com o celular em segundo plano.
- Rollover e orçamento Flex; navegação Hoje · Transações · Orçamento · Cartões · Mais; mês em revisão; onboarding guiado.

## 1.2 a 1.10 — resumo (setembro e outubro de 2026)
Versões do Nexo antes deste registro detalhado; os detalhes estão nos documentos de cada rodada e no histórico de commits.

- **1.3:** previsão por período (hoje, 7, 15, 30 dias, fim do mês), regras locais para categorizar importações, busca combinada e CSV ([roadmap](docs/NEXO_ROADMAP.md)).
- **1.5:** Home analítica, análises com filtros e fechamento mensal ([NEXO_EVOLUTION_2026](docs/NEXO_EVOLUTION_2026.md)); Windows nativo 1.5.1 ([NEXO_DESKTOP](docs/NEXO_DESKTOP.md)); Home 1.5.4 ([NEXO_HOME_2026_10](docs/NEXO_HOME_2026_10.md)).
- **1.6:** investimentos ([NEXO_INVESTMENTS](docs/NEXO_INVESTMENTS.md)); 1.6.8 ativa a sincronização real entre celular e PC; 1.6.9 traz o Open Finance (Meu Pluggy) para o app.
- **1.7:** conector do Claude (1.7.0, leitura) e pedidos de lançar, corrigir e apagar gravados pelo app (1.7.1).
- **1.8:** nova Home.
- **1.9:** extrato por dia, cartões com visual de cartão, calendário de gastos e assinaturas.
- **1.10:** planejamento com limite diário e ritmo, comparação da carteira com o CDI, resumo da semana, formulário rápido e o assistente fazendo tudo o que o app faz.

Versões anteriores à 1.11.0 estão descritas nos documentos `docs/NEXO_*.md` de cada rodada.
