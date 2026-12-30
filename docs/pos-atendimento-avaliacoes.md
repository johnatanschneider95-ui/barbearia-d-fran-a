# Pós-atendimento e avaliações Google — D'França

Menu **Gestão → Pós-atendimento**, exclusivo do administrador. O link inicial usa o Place ID encontrado para a Barbearia D'França, Rua Professor Alfredo Valente, 445, Almirante Tamandaré.

- Desativado por padrão. Manual: novas conclusões autorizadas geram convite com liberação 60 minutos depois; abrir o WhatsApp e confirmar envio são ações distintas. Automático: exige integração oficial WhatsApp Business Platform e modelo aprovado.
- Apenas mudança real do atendimento para concluído ou encerramento de comanda avulsa com serviço; comanda vinculada usa a transição da agenda, sem convite duplicado. Não há importação/reenvio de histórico. Um convite por cliente em 24 horas. Convite não aberto expira 48 horas após liberação. Ao mudar modo pendências anteriores são canceladas.
- Antes do atendimento, registrar autorização específica de convite pelo WhatsApp, na busca de clientes do módulo, apenas se o cliente a concedeu. Revogar imediatamente caso solicite. Não presumir consentimento a partir de telefone, agendamento ou cadastro importado. A opção não muda a privacidade das agendas nem o fluxo do site público.
- Registrar uma avaliação é voluntário, sem recompensa ou obrigação de uma nota positiva.

## Ativação de WhatsApp Cloud API (pós-homologação)

1. Conectar o número autorizado da empresa ao WhatsApp Business Platform. Verificar com Meta se permite reutilizar o número atual (coexistência, quando elegível), sem interromper o celular; não migrar o número sem aprovação do proprietário.
2. No WhatsApp Manager, solicitar e aprovar o modelo `wcb_avaliacao_pos_atendimento`, idioma Português (Brasil) `pt_BR`, corpo com parâmetros posicionais 1=primeiro nome; 2=link direto de avaliação. Usar a categoria que a Meta determinar adequada. Texto sugerido:

   Olá, {{1}}! Obrigado por escolher a Barbearia D’França. Sua opinião é muito importante para nós. Se quiser, conte como foi sua experiência no Google: {{2}}

   Se preferir não receber novos convites, avise nossa equipe.

3. Guardar credenciais exclusivamente no Supabase Vault: `wcb_review_access_token` (token de acesso autorizado), `wcb_review_phone_id` (Phone Number ID numérico, não é telefone), `wcb_review_graph_version` (versão ativa da Graph API no formato vNN.N). Não guardar segredos no código, HTML, GitHub ou no chat. O painel verifica presença/formato, e não validade ou aprovação do modelo.
4. Confirmar política de custos da Meta com proprietário. Testar em ambiente controlado com número autorizado, aplicando consentimento. Verificar status aceito pela API; para confirmação de entrega/leitura é necessário webhook específico.
5. Ativar modo automático no painel somente após aprovação do proprietário. O Supabase Cron chama worker HTTPS a cada minuto (reserva confirmada antes do envio); não depende de navegador aberto. Reconsulta autorização e conclusão antes de enviar. Nenhuma repetição automática: respostas inconclusivas ficam para análise. Um clique em enviar via modo manual nunca se apresenta como automático.
6. Monitorar respostas e pedidos de saída no WhatsApp; revogar autorização do cliente no módulo. Se necessário desativar modo e cancelar pendências.

Referências: https://whatsappbusiness.com/policy/ ; https://supabase.com/docs/guides/database/extensions/http ; https://support.google.com/business/answer/16816815?hl=pt-BR
