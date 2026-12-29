# Estrutura Técnica — Atendente IA de Imóveis no Instagram

**Caminho de build: Lovable + Supabase.** Nas respostas você não mencionou time de TI e já usa um CRM pronto. A prioridade declarada é que "a resposta automática já adianta bastante". Por isso o caminho mais rápido e sustentável é o Lovable, que gera o painel em React + Tailwind + shadcn/ui. Toda a lógica pesada fica em Supabase Edge Functions: webhook do Instagram, IA, consulta ao CRM e envio ao WhatsApp da SDR.

**Modelo de IA:** Claude Haiku 4.5 (US$0.80/Mtok in, US$4/Mtok out). O motivo é a latência mínima numa DM em que o interessado espera resposta imediata.

**Planos:**
- Supabase: Free no início. O volume de DMs de uma imobiliária cabe em 500K invocações. Migrar para o Pro (R$125/mês) quando houver necessidade de backups e de evitar pausa por inatividade.
- Lovable: Pro (R$95/mês) para construir o painel.
- Evolution API: Cloud (~R$50/mês), ou self-hosted gratuito.

## 1. Modelo de dados

### settings
Configuração única da conta: Instagram conectado, número da SDR, prompt e chave de ativação.
- id uuid PK default gen_random_uuid()
- owner_id uuid NOT NULL FK → auth.users(id)
- instagram_business_account_id text NOT NULL
- instagram_page_id text NOT NULL
- instagram_access_token text NOT NULL. Fica guardado no Vault; na tabela ficam apenas a referência ou o valor cifrado.
- sdr_name text NOT NULL
- sdr_whatsapp text NOT NULL (formato E.164)
- assistant_enabled boolean NOT NULL default true
- system_prompt text NOT NULL. Contém tom de voz, regras e FAQ geral.
- public_comment_reply_template text NOT NULL default 'Olá! Te enviei os detalhes no direct 😊'
- crm_base_url text NOT NULL
- crm_api_key_secret_name text NOT NULL. Nome do secret na Edge Function.
- created_at timestamptz NOT NULL default now()
- updated_at timestamptz NOT NULL default now()
- Índices: unique(owner_id), unique(instagram_business_account_id)

### properties
Cache local dos imóveis do CRM. O assistente responde somente com estes dados.
- id uuid PK default gen_random_uuid()
- owner_id uuid NOT NULL FK → auth.users(id)
- crm_property_id text NOT NULL
- title text NOT NULL
- reference_code text
- price numeric(14,2)
- transaction_type text CHECK in ('sale','rent')
- address text
- neighborhood text
- city text
- area_m2 numeric(10,2)
- bedrooms int
- bathrooms int
- parking_spots int
- availability_status text NOT NULL default 'available' CHECK in ('available','reserved','sold','rented')
- conditions text. Exemplos: financiamento, condomínio, IPTU.
- description text
- url text
- raw_data jsonb
- synced_at timestamptz NOT NULL default now()
- Índices: unique(owner_id, crm_property_id), (owner_id, availability_status), (reference_code)

### instagram_posts
Publicações do Instagram mapeadas ao imóvel correspondente, para identificar o imóvel a partir de um comentário.
- id uuid PK default gen_random_uuid()
- owner_id uuid NOT NULL FK → auth.users(id)
- ig_media_id text NOT NULL
- permalink text
- caption text
- property_id uuid FK → properties(id) ON DELETE SET NULL
- mapping_source text NOT NULL default 'auto' CHECK in ('auto','manual')
- created_at timestamptz NOT NULL default now()
- Índices: unique(ig_media_id), (property_id), (owner_id)

### leads
Pessoa do Instagram que interagiu, com os dados coletados.
- id uuid PK default gen_random_uuid()
- owner_id uuid NOT NULL FK → auth.users(id)
- ig_user_id text NOT NULL. É o IGSID.
- ig_username text
- full_name text
- whatsapp_phone text. Normalizado em E.164.
- whatsapp_phone_valid boolean NOT NULL default false
- created_at timestamptz NOT NULL default now()
- updated_at timestamptz NOT NULL default now()
- Índices: unique(owner_id, ig_user_id), (whatsapp_phone)

### conversations
Thread de DM entre um lead e a conta, com o estado da coleta.
- id uuid PK default gen_random_uuid()
- owner_id uuid NOT NULL FK → auth.users(id)
- lead_id uuid NOT NULL FK → leads(id) ON DELETE CASCADE
- property_id uuid FK → properties(id). É o imóvel de interesse identificado.
- origin text NOT NULL CHECK in ('comment','dm')
- origin_comment_id uuid FK → instagram_comments(id)
- stage text NOT NULL default 'answering' CHECK in ('answering','collecting_property','collecting_name','collecting_phone','handed_off','closed')
- handling_mode text NOT NULL default 'ai' CHECK in ('ai','human'). Indica se o dono assumiu a conversa manualmente.
- last_message_at timestamptz NOT NULL default now()
- created_at timestamptz NOT NULL default now()
- Índices: (owner_id, last_message_at desc), (lead_id), (property_id), (stage)

### messages
Cada mensagem da DM, seja do lead, da IA ou humana.
- id uuid PK default gen_random_uuid()
- conversation_id uuid NOT NULL FK → conversations(id) ON DELETE CASCADE
- owner_id uuid NOT NULL FK → auth.users(id)
- direction text NOT NULL CHECK in ('inbound','outbound')
- sender_type text NOT NULL CHECK in ('lead','ai','human')
- content text NOT NULL
- ig_message_id text
- ai_model text
- tokens_in int
- tokens_out int
- created_at timestamptz NOT NULL default now()
- Índices: (conversation_id, created_at), unique(ig_message_id) where not null

### instagram_comments
Comentários recebidos em publicações, com a resposta pública e o disparo da DM.
- id uuid PK default gen_random_uuid()
- owner_id uuid NOT NULL FK → auth.users(id)
- ig_comment_id text NOT NULL
- ig_media_id text NOT NULL
- instagram_post_id uuid FK → instagram_posts(id)
- lead_id uuid FK → leads(id)
- text text NOT NULL
- is_interest boolean. Classificado pela IA.
- public_reply_text text
- public_replied_at timestamptz
- private_reply_sent_at timestamptz. Registra o envio da DM via private reply.
- status text NOT NULL default 'received' CHECK in ('received','ignored','replied','failed')
- created_at timestamptz NOT NULL default now()
- Índices: unique(ig_comment_id), (instagram_post_id), (lead_id), (owner_id, created_at desc)

### sdr_handoffs
Registro de cada lead enviado à SDR. Garante a regra dos três dados e evita duplicidade.
- id uuid PK default gen_random_uuid()
- owner_id uuid NOT NULL FK → auth.users(id)
- lead_id uuid NOT NULL FK → leads(id)
- property_id uuid NOT NULL FK → properties(id)
- conversation_id uuid NOT NULL FK → conversations(id)
- lead_name text NOT NULL
- lead_whatsapp text NOT NULL
- property_label text NOT NULL
- sdr_whatsapp text NOT NULL
- message_body text NOT NULL
- status text NOT NULL default 'pending' CHECK in ('pending','sent','failed')
- evolution_message_id text
- error text
- attempts int NOT NULL default 0
- sent_at timestamptz
- created_at timestamptz NOT NULL default now()
- Índices: unique(lead_id, property_id) (sem envio duplicado), (status), (conversation_id), (owner_id, created_at desc)

### webhook_events
Log bruto e idempotência dos eventos do Instagram.
- id uuid PK default gen_random_uuid()
- source text NOT NULL default 'instagram'
- event_type text NOT NULL CHECK in ('message','comment','other')
- external_id text NOT NULL
- payload jsonb NOT NULL
- processed boolean NOT NULL default false
- error text
- received_at timestamptz NOT NULL default now()
- Índices: unique(source, external_id), (processed, received_at)

## 2. RLS e autenticação

**Autenticação:** Supabase Auth com email + senha e magic link, usada somente pelo Dono do negócio para acessar o painel. O Interessado e a SDR **não** fazem login: o Interessado interage pelo Instagram e a SDR recebe tudo pelo WhatsApp. Edge Functions de webhook usam service_role e ignoram a RLS. O webhook do Instagram é validado pela assinatura X-Hub-Signature-256.

RLS habilitada em todas as tabelas. A política base é `owner_id = auth.uid()`.

| Tabela | SELECT | INSERT | UPDATE | DELETE |
|---|---|---|---|---|
| settings | dono | dono (1 linha) | dono | ninguém (service_role) |
| properties | dono | service_role (sync CRM) | service_role | service_role |
| instagram_posts | dono | service_role | dono (ajustar property_id manualmente) | dono |
| leads | dono | service_role | dono (corrigir nome/telefone) | ninguém |
| conversations | dono | service_role | dono (somente handling_mode e stage) | ninguém |
| messages | dono | dono (sender_type='human') + service_role | ninguém | ninguém |
| instagram_comments | dono | service_role | service_role | ninguém |
| sdr_handoffs | dono | service_role | service_role (dono pode solicitar reenvio via RPC) | ninguém |
| webhook_events | ninguém (somente service_role) | service_role | service_role | service_role |

Regras complementares:
- `instagram_access_token` nunca é exposto ao frontend. Fica em uma view `settings_public` sem colunas sensíveis.
- Chaves do CRM, da Evolution e da Anthropic ficam apenas em secrets das Edge Functions.

## 3. Functions/endpoints

### Edge Functions (kebab-case)
- **instagram-webhook**
  - Chamada: webhook da Meta (GET para verificação, POST para eventos).
  - Valida a assinatura e grava em webhook_events (idempotente).
  - Encaminha para process-instagram-message ou process-instagram-comment.
- **process-instagram-comment**
  - Chamada: pelo instagram-webhook.
  - Faz upsert do lead e identifica o imóvel pelo instagram_posts.
  - Classifica o interesse com Claude Haiku 4.5.
  - Se houver interesse, responde publicamente com o template (sem pedir telefone) e envia uma DM via private reply.
  - Cria a conversation com origin='comment'.
- **process-instagram-message**
  - Chamada: pelo instagram-webhook.
  - Faz upsert de lead, conversation e messages.
  - Se handling_mode='human', apenas registra a mensagem.
  - Caso contrário, chama ai-reply.
- **ai-reply**
  - Chamada: interna.
  - Monta o contexto: system_prompt, imóvel da conversa (properties) e histórico.
  - Chama Claude Haiku 4.5 com tool calling, usando as ferramentas: search_properties, set_property, set_lead_name, set_lead_phone.
  - Atualiza o stage, responde no Instagram e chama send-sdr-handoff quando nome, WhatsApp e imóvel estiverem completos.
  - Se não souber responder, diz que a SDR esclarecerá e segue pedindo o WhatsApp.
- **send-instagram-message**
  - Chamada: pelo ai-reply ou pelo painel (resposta humana).
  - Envia a DM pela Instagram Graph API.
  - Grava em messages.
- **send-sdr-handoff**
  - Chamada: interna, ou pelo botão de reenvio.
  - Verifica unique(lead_id, property_id).
  - Monta a mensagem: "Novo lead do Instagram 🏠 Nome: {lead_name} WhatsApp: {lead_whatsapp} Imóvel: {property_label}".
  - Envia via Evolution API ao sdr_whatsapp, atualiza sdr_handoffs e confirma ao lead.
- **sync-crm-properties**
  - Chamada: Cron (pg_cron a cada 30 min) e botão manual.
  - Puxa os imóveis da API do CRM e faz upsert em properties.
- **sync-instagram-posts**
  - Chamada: Cron diário e botão manual.
  - Lista as mídias da conta e tenta mapear o imóvel pelo código ou título na legenda.
- **retry-failed-handoffs**
  - Chamada: Cron a cada 10 min.
  - Reenvia sdr_handoffs com status='failed' e attempts < 5.
- **refresh-instagram-token**
  - Chamada: Cron semanal.
  - Renova o token long-lived.

### Postgres functions (snake_case)
- **normalize_br_phone(input text) returns text**: normaliza para E.164 (+55DDD9XXXXXXXX) ou retorna null. É usada para validar o número.
- **is_valid_br_whatsapp(input text) returns boolean**
- **upsert_lead_from_instagram(p_owner uuid, p_ig_user_id text, p_username text, p_name text) returns uuid**
- **can_handoff(p_conversation_id uuid) returns boolean**: retorna true se nome, WhatsApp válido e imóvel estão presentes e ainda não existe handoff para o mesmo lead e imóvel.
- **get_dashboard_metrics(p_from timestamptz, p_to timestamptz)**: retorna conversas, comentários respondidos, leads coletados e handoffs enviados ou com falha.
- **request_handoff_resend(p_handoff_id uuid)**: RPC do dono. Zera o status para 'pending'.
- **set_conversation_mode(p_conversation_id uuid, p_mode text)**: assumir a conversa ou devolvê-la à IA.
- Trigger **set_updated_at()** em settings e leads.

## 4. Páginas do frontend

Painel opcional, de fase 2, gerado no Lovable.

- **/login**: acesso do dono por email/senha ou magic link.
- **/dashboard**: métricas do período via get_dashboard_metrics e últimos leads enviados à SDR. Mostra se o assistente está ativo.
- **/conversations**: lista de conversas ordenada por last_message_at, com filtros por stage e origin. Atualizada via Realtime.
- **/conversations/:id**: histórico de messages e dados do lead e do imóvel. Botões "Assumir conversa"/"Devolver para IA" e envio manual de resposta.
- **/leads**: tabela de leads com nome, @, WhatsApp, imóvel e status do handoff.
- **/handoffs**: envios à SDR com status. Inclui botão de reenviar quando houver falha.
- **/comments**: comentários recebidos, classificação de interesse e resposta pública enviada.
- **/properties**: imóveis sincronizados do CRM, somente leitura, com botão "Sincronizar agora".
- **/instagram-posts**: publicações e o imóvel vinculado. Permite corrigir o vínculo manualmente.
- **/settings**: conexão do Instagram, número e nome da SDR, liga/desliga do assistente, prompt/FAQ, template da resposta pública e dados do CRM.

## 5. Integrações externas

Todas são chamadas via Supabase Edge Functions.

- **Instagram Graph API / Messenger Platform (Meta)**
  - Usada para receber comentários e DMs (webhook) e responder comentários.
  - Envia private replies e DMs, e lista as publicações.
  - É o único canal de entrada, conforme você indicou: "somente no Instagram mesmo".
- **Anthropic: Claude Haiku 4.5**
  - Responde FAQs com base nos dados do CRM e extrai nome, telefone e imóvel por tool calling.
  - Classifica se o comentário demonstra interesse.
- **API do CRM da imobiliária**
  - Você disse que "já temos um crm que pode ser conectado via api do site".
  - É a fonte única de preços, disponibilidade e características, sincronizada em properties.
  - O lead não é gravado de volta no CRM.
- **Evolution API (WhatsApp)**
  - Envia à SDR a mensagem com nome, telefone e imóvel, exatamente como você pediu.
  - Plano Cloud (~R$50/mês), ou self-hosted gratuito.
- **Make (opcional)**
  - Só se no futuro você quiser plugar algo no-code, por exemplo uma planilha de leads.
  - Não é necessário no MVP.