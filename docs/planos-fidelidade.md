# Pacotes, assinaturas e fidelidade
- Migração aditiva de seis tabelas, sem alteração de agenda, preços existentes ou histórico financeiro.
- Quatro preços e percentuais importados como rascunhos. Somente o Plano Exclusivo tem composição registrada no snapshot (4 usos do serviço correspondente). A validade e as demais composições não foram informadas.
- Antes de ativar, configure os serviços, quantidades e dias de validade (0 apenas quando o pacote realmente não expira). Assinaturas são ciclos pagos manualmente; não há cobrança recorrente automática. Um ciclo ativo impede nova venda do mesmo plano até vencer.
- A venda é lançada via comanda; a liberação ocorre na finalização após registrar recebimento. A comissão incide na venda; créditos de serviços não geram outra cobrança nem comissão. Esse critério deve ser validado com o gestor.
- Créditos representam quantidade de serviços; o saldo é baixado ao finalizar; comandos cancelados não consomem; expiração e saldo são reavaliados no fechamento.
- Pontos são saldos inteiros conciliados do snapshot. O administrador pode registrar crédito, resgate ou ajuste justificado. Nenhuma equivalência de pontos em dinheiro, desconto, regra de acúmulo ou comunicação foi presumida.
- Nenhum contrato de cliente ou assinatura ativa foi inferido do catálogo; verificar contratos existentes na origem antes da transição.
- SQL de homologação em supabase/tests/planos_fidelidade_homologacao.sql: executar no mesmo ensaio da migração com ROLLBACK. Não executar em transação de produção que finalize com COMMIT.
