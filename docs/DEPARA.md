# DE-PARA — Atendente IA de Imóveis no Instagram

Matriz de rastreabilidade entre banco (Supabase), Edge Functions/RPCs e páginas do painel Lovable (fase 2). Nomes idênticos aos de docs/ESTRUTURA.md.

## 1. Tabela (DB) → Functions/Endpoints → Páginas

| Tabela | Functions/Endpoints que a tocam | Páginas que a usam | Observação |
|---|---|---|---|
| settings | instagram-webhook (lê owner pela instagram_business_account_id), process-instagram-comment (lê public_comment_reply_template, assistant_enabled), process-instagram-message (lê assistant_enabled), ai-reply (lê system_prompt), send-instagram-message (lê instagram_access_token), send-sdr-handoff (lê sdr_whatsapp, sdr_name), sync-crm-properties (lê crm_base_url, crm_api_key_secret_name), sync-instagram-posts (lê token), refresh-instagram-token (atualiza instagram_access_token), set_updated_at (trigger) | /settings, /dashboard (status do assistente) | Frontend lê somente a view settings_public; token fica no Vault. 1 linha por dono (unique owner_id). |
| properties | sync-crm-properties (upsert), sync-instagram-posts (lê para mapear legenda), process-instagram-comment (lê imóvel do post), ai-reply (search_properties / set_property), send-sdr-handoff (monta property_label), can_handoff | /properties, /conversations/:id, /leads, /instagram-posts | Fonte única de preço/disponibilidade vinda do CRM; escrita só por service_role. |
| instagram_posts | sync-instagram-posts (upsert + mapeamento auto), process-instagram-comment (lê property_id pelo ig_media_id) | /instagram-posts (corrige property_id, mapping_source='manual'), /comments | Elo comentário → imóvel. |
| leads | process-instagram-comment, process-instagram-message, upsert_lead_from_instagram, ai-reply (set_lead_name, set_lead_phone), normalize_br_phone, is_valid_br_whatsapp, can_handoff, send-sdr-handoff, set_updated_at (trigger), get_dashboard_metrics | /leads, /conversations/:id, /dashboard | unique(owner_id, ig_user_id); whatsapp_phone em E.164. Dono pode corrigir nome/telefone. |
| conversations | process-instagram-comment (cria origin='comment'), process-instagram-message (upsert origin='dm'), ai-reply (atualiza stage/property_id), send-sdr-handoff (stage='handed_off'), can_handoff, set_conversation_mode, get_dashboard_metrics | /conversations, /conversations/:id, /dashboard | Realtime em /conversations. handling_mode='human' bloqueia a IA. |
| messages | process-instagram-message (inbound), ai-reply (lê histórico), send-instagram-message (outbound ai/human) | /conversations/:id | unique(ig_message_id) evita duplicidade; tokens_in/out para custo do Claude Haiku 4.5. |
| instagram_comments | process-instagram-comment (insert/update status, is_interest, public_reply_text, private_reply_sent_at), get_dashboard_metrics | /comments, /dashboard | Telefone nunca é pedido publicamente. Referenciada por conversations.origin_comment_id. |
| sdr_handoffs | send-sdr-handoff (insert/update), retry-failed-handoffs (reenvio attempts < 5), request_handoff_resend (RPC → 'pending'), can_handoff, get_dashboard_metrics | /handoffs, /leads (status do handoff), /dashboard | unique(lead_id, property_id) garante envio único à SDR com nome + WhatsApp + imóvel. |
| webhook_events | instagram-webhook (insert idempotente + processed/error) | — (nenhuma; somente service_role) | Log bruto e idempotência por unique(source, external_id). Sem página por design. |

## 2. Function/Endpoint → Tabelas → Páginas (caminho inverso)

| Function/Endpoint | Tabelas que toca | Página(s) que chama | Observação |
|---|---|---|---|
| instagram-webhook (Edge) | webhook_events, settings | — (chamada pela Meta) | Valida X-Hub-Signature-256; encaminha para process-instagram-message / process-instagram-comment. |
| process-instagram-comment (Edge) | settings, instagram_posts, properties, leads, instagram_comments, conversations | — (interna) | Classifica interesse com Claude Haiku 4.5; resposta pública + private reply. |
| process-instagram-message (Edge) | settings, leads, conversations, messages | — (interna) | Se handling_mode='human', só registra; senão chama ai-reply. |
| ai-reply (Edge) | settings, properties, leads, conversations, messages | — (interna) | Tools: search_properties, set_property, set_lead_name, set_lead_phone; chama send-instagram-message e send-sdr-handoff. |
| send-instagram-message (Edge) | settings, messages, conversations (last_message_at) | /conversations/:id (resposta manual) | Usada também por ai-reply. |
| send-sdr-handoff (Edge) | sdr_handoffs, leads, properties, conversations, settings | /handoffs (reenvio, via request_handoff_resend) | Envia via Evolution API ao sdr_whatsapp e confirma ao lead. |
| sync-crm-properties (Edge) | properties, settings | /properties (botão "Sincronizar agora") | pg_cron a cada 30 min. |
| sync-instagram-posts (Edge) | instagram_posts, properties, settings | /instagram-posts (botão manual) | pg_cron diário; mapeia por reference_code/título na legenda. |
| retry-failed-handoffs (Edge) | sdr_handoffs | — (Cron) | pg_cron a cada 10 min; status='failed' e attempts < 5. |
| refresh-instagram-token (Edge) | settings | — (Cron) | pg_cron semanal; renova token long-lived. |
| normalize_br_phone (Postgres) | leads (via chamadores) | — | Retorna E.164 ou null. |
| is_valid_br_whatsapp (Postgres) | leads (whatsapp_phone_valid) | — | Usada por ai-reply / set_lead_phone. |
| upsert_lead_from_instagram (Postgres) | leads | — | Usada por process-instagram-comment e process-instagram-message. |
| can_handoff (Postgres) | conversations, leads, properties, sdr_handoffs | — | Regra dos 3 dados + sem duplicidade. |
| get_dashboard_metrics (Postgres RPC) | conversations, instagram_comments, leads, sdr_handoffs | /dashboard | Filtrado por owner_id = auth.uid(). |
| request_handoff_resend (Postgres RPC) | sdr_handoffs | /handoffs | Zera status para 'pending'. |
| set_conversation_mode (Postgres RPC) | conversations | /conversations/:id | "Assumir conversa" / "Devolver para IA". |
| set_updated_at (trigger) | settings, leads | — | Atualiza updated_at. |
| Supabase Auth | auth.users | /login | Somente o dono faz login. |

## Checagem de órfãos
- Todas as 9 tabelas têm ao menos uma function escrevendo. webhook_events não tem página por design.
- Todas as 10 páginas (/login, /dashboard, /conversations, /conversations/:id, /leads, /handoffs, /comments, /properties, /instagram-posts, /settings) estão ligadas a uma tabela ou RPC.