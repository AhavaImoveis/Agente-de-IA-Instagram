# Atendente IA de Imóveis no Instagram

## Sobre o projeto
O **Atendente IA de Imóveis no Instagram** acaba com as "várias horas respondendo as pessoas no Instagram": ele responde automaticamente comentários de interesse e DMs usando os dados dos imóveis vindos do CRM da imobiliária (via API do site), tira dúvidas frequentes, identifica o imóvel de interesse, pede o nome e o WhatsApp do interessado e envia para a SDR, pelo WhatsApp (Evolution API), uma mensagem com **nome, telefone e imóvel**. A SDR faz a qualificação. Toda a lógica roda no Supabase (Postgres com RLS, Edge Functions, Cron) com Claude Haiku 4.5 para respostas rápidas e baratas. O painel de conversas/leads é opcional (fase 2), porque, nas suas palavras, "a resposta automática já adianta bastante". O caminho recomendado é **Lovable + Supabase**, já que não há time de TI declarado.

## Antes de tudo
> ⚠️ **LEIA `SKILL.md` ANTES DE ESCREVER QUALQUER CÓDIGO, TABELA OU PROMPT.**
> Ele é o guia operacional de como construir o Atendente IA de Imóveis no Instagram: ordem de construção, convenções de nomes, regras de segurança (RLS, service role só nas Edge Functions) e o que **não** fazer. Só depois siga para os demais documentos.

## Mapa de arquivos
| Arquivo | O que contém | Quando consultar |
|---|---|---|
| `SKILL.md` | Guia operacional de construção deste sistema | Primeiro de tudo, e sempre que houver dúvida de padrão |
| `docs/PROCESSO.md` | Fluxo ponta a ponta: comentário/DM → IA → coleta de WhatsApp → envio à SDR | Para entender o comportamento esperado antes de codar |
| `docs/ESTRUTURA.md` | Nomes canônicos de tabelas, functions e páginas | Ao criar ou nomear qualquer artefato (nomes devem ser idênticos) |
| `docs/PRD.md` | Contexto, objetivos, personas (Dono, Interessado, SDR) e escopo | Para decisões de produto e prioridade |
| `docs/PRS.md` | Requisitos de sistema (RF-01 a RF-10, RS-xx) | Ao implementar e testar cada requisito |
| `db/schemas.sql` | Script SQL das 9 tabelas com RLS | Na fundação, rodar no SQL Editor do Supabase |
| `docs/PLANO.md` | Fases de desenvolvimento e entregáveis | Para saber o que construir agora e o que fica para depois |
| `docs/FUNCTIONS.md` | Edge Functions (instagram-webhook, ai-reply, envio à SDR etc.), RPCs, triggers e pg_cron | Ao implementar o backend e integrações (Instagram, CRM, Evolution API, Claude) |
| `docs/PAGINAS.md` | Páginas do painel (fase 2) em React/shadcn | Ao montar o frontend no Lovable |
| `docs/DEPARA.md` | Matriz tabela ↔ functions ↔ páginas | Para checar impacto de qualquer mudança |

## Primeiros passos no Lovable
1. Crie um novo projeto em **lovable.dev** chamado *Atendente IA de Imóveis no Instagram* (plano Free basta para começar; Pro R$95/mês se precisar de mais créditos).
2. Em **Integrations → Supabase**, conecte/crie o projeto Supabase (Free cobre o volume inicial).
3. No painel do Supabase, abra **SQL Editor**, cole o conteúdo de `db/schemas.sql` e execute. Confirme as 9 tabelas com RLS ativo.
4. Cadastre os secrets das Edge Functions (Supabase → Edge Functions → Secrets): `ANTHROPIC_API_KEY`, token da Meta/Instagram, URL/chave da Evolution API, credenciais da API do CRM.
5. Envie os arquivos do pacote ao projeto e cole o prompt inicial:
   > "Leia primeiro SKILL.md, depois docs/PROCESSO.md, docs/ESTRUTURA.md, docs/PRD.md e docs/PLANO.md. O banco já foi criado com db/schemas.sql — não recrie tabelas. Implemente a Fase 1 do PLANO.md: login do dono e layout base, depois as Edge Functions descritas em docs/FUNCTIONS.md, seguindo os nomes de docs/ESTRUTURA.md e a matriz de docs/DEPARA.md."
6. Configure o webhook da Meta apontando para a Edge Function `instagram-webhook` e teste com um comentário real.

## Primeiros passos no Claude Code
1. Crie a pasta do repositório, copie todo o pacote para ela e rode `git init`.
2. Instale a Supabase CLI e rode `supabase login`, `supabase init` e `supabase link --project-ref <SEU_REF>`.
3. Crie `.env` local (fora do git) e configure os secrets: `supabase secrets set ANTHROPIC_API_KEY=... EVOLUTION_API_URL=... EVOLUTION_API_KEY=... META_ACCESS_TOKEN=... CRM_API_URL=...`.
4. Aplique o banco: copie `db/schemas.sql` para `supabase/migrations/<timestamp>_init.sql` e rode `supabase db push` (ou execute no SQL Editor).
5. Inicie o Claude Code na raiz (`claude`) e diga: "Leia SKILL.md antes de qualquer coisa. Depois siga docs/PLANO.md fase a fase, usando docs/FUNCTIONS.md para as Edge Functions e os nomes exatos de docs/ESTRUTURA.md."
6. Publique as funções com `supabase functions deploy` e registre a URL de `instagram-webhook` no app da Meta.