# Agenda, atendimento e caixa PRO
- A equipe envia o serviço agendado ou avulso ao caixa; apenas o administrador finaliza e registra pagamento.
- Comandas duplicadas e pagamentos legados de agendamento já vinculado são bloqueados no banco.
- Ao fechar uma comanda vinculada, o agendamento é concluído automaticamente. Cancelar a comanda reabre a possibilidade de encaminhar o agendamento.
- Valores variáveis precisam ser confirmados; os demais mantêm o preço agendado. Comissões são preservadas por item.
- Resultados dos profissionais são restritos à própria conta; o financeiro global permanece administrativo.
- O faturamento do Dashboard PRO corresponde às comandas finalizadas, sem somar pagamentos antigos.
- Homologação SQL: executar a migração e agenda_caixa_homologacao.sql numa única transação de teste com ROLLBACK; depois aplicar a migração sem as fixtures.
