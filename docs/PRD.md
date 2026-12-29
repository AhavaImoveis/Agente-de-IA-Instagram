# PRD — Atendente IA de Imóveis no Instagram

## 1. Contexto
O dono de uma imobiliária relata que perde "várias horas respondendo as pessoas no Instagram", tanto em comentários de interesse quanto em DMs. O Atendente IA de Imóveis no Instagram responde automaticamente comentários e DMs, usando os dados dos imóveis do CRM já existente. Em seguida, coleta nome e WhatsApp do interessado e envia esses dados à SDR pelo WhatsApp, junto com o imóvel de interesse. A construção usa Lovable + Supabase, porque não há time de TI declarado. A lógica fica em Supabase Edge Functions, com Claude Haiku 4.5 como modelo de IA.

## 2. Problema
O tempo do dono é consumido respondendo manualmente sempre as mesmas perguntas: preço, localização, disponibilidade e condições.

Os dados para responder essas perguntas já existem no CRM, "conectado via api do site".

A SDR só precisa de três informações para começar a qualificação: **nome, telefone (WhatsApp) e imóvel de interesse**. Hoje esse repasse é manual e lento, e há risco de leads esfriarem por demora na resposta.

O usuário deixou clara a prioridade: "a resposta automática já adianta bastante". O painel é secundário.

## 3. Objetivos
1. Reduzir em pelo menos 80% o tempo diário que o dono gasta respondendo comentários e DMs.
2. Responder automaticamente 95% das DMs e comentários de interesse em até 30 segundos, 24h por dia.
3. Coletar nome e WhatsApp válido de pelo menos 40% das conversas iniciadas.
4. Entregar à SDR 100% dos leads completos (nome, WhatsApp e imóvel) via WhatsApp, sem duplicidade.
5. Garantir que 100% das respostas sobre imóveis usem apenas dados do CRM, com zero preços ou disponibilidades inventados.

## 4. Personas

**Marina — Interessada (lead no Instagram)**
- **Dor:** comenta "quero saber o valor" e demora horas para ter resposta.
- **Objetivo:** saber preço e condições rapidamente e falar com uma especialista.
- **Citação:** "Só quero saber se ainda está disponível e quanto custa."

**Juliana — SDR**
- **Dor:** recebe leads incompletos ou atrasados e perde tempo descobrindo qual imóvel interessa.
- **Objetivo:** receber no WhatsApp nome, telefone e imóvel prontos para qualificar.
- **Citação:** "Me manda nome, WhatsApp e o imóvel que eu cuido do resto."

**Ricardo — Dono do negócio**
- **Dor:** perde várias horas por dia respondendo Instagram.
- **Objetivo:** automatizar o atendimento e, opcionalmente, acompanhar as conversas em um painel.
- **Citação:** "O painel próprio seria bom, mas a resposta automática já adianta bastante o meu trabalho."

## 5. Requisitos funcionais

### Interessado
- **RF-01:** O sistema deve permitir que o Interessado comente em uma publicação de imóvel e tenha o comentário classificado como interesse ou não.
- **RF-02:** O sistema deve permitir que o Interessado receba uma resposta pública curta ao comentário de interesse, sem pedido de dados pessoais.
- **RF-03:** O sistema deve permitir que o Interessado receba uma DM (private reply) dando continuidade ao atendimento iniciado no comentário.
- **RF-04:** O sistema deve permitir que o Interessado envie DMs e receba respostas automáticas a qualquer hora.
- **RF-05:** O sistema deve permitir que o Interessado faça perguntas frequentes (preço, localização, metragem, disponibilidade, condições) e receba respostas baseadas apenas nos dados sincronizados do CRM.
- **RF-06:** O sistema deve permitir que o Interessado tenha o imóvel de interesse identificado pela publicação comentada ou confirme qual é o imóvel quando o contato vier direto por DM.
- **RF-07:** O sistema deve permitir que o Interessado informe nome e WhatsApp quando solicitado. O nome pode vir do perfil do Instagram, quando disponível.
- **RF-08:** O sistema deve permitir que o Interessado corrija o número de WhatsApp quando o formato for inválido.
- **RF-09:** O sistema deve permitir que o Interessado receba a resposta de que a SDR esclarecerá quando o assistente não souber responder, seguida do pedido do WhatsApp.
- **RF-10:** O sistema deve permitir que o Interessado receba confirmação de que a SDR entrará em contato pelo WhatsApp.

### SDR
- **RF-11:** O sistema deve permitir que a SDR receba no WhatsApp, via Evolution API, uma mensagem com nome, telefone (WhatsApp) e imóvel de interesse do lead. O envio só ocorre com os três dados completos.
- **RF-12:** O sistema deve permitir que a SDR não receba envios duplicados do mesmo lead para o mesmo imóvel.
- **RF-13:** O sistema deve permitir que a SDR receba reenvios automáticos de leads cujo envio falhou.

### Dono do negócio
- **RF-14:** O sistema deve permitir que o Dono ative ou desative o assistente na conta do Instagram.
- **RF-15:** O sistema deve permitir que o Dono configure o número e o nome da SDR, o prompt/FAQ e o template de resposta pública.
- **RF-16:** O sistema deve permitir que o Dono mantenha os imóveis no CRM existente, com sincronização automática a cada 30 minutos e sob demanda.
- **RF-17:** O sistema deve permitir que o Dono corrija o vínculo entre publicação e imóvel.
- **RF-18:** O sistema deve permitir que o Dono visualize, no painel (fase 2), conversas, leads coletados e status dos envios à SDR.
- **RF-19:** O sistema deve permitir que o Dono assuma manualmente uma conversa, responda pela DM e a devolva à IA.
- **RF-20:** O sistema deve permitir que o Dono solicite o reenvio manual de um lead com falha para a SDR.

## 6. Requisitos não-funcionais

**Performance**
- Resposta da IA na DM em até 30s (p95), com Claude Haiku 4.5 escolhido pela baixa latência.
- Webhook confirmado à Meta em menos de 5s.

**Disponibilidade**
- Atendimento 24/7.
- Idempotência de eventos via webhook_events.
- Retry de envios à SDR a cada 10 min, até 5 tentativas.
- Renovação semanal do token do Instagram.

**Segurança**
- Supabase Auth apenas para o Dono.
- RLS em todas as tabelas, com política base owner_id = auth.uid().
- Validação da assinatura X-Hub-Signature-256 no webhook.
- Tokens e chaves (Instagram, CRM, Anthropic, Evolution) guardados no Vault ou em secrets das Edge Functions, nunca expostos ao frontend.

**LGPD**
- Nome, @ e telefone são dados pessoais. São coletados com finalidade explícita: contato da SDR.
- O telefone nunca é solicitado publicamente.
- Acesso aos dados restrito ao Dono.
- Possibilidade de exclusão dos dados sob solicitação do titular.
- Não há envio dos dados a terceiros além da SDR.

**Custo**
- Supabase Free no início, com migração para o Pro (R$125/mês) quando necessário.
- Lovable Pro: R$95/mês.
- Evolution API: Cloud ~R$50/mês ou self-hosted gratuito.

## 7. Métricas de sucesso
1. **Tempo de resposta:** 95% das DMs e comentários de interesse respondidos automaticamente em até 30s.
2. **Coleta de contato:** pelo menos 40% das conversas resultam em nome e WhatsApp válido coletados.
3. **Qualidade do repasse:** 100% dos handoffs à SDR contêm nome, WhatsApp e imóvel, com 0 duplicados e taxa de falha final abaixo de 1%.
4. **Fidelidade aos dados:** 0 respostas com preço ou disponibilidade divergentes do CRM em auditoria amostral mensal.
5. **Tempo do dono:** redução de pelo menos 80% nas horas diárias gastas respondendo o Instagram, conforme autorrelato após 30 dias.

## 8. Fora de escopo
- Outros canais de entrada além do Instagram, como WhatsApp de entrada ou site ("somente no Instagram mesmo").
- Qualificação, negociação ou agendamento de visitas pela IA. Essas atividades são exclusivas da SDR.
- Gravação automática do lead de volta no CRM.
- Rodízio entre várias SDRs. Nesta versão há uma única SDR.
- Integração com Calendly/Cal.com ou ferramentas de agenda.
- Painel completo no MVP: ele é fase 2, já que a resposta automática é a prioridade.