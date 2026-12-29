# Functions — Atendente IA de Imóveis no Instagram

Este documento detalha o backend Supabase do **Atendente IA de Imóveis no Instagram**. Ele cobre as Edge Functions (Deno), as Postgres Functions (RPC, triggers) e os agendamentos pg_cron.

O painel é construído no **Lovable**. Você não citou time de TI e disse que "a resposta automática já adianta bastante". Por isso toda a lógica crítica (Instagram → IA → WhatsApp da SDR) vive no Supabase e funciona mesmo sem o painel.

**Convenções**
- Edge Functions internas exigem o header `Authorization: Bearer <SERVICE_ROLE_KEY>`. Esse header só é usado entre functions.
- Functions chamadas pelo painel exigem JWT do dono (usuário logado). O `owner_id` é sempre derivado de `auth.uid()`.
- **Secrets:**
  - `META_APP_SECRET`
  - `META_VERIFY_TOKEN`
  - `ANTHROPIC_API_KEY`
  - `EVOLUTION_API_URL`
  - `EVOLUTION_API_KEY`
  - `EVOLUTION_INSTANCE`
  - a chave do CRM, com o nome definido em `settings.crm_api_key_secret_name`
- **Modelo de IA:** Claude Haiku 4.5 (US$0.80/Mtok in, US$4/Mtok out), escolhido pela latência mínima na DM.
- Itens marcados com **[EXTENSÃO]** não estavam na ESTRUTURA. Foram adicionados para cobrir regras do PROCESSO.

---

## Edge Functions

### instagram-webhook
**Propósito:** é o endpoint público que recebe os webhooks da Meta. Ele faz a verificação do webhook, valida a assinatura, registra o evento de forma idempotente e roteia para o processador correto.

**Autenticação:** webhook com HMAC.
- O GET valida `hub.verify_token == META_VERIFY_TOKEN`.
- O POST valida o header `X-Hub-Signature-256` (HMAC-SHA256 do body cru com `META_APP_SECRET`). Se a assinatura for inválida, retorna **401**.
- A function é deployada com `--no-verify-jwt`.

**Input:**
- GET: `?hub.mode=subscribe&hub.verify_token=...&hub.challenge=...`
- POST: payload Meta `object: 'instagram'`, com `entry[].messaging[]` (DMs) e `entry[].changes[]` com `field: 'comments'`.

```json
{ "object": "instagram", "entry": [{ "id": "<ig_business_account_id>", "time": 0, "messaging": [{ "sender": {"id":"IGSID"}, "recipient": {"id":"..."}, "message": {"mid":"...","text":"Qual o valor?"} }], "changes": [{ "field": "comments", "value": { "id":"<comment_id>", "text":"quero saber o valor", "from":{"id":"...","username":"..."}, "media":{"id":"<media_id>"} } }] }] }
```

**Output:**
- GET: `hub.challenge` em texto puro (200).
- POST: `200 { "received": n }`. A resposta é rápida, e o processamento segue via `EdgeRuntime.waitUntil`.

**Regras e validações:**
- **Idempotência:** insere em `webhook_events` com `unique(source, external_id)`. O `external_id` é `mid` para mensagens e `comment_id` para comentários. Em caso de conflito, o evento é ignorado, porque a Meta reenvia eventos.
- Resolve o dono por `settings.instagram_business_account_id = entry.id`. Se não encontrar, marca o evento com `error='unknown_account'`.
- Se `settings.assistant_enabled = false`, apenas registra o evento e não processa.
- Ignora echoes (`message.is_echo = true`) e mensagens enviadas pela própria conta. Exceção: echoes de mensagens enviadas manualmente pelo app do Instagram são gravados como `sender_type='human'`.
- Ignora comentários feitos pela própria conta, para evitar loop de resposta.
- Roteamento:
  - `messaging` → `process-instagram-message`
  - `comments` → `process-instagram-comment`
  - Demais eventos → `event_type='other'`
- Ao final, marca `processed=true` ou grava `error`.

---

### process-instagram-comment
**Propósito:** trata um comentário em publicação. Classifica se há interesse, responde publicamente sem pedir dados pessoais e continua o atendimento na DM via private reply.

**Autenticação:** interna (service_role).

**Input:**
```json
{ "webhook_event_id": "uuid", "owner_id": "uuid", "ig_comment_id": "string", "ig_media_id": "string", "text": "string", "from": { "id": "IGSID", "username": "string" } }
```

**Output:**
```json
{ "comment_id": "uuid", "is_interest": true, "status": "replied|ignored|failed", "conversation_id": "uuid|null" }
```

**Regras e validações:**
1. Insere em `instagram_comments` usando `unique(ig_comment_id)`. Se o comentário já tiver `status <> 'received'`, encerra a execução (idempotente).
2. Chama `upsert_lead_from_instagram(owner, from.id, from.username, null)`.
3. Localiza `instagram_posts` por `ig_media_id` e obtém o `property_id`. Se o post não estiver mapeado, chama `sync-instagram-posts` para aquela mídia (best effort).
4. Classifica o interesse com Claude Haiku 4.5, com prompt curto e saída `{is_interest:boolean}`.
   - Se `false` (elogio, marcação de amigo, spam), define `status='ignored'` e encerra.
5. Se houver interesse, responde publicamente com `settings.public_comment_reply_template`.
   - **Regra:** nunca pedir telefone nem dados pessoais no comentário público.
6. Envia private reply (`POST /{ig_user}/messages` com `recipient.comment_id`), com uma saudação e a menção ao imóvel identificado.
   - Grava `private_reply_sent_at`.
   - A Meta permite 1 private reply por comentário, dentro de 7 dias.
7. Cria ou reaproveita a `conversation` do lead:
   - `origin='comment'`, `origin_comment_id`
   - `property_id` do post
   - `stage='collecting_name'` se já houver imóvel; caso contrário, `'collecting_property'`
8. Grava a mensagem outbound em `messages` (`sender_type='ai'`).
9. Em caso de falha na Graph API, define `status='failed'` e grava o erro em `webhook_events.error`.

---

### process-instagram-message
**Propósito:** registra cada DM recebida e decide se a IA responde ou se a conversa está com o dono (modo humano).

**Autenticação:** interna (service_role).

**Input:**
```json
{ "webhook_event_id": "uuid", "owner_id": "uuid", "ig_user_id": "IGSID", "ig_message_id": "mid", "text": "string", "attachments": [] }
```

**Output:**
```json
{ "conversation_id": "uuid", "message_id": "uuid", "ai_triggered": true }
```

**Regras e validações:**
- Busca username e nome do perfil via Graph API (`GET /{IGSID}?fields=name,username`) e chama `upsert_lead_from_instagram`. Isso atende a suposição de que o nome vem do perfil ou é perguntado na conversa.
- Reaproveita a conversa aberta do lead, ou seja, com stage diferente de `closed`. Se não houver, cria uma com `origin='dm'` e `stage='answering'`.
- Insere a mensagem em `messages` (`inbound`, `lead`). O `unique(ig_message_id)` impede duplicidade.
- Atualiza `conversations.last_message_at`, que alimenta o Realtime do painel.
- Mensagem sem texto (áudio, figurinha, imagem): grava o conteúdo como `[anexo]`, e a IA pede para o lead escrever.
- Se `handling_mode='human'`, **apenas registra** a mensagem, sem resposta automática.
- Se a conversa já está em `handed_off` com o mesmo imóvel, a IA continua respondendo FAQ, mas não dispara um novo handoff.
- **Debounce:** se o lead mandar várias mensagens seguidas, espera cerca de 4s e chama `ai-reply` uma única vez, com todas as mensagens.

---

### ai-reply
**Propósito:** gera a resposta da IA na DM com Claude Haiku 4.5. Responde FAQs só com dados do CRM, conduz a coleta de imóvel, nome e WhatsApp, e dispara o envio à SDR.

**Autenticação:** interna (service_role).

**Input:**
```json
{ "conversation_id": "uuid" }
```

**Output:**
```json
{ "reply": "string", "stage": "answering|collecting_property|collecting_name|collecting_phone|handed_off", "handoff_triggered": false, "tokens_in": 0, "tokens_out": 0 }
```

**Contexto montado:**
- `settings.system_prompt`, com tom de voz e FAQ geral.
- Os dados do imóvel da conversa vindos de `properties`.
- As últimas 20 mensagens.
- Os dados já coletados do lead.
- O stage atual.

**Tools expostas ao modelo:**

| Tool | Input | Efeito |
|---|---|---|
| `search_properties` | `{query, neighborhood?, max_price?, bedrooms?, transaction_type?}` | Busca em `properties` com `availability_status='available'`. Retorna até 5 imóveis. |
| `set_property` | `{property_id}` | Grava `conversations.property_id`. |
| `set_lead_name` | `{full_name}` | Atualiza `leads.full_name`. |
| `set_lead_phone` | `{phone}` | Normaliza com `normalize_br_phone`. Se o resultado for null, retorna `{valid:false}` ao modelo, que pede a correção. |

**Regras de negócio aplicadas** (no prompt e garantidas no código):
- **Só dados do CRM:** preço, disponibilidade e características vêm apenas de `properties` e da tool. O prompt proíbe inventar informações.
  - Imóveis `sold`, `rented` ou `reserved` são informados como indisponíveis, e a IA oferece buscar similares.
- **Não qualifica nem negocia:** perguntas sobre desconto, proposta ou visita são respondidas com "a especialista vai tratar isso com você".
- **Não sabe responder:** a IA diz que a SDR esclarecerá e segue pedindo o WhatsApp.
- **Objetivo final:** toda resposta conduz à coleta do WhatsApp. O stage avança na ordem `collecting_property` → `collecting_name` → `collecting_phone`.
- **Disparo do handoff:** após as tools, se `can_handoff(conversation_id)` retornar true:
  - chama `send-sdr-handoff`;
  - define `stage='handed_off'`.
- **Envio e registro:** a resposta é enviada via `send-instagram-message`. Os campos `ai_model`, `tokens_in` e `tokens_out` são gravados em `messages`.
- **Proteções:**
  - Se `handling_mode` virou `human` durante a geração, descarta a resposta.
  - Limite de 3 rodadas de tool calling.
  - Timeout de 25s, com fallback para a mensagem "Já te respondo! Pode me passar seu WhatsApp?".

---

### send-instagram-message
**Propósito:** envia uma DM pela Instagram Graph API e registra a mensagem em `messages`.

**Autenticação:**
- Interna (service_role), quando chamada por `ai-reply`, `send-sdr-handoff` e `process-instagram-comment`.
- **Usuário logado (dono)**, quando chamada pelo painel para resposta manual. Nesse caso, valida o JWT e confere `conversation.owner_id = auth.uid()`.

**Input:**
```json
{ "conversation_id": "uuid", "content": "string", "sender_type": "ai|human", "ai_model": "string?", "tokens_in": 0, "tokens_out": 0 }
```

**Output:**
```json
{ "message_id": "uuid", "ig_message_id": "string" }
```

**Regras e validações:**
- `content` deve ter entre 1 e 1000 caracteres. Textos maiores são quebrados em várias mensagens.
- Usa o token da conta, lido do Vault, que nunca vai ao client.
- **Janela de 24h da Meta:** só envia se a última mensagem inbound do lead tiver menos de 24h. Fora da janela, retorna `409 outside_messaging_window`.
- Quando o envio vem do painel (`sender_type='human'`), muda `handling_mode` para `human` automaticamente. Assim, a IA não atropela o dono.
- Em caso de erro da Graph API, retorna **502** com a mensagem da Meta e não grava em `messages`.

---

### send-sdr-handoff
**Propósito:** envia ao WhatsApp da SDR, via Evolution API, a mensagem com **nome, WhatsApp e imóvel** do lead e confirma ao interessado.

**Autenticação:** interna (service_role). Também é chamada por `retry-failed-handoffs` e pelo processamento de reenvio solicitado via `request_handoff_resend`.

**Input:**
```json
{ "conversation_id": "uuid" }
```
ou, no caso de reenvio:
```json
{ "handoff_id": "uuid" }
```

**Output:**
```json
{ "handoff_id": "uuid", "status": "sent|failed|duplicate", "evolution_message_id": "string|null" }
```

**Regras e validações:**
- **Regra dos três dados:** exige `can_handoff()` = true. Os três dados são:
  - `leads.full_name`;
  - `leads.whatsapp_phone` com `whatsapp_phone_valid=true`;
  - `conversations.property_id`.
  - Se faltar algum, retorna **422** e não envia.
- **Sem duplicidade:** insere em `sdr_handoffs` com `unique(lead_id, property_id)`.
  - Se já existir com status `sent`, retorna `duplicate`.
  - Se existir com status `pending` ou `failed`, reutiliza a linha.
- `property_label` = `title` + `reference_code` + `neighborhood`. Exemplo: "Apto 3q Jardins (REF 1234) – Jardins".
- `message_body` segue exatamente o formato:
  `Novo lead do Instagram 🏠\nNome: {lead_name}\nWhatsApp: {lead_whatsapp}\nImóvel: {property_label}`
  - Acrescenta o @ do Instagram como referência extra.
- Envia a mensagem com `POST {EVOLUTION_API_URL}/message/sendText/{EVOLUTION_INSTANCE}` para `settings.sdr_whatsapp`. Existe uma única SDR, conforme a suposição.
- **Em caso de sucesso:**
  - define `status='sent'`, `sent_at` e `evolution_message_id`;
  - envia ao lead a DM "Prontinho, {nome}! Nossa especialista vai te chamar no WhatsApp em breve 😊" via `send-instagram-message`.
- **Em caso de falha:** define `status='failed'`, incrementa `attempts` e grava `error`. A confirmação ao lead também é enviada, porque o retry cuida do reenvio.

---

### sync-crm-properties
**Propósito:** sincroniza os imóveis da API do CRM da imobiliária para a tabela `properties`, que é a fonte única das respostas da IA.

**Autenticação:**
- Cron (service_role).
- **Usuário logado (dono)**, pelo botão "Sincronizar agora" em /properties.

**Gatilho:** pg_cron a cada 30 minutos (`*/30 * * * *`) e botão manual.

**Input:**
```json
{ "owner_id": "uuid?", "full": false }
```
O cron itera todas as linhas de `settings`.

**Output:**
```json
{ "upserted": 0, "marked_unavailable": 0, "errors": [] }
```

**Regras e validações:**
- Chama `settings.crm_base_url` com a chave lida do secret `settings.crm_api_key_secret_name`. A paginação é feita até o fim.
- Mapeia os campos do CRM para as colunas de `properties`. O original fica em `raw_data`.
- Faz upsert por `(owner_id, crm_property_id)` e atualiza `synced_at`.
- Imóveis que sumiram do CRM recebem `availability_status='sold'`. O tipo final é definido pelo `transaction_type`: `rented` para locação. Esses imóveis não são apagados, para preservar handoffs antigos.
- Se o CRM estiver indisponível, mantém o cache atual e retorna o erro, sem zerar dados.
- Após o sync, tenta remapear `instagram_posts` sem `property_id`, de forma leve.

---

### sync-instagram-posts
**Propósito:** lista as publicações da conta e vincula cada uma ao imóvel correspondente, para identificar o imóvel a partir de um comentário.

**Autenticação:**
- Cron (service_role).
- Usuário logado (dono), pelo botão manual.
- Interna, quando chamada por `process-instagram-comment` para uma mídia específica.

**Gatilho:** pg_cron diário (`0 6 * * *`) e botão manual.

**Input:**
```json
{ "owner_id": "uuid?", "ig_media_id": "string?" }
```

**Output:**
```json
{ "posts_upserted": 0, "auto_mapped": 0, "unmapped": 0 }
```

**Regras e validações:**
- Busca as mídias com `GET /{ig_business_account_id}/media?fields=id,caption,permalink`, paginando.
- Faz upsert por `ig_media_id`.
- **Mapeamento automático**, em ordem de prioridade:
  1. `reference_code` encontrado na legenda (match exato, case-insensitive);
  2. match de título ou bairro com alta similaridade.
  - Se houver ambiguidade, deixa `property_id` null para revisão manual em /instagram-posts.
- **Nunca sobrescreve** vínculos com `mapping_source='manual'`.

---

### retry-failed-handoffs
**Propósito:** reenvia automaticamente os envios à SDR que falharam, garantindo que nenhum lead se perca.

**Autenticação:** cron (service_role).

**Gatilho:** pg_cron a cada 10 minutos (`*/10 * * * *`).

**Input:** `{}`

**Output:**
```json
{ "retried": 0, "sent": 0, "still_failed": 0 }
```

**Regras e validações:**
- Seleciona `sdr_handoffs` em dois casos:
  - `status='failed'` com `attempts < 5`;
  - `status='pending'` criados há mais de 2 minutos. Isso inclui os reenvios solicitados pelo dono.
- **Backoff:** só tenta de novo se `now() - created_at` for maior que `attempts * 10 min`.
- Para cada handoff, chama `send-sdr-handoff {handoff_id}`.
- Após 5 tentativas, o handoff fica como `failed` definitivo e aparece com destaque em /handoffs e no dashboard.

---

### refresh-instagram-token
**Propósito:** renova o token long-lived do Instagram antes que expire (cerca de 60 dias), evitando que o assistente pare de responder.

**Autenticação:** cron (service_role).

**Gatilho:** pg_cron semanal (`0 3 * * 1`).

**Input:** `{}`

**Output:**
```json
{ "refreshed": 0, "failed": [] }
```

**Regras e validações:**
- Chama o endpoint de refresh da Meta para o long-lived token e grava o novo token no Vault, atualizando a referência em `settings`.
- Se o refresh falhar, por exemplo porque o token foi revogado:
  - registra o erro;
  - envia um aviso ao dono. **[EXTENSÃO]** O aviso vai pelo mesmo canal Evolution, para o WhatsApp da SDR ou do dono, e um banner aparece em /settings.

---

### connect-instagram **[EXTENSÃO]**
**Propósito:** conclui o OAuth da Meta a partir de /settings. Troca o code por um token long-lived, grava esse token no Vault e preenche `instagram_business_account_id` e `instagram_page_id`.

**Por que foi adicionada:** a ESTRUTURA guarda o token apenas no Vault e nunca no client. Por isso o painel precisa de uma function server-side para fazer a conexão.

**Autenticação:** usuário logado (dono).

**Input:**
```json
{ "code": "string", "redirect_uri": "string" }
```

**Output:**
```json
{ "instagram_business_account_id": "string", "username": "string" }
```

**Regras e validações:**
- Valida que a conta é Business ou Creator.
- Assina os webhooks `messages` e `comments` da conta.
- Faz upsert em `settings`, respeitando `unique(owner_id)`.

---

## Postgres Functions (RPC/triggers)

### normalize_br_phone(input text) returns text
- **Tipo:** função utilitária (IMMUTABLE). Pode ser chamada via RPC e é usada por outras functions.
- **Propósito:** normalizar o WhatsApp informado pelo lead para o formato E.164 `+55DDD9XXXXXXXX`.
- **Input/Output:** recebe um texto livre (ex.: "(11) 98888-7777", "11988887777", "+55 11 9 8888 7777") e retorna um texto em E.164, ou `null`.
- **Regras:**
  - Remove tudo que não é dígito e retira o prefixo `55` quando houver mais de 11 dígitos.
  - Exige um DDD válido, entre 11 e 99, sem começar com 0.
  - Celular com 11 dígitos precisa ter o 9 após o DDD.
  - Número com 10 dígitos que começa com 6–9 recebe o 9 inserido.
  - Números fixos (começando com 2–5) retornam `null`, porque é preciso um WhatsApp.
- **Quando dispara:** chamada pela tool `set_lead_phone` em `ai-reply` e por `is_valid_br_whatsapp`.

### is_valid_br_whatsapp(input text) returns boolean
- **Tipo:** função utilitária (IMMUTABLE).
- **Propósito:** validar o formato do WhatsApp. Atende à regra de que um número inválido leva o assistente a pedir correção.
- **Input/Output:** recebe `text` e retorna `normalize_br_phone(input) is not null`.
- **Quando dispara:** pela trigger `normalize_lead_phone` e dentro de `can_handoff`.

### upsert_lead_from_instagram(p_owner uuid, p_ig_user_id text, p_username text, p_name text) returns uuid
- **Tipo:** função `SECURITY DEFINER`, executável somente por service_role.
- **Propósito:** criar ou atualizar o lead a partir do IGSID.
- **Input/Output:** recebe os parâmetros acima e retorna o `leads.id`.
- **Regras:**
  - `INSERT ... ON CONFLICT (owner_id, ig_user_id) DO UPDATE`.
  - Atualiza `ig_username` sempre.
  - Só preenche `full_name` se ainda estiver vazio. Assim, um nome informado na conversa ou corrigido pelo dono não é sobrescrito pelo nome do perfil.
- **Quando dispara:** em `process-instagram-comment` e `process-instagram-message`.

### can_handoff(p_conversation_id uuid) returns boolean
- **Tipo:** função STABLE, executável por service_role.
- **Propósito:** aplicar a regra de que o lead só vai à SDR com nome, WhatsApp e imóvel completos, e sem duplicidade.
- **Input/Output:** recebe `uuid` e retorna `boolean`.
- **Regras:** retorna true somente se todas as condições forem verdadeiras:
  - `leads.full_name` não é vazio;
  - `leads.whatsapp_phone` não é null e `whatsapp_phone_valid = true`;
  - `conversations.property_id` não é null;
  - não existe `sdr_handoffs` com status `sent` para o mesmo `(lead_id, property_id)`.
- **Quando dispara:** em `ai-reply`, após as tools, e no início de `send-sdr-handoff`.

### get_dashboard_metrics(p_from timestamptz, p_to timestamptz)
- **Tipo:** RPC chamável pelo client (dono logado), `SECURITY INVOKER`, protegida pela RLS.
- **Propósito:** alimentar o /dashboard.
- **Output (jsonb):**
```json
{ "conversations": 0, "conversations_by_origin": {"comment":0,"dm":0}, "comments_received": 0, "comments_replied": 0, "leads_collected": 0, "handoffs_sent": 0, "handoffs_failed": 0, "ai_messages": 0, "assistant_enabled": true }
```
- **Regras:**
  - Filtra por `owner_id = auth.uid()` e pelo período informado.
  - `leads_collected` conta os leads com `whatsapp_phone_valid` criados ou atualizados no período.
  - `p_from` deve ser menor ou igual a `p_to`. Caso contrário, levanta uma exceção.
- **Quando dispara:** HTTP via `supabase.rpc('get_dashboard_metrics')` ao abrir ou filtrar o dashboard.

### request_handoff_resend(p_handoff_id uuid)
- **Tipo:** RPC chamável pelo client (dono), `SECURITY DEFINER`.
- **Propósito:** permitir que o dono peça o reenvio de um envio à SDR pelo botão em /handoffs.
- **Input/Output:** recebe `uuid` e retorna `void`.
- **Regras:**
  - Verifica que `sdr_handoffs.owner_id = auth.uid()`. Caso contrário, retorna 403.
  - Só permite reenvio se `status='failed'`.
  - Define `status='pending'`, `attempts=0` e `error=null`.
  - O envio efetivo é feito por `retry-failed-handoffs` em até 10 minutos. Para envio imediato, a trigger opcional `notify_handoff_pending` **[EXTENSÃO]** chama `send-sdr-handoff` via `pg_net`.
- **Quando dispara:** HTTP via RPC.

### set_conversation_mode(p_conversation_id uuid, p_mode text)
- **Tipo:** RPC chamável pelo client (dono), `SECURITY DEFINER`.
- **Propósito:** botões "Assumir conversa" e "Devolver para IA".
- **Input/Output:** `p_mode` aceita `'ai'` ou `'human'`. Retorna `void`.
- **Regras:**
  - Valida `p_mode` e o dono da conversa.
  - Ao devolver para a IA, se a conversa não estava `handed_off`, mantém o stage atual para a IA continuar a coleta de onde parou.
- **Quando dispara:** HTTP via RPC a partir de /conversations/:id.

### set_updated_at() — trigger
- **Tipo:** trigger de tabela `BEFORE UPDATE`.
- **Propósito:** manter `updated_at = now()`.
- **Quando dispara:** em todo UPDATE de `settings` e `leads`.

### normalize_lead_phone() — trigger **[EXTENSÃO]**
- **Tipo:** trigger de tabela `BEFORE INSERT OR UPDATE OF whatsapp_phone ON leads`.
- **Propósito:** garantir no banco a regra de WhatsApp válido, inclusive quando o dono corrige o telefone pelo painel.
- **Regras:**
  - `NEW.whatsapp_phone := coalesce(normalize_br_phone(NEW.whatsapp_phone), NEW.whatsapp_phone)`.
  - `NEW.whatsapp_phone_valid := is_valid_br_whatsapp(NEW.whatsapp_phone)`.

### touch_conversation_on_message() — trigger **[EXTENSÃO]**
- **Tipo:** trigger de tabela `AFTER INSERT ON messages`.
- **Propósito:** atualizar `conversations.last_message_at`, mantendo a ordenação e o Realtime de /conversations.

### Agendamentos pg_cron (resumo)
Todos os agendamentos chamam as Edge Functions via `pg_net.http_post`, com a service_role key guardada no Vault.

| Job | Frequência | Chama |
|---|---|---|
| `sync_crm_properties_job` | `*/30 * * * *` | sync-crm-properties |
| `sync_instagram_posts_job` | `0 6 * * *` (diário) | sync-instagram-posts |
| `retry_failed_handoffs_job` | `*/10 * * * *` | retry-failed-handoffs |
| `refresh_instagram_token_job` | `0 3 * * 1` (semanal) | refresh-instagram-token |
| `purge_webhook_events_job` **[EXTENSÃO]** | `0 4 * * 0` | SQL: apaga `webhook_events` processados há mais de 30 dias, para caber no Supabase Free (500MB) |

---

**Custos ligados a estas functions:**
- **Supabase Free:** o volume de webhooks e crons de uma imobiliária fica bem abaixo de 500K invocações por mês. Migrar para o Pro (R$125/mês) quando houver necessidade de backups e de evitar pausa por inatividade.
- **Evolution API:** Cloud (~R$50/mês), ou self-hosted gratuito.
- **Claude Haiku 4.5:** pago por uso (US$0.80/Mtok in, US$4/Mtok out).
- **Lovable:** Pro (R$95/mês), apenas para o painel opcional.