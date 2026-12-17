// Ready-made routines the person picks in the client (MCP prompts). Each one
// says which tools to use and what to answer; nothing is recorded by itself.
interface Prompt {
  name: string;
  title: string;
  description: string;
  arguments?: { name: string; description: string; required: boolean }[];
  text: string;
}

const prompt = (id: string, title: string, description: string, text: string, argument?: [string, string]): Prompt => ({
  name: id, title, description, text,
  ...(argument ? { arguments: [{ name: argument[0], description: argument[1], required: false }] } : {}),
});

const brief = "Responda curto, em português simples, com os valores que importam. Não invente números.";

export const prompts: Prompt[] = [
  prompt("como_estou", "Como estou agora", "Saldo, contas que vencem, cartões e quanto dá para gastar",
    "Use get_overview. Diga quanto tenho, o que vence nos próximos 7 dias, quanto falta pagar nos cartões, o menor saldo previsto, " +
    "quantos meses a reserva cobre, dívidas e os desejos no alvo. Termine com o que precisa de atenção, do mais urgente ao menos. " + brief),
  prompt("conferir_banco", "Conferir com o banco", "Compara os saldos e as faturas e lista o que falta lançar",
    "Use check_balances com os valores abaixo, se houver; senão use os últimos dados do Open Finance. Mostre uma lista curta do que falta " +
    "e do que sobra, peça um único sim e só então grave tudo com run_batch. Não ajuste saldo antes de explicar a diferença. " + brief,
    ["valores", "Saldos e faturas que você vê no banco (opcional)"]),
  prompt("revisar_sugestoes", "Revisar o que chegou do banco", "Passa pelas sugestões do Open Finance em grupos",
    "Use list_suggestions. Junte as parecidas em grupos (recorrentes, transferências, compras), proponha categoria para cada grupo e " +
    "peça um sim por grupo. Recorrente se confirma com recurring_id. Não confirme nada em dúvida. " + brief),
  prompt("fechar_mes", "Fechar o mês", "Resultado do mês, o que mudou e quanto guardar",
    "Use get_financial_summary e get_spending_by_category do mês passado e do anterior, get_budgets e get_overview. Diga quanto entrou, " +
    "quanto saiu, as três maiores mudanças, orçamentos estourados e como fica a divisão da sobra (leftover_plan). Termine com uma " +
    "sugestão prática. " + brief),
  prompt("dividir_sobra", "Dividir a sobra", "Quanto vai para cada objetivo e quando ele fecha",
    "Use get_overview e leia leftover_plan. Mostre quanto sobra por mês, quanto vai para cada objetivo e em que mês ele fecha. Se a divisão " +
    "estiver vazia, pergunte as % e grave em leftoverPlan depois do meu sim. " + brief),
  prompt("onde_economizar", "Onde economizar", "Assinaturas, juros, tarifas e gastos acima do costume, com quanto volta por ano",
    "Use find_savings. Mostre as contas fixas do maior para o menor custo por ano e aponte repetidas, que mudaram de preço ou que parecem " +
    "sem uso; depois juros e tarifas e o que subiu. Para cada ponto diga quanto voltaria por ano e o que fazer. Não cancele nada: pergunte " +
    "quais devo encerrar. " + brief),
  prompt("posso_comprar", "Posso comprar?", "Compara formas de pagar algo grande e o que sobra no mês",
    "Quero comprar o que está abaixo. Se faltar preço, entrada, prazo, juros ou custo de uso, pergunte de uma vez só. Use compare_purchase " +
    "e simulate_cash e diga se cabe, quanto custa a mais cada forma e o que sobra por mês. " + brief,
    ["compra", "O que é, quanto custa e as condições (opcional)"]),
  prompt("pesquisar_desejos", "Pesquisar a lista de desejos", "Procura preço melhor para cada desejo e registra o que for novo",
    "Use get_wishlist. Para cada item não comprado (os de prazo mais perto primeiro), pesquise na web o total com frete e cupom em várias " +
    "lojas (Amazon, Mercado Livre, AliExpress, lojas grandes, Buscapé, Zoom, Pelando, Promobit). Só serve o que tem o que o item precisa ter; abra a página antes de " +
    "confiar no preço. Registre com record_wish_prices só o que conferiu hoje. Responda só com o que for novo: o melhor preço, a loja, o " +
    "link, quanto mudou e um veredito (comprar agora ou esperar, e por quê). Se um modelo um pouco mais caro valer a diferença, diga qual e " +
    "por quê, uma vez só. Não repita opções que já estavam em prices. Nunca compre nada. " + brief,
    ["item", "Um item só (opcional)"]),
  prompt("lancar_print", "Lançar um print", "Lê um extrato ou uma lista e lança tudo de uma vez",
    "Vou mandar um print ou uma lista. Leia os itens, rode add_transactions com dry_run, mostre a lista com categoria e conta e avise dos " +
    "possíveis repetidos. Grave só depois do meu sim. " + brief),
];
