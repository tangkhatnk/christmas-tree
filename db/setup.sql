-- Shared storage for the tree. Everything lives in the private schema `noel`;
-- the page can only reach it through the five public.noel_* functions below.
create schema noel;
revoke all on schema noel from public, anon, authenticated;

create table noel.state (
  one boolean primary key default true check (one),
  rev bigint not null default 0,
  opens_at timestamptz not null default '2026-12-25 00:00+07',
  owner_hash bytea not null,          -- sha256 of the owner's key, never the key itself
  salt uuid not null default gen_random_uuid()
);
create table noel.items (
  id uuid primary key,
  d jsonb not null,
  rev bigint not null,
  dev bytea unique,                   -- salted hash of the visitor's browser code: one item each, null for the owner
  at timestamptz not null default now()
);
create table noel.letters (
  id uuid primary key references noel.items on delete cascade,
  body text not null
);
create table noel.hits (who bytea not null, at timestamptz not null default now()); -- salted, kept one hour
create index on noel.hits (who, at);
alter table noel.state enable row level security;
alter table noel.items enable row level security;
alter table noel.letters enable row level security;
alter table noel.hits enable row level security;

insert into noel.state (owner_hash) values (decode(:'owner_hash', 'hex'));

create function noel.is_owner(k text) returns boolean language sql stable set search_path = '' as $$
  select exists (select 1 from noel.state s where s.owner_hash = sha256(convert_to(coalesce(k, ''), 'UTF8')))
$$;

create function public.noel_tree(p_since bigint default -1, p_key text default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'now', round(extract(epoch from now()) * 1000), 'opens', round(extract(epoch from s.opens_at) * 1000),
    'rev', s.rev, 'owner', noel.is_owner(p_key),
    'ids', case when s.rev > p_since then (select coalesce(jsonb_agg(i.id), '[]') from noel.items i) end,
    'items', (select coalesce(jsonb_agg(i.d || jsonb_build_object('id', i.id)), '[]') from noel.items i where i.rev > p_since))
  from noel.state s
$$;

create function noel.spot(p jsonb) returns jsonb language plpgsql immutable set search_path = '' as $$
begin
  if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p) <> 3
     or exists (select 1 from jsonb_array_elements(p) v where jsonb_typeof(v) <> 'number') then raise exception 'bad_item'; end if;
  if exists (select 1 from jsonb_array_elements_text(p) v where abs(v::numeric) > 4) then raise exception 'bad_item'; end if;
  return p;
end $$;

create function public.noel_hang(p_id uuid, p_item jsonb, p_letter text, p_dev uuid, p_key text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  h json := nullif(current_setting('request.headers', true), '')::json;
  s noel.state; w bytea; me bytea; img text := coalesce(p_item->>'img', ''); body text := btrim(coalesce(p_letter, ''));
begin
  if p_id is null or p_dev is null or length(body) > 5000 or length(img) > 40000
     or coalesce(p_item->>'shape', '') !~ '^[a-z]{2,8}$' or coalesce(p_item->>'color', '') !~ '^#[0-9a-fA-F]{6}$'
     or (img <> '' and img !~ '^data:image/jpeg;base64,[A-Za-z0-9+/=]+$')
     or jsonb_typeof(p_item->'size') is distinct from 'number' then raise exception 'bad_item'; end if;
  update noel.state set rev = rev + 1 where one returning * into s;   -- the row lock also puts writers in order
  if exists (select 1 from noel.items where id = p_id) then return; end if;  -- the same item sent again after a lost reply
  if not noel.is_owner(p_key) then
    me := sha256(convert_to(s.salt || p_dev::text, 'UTF8'));
    if exists (select 1 from noel.items where dev = me) then raise exception 'already'; end if;
  end if;
  w := sha256(convert_to(s.salt || coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1), ''), 'UTF8'));
  delete from noel.hits where at < now() - interval '1 hour';
  if (select count(*) from noel.hits where who = w) >= 60 then raise exception 'too_many'; end if;
  if (select count(*) from noel.items) >= 1500 then raise exception 'full'; end if;
  insert into noel.hits (who) values (w);
  insert into noel.items (id, rev, dev, d) values (p_id, s.rev, me, jsonb_build_object(
    'p', noel.spot(p_item->'p'), 'shape', p_item->>'shape', 'color', p_item->>'color',
    'size', least(3, greatest(0.5, (p_item->>'size')::numeric)), 'word', left(coalesce(p_item->>'word', ''), 24), 'img', img,
    'to', left(coalesce(p_item->>'to', ''), 60), 'from', left(coalesce(p_item->>'from', ''), 60),
    'letter', body <> '', 'year', 2026));
  if body <> '' then insert into noel.letters values (p_id, body); end if;
end $$;

create function public.noel_read(p_id uuid, p_key text) returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if not noel.is_owner(p_key) then raise exception 'not_owner'; end if;
  if now() < (select opens_at from noel.state) then raise exception 'sealed'; end if;
  return (select body from noel.letters where id = p_id);
end $$;

create function public.noel_move(p_id uuid, p_spot jsonb, p_key text) returns void language plpgsql security definer set search_path = '' as $$
declare r bigint;
begin
  if not noel.is_owner(p_key) then raise exception 'not_owner'; end if;
  update noel.state set rev = rev + 1 where one returning rev into r;
  update noel.items set d = d || jsonb_build_object('p', noel.spot(p_spot)), rev = r where id = p_id;
end $$;

create function public.noel_drop(p_id uuid, p_key text) returns void language plpgsql security definer set search_path = '' as $$
begin
  if not noel.is_owner(p_key) then raise exception 'not_owner'; end if;
  update noel.state set rev = rev + 1 where one;
  delete from noel.items where id = p_id;
end $$;

revoke all on function public.noel_tree(bigint, text), public.noel_hang(uuid, jsonb, text, uuid, text), public.noel_read(uuid, text),
  public.noel_move(uuid, jsonb, text), public.noel_drop(uuid, text) from public;
grant execute on function public.noel_tree(bigint, text), public.noel_hang(uuid, jsonb, text, uuid, text), public.noel_read(uuid, text),
  public.noel_move(uuid, jsonb, text), public.noel_drop(uuid, text) to anon, authenticated;
