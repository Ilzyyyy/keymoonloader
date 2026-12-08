-- Skema database lisensi. Ganti GANTI_HASH dengan sha256 (hex) dari APP_SECRET.
create table public.licenses (
  key text primary key,
  role text not null default 'User',
  days int not null check (days between 1 and 30),
  created_at timestamptz not null default now(),
  activated_at timestamptz,
  expires_at timestamptz,
  device_id text,
  device_name text,
  last_seen timestamptz,
  banned boolean not null default false
);
alter table public.licenses enable row level security;

create schema private;
create table private.app_config (secret_hash text primary key);
insert into private.app_config values ('GANTI_HASH');

create function private.is_server() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from private.app_config
    where secret_hash = encode(sha256(convert_to(
      coalesce(nullif(current_setting('request.headers', true), '')::json ->> 'x-app-secret', ''), 'UTF8')), 'hex')
  )
$$;
revoke all on function private.is_server() from public;
grant usage on schema private to anon;
grant execute on function private.is_server() to anon;

revoke all on public.licenses from anon, authenticated;
grant select, insert, update, delete on public.licenses to anon;
create policy server_only on public.licenses for all to anon
  using ((select private.is_server())) with check ((select private.is_server()));

-- Akun panel: owner, seller, vip
create table public.accounts (
  username text primary key check (username ~ '^[a-z0-9_]{3,20}$'),
  pass_hash text not null,
  role text not null check (role in ('owner','seller','vip')),
  failed int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);
alter table public.accounts enable row level security;
revoke all on public.accounts from anon, authenticated;
grant select, insert, update, delete on public.accounts to anon;
create policy server_only on public.accounts for all to anon
  using ((select private.is_server())) with check ((select private.is_server()));

alter table public.licenses add column created_by text, add column holder text;
alter table public.licenses alter column role set default 'vip';
