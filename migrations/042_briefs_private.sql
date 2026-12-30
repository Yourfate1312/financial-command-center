-- 042: market and sports briefs move out of the public repo into Supabase (owner-only).
-- briefs: brief text, one row per kind + id. brief_files: the briefs' working files (odds board, FII/DII log, ...).
-- PDFs: private storage bucket 'briefs', opened in the app through short-lived signed links.
-- profiles.market_brief_public / sports_brief_public: the owner's choice (default private), read by scripts/brief_store.py.
begin;
create table public.briefs (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('market', 'sports')),
  brief_id text not null check (brief_id ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}(-pm)?$'),
  markdown text not null,
  has_pdf boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, kind, brief_id),
  constraint briefs_no_secrets check (public.fcc_private_text_ok(markdown))
);
create table public.brief_files (
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('market', 'sports')),
  name text not null check (name ~ '^[a-z0-9_]+$'),
  content jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, kind, name)
);
alter table public.briefs enable row level security;
alter table public.brief_files enable row level security;
revoke all on public.briefs, public.brief_files from public, anon, authenticated;
grant select on public.briefs, public.brief_files to authenticated;
grant all on public.briefs, public.brief_files to service_role;
create policy briefs_owner_read on public.briefs for select to authenticated using (auth.uid() = user_id);
create policy brief_files_owner_read on public.brief_files for select to authenticated using (auth.uid() = user_id);
alter table public.profiles add column market_brief_public boolean not null default false,
                            add column sports_brief_public boolean not null default false;
insert into storage.buckets (id, name, public, allowed_mime_types) values ('briefs', 'briefs', false, array['application/pdf']);
-- first folder = owner's user id
create policy briefs_pdf_owner_read on storage.objects for select to authenticated
  using (bucket_id = 'briefs' and (storage.foldername(name))[1] = auth.uid()::text);
commit;
