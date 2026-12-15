# Studio JM · Agenda e WhatsApp

## 1. Agenda

No SQL Editor do projeto do Studio JM, execute [07_agenda.sql](07_agenda.sql) inteiro uma vez. A transação mantém as reservas e os bloqueios. O script inicial cadastra os dias de dezembro de 2026 das 08h às 21h. Não o repita para restaurar padrões, pois isso recriaria exceções removidas. O arquivo antigo cristiano_dezembro_2026.sql foi substituído por este.

Recarregue **Agenda → Expediente do Cristiano**. Em uma data futura sem reservas, teste uma folga, confira o lado do cliente e depois restaure o valor anterior. Faça o mesmo para uma abertura especial. Uma data personalizada vale mais que a regra semanal, que vale mais que o expediente original. Para desfazer uma exceção, use **Remover personalização**. Um bloqueio manual continua valendo até ser liberado. Os horários são de hora em hora, no fuso de São Paulo. A lista de horários é consultada ao selecionar a data. Se o painel estiver aberto em outro aparelho, recarregue a página após editar o expediente.

## 2. WhatsApp

O lançamento é separado. O script da agenda já funciona sem a Meta. A automação não importa reservas antigas. Só gera avisos para reservas confirmadas depois da adesão do cliente, usando o número do perfil. O cliente pode desmarcar a opção na agenda. Desativar a opção impede os próximos envios, mas não recolhe uma mensagem em trânsito.

1. Execute [07_whatsapp.sql](07_whatsapp.sql) no SQL Editor. A opção permanece oculta até a última etapa.
2. Na conta empresarial da Meta, configure o telefone remetente e aprove dois modelos de utilidade em português do Brasil (pt_BR), com parâmetros posicionais no corpo. Use os nomes e a ordem abaixo. Exemplos para revisão na Meta, com data 22/12/2026 e hora 14:00.
   - **studiojm_confirmado** — Studio JM confirmou seu atendimento para {{1}} às {{2}}. Consulte sua reserva na área do cliente.
   - **studiojm_lembrete** — Lembrete do Studio JM. Seu atendimento está marcado para {{1}} às {{2}}. Para consultar ou cancelar, acesse sua conta.
3. No Supabase, em Edge Functions → Secrets, configure STUDIO_WA_TOKEN (token da Meta), STUDIO_WA_PHONE_ID (identificador do telefone na Meta), META_GRAPH_VERSION (versão suportada pelo aplicativo, com prefixo v), STUDIO_WA_CRON_SECRET (segredo aleatório de pelo menos 32 caracteres) e STUDIO_WA_ENABLED inicialmente false. Nunca cole tokens no repositório ou em mensagens.
4. Publique [studio-wa](functions/studio-wa/index.ts) com esse nome. O arquivo config.toml desliga a verificação JWT somente para a função nova no fluxo de instalação. No editor web, ajuste a opção de JWT dessa função manualmente. A função verifica o cabeçalho x-studio-secret. Se usar CLI com projeto vinculado, execute `supabase functions deploy studio-wa`.
5. Ative Cron e pg_net no Supabase. No Vault, cadastre studio_wa_url com a URL completa da função e studio_wa_secret com o mesmo valor de STUDIO_WA_CRON_SECRET. Execute [07_whatsapp_cron.sql](07_whatsapp_cron.sql). O Cron consulta a fila a cada minuto.
6. Faça a validação em ambiente de teste com número autorizado. Para habilitar, defina STUDIO_WA_ENABLED como true e execute `update public.studio_wa_settings set enabled=true where id=true;`. No perfil de teste, confira o celular com DDD, marque a opção na agenda e confirme uma nova reserva. Para desligar, altere os dois valores para false. Não use clientes reais nos testes.
7. Confira os avisos com `select kind, due_at, state, failure from public.studio_wa_jobs order by due_at desc limit 30;`. O estado accepted indica aceite da Meta, sem confirmação de entrega. A fila pula avisos com mais de 30 minutos de atraso. Lembretes de 24h e 2h só entram quando ainda faltam mais de 15 minutos até o respectivo disparo. Cancelamentos invalidam avisos na fila. Se houver falha ou processing prolongado, confira a Meta antes de qualquer reenvio. Não há retentativa automática de entrega incerta.

[Documentação do agendamento no Supabase](https://supabase.com/docs/guides/functions/schedule-functions)
