# Dashboard D'França — Gestão PRO

O dashboard utiliza identidade original da D'França em tema escuro e foi
desenvolvido num branch de homologação. Não altera o painel da equipe, o
AppBarber ou registros do banco. Acesso continua restrito ao perfil admin
validado pelo Supabase.

- Indicadores do painel atual: agendamentos ativos/concluídos, atendimentos
  concluídos, clientes únicos identificados nos concluídos e valores dos
  pagamentos registrados nos atendimentos concluídos. O agrupamento é pela
  data do agendamento em São Paulo, não pela data de entrada financeira.
- Agenda por profissional, seleção de dia e mês, detalhes somente leitura,
  próximo atendimento dos próximos 7 dias e versão de lista no celular.
  A régua de horários não equivale à disponibilidade de reservas.
- Gráficos por intervalos do mês (dias 1–7, 8–14 e assim por diante). Os
  pagamentos sem valor informado não são inventados.
- Histórico AppBarber separado, consultado pela RPC de relatórios já
  homologada. Não soma números com o painel atual. Meses sem importação
  são indicados como indisponíveis.
- Paginação e limites do acesso autenticado já existente. Erro de consulta
  é exibido como indisponível, em vez de ser tratado como zero.
- Os testes de cálculo são locais com fixtures fictícias; nenhuma fixture
  é publicada como dado operacional. O layout tem breakpoints para desktop,
  tablet e celular. A validação final autenticada deve usar a prévia Vercel.

A entrada oficial do gestor pode ser promovida sem alterar a operação do
banco. O próximo passo é homologar a ativação dos módulos novos (caixa,
produtos e comandas) e completar a cobertura histórica.

## Entrada oficial

A partir da publicação em produção, `painel.html` continua sendo a entrada
de autenticação. Depois de validar o perfil no Supabase, administradores
são direcionados automaticamente a `gestao-pro.html`; profissionais
continuam no painel da equipe. A rota `painel.html?modo=equipe` mantém a
agenda, atendimento, folgas, resultados e cadastros anteriores acessíveis.
Não é um redirecionamento aberto e não confia em um papel informado pela
URL. O botão Sair no Dashboard encerra a sessão do sistema D'França
(independente do AppBarber). Nenhuma migração operacional é executada
automaticamente pela publicação da interface.
