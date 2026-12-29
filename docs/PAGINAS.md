# Páginas do Frontend — Atendente IA de Imóveis no Instagram

Painel opcional (fase 2), gerado no **Lovable** (React + Tailwind + shadcn/ui) sobre **Supabase**. Você disse que "o painel próprio seria bom, mas a resposta automática já adianta bastante". Por isso o painel serve para acompanhar e corrigir o trabalho do assistente. Ele não é necessário para o assistente funcionar.

**Quem acessa:** somente o **Dono do negócio**, autenticado via Supabase Auth.
- O **Interessado** interage apenas pelo Instagram.
- A **SDR** recebe os leads apenas pelo WhatsApp.
- Nenhum dos dois tem login. Por isso não há diferença de tela por papel.
- A RLS (`owner_id = auth.uid()`) garante que o dono vê apenas os próprios dados.

**Navegação:** barra lateral com Dashboard, Conversas, Leads, Envios à SDR, Comentários, Imóveis, Publicações e Configurações. No topo fica um indicador fixo "Assistente ativo/pausado".

---

### Login
- **Rota:** `/login`
- **Propósito:** permitir que o dono entre no painel com email/senha ou magic link.
- **Seções da tela:**
  - Logo e título "Atendente IA de Imóveis".
  - Formulário com email e senha, botão "Entrar" e link "Esqueci minha senha".
  - Aba ou botão "Receber link mágico por email".
  - Mensagem de confirmação de envio do magic link.
- **Estados:**
  - **Vazio:** formulário em branco, com o botão desabilitado até o email ser válido.
  - **Carregando:** spinner no botão e campos bloqueados.
  - **Erro:**
    - Alerta "Email ou senha incorretos", ou "Não foi possível enviar o link, tente novamente".
    - Se o usuário já estiver logado, redireciona para `/dashboard`.
- **Permissões:**
  - Pública (não autenticada).
  - Apenas o Dono do negócio possui conta; Interessado e SDR não usam esta tela.

### Dashboard
- **Rota:** `/dashboard`
- **Propósito:** mostrar quanto trabalho o assistente tirou das suas mãos e quantos leads chegaram à SDR.
- **Seções da tela:**
  - Seletor de período (hoje, 7 dias, 30 dias, personalizado).
  - Cards de métricas via `get_dashboard_metrics`:
    - conversas atendidas;
    - comentários respondidos;
    - leads com WhatsApp coletado;
    - handoffs enviados à SDR;
    - handoffs com falha (com destaque em vermelho).
  - Badge de status do assistente (`assistant_enabled`), com link para `/settings`.
  - Lista "Últimos leads enviados à SDR": nome, WhatsApp, imóvel, horário e status.
  - Atalho "Conversas aguardando você": conversas com `handling_mode='human'`.
- **Estados:**
  - **Vazio:** "Ainda não houve interações no período. Assim que alguém comentar ou mandar DM, os números aparecem aqui." Os cards ficam zerados.
  - **Carregando:** skeletons nos cards e na lista.
  - **Erro:** alerta "Não foi possível carregar as métricas" com botão "Tentar novamente". A lista funciona de forma independente dos cards.
- **Permissões:** somente o Dono do negócio, autenticado.

### Conversas
- **Rota:** `/conversations`
- **Propósito:** listar todas as conversas de DM do Instagram em tempo real para acompanhar o atendimento da IA.
- **Seções da tela:**
  - Barra de filtros:
    - stage: respondendo, coletando imóvel, coletando nome, coletando telefone, enviado à SDR, encerrada;
    - origin: comentário ou DM;
    - modo: IA ou humano;
    - busca por @ ou nome.
  - Lista de conversas ordenada por `last_message_at`. Cada item mostra:
    - avatar e @ do lead;
    - prévia da última mensagem;
    - imóvel de interesse;
    - badge do stage e badge "IA" ou "Você assumiu";
    - horário.
  - Atualização via Supabase Realtime: novas conversas sobem ao topo com destaque.
- **Estados:**
  - **Vazio:** "Nenhuma conversa ainda. Quando alguém mandar DM ou comentar em um post de imóvel, a conversa aparece aqui."
  - **Vazio com filtros sem resultado:** "Nenhuma conversa com esses filtros" e botão "Limpar filtros".
  - **Carregando:** skeleton de 8 linhas.
  - **Erro:** alerta com "Tentar novamente". Se o Realtime cair, aparece o aviso "Atualização em tempo real pausada" com botão de recarregar.
- **Permissões:** somente o Dono do negócio.

### Detalhe da conversa
- **Rota:** `/conversations/:id`
- **Propósito:** ver o histórico completo de uma DM e, se necessário, assumir o atendimento no lugar da IA.
- **Seções da tela:**
  - **Cabeçalho:**
    - @ e nome do lead;
    - origem (comentário, com link para o post, ou DM);
    - stage atual.
  - **Timeline de mensagens:**
    - bolhas diferenciadas por `sender_type`: lead, IA (com ícone) e você (humano);
    - horário em cada mensagem;
    - atualização via Realtime.
  - **Painel lateral "Dados do lead":**
    - nome;
    - WhatsApp, com indicador válido/inválido;
    - imóvel de interesse (título, código, preço, link);
    - status do envio à SDR.
  - **Ações de controle:**
    - botões "Assumir conversa" e "Devolver para IA", via `set_conversation_mode`;
    - banner amarelo "Você está respondendo — a IA está pausada nesta conversa".
  - **Campo de resposta manual:**
    - habilitado somente em modo humano;
    - envia pela Edge Function `send-instagram-message`.
- **Estados:**
  - **Vazio:** "Esta conversa ainda não tem mensagens." Os dados do lead pendentes aparecem como "aguardando".
  - **Carregando:** skeleton da timeline e do painel lateral.
  - **Erro:**
    - "Conversa não encontrada", com voltar para `/conversations`.
    - Em falha de envio manual: toast "Mensagem não enviada pelo Instagram" e botão reenviar.
    - Lembrete: o Instagram só permite resposta até 24h após a última mensagem do lead.
- **Permissões:**
  - Somente o Dono do negócio.
  - Pela RLS, o dono só pode alterar `handling_mode`/`stage` e inserir mensagens com `sender_type='human'`.

### Leads
- **Rota:** `/leads`
- **Propósito:** consultar todas as pessoas que interagiram e os dados coletados para a SDR.
- **Seções da tela:**
  - Busca por nome, @ ou telefone.
  - Filtro "com WhatsApp" / "sem WhatsApp" / "enviado à SDR".
  - **Tabela** com as colunas:
    - nome;
    - @ do Instagram;
    - WhatsApp, com badge válido/inválido;
    - imóvel de interesse;
    - status do handoff;
    - data.
  - **Ações por linha:**
    - editar nome/telefone, em modal de correção (UPDATE permitido ao dono);
    - abrir a conversa;
    - copiar o WhatsApp.
  - Paginação.
- **Estados:**
  - **Vazio:** "Nenhum lead coletado ainda. A IA pedirá nome e WhatsApp automaticamente nas conversas."
  - **Carregando:** skeleton da tabela.
  - **Erro:**
    - Alerta com "Tentar novamente".
    - Ao salvar um telefone inválido: "Telefone inválido — use DDD + número", validado por `is_valid_br_whatsapp`.
- **Permissões:** somente o Dono do negócio; ele não pode excluir leads.

### Envios à SDR
- **Rota:** `/handoffs`
- **Propósito:** garantir que todo lead completo (nome, WhatsApp e imóvel) chegou ao WhatsApp da SDR.
- **Seções da tela:**
  - Abas por status: Todos, Enviados, Pendentes, Com falha.
  - **Lista de envios**, com:
    - nome do lead, WhatsApp e imóvel;
    - SDR destinatária;
    - horário de envio;
    - número de tentativas;
    - erro (quando houver).
  - Pré-visualização da mensagem enviada: "Novo lead do Instagram 🏠 Nome / WhatsApp / Imóvel".
  - **Botão "Reenviar"** nas falhas, via RPC `request_handoff_resend`.
  - Aviso: "Falhas são retentadas automaticamente a cada 10 min (até 5 vezes)".
- **Estados:**
  - **Vazio:** "Nenhum lead foi enviado à SDR ainda. O envio acontece assim que nome, WhatsApp e imóvel estiverem completos."
  - **Carregando:** skeleton da lista.
  - **Erro:**
    - Falha ao carregar: alerta com "Tentar novamente".
    - Falha no reenvio: toast "Não foi possível reenviar — verifique a conexão da Evolution API em Configurações".
- **Permissões:** somente o Dono do negócio. A SDR não acessa o painel e recebe tudo pelo WhatsApp.

### Comentários
- **Rota:** `/comments`
- **Propósito:** acompanhar os comentários nas publicações e ver como a IA classificou e respondeu cada um.
- **Seções da tela:**
  - Filtros:
    - interesse: sim, não, não classificado;
    - status: recebido, ignorado, respondido, falha;
    - publicação.
  - **Lista de comentários**, com:
    - @ do autor e texto;
    - miniatura e link do post;
    - imóvel vinculado;
    - badge de interesse;
    - resposta pública enviada;
    - indicador "DM enviada" (private reply).
  - Link para a conversa gerada a partir do comentário.
- **Estados:**
  - **Vazio:** "Nenhum comentário recebido ainda. Comentários em posts de imóveis aparecem aqui com a resposta da IA."
  - **Carregando:** skeleton.
  - **Erro:** alerta com "Tentar novamente". Itens com status 'failed' aparecem com ícone de alerta e o motivo.
- **Permissões:** somente o Dono do negócio, em modo somente leitura (a escrita é feita apenas por service_role).

### Imóveis
- **Rota:** `/properties`
- **Propósito:** conferir os imóveis sincronizados do CRM, que são a única fonte das respostas da IA.
- **Seções da tela:**
  - Cabeçalho com "Última sincronização: há X min" e botão "Sincronizar agora" (chama `sync-crm-properties`).
  - Filtros: disponibilidade, venda/aluguel, cidade/bairro; busca por título ou código.
  - **Grade ou tabela de imóveis**, com:
    - título e código;
    - preço;
    - tipo;
    - bairro;
    - m², quartos e vagas;
    - status.
  - Drawer de detalhes: descrição, condições (financiamento, condomínio, IPTU) e link.
  - Aviso: "Para alterar dados, edite no seu CRM".
- **Estados:**
  - **Vazio:** "Nenhum imóvel sincronizado. Verifique a conexão com o CRM em Configurações e clique em Sincronizar agora."
  - **Carregando:** skeleton. Durante a sincronização manual, o botão mostra spinner "Sincronizando...".
  - **Erro:** "Falha ao sincronizar com o CRM", com detalhe do erro e link para `/settings`.
- **Permissões:** somente o Dono do negócio, em modo somente leitura.

### Publicações do Instagram
- **Rota:** `/instagram-posts`
- **Propósito:** garantir que cada post esteja vinculado ao imóvel certo, para a IA saber de qual imóvel o comentarista fala.
- **Seções da tela:**
  - Botão "Buscar publicações" (chama `sync-instagram-posts`).
  - Filtro: "sem imóvel vinculado" / "vínculo automático" / "vínculo manual".
  - **Grade de posts**, com:
    - miniatura;
    - legenda resumida;
    - link do post;
    - imóvel vinculado;
    - badge auto/manual.
  - **Seletor de imóvel por post:** combobox com busca em properties para corrigir o vínculo; ao salvar, grava `mapping_source='manual'`.
  - Destaque visual para posts sem imóvel.
- **Estados:**
  - **Vazio:** "Nenhuma publicação encontrada. Clique em Buscar publicações."
  - **Carregando:** skeleton da grade.
  - **Erro:**
    - "Não foi possível acessar o Instagram — reconecte a conta em Configurações".
    - Ao salvar o vínculo com falha: toast de erro.
- **Permissões:** somente o Dono do negócio, que pode editar o vínculo e remover o mapeamento.

### Configurações
- **Rota:** `/settings`
- **Propósito:** controlar o comportamento do assistente: conexões, SDR, prompt/FAQ e liga/desliga.
- **Seções da tela:**
  - **Assistente:** switch grande "Assistente ativo" (`assistant_enabled`), com confirmação ao desligar.
  - **Instagram:**
    - status da conexão e conta conectada;
    - botão "Conectar/Reconectar Instagram";
    - o token nunca é exibido, pois a tela lê a view `settings_public`.
  - **SDR:**
    - nome;
    - WhatsApp em E.164, com validação;
    - botão "Enviar mensagem de teste".
  - **Comportamento da IA:**
    - editor do `system_prompt`: tom de voz, regras e FAQ (horários, documentação, financiamento);
    - dica: "A IA nunca inventa preços; os dados vêm do CRM".
  - **Resposta pública em comentários:** campo do template, com aviso de que o telefone nunca é pedido publicamente.
  - **CRM:** URL base, status da última sincronização e botão "Testar conexão". A chave fica em secret e não é exibida.
  - Botão "Salvar alterações".
- **Estados:**
  - **Vazio (primeiro acesso):** wizard de configuração com os passos:
    1. Conectar o Instagram.
    2. Informar a SDR.
    3. Conectar o CRM.
    4. Revisar o prompt.
    5. Ativar.
  - **Carregando:** skeleton dos formulários. Ao salvar, o botão mostra spinner.
  - **Erro:**
    - Validação inline ("WhatsApp inválido", "Prompt obrigatório").
    - Toast em falha ao salvar.
    - Alerta vermelho se o Instagram estiver desconectado ou com token expirado.
- **Permissões:** somente o Dono do negócio, que pode ler e editar a própria linha de settings e não pode excluí-la.