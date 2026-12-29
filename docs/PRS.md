# PRS — Atendente IA de Imóveis no Instagram

## 1. Requisitos de sistema

RFs inferidos: RF-01 receber comentários e DMs do Instagram; RF-02 responder comentário de interesse publicamente e continuar na DM; RF-03 responder FAQs com dados do CRM; RF-04 identificar o imóvel de interesse; RF-05 coletar nome e WhatsApp válido; RF-06 enviar à SDR nome, WhatsApp e imóvel; RF-07 sincronizar imóveis do CRM; RF-08 painel de conversas/leads (fase 2); RF-09 assumir conversa manualmente; RF-10 configurar assistente (SDR, prompt, liga/desliga).

- **RS-01:** a Edge Function `instagram-webhook` deve responder ao GET de verificação da Meta com `hub.challenge` e rejeitar com 401 todo POST cuja assinatura `X-Hub-Signature-256` não confira.
Rastreia: RF-01
- **RS-02:** eventos repetidos (mesmo `source` + `external_id`) devem ser ignorados graças a unique em `webhook_events`, sem gerar resposta duplicada.
Rastreia: RF-01
- **RS-03:** `process-instagram-comment` deve classificar o interesse com Claude Haiku 4.5; se `is_interest=true`, publicar o `public_comment_reply_template` e enviar private reply na DM, registrando `public_replied_at` e `private_reply_sent_at`.
Rastreia: RF-02
- **RS-04:** a resposta pública a comentários nunca deve conter pedido de telefone; testes devem validar que o texto público é exatamente o template configurado.
Rastreia: RF-02
- **RS-05:** `ai-reply` deve montar o contexto apenas com `system_prompt`, registros de `properties` e histórico; respostas sobre preço/disponibilidade sem dado no CRM devem informar que a SDR esclarecerá.
Rastreia: RF-03
- **RS-06:** imóveis com `availability_status` diferente de 'available' não devem ser ofertados como disponíveis.
Rastreia: RF-03
- **RS-07:** comentários em post mapeado em `instagram_posts` devem preencher `conversations.property_id` automaticamente; em DM direta, a IA deve usar a ferramenta `search_properties`/`set_property` até definir o imóvel.
Rastreia: RF-04
- **RS-08:** `normalize_br_phone` deve retornar E.164 (+55DDD9XXXXXXXX) ou null; com null a IA deve pedir correção e manter `stage='collecting_phone'`.
Rastreia: RF-05
- **RS-09:** `send-sdr-handoff` só pode executar quando `can_handoff()` retornar true (nome, WhatsApp válido e imóvel presentes).
Rastreia: RF-06
- **RS-10:** a mensagem à SDR deve seguir o formato "Novo lead do Instagram 🏠 Nome: {nome} WhatsApp: {tel} Imóvel: {imóvel}" e ser enviada via Evolution API para `settings.sdr_whatsapp`.
Rastreia: RF-06
- **RS-11:** unique(lead_id, property_id) em `sdr_handoffs` deve impedir envio duplicado; falhas são reenviadas por `retry-failed-handoffs` a cada 10 min até 5 tentativas.
Rastreia: RF-06
- **RS-12:** após handoff com status 'sent', o lead deve receber confirmação na DM e a conversa passar a `stage='handed_off'`.
Rastreia: RF-06
- **RS-13:** `sync-crm-properties` deve rodar via pg_cron a cada 30 min e fazer upsert por (owner_id, crm_property_id).
Rastreia: RF-07
- **RS-14:** `/conversations` deve atualizar em tempo real via Supabase Realtime ao inserir em `messages`.
Rastreia: RF-08
- **RS-15:** com `handling_mode='human'`, `process-instagram-message` deve apenas registrar a mensagem sem chamar a IA.
Rastreia: RF-09
- **RS-16:** com `assistant_enabled=false`, nenhuma resposta automática deve ser enviada.
Rastreia: RF-10
- **RS-17:** `refresh-instagram-token` deve renovar o token long-lived semanalmente.
Rastreia: RF-01

## 2. Arquitetura

```
[Instagram (comentário/DM)] --webhook--> [Edge: instagram-webhook]
                                            |
                     +----------------------+----------------------+
                     v                                             v
        [process-instagram-comment]                  [process-instagram-message]
                     \______________________   ___________________/
                                            v v
                                       [ai-reply] --> Claude Haiku 4.5
                                         |     \
                 [send-instagram-message]       [send-sdr-handoff] --> Evolution API --> WhatsApp SDR
                                         |
                              [Postgres Supabase + RLS]
                                ^                ^
     [Cron: sync-crm-properties]--API CRM    [Painel Lovable (fase 2) via Auth + Realtime]
```

- **Frontend:** painel React gerado no Lovable (opcional, fase 2).
- **Backend Supabase:** Postgres, Auth, Edge Functions, Realtime, pg_cron.
- **Integrações:** Instagram Graph API, Anthropic, API do CRM, Evolution API.

## 3. Stack tecnológica

- **Backend:** Supabase (Postgres + Auth + Storage + Edge Functions Deno + Realtime + Cron). Free no início; Pro (R$125/mês) quando precisar de backups e evitar pausa.
- **Frontend:** Lovable + Supabase (Pro R$95/mês). Escolhido porque não há time de TI mencionado e você disse que a resposta automática "já adianta bastante": o caminho no-code coloca o painel no ar rápido e quem mantém é você.
- **IA:** Claude Haiku 4.5 (US$0.80/Mtok in, US$4/Mtok out) pela latência mínima na DM.
- **WhatsApp:** Evolution API Cloud (~R$50/mês) ou self-hosted gratuita.
- **Automação opcional:** Make, apenas para futuras integrações no-code.

## 4. Segurança

- **RLS** em todas as tabelas com `owner_id = auth.uid()`; `webhook_events` acessível só por service_role; `properties`, `instagram_comments`, `sdr_handoffs` escritas apenas por service_role; dono pode atualizar só `handling_mode`/`stage` em `conversations` e inserir `messages` com `sender_type='human'`.
- **Autenticação:** Supabase Auth (email+senha e magic link) apenas para o dono; Interessado e SDR não fazem login. Webhook validado por HMAC.
- **Segredos:** token do Instagram no Supabase Vault; chaves do CRM, Anthropic e Evolution em secrets das Edge Functions, nunca hardcoded nem expostas; frontend usa a view `settings_public`.
- **LGPD:** nome e WhatsApp coletados com finalidade explícita (contato da SDR) informada na DM; telefone nunca pedido em comentário público; dono pode corrigir dados; definir política de retenção (ex.: expurgo de `webhook_events.payload` após 90 dias) e atender pedidos de exclusão.

## 5. Performance

- **Carga esperada:** dezenas a centenas de interações/dia de uma imobiliária, bem dentro de 500K invocações/mês do Free.
- **Latência:** resposta na DM em até ~5s; webhook deve retornar 200 rápido (<2s) e processar de forma assíncrona para evitar reenvios da Meta.
- **Índices críticos:** unique(source, external_id) em `webhook_events`; unique(ig_comment_id); unique(owner_id, ig_user_id) em `leads`; (conversation_id, created_at) em `messages`; unique(lead_id, property_id) em `sdr_handoffs`; (owner_id, availability_status) em `properties`.
- **Limites:** timeout de Edge Function ~60s (sync do CRM deve paginar); payload de webhook pequeno; limites de taxa da Instagram Graph API e janela de 24h para DMs; private reply só uma vez por comentário; histórico enviado à IA limitado às últimas ~20 mensagens para conter tokens.