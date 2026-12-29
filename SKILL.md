# SKILL.md — Atendente IA de Imóveis no Instagram

Guia operacional para a IA de desenvolvimento (Lovable) construir o **Atendente IA de Imóveis no Instagram**: responde comentários e DMs com dados do CRM da imobiliária, coleta nome + WhatsApp do interessado e envia à SDR via WhatsApp a mensagem com **Nome, Telefone (WhatsApp) e Imóvel de interesse**. Estas regras são obrigatórias para este projeto.

## Convenções

- **Caminho de build:** Lovable + Supabase. O dono não tem time de TI e disse que "a resposta automática já adianta bastante"; por isso toda a lógica crítica vive em Supabase Edge Functions e funciona sem o painel. O painel (React + Tailwind + shadcn/ui gerado pelo Lovable) é fase 2.
- **Backend:** Supabase sempre — Postgres (RLS), Auth (apenas o Dono do negócio faz login), Storage, Edge Functions (Deno), Realtime (atualização das conversas no painel) e Cron/pg_cron (sincronização de imóveis do CRM, limpeza de `webhook_events`).
- **Banco:** inglês, snake_case, plural. Tabelas oficiais (só estas 9): `settings`, `properties`, `instagram_posts`, `leads`, `instagram_comments`, `conversations`, `messages`, `sdr_handoffs`, `webhook_events`. Toda tabela tem `id`, `created_at`, `updated_at` e RLS habilitado.
- **Edge Functions:** kebab-case, nomes exatamente como em docs/FUNCTIONS.md (ex.: `instagram-webhook`, `process-instagram-comment`, `process-instagram-message`, `ai-reply`, `send-instagram-message`, envio à SDR via Evolution API, sync do CRM).
- **Postgres functions:** snake_case (ex.: `normalize_br_phone`, `is_valid_br_phone`).
- **Rotas do painel:** kebab-case em português/inglês conforme docs/PAGINAS.md; não criar rotas fora dele.
- **IA:** Claude Haiku 4.5 (latência baixa para DM) chamado só dentro de `ai-reply`. Chaves (Anthropic, Meta/Instagram, Evolution API, CRM) só em Supabase Secrets.
- **Funções internas** exigem `Authorization: Bearer <SERVICE_ROLE_KEY>`; nunca expor essa chave no frontend.
- **Telefone:** sempre normalizado em E.164 BR via `normalize_br_phone` antes de salvar em `leads`.

## Ordem de implementação recomendada

1. **Fase 1 — Fundação (docs/PLANO.md):** rodar `db/schemas.sql` no SQL Editor; confirmar RLS nas 9 tabelas; criar `normalize_br_phone` e `is_valid_br_phone`; conectar o projeto Lovable ao Supabase; login do Dono via Supabase Auth; layout base.
2. **Configuração:** linha única em `settings` (Instagram Business Account, WhatsApp da SDR, `system_prompt`, `public_comment_reply_template`, `assistant_enabled`).
3. **Sincronização do CRM:** Edge Function que lê a API do CRM do site e popula `properties` + agendamento pg_cron. Sem imóveis no banco a IA não responde FAQs corretamente — fazer antes da IA.
4. **Recepção do Instagram:** `instagram-webhook` (verificação Meta, assinatura, grava em `webhook_events`, responde 200 rápido e despacha).
5. **Comentários:** `process-instagram-comment` → resposta pública pelo template + abre DM; vincula a `instagram_posts` → imóvel.
6. **DMs + IA:** `process-instagram-message` → `ai-reply` (FAQ com dados de `properties`, identificar imóvel, pedir nome e WhatsApp) → `send-instagram-message`; persistir em `messages`/`conversations`.
7. **Handoff à SDR:** ao ter nome + WhatsApp válido + imóvel, criar `sdr_handoffs` (idempotente) e enviar via Evolution API a mensagem com Nome, Telefone e Imóvel.
8. **Fase 2 — Painel (docs/PAGINAS.md):** conversas/leads com Realtime, assumir conversa manualmente (pausa a IA), tela de configurações.
9. **Polimento:** retries, logs de erro, estados vazio/erro/loading, revisão de textos do prompt.

## Como usar cada documento durante o desenvolvimento

- **docs/PRD.md:** no início de cada fase e sempre que surgir dúvida de escopo (ex.: "devo adicionar WhatsApp como canal de entrada?" — não, só Instagram).
- **docs/PRS.md:** antes de codar qualquer Edge Function, ler os RS correspondentes (ex.: RS-01 sobre resposta rápida do webhook) e os RFs RF-01 a RF-10.
- **db/schemas.sql:** antes de qualquer query, insert ou tela — é a fonte única de colunas e tipos. Nunca alterar sem atualizar DEPARA.
- **docs/PLANO.md:** para saber em que fase está e qual o entregável esperado; não pular para o painel antes do fluxo Instagram → SDR funcionar.
- **docs/FUNCTIONS.md:** antes de criar/editar cada Edge Function, RPC, trigger ou cron — usar exatamente nomes, payloads, secrets e header de autorização descritos.
- **docs/PAGINAS.md:** antes de codar uma página, reler a seção dela (dados, ações, estados). Lembrar: só o Dono acessa.
- **docs/DEPARA.md:** antes de criar tabela, coluna, função ou página nova, conferir se já existe; após qualquer mudança, verificar que tabela → function → página continuam consistentes.
- **docs/ESTRUTURA.md / docs/PROCESSO.md (se presentes):** para nomes oficiais, papéis (Dono, Interessado, SDR) e regras de negócio do fluxo de atendimento.

## Gates de qualidade

- [ ] RLS habilitado em toda tabela; políticas restringem leitura ao `owner_id` do Dono autenticado.
- [ ] Nenhuma secret no código do frontend; service role só em Edge Functions.
- [ ] `instagram-webhook` valida assinatura da Meta, responde 200 rápido e é idempotente (não processa o mesmo evento duas vezes via `webhook_events`).
- [ ] Comentário de interesse gera resposta pública + DM; não responde comentários do próprio perfil.
- [ ] IA responde FAQs apenas com dados de `properties` (sem inventar preço/disponibilidade); se não souber, pede o contato e encaminha à SDR.
- [ ] WhatsApp do lead passa por `is_valid_br_phone`; inválido → IA pede de novo.
- [ ] Mensagem à SDR contém obrigatoriamente Nome, Telefone (WhatsApp) e Imóvel; um único `sdr_handoffs` por lead/imóvel.
- [ ] `assistant_enabled = false` ou conversa assumida manualmente → IA não responde.
- [ ] Páginas com estados loading, vazio e erro; Realtime funcionando nas conversas.
- [ ] Nomenclatura bate com docs/DEPARA.md e docs/FUNCTIONS.md.
- [ ] Teste ponta a ponta: comentário real → DM → coleta de dados → mensagem chega no WhatsApp da SDR.

## O que NÃO fazer

- Não usar outro banco (Firebase, MongoDB etc.) — só Supabase.
- Não criar tabelas fora das 9 de `db/schemas.sql` nem duplicar dados de imóveis fora de `properties`.
- Não pular RLS "por enquanto".
- Não chamar a API da Anthropic, Meta, Evolution ou CRM direto do frontend — sempre via Edge Functions.
- Não usar N8N nem Zapier; automações recorrentes ficam em pg_cron + Edge Functions.
- Não fazer a IA qualificar o lead nem agendar visitas — qualificação é da SDR; a IA só responde FAQ e coleta nome, WhatsApp e imóvel.
- Não adicionar canais além do Instagram (o dono pediu "somente no Instagram").
- Não criar login para SDR ou Interessado; só o Dono usa o painel.
- Não tornar o painel dependência do fluxo automático — o atendimento deve funcionar sem ele.
- Não processar o webhook de forma síncrona e lenta (a Meta reenvia e gera respostas duplicadas).
- Não trocar Claude Haiku 4.5 por modelo mais caro sem justificativa de qualidade.
- Não enviar à SDR lead sem telefone validado ou sem imóvel identificado.