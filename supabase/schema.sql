-- SIGEC Compras Jesban · banco no Supabase, isolado no schema "sigec".
-- O projeto Supabase é compartilhado com outro app (schema public); o SIGEC não cria
-- nem altera nada em public. O Auth (auth.users) é do projeto inteiro: por isso o acesso
-- aos dados do SIGEC depende de a conta estar aprovada em sigec.usuarios, e não só de estar logada.
-- Para um projeto novo, execute no SQL Editor e adicione "sigec" em
-- Project Settings > API (Data API) > Exposed schemas.

create schema if not exists sigec;
grant usage on schema sigec to anon, authenticated, service_role;

-- Usuários do SIGEC (liberação manual; o primeiro a entrar vira administrador)
create table sigec.usuarios (
  user_id   uuid primary key references auth.users(id) on delete cascade,
  nome      text not null default '',
  email     text,
  aprovado  boolean not null default false,
  admin     boolean not null default false,
  criado_em timestamptz not null default now()
);
alter table sigec.usuarios enable row level security;

create function sigec.e_membro()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from sigec.usuarios where user_id = (select auth.uid()) and aprovado)
$$;
create function sigec.e_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from sigec.usuarios where user_id = (select auth.uid()) and aprovado and admin)
$$;

create function sigec.solicitar_acesso(p_nome text)
returns sigec.usuarios language plpgsql security definer set search_path = '' as $$
declare r sigec.usuarios; v_primeiro boolean;
begin
  if auth.uid() is null then raise exception 'login necessário'; end if;
  select * into r from sigec.usuarios where user_id = auth.uid();
  if found then return r; end if;
  perform pg_advisory_xact_lock(hashtext('sigec_primeiro_usuario'));
  v_primeiro := not exists(select 1 from sigec.usuarios where aprovado);
  insert into sigec.usuarios(user_id, nome, email, aprovado, admin)
  values (auth.uid(), coalesce(nullif(trim(p_nome),''), ''),
          (select email from auth.users where id = auth.uid()), v_primeiro, v_primeiro)
  returning * into r;
  return r;
end $$;

create policy usuarios_select on sigec.usuarios for select to authenticated
  using (user_id = (select auth.uid()) or sigec.e_admin());
create policy usuarios_update on sigec.usuarios for update to authenticated
  using (sigec.e_admin()) with check (sigec.e_admin());

-- Pedidos (documento completo em "data")
create table sigec.pedidos (
  numero        text primary key,
  data          jsonb not null,
  status        text not null default 'aberto',
  etapa         int  not null default 1,
  version       int  not null default 1,
  criado_por    uuid default auth.uid() references auth.users(id),
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
create index pedidos_status_idx on sigec.pedidos(status);
create index pedidos_criado_em_idx on sigec.pedidos(criado_em desc);
create index pedidos_criado_por_idx on sigec.pedidos(criado_por);
alter table sigec.pedidos enable row level security;
create policy pedidos_select on sigec.pedidos for select to authenticated using (sigec.e_membro());
create policy pedidos_insert on sigec.pedidos for insert to authenticated with check (sigec.e_membro());
create policy pedidos_update on sigec.pedidos for update to authenticated
  using (sigec.e_membro() and status = 'aberto') with check (sigec.e_membro());
-- Sem política de DELETE: pedidos nunca são apagados.

-- Auditoria gravada pelo servidor (data/hora do servidor + conta), somente leitura
create table sigec.auditoria (
  id bigserial primary key, numero text not null, em timestamptz not null default now(),
  usuario uuid default auth.uid(), operacao text not null, etapa_antes int, etapa_depois int,
  status_depois text, data jsonb not null
);
create index auditoria_numero_idx on sigec.auditoria(numero);
alter table sigec.auditoria enable row level security;
create policy auditoria_select on sigec.auditoria for select to authenticated using (sigec.e_membro());

create function sigec.pedidos_before_update()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.version := old.version + 1; new.atualizado_em := now();
  new.criado_por := old.criado_por; new.criado_em := old.criado_em;
  return new;
end $$;
create trigger trg_pedidos_before_update before update on sigec.pedidos
  for each row execute function sigec.pedidos_before_update();

create function sigec.pedidos_auditar()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into sigec.auditoria(numero, operacao, etapa_antes, etapa_depois, status_depois, data)
  values (new.numero, tg_op, case when tg_op = 'UPDATE' then old.etapa end, new.etapa, new.status, new.data);
  return new;
end $$;
create trigger trg_pedidos_auditar after insert or update on sigec.pedidos
  for each row execute function sigec.pedidos_auditar();

-- Número do pedido JES-AAAA-NNNN (tabela sem acesso direto; só pela função)
create table sigec.contador (ano int primary key, n int not null);
alter table sigec.contador enable row level security;

create function sigec.proximo_numero()
returns text language plpgsql security definer set search_path = '' as $$
declare v_ano int := extract(year from now() at time zone 'America/Sao_Paulo'); v_n int;
begin
  if not sigec.e_membro() then raise exception 'acesso ao SIGEC não liberado'; end if;
  insert into sigec.contador(ano, n) values (v_ano, 1)
  on conflict (ano) do update set n = sigec.contador.n + 1 returning n into v_n;
  return 'JES-' || v_ano || '-' || lpad(v_n::text, 4, '0');
end $$;

-- Privilégios: só "authenticated" (e service_role) tocam as tabelas; RLS decide o resto.
-- "anon" só tem USAGE no schema, sem acesso a tabela nem função.
revoke all on all tables in schema sigec from public, anon;
revoke all on all functions in schema sigec from public, anon, authenticated;
grant select on sigec.usuarios, sigec.auditoria to authenticated;
grant update (aprovado, admin, nome) on sigec.usuarios to authenticated;
grant select, insert, update on sigec.pedidos to authenticated;
grant all on all tables in schema sigec to service_role;
grant all on all sequences in schema sigec to service_role;
grant execute on function sigec.proximo_numero(), sigec.solicitar_acesso(text),
  sigec.e_membro(), sigec.e_admin() to authenticated;
grant execute on all functions in schema sigec to service_role;
alter default privileges in schema sigec revoke execute on functions from public;

-- Tempo real para a lista de pedidos
alter publication supabase_realtime add table sigec.pedidos;

-- Anexos: bucket privado (storage é do projeto inteiro; as políticas olham só este bucket)
insert into storage.buckets (id, name, public) values ('sigec-anexos', 'sigec-anexos', false)
on conflict (id) do nothing;
create policy sigec_schema_anexos_select on storage.objects for select to authenticated
  using (bucket_id = 'sigec-anexos' and sigec.e_membro());
create policy sigec_schema_anexos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'sigec-anexos' and sigec.e_membro());
