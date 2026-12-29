-- db/schemas.sql (PostgreSQL / Supabase)

-- --------------------------------------------------------------------
-- 1. Função de updated_at, usada por todas as tabelas
-- --------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- --------------------------------------------------------------------
-- 3. Tabelas, com Row Level Security ligado
-- --------------------------------------------------------------------

create table public.settings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique,
  instagram_business_account_id text not null unique,
  instagram_page_id text not null,
  instagram_access_token text not null,
  sdr_name text not null,
  sdr_whatsapp text not null,
  assistant_enabled boolean not null default true,
  system_prompt text not null,
  public_comment_reply_template text not null default 'Olá! Te enviei os detalhes no direct 😊',
  crm_base_url text not null,
  crm_api_key_secret_name text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.settings enable row level security;
create trigger trg_settings_updated_at
  before update on public.settings
  for each row execute function public.set_updated_at();

create table public.properties (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  crm_property_id text not null,
  title text not null,
  reference_code text,
  price numeric(14,2),
  transaction_type text check (transaction_type in ('sale','rent')),
  address text,
  neighborhood text,
  city text,
  area_m2 numeric(10,2),
  bedrooms int,
  bathrooms int,
  parking_spots int,
  availability_status text not null default 'available' check (availability_status in ('available','reserved','sold','rented')),
  conditions text,
  description text,
  url text,
  raw_data jsonb,
  synced_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, crm_property_id)
);
alter table public.properties enable row level security;
create index idx_properties_owner_id_availability_status on public.properties (owner_id, availability_status);
create index idx_properties_reference_code on public.properties (reference_code);
create index idx_properties_owner_id on public.properties (owner_id);
create trigger trg_properties_updated_at
  before update on public.properties
  for each row execute function public.set_updated_at();

create table public.instagram_posts (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  ig_media_id text not null unique,
  permalink text,
  caption text,
  property_id uuid,
  mapping_source text not null default 'auto' check (mapping_source in ('auto','manual')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.instagram_posts enable row level security;
create index idx_instagram_posts_owner_id on public.instagram_posts (owner_id);
create index idx_instagram_posts_property_id on public.instagram_posts (property_id);
create trigger trg_instagram_posts_updated_at
  before update on public.instagram_posts
  for each row execute function public.set_updated_at();

create table public.leads (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  ig_user_id text not null,
  ig_username text,
  full_name text,
  whatsapp_phone text,
  whatsapp_phone_valid boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, ig_user_id)
);
alter table public.leads enable row level security;
create index idx_leads_whatsapp_phone on public.leads (whatsapp_phone);
create index idx_leads_owner_id on public.leads (owner_id);
create trigger trg_leads_updated_at
  before update on public.leads
  for each row execute function public.set_updated_at();

create table public.instagram_comments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  ig_comment_id text not null unique,
  ig_media_id text not null,
  instagram_post_id uuid,
  lead_id uuid,
  text text not null,
  is_interest boolean,
  public_reply_text text,
  public_replied_at timestamptz,
  private_reply_sent_at timestamptz,
  status text not null default 'received' check (status in ('received','ignored','replied','failed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.instagram_comments enable row level security;
create index idx_instagram_comments_owner_id_created_at_desc on public.instagram_comments (owner_id, created_at desc);
create index idx_instagram_comments_owner_id on public.instagram_comments (owner_id);
create index idx_instagram_comments_instagram_post_id on public.instagram_comments (instagram_post_id);
create index idx_instagram_comments_lead_id on public.instagram_comments (lead_id);
create trigger trg_instagram_comments_updated_at
  before update on public.instagram_comments
  for each row execute function public.set_updated_at();

create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  lead_id uuid not null,
  property_id uuid,
  origin text not null check (origin in ('comment','dm')),
  origin_comment_id uuid,
  stage text not null default 'answering' check (stage in ('answering','collecting_property','collecting_name','collecting_phone','handed_off','closed')),
  handling_mode text not null default 'ai' check (handling_mode in ('ai','human')),
  last_message_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.conversations enable row level security;
create index idx_conversations_owner_id_last_message_at_desc on public.conversations (owner_id, last_message_at desc);
create index idx_conversations_stage on public.conversations (stage);
create index idx_conversations_owner_id on public.conversations (owner_id);
create index idx_conversations_lead_id on public.conversations (lead_id);
create index idx_conversations_property_id on public.conversations (property_id);
create index idx_conversations_origin_comment_id on public.conversations (origin_comment_id);
create trigger trg_conversations_updated_at
  before update on public.conversations
  for each row execute function public.set_updated_at();

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null,
  owner_id uuid not null,
  direction text not null check (direction in ('inbound','outbound')),
  sender_type text not null check (sender_type in ('lead','ai','human')),
  content text not null,
  ig_message_id text,
  ai_model text,
  tokens_in int check (tokens_in >= 0),
  tokens_out int check (tokens_out >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.messages enable row level security;
create unique index idx_messages_ig_message_id on public.messages (ig_message_id) where ig_message_id is not null;
create index idx_messages_conversation_id_created_at on public.messages (conversation_id, created_at);
create index idx_messages_conversation_id on public.messages (conversation_id);
create index idx_messages_owner_id on public.messages (owner_id);
create trigger trg_messages_updated_at
  before update on public.messages
  for each row execute function public.set_updated_at();

create table public.sdr_handoffs (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  lead_id uuid not null,
  property_id uuid not null,
  conversation_id uuid not null,
  lead_name text not null,
  lead_whatsapp text not null,
  property_label text not null,
  sdr_whatsapp text not null,
  message_body text not null,
  status text not null default 'pending' check (status in ('pending','sent','failed')),
  evolution_message_id text,
  error text,
  attempts int not null default 0 check (attempts >= 0),
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (lead_id, property_id)
);
alter table public.sdr_handoffs enable row level security;
create index idx_sdr_handoffs_status on public.sdr_handoffs (status);
create index idx_sdr_handoffs_owner_id_created_at_desc on public.sdr_handoffs (owner_id, created_at desc);
create index idx_sdr_handoffs_owner_id on public.sdr_handoffs (owner_id);
create index idx_sdr_handoffs_lead_id on public.sdr_handoffs (lead_id);
create index idx_sdr_handoffs_property_id on public.sdr_handoffs (property_id);
create index idx_sdr_handoffs_conversation_id on public.sdr_handoffs (conversation_id);
create trigger trg_sdr_handoffs_updated_at
  before update on public.sdr_handoffs
  for each row execute function public.set_updated_at();

create table public.webhook_events (
  id uuid primary key default gen_random_uuid(),
  source text not null default 'instagram',
  event_type text not null check (event_type in ('message','comment','other')),
  external_id text not null,
  payload jsonb not null,
  processed boolean not null default false,
  error text,
  received_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source, external_id)
);
alter table public.webhook_events enable row level security;
create index idx_webhook_events_processed_received_at on public.webhook_events (processed, received_at);
create trigger trg_webhook_events_updated_at
  before update on public.webhook_events
  for each row execute function public.set_updated_at();

-- --------------------------------------------------------------------
-- 4. Relacionamentos
-- --------------------------------------------------------------------
alter table public.settings add constraint settings_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.properties add constraint properties_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.instagram_posts add constraint instagram_posts_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.instagram_posts add constraint instagram_posts_property_id_fkey
  foreign key (property_id) references public.properties(id) on delete set null;
alter table public.leads add constraint leads_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.instagram_comments add constraint instagram_comments_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.instagram_comments add constraint instagram_comments_instagram_post_id_fkey
  foreign key (instagram_post_id) references public.instagram_posts(id) on delete set null;
alter table public.instagram_comments add constraint instagram_comments_lead_id_fkey
  foreign key (lead_id) references public.leads(id) on delete set null;
alter table public.conversations add constraint conversations_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.conversations add constraint conversations_lead_id_fkey
  foreign key (lead_id) references public.leads(id) on delete cascade;
alter table public.conversations add constraint conversations_property_id_fkey
  foreign key (property_id) references public.properties(id) on delete set null;
alter table public.conversations add constraint conversations_origin_comment_id_fkey
  foreign key (origin_comment_id) references public.instagram_comments(id) on delete set null;
alter table public.messages add constraint messages_conversation_id_fkey
  foreign key (conversation_id) references public.conversations(id) on delete cascade;
alter table public.messages add constraint messages_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.sdr_handoffs add constraint sdr_handoffs_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;
alter table public.sdr_handoffs add constraint sdr_handoffs_lead_id_fkey
  foreign key (lead_id) references public.leads(id) on delete cascade;
alter table public.sdr_handoffs add constraint sdr_handoffs_property_id_fkey
  foreign key (property_id) references public.properties(id) on delete restrict;
alter table public.sdr_handoffs add constraint sdr_handoffs_conversation_id_fkey
  foreign key (conversation_id) references public.conversations(id) on delete cascade;

-- --------------------------------------------------------------------
-- 6. Regras de acesso
-- --------------------------------------------------------------------

create policy "settings_select" on public.settings
  for select to authenticated using (owner_id = auth.uid());
create policy "settings_insert" on public.settings
  for insert to authenticated with check (owner_id = auth.uid());
create policy "settings_update" on public.settings
  for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create policy "properties_select" on public.properties
  for select to authenticated using (owner_id = auth.uid());

create policy "instagram_posts_select" on public.instagram_posts
  for select to authenticated using (owner_id = auth.uid());
create policy "instagram_posts_update" on public.instagram_posts
  for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());
create policy "instagram_posts_delete" on public.instagram_posts
  for delete to authenticated using (owner_id = auth.uid());

create policy "leads_select" on public.leads
  for select to authenticated using (owner_id = auth.uid());
create policy "leads_update" on public.leads
  for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create policy "instagram_comments_select" on public.instagram_comments
  for select to authenticated using (owner_id = auth.uid());

create policy "conversations_select" on public.conversations
  for select to authenticated using (owner_id = auth.uid());
create policy "conversations_update" on public.conversations
  for update to authenticated using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create policy "messages_select" on public.messages
  for select to authenticated using (owner_id = auth.uid());
create policy "messages_insert" on public.messages
  for insert to authenticated with check (owner_id = auth.uid() and sender_type = 'human' and direction = 'outbound' and exists (select 1 from public.conversations c where c.id = conversation_id and c.owner_id = auth.uid()));

create policy "sdr_handoffs_select" on public.sdr_handoffs
  for select to authenticated using (owner_id = auth.uid());
