-- SIGEC Compras Jesban · banco no Supabase (tabelas com prefixo sigec_)
-- Já aplicado no projeto Supabase em uso. Para um projeto novo, execute no SQL Editor.
-- Observação: no projeto compartilhado, a função public.handle_new_user (de outro app)
-- foi ajustada para ignorar contas criadas com metadata app = 'sigec'.

-- Usuários do SIGEC (liberação manual; o primeiro a entrar vira administrador)
create table if not exists public.sigec_usuarios (
  user_id   uuid primary key references auth.users(id) on delete cascade,
  nome      text not null default '',
  email     text,
  aprovado  boolean not null default false,
  admin     boolean not null default false,
  criado_em timestamptz not null default now()
);
alter table public.sigec_usuarios enable row level security;

create or replace function public.sigec_e_membro()
returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from sigec_usuarios where user_id = auth.uid() and aprovado)
$$;
create or replace function public.sigec_e_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select exists(select 1 from sigec_usuarios where user_id = auth.uid() and aprovado and admin)
$$;

create or replace function public.sigec_solicitar_acesso(p_nome text)
returns public.sigec_usuarios language plpgsql security definer set search_path = public as $$
declare r sigec_usuarios; v_primeiro boolean;
begin
  if auth.uid() is null then raise exception 'login necessário'; end if;
  select * into r from sigec_usuarios where user_id = auth.uid();
  if found then return r; end if;
  perform pg_advisory_xact_lock(hashtext('sigec_primeiro_usuario'));
  v_primeiro := not exists(select 1 from sigec_usuarios where aprovado);
  insert into sigec_usuarios(user_id, nome, email, aprovado, admin)
  values (auth.uid(), coalesce(nullif(trim(p_nome),''), ''), (select email from auth.users where id = auth.uid()), v_primeiro, v_primeiro)
  returning * into r;
  return r;
end $$;

create policy sigec_usuarios_select on public.sigec_usuarios for select to authenticated
  using (user_id = auth.uid() or public.sigec_e_admin());
create policy sigec_usuarios_update on public.sigec_usuarios for update to authenticated
  using (public.sigec_e_admin()) with check (public.sigec_e_admin());

-- Pedidos (documento completo em "data")
create table if not exists public.sigec_pedidos (
  numero        text primary key,
  data          jsonb not null,
  status        text not null default 'aberto',
  etapa         int  not null default 1,
  version       int  not null default 1,
  criado_por    uuid default auth.uid() references auth.users(id),
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
create index if not exists sigec_pedidos_status_idx on public.sigec_pedidos(status);
alter table public.sigec_pedidos enable row level security;
create policy sigec_pedidos_select on public.sigec_pedidos for select to authenticated using (public.sigec_e_membro());
create policy sigec_pedidos_insert on public.sigec_pedidos for insert to authenticated with check (public.sigec_e_membro());
create policy sigec_pedidos_update on public.sigec_pedidos for update to authenticated
  using (public.sigec_e_membro() and status = 'aberto') with check (public.sigec_e_membro());
-- Sem política de DELETE: pedidos nunca são apagados.

-- Auditoria gravada pelo servidor (data/hora do servidor + conta), somente leitura
create table if not exists public.sigec_auditoria (
  id bigserial primary key, numero text not null, em timestamptz not null default now(),
  usuario uuid default auth.uid(), operacao text not null, etapa_antes int, etapa_depois int,
  status_depois text, data jsonb not null
);
create index if not exists sigec_auditoria_numero_idx on public.sigec_auditoria(numero);
alter table public.sigec_auditoria enable row level security;
create policy sigec_auditoria_select on public.sigec_auditoria for select to authenticated using (public.sigec_e_membro());

create or replace function public.sigec_pedidos_before_update()
returns trigger language plpgsql set search_path = public as $$
begin
  new.version := old.version + 1; new.atualizado_em := now();
  new.criado_por := old.criado_por; new.criado_em := old.criado_em;
  return new;
end $$;
create trigger sigec_trg_pedidos_before_update before update on public.sigec_pedidos
  for each row execute function public.sigec_pedidos_before_update();

create or replace function public.sigec_pedidos_auditar()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into sigec_auditoria(numero, operacao, etapa_antes, etapa_depois, status_depois, data)
  values (new.numero, tg_op, case when tg_op = 'UPDATE' then old.etapa end, new.etapa, new.status, new.data);
  return new;
end $$;
create trigger sigec_trg_pedidos_auditar after insert or update on public.sigec_pedidos
  for each row execute function public.sigec_pedidos_auditar();

-- Número do pedido JES-AAAA-NNNN
create table if not exists public.sigec_contador (ano int primary key, n int not null);
alter table public.sigec_contador enable row level security;
create policy sigec_contador_nenhum on public.sigec_contador for select to authenticated using (false);

create or replace function public.sigec_proximo_numero()
returns text language plpgsql security definer set search_path = public as $$
declare v_ano int := extract(year from now() at time zone 'America/Sao_Paulo'); v_n int;
begin
  if not sigec_e_membro() then raise exception 'acesso ao SIGEC não liberado'; end if;
  insert into sigec_contador(ano, n) values (v_ano, 1)
  on conflict (ano) do update set n = sigec_contador.n + 1 returning n into v_n;
  return 'JES-' || v_ano || '-' || lpad(v_n::text, 4, '0');
end $$;

revoke all on function public.sigec_proximo_numero() from public, anon;
revoke all on function public.sigec_solicitar_acesso(text) from public, anon;
revoke all on function public.sigec_e_membro() from public, anon;
revoke all on function public.sigec_e_admin() from public, anon;
revoke all on function public.sigec_pedidos_auditar() from public, anon, authenticated;
grant execute on function public.sigec_proximo_numero(), public.sigec_solicitar_acesso(text),
  public.sigec_e_membro(), public.sigec_e_admin() to authenticated;

alter publication supabase_realtime add table public.sigec_pedidos;

-- Anexos: bucket privado
insert into storage.buckets (id, name, public) values ('sigec-anexos', 'sigec-anexos', false)
on conflict (id) do nothing;
create policy sigec_anexos_select on storage.objects for select to authenticated
  using (bucket_id = 'sigec-anexos' and public.sigec_e_membro());
create policy sigec_anexos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'sigec-anexos' and public.sigec_e_membro());
