# D'França — migração AppBarber → WebCore Barber PRO

## Decisões de segurança e continuidade
- Mesmo repositório e projeto Supabase atualmente usados pela D'França. Branch `webcore-barber-pro`, sem merge em `main`.
- O site e `painel.html` permanecem inalterados. `gestao-pro.html` reutiliza a sessão existente, somente para perfil admin; as novas tabelas têm isolamento por RLS. Não publicar como substituto antes da homologação.
- SQL aditivo proposto em `supabase/migrations/20261217_webcore_barber_pro.sql`. Revisar a estrutura real de `profiles`, papéis e permissões e aplicar primeiro a uma cópia/branch de banco autorizada. Não executar em produção antes de backup, teste de restauração e aprovação.
- Nenhum dado pessoal, arquivo de exportação, chave ou credencial deve ser commitado neste repositório (que é público). Dados da migração deverão ficar no próprio Supabase protegido. Não importar senhas, cartões completos, tokens, CPF, prontuários ou identificadores desnecessários. Contas da equipe permanecem com as credenciais atuais; novos acessos devem ser criados de modo seguro.
- AppBarber deve permanecer operando e não deve receber nenhuma edição, cancelamento, fechamento, envio ou exclusão.

## Snapshot privado e ponte de migração
- A coleta inicial pelo painel do AppBarber foi gravada no próprio projeto Supabase da D’França, em `wcb_migration_private.appbarber_snapshot` (schema exclusivo, RLS habilitada e privilégios revogados de `anon` e `authenticated`). Os registros de cadastro não foram publicados nem adicionados ao GitHub. Contagens podem ser verificadas diretamente no SQL Editor pelo proprietário.
- A coleta inclui catálogo de venda e uso interno, serviços, equipe, base de clientes com nome/telefone/e-mail/pontos quando disponíveis, planos e resumos de comandas abertas e do intervalo consultado, comissões efetivamente lançadas, caixas históricos e receitas/despesas. Não equivale a um backup completo do AppBarber: histórico anterior, itens e pagamentos detalhados de comandas, regras vigentes por profissional, composição de todos os planos e agenda futura ainda exigem exportação e reconciliação. Percentuais efetivos nos relatórios históricos não são automaticamente convertidos em regras vigentes. Não incluir cartão, CPF, senha ou prontuário.
- As tabelas públicas originais ainda não foram alteradas. O script `supabase/checks/reconcile_appbarber.sql` retorna contagens, permissões e possíveis correspondências de telefone/nome sem listar dados pessoais. Não use correspondência de nome/telefone como autorização para sobrescrever, excluir ou mesclar automaticamente.
- A migração complementar `supabase/migrations/20261217193000_webcore_barber_snapshot_bridge.sql` (após a migração principal, **primeiro em ambiente de teste**) expõe contagens e consulta paginada do histórico aos gestores (somente leitura) e prepara os produtos coletados como um lote de revisão. Marca, finalidade, preço, saldo e comissão são preservados; o custo desconhecido fica vazio. Nada é promovido automaticamente. A área de importações do novo painel permite conferir o lote e aplicar apenas os produtos válidos em novas tabelas.
- O painel original não lê a área privada. O projeto de produção não apresentou backup disponível no painel; antes de aplicar as migrações funcionais ou migrar cadastros públicos é necessário fazer e verificar um backup e homologar RLS, consultas e lançamentos em uma cópia de teste. Não fazer merge ou troca da operação sem essa etapa.

## Exportação — solicitar ao titular da D'França
O fornecedor informa no site oficial que exporta a base mediante contato pelo chat. Solicitar o arquivo de exportação mais completo disponível, preferencialmente CSV/XLSX (uma tabela por arquivo), dicionário de colunas, identificadores, relacionamentos e fuso. Não pressupor que todos os conjuntos sejam exportáveis. Pedir os seguintes dados do estabelecimento, inclusive inativos e histórico quando disponibilizado:
1. Serviços: identificadores, categoria, preço, duração, disponibilidade, comissão padrão, regras por profissional.
2. Profissionais: cadastro operacional, vínculo com serviços, horários/folgas, percentuais e valores fixos por item, regras de remuneração e dedução.
3. Produtos: referência/SKU, descrição, categoria, venda, custo, saldo, estoque mínimo, fornecedor, validade, variantes e comissões. Incluir camiseta, boné e demais itens efetivamente cadastrados.
4. Clientes: nome, telefone, e-mail quando necessário, preferências, consentimentos e histórico de atendimento. Omitir credenciais, documentos pessoais desnecessários e dados sensíveis.
5. Agenda: identificadores, cliente, serviço, profissional, início/fim, status, origem, recorrência, lista de espera, bloqueios e agendamentos futuros.
6. Comandas: número, status, datas, cliente, itens, profissional, quantidade, preço unitário, desconto, cortesia e comissão histórica; incluir comandas abertas e canceladas.
7. Caixa e financeiro: sessões, abertura/fechamento, extrato de entradas/saídas, pagamentos, métodos, contas, vencimentos, saldo, vales, adiantamentos e comissão paga/a pagar (não dados de cartão).
8. Inventário: movimentações, custos e fornecedores, inventário inicial, ajustes e perdas.
9. Pacotes, assinaturas, créditos, utilizações, expiração, fidelidade e cupons.
10. Configuração operacional: intervalos, horário de funcionamento, permissões, regras de antecedência, cancelamento, lembretes, taxas e restrições.
11. Campanhas, avaliações e documentos operacionais não sensíveis, se utilizados e exportáveis.

## Importação e reconciliação
- Receber arquivos oficiais e verificar quantidade por entidade, intervalo de datas, separador, IDs, totais, moeda e timezone America/Sao_Paulo. Normalizar valores em centavos e não inventar valores faltantes.
- O módulo da primeira etapa lê CSV UTF-8 (exportações XLSX devem ser salvas como CSV). Permite até 5.000 linhas / 5 MB por lote; lotes maiores precisam ser divididos preservando os cabeçalhos e IDs.
- Importação em staging privada com SHA-256 e identificador de lote. Produtos podem ser mapeados a partir de cabeçalhos comuns e aplicados explicitamente após conferência; não sobrescreve registros existentes; duplicados ou inválidos ficam em revisão. Saldo não informado fica desconhecido, não zero. Os demais conjuntos ficam em staging até validar as tabelas reais e construir seus adaptadores. A migração financeira histórica não deve gerar nova receita, comissão ou movimentação de caixa.
- Mapear IDs externos para os IDs existentes em vez de substituir clientes/profissionais/serviços automaticamente. Conferir nomes normalizados, telefone (somente quando autorizado), IDs originais e validar relações/referências. Manter vigências e comissões antigas no momento da venda sem recalcular o passado.
- Revisar as taxas de cartões, descontos, vales e saldos de comissões por profissional; reconciliar totais e contagens por período com relatórios de origem. Comparar estoque contábil com contagem física, inclusive camiseta e boné.
- Após importação inicial, obter exportação incremental final das alterações entre o snapshot inicial e a virada. Testar conflito de horário e todos os caminhos de cancelamento, encaixe, comanda, caixa, estoque, assinatura e pagamentos.
- Definir data de corte com o proprietário. Manter acesso de consulta ao AppBarber até reconciliação e plano de rollback concluídos. Nunca cancelar a assinatura automaticamente.

## Inventário de entrega
| Módulo | Nesta primeira etapa | Próxima etapa |
|---|---|---|
| Agenda | Link ao painel existente | grade por profissional, fila e listas, recorrência, bloqueios e alertas |
| Serviços/equipe | consulta ao cadastro real existente | permissões por perfil e regras específicas |
| Produtos | cadastro/edição, custo/preço, SKU, comissão | variantes, fornecedor, estoque mínimo, vendas |
| Estoque | contagem, entrada, saída e extrato (RPC com lock, saldo e idempotência) | inventário/validade |
| Comissões | regras com vigência, cálculo por item e acerto registrado, integrados ao novo PDV (homologação pendente) | reconciliação das taxas AppBarber, vales, relatórios, exceções e histórico |
| Importação | leitor CSV, remoção de cabeçalhos restritos, staging, revisão e aplicação de produtos | adaptadores e reconciliação dos demais conjuntos |
| Comandas/caixa/PDV | novas telas e RPCs para comandas, itens, pagamento dividido, abertura/fechamento e entradas/saídas (homologação pendente) | vínculo operacional da agenda, estornos de vendas finalizadas, relatórios e histórico completo |
| Clientes/financeiro | estruturas originais mantidas | CRM, crédito, contas a pagar/receber, fluxo, relatórios |
| Pacotes/assinaturas | levantamento de requisitos | créditos, uso, renovação e cobrança |
| Marketing/fidelidade | levantamento de requisitos | cupons, pontos, lembretes, avaliações e campanhas |
| Extras | sem app do cliente | WhatsApp integrado, relatórios e automação mediante integrações habilitadas |

## Testes
`node --test tests/pro-core.test.cjs`: análise de CSV brasileiro, campos faltantes, números monetários, comissão, exclusão de cabeçalhos e rejeição de CSV estruturalmente inválido.
- Validar a migração SQL em banco de testes com a estrutura real antes de deploy. Testar RLS como anon, profissional e admin, idempotência, concorrência e aplicação de lote.
- Conferir navegador mobile e desktop, mensagens de erros e acesso com a sessão real do painel (sem divulgar credenciais).

## Operação PRO — critérios da primeira implementação
- `20261217200000_webcore_barber_operacao.sql` é aditiva: novas tabelas para caixa, comandas, itens, pagamentos, movimentos, comissões e acertos. A agenda e pagamentos originais não são alterados. Os registros importados do AppBarber não geram novas receitas, estoque ou comissão.
- Gestor abre caixa e comanda, seleciona cliente/profissional e itens. O preço vem do cadastro atual; serviços sob consulta ou a partir de um valor exigem parametrização antes da venda. O desconto é por linha, como valor total; pagamento dividido exige soma exatamente igual ao devido. Não há integração de cobrança bancária nesta etapa.
- No fechamento da nova comanda, bloqueios de linhas evitam estoque negativo e múltiplos lançamentos. As comissões são fixadas na inclusão do item: prevalecem regras por item sobre gerais; dentro de cada escopo, profissional sobre global e vigência mais recente. Percentual incide no valor líquido da linha; valor fixo é por unidade. Sem regra, é sinalizado para revisão. A taxa antiga por profissional é somente fallback para serviços e deve ser reconciliada com as taxas reais por serviço antes da virada.
- Caixa: saldo esperado inclui fundo inicial, dinheiro recebido, suprimentos e sangrias; Pix/cartão/transferência constam como recebimentos, não como dinheiro físico. O acerto de comissões registra pagamento realizado externamente, não transfere fundos nem cria sangria automaticamente. O sistema ainda não suporta estorno de uma comanda finalizada.
- Em `supabase/checks/test_operacao_rollback.sql` há uma suíte transacional de homologação para aplicar as três migrações sem o `commit` final e executar `ROLLBACK` após as asserções. Testa catálogo coletado, pagamentos exatos, rejeição de divergência, saldo, repetição, comissão e acesso não gestor. Execute preferencialmente em cópia de teste; nenhum lançamento de teste deve persistir.
- Não instalar os módulos de produção até revisar políticas do cadastro `profiles`, validar as permissões e realizar backup restaurável. Não confundir resultado de teste transacional descartado com implantação.

- Homologação transacional inicial conferida no Supabase com rollback e proteção RLS explícita por tabela: catálogo privado, pagamento dividido, divergência, estoque, cálculo e acerto de comissão, fechamento e bloqueio de não gestor. Nenhuma tabela de operação nem lançamento de teste foi mantido. Repetir os testes após cada nova alteração e realizar homologação visual em prévia.
