# Relatórios mensais e anuais

No menu Administração > Relatórios do Gestão PRO, selecione o ano, mês (ou Anual) e a origem. A consulta e o CSV não modificam nenhum cadastro ou lançamento. A impressão pode ser salva em PDF pelo navegador.

- Histórico AppBarber: filtro da coleta original de 18/11/2026 a 17/12/2026. Meses não coletados aparecem como indisponíveis, nunca como zero. A cobertura não comprova que cada registro da origem foi exportado. Comandas fechadas pela data registrada, comissão pela data de lançamento, financeiro por vencimento; C/D mantêm sinal original. O saldo de caixa não é faturamento. O ranking de itens históricos conta lançamentos de comissão, não unidades vendidas. Ticket médio usa apenas comandas fechadas com valor conhecido.
- Gestão PRO: somente registros do novo PDV, quando instalado. Comandas fechadas pela data de fechamento (fuso de Curitiba/São Paulo). Serviços e produtos são itens não estornados. Comissões por competência e situação atual, acertos por data de pagamento. Movimentações manuais e diferença de caixa são exibidas à parte.
- Não consolidar as duas origens automaticamente. Não há demonstrativo contábil de lucro nem comparação com meses cuja cobertura é desconhecida.
- APIs: somente `wcb_report_period` para usuários autenticados com papel admin, validado no banco; funções auxiliares privadas. A migração de relatórios é independente das tabelas operacionais novas e pode ser instalada sem alterar o painel atual.
- Antes de ampliar a cobertura, importar e reconciliar todo o histórico com chave estável e revisar datas de coleta; atualizar a cobertura documentada na função depois de validar a exportação. Não considerar o ano completo até então.
