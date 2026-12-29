# Plano de Desenvolvimento — Atendente IA de Imóveis no Instagram

**Caminho de build:** Lovable + Supabase (sem time de TI; a prioridade é a resposta automática no Instagram, que "já adianta bastante"). Toda a lógica pesada fica em Supabase Edge Functions com Claude Haiku 4.5.

## Fase 1 — Fundação
**Entregável:** projeto Lovable conectado ao Supabase, banco criado com RLS, login do dono e layout base do painel.
- Tabelas: settings, properties, instagram_posts, leads, conversations, messages, instagram_comments, sdr_handoffs, webhook_events
- Postgres functions: normalize_br_phone, is_valid_br_whatsapp, upsert_lead_from_instagram, can_handoff, set_updated_at
- Páginas: /login, layout com menu, /settings

- [ ] Criar o projeto no Lovable e conectar ao Supabase
- [ ] Rodar db/schemas.sql no Supabase (tabelas, RLS, view settings_public)
- [ ] Configurar login do dono (email/senha + magic link)
- [ ] Montar layout base e página /settings (SDR, prompt/FAQ, template, CRM)
- [ ] Cadastrar secrets: Anthropic, Evolution API, CRM e token do Instagram

## Fase 2 — Construção
**Entregável:** comentários e DMs respondidos automaticamente com dados do CRM e lead enviado à SDR no WhatsApp com nome, telefone e imóvel.
- Edge Functions: sync-crm-properties, sync-instagram-posts, instagram-webhook, process-instagram-comment, process-instagram-message, ai-reply, send-instagram-message, send-sdr-handoff
- Páginas: /properties, /instagram-posts, /conversations, /conversations/:id

- [ ] Sincronizar imóveis do CRM (sync-crm-properties) e tela /properties
- [ ] Sincronizar posts e vincular imóveis (sync-instagram-posts) e /instagram-posts
- [ ] Receber webhook da Meta com assinatura e idempotência
- [ ] Responder DMs com IA (ai-reply + tools) coletando nome, WhatsApp e imóvel
- [ ] Tratar comentários: resposta pública + private reply na DM
- [ ] Enviar handoff à SDR via Evolution API sem duplicidade

## Fase 3 — Polimento e lançamento
**Entregável:** painel completo, automações recorrentes ativas e app publicado.
- Páginas: /dashboard, /leads, /handoffs, /comments
- Functions: get_dashboard_metrics, request_handoff_resend, set_conversation_mode, retry-failed-handoffs, refresh-instagram-token

- [ ] Painel de conversas em tempo real com "Assumir/Devolver para IA"
- [ ] Dashboard, leads, handoffs (reenvio) e comentários
- [ ] Cron: sync CRM 30min, posts diário, retry 10min, token semanal
- [ ] Estados vazio/erro/loading e responsividade no celular
- [ ] Teste ponta a ponta com conta real e publicação