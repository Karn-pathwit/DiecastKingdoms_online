-- Diecast Kingdoms V3.0.0: shared Christmas wish tree.
-- Run in the same Supabase project before publishing the Christmas page.
-- Existing project, project_events, and game tables are untouched.

begin;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.christmas_wishes (
    id uuid primary key default gen_random_uuid(),
    created_at timestamptz not null default now(),
    kingdom text not null check (kingdom in ('blank', 'casteria', 'bascentra', 'machine', 'final')),
    recipient text not null check (char_length(btrim(recipient)) between 1 and 60),
    sender_alias text not null default '' check (char_length(sender_alias) <= 40),
    message text not null check (char_length(btrim(message)) between 1 and 300),
    ornament text not null check (char_length(ornament) between 1 and 30),
    photo_path text unique check (photo_path is null or photo_path ~ '^2026/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'),
    status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'hidden')),
    reviewed_at timestamptz
);

create index if not exists christmas_wishes_public_order_idx
    on public.christmas_wishes (created_at, id) where status = 'approved';
create index if not exists christmas_wishes_review_order_idx
    on public.christmas_wishes (status, created_at desc);

alter table public.christmas_wishes enable row level security;
revoke all on public.christmas_wishes from public, anon, authenticated;
grant select (id, created_at, kingdom, recipient, sender_alias, message, ornament, photo_path)
    on public.christmas_wishes to anon, authenticated;
grant insert (id, kingdom, recipient, sender_alias, message, ornament, photo_path)
    on public.christmas_wishes to anon, authenticated;

drop policy if exists "Read approved Christmas wishes" on public.christmas_wishes;
create policy "Read approved Christmas wishes"
    on public.christmas_wishes for select to anon, authenticated
    using (status = 'approved');

drop policy if exists "Submit Christmas wishes for review" on public.christmas_wishes;
create policy "Submit Christmas wishes for review"
    on public.christmas_wishes for insert to anon, authenticated
    with check (
        status = 'pending'
        and now() >= timestamptz '2026-12-01 00:00:00+07'
        and now() < timestamptz '2027-01-16 00:00:00+07'
    );

-- Return a small rotating set for the tree and accurate totals for all wishes.
-- This keeps the public page responsive even if thousands of wishes are approved.
create or replace function public.get_christmas_tree_state(p_seed integer default 0)
returns jsonb
language sql stable security definer
set search_path = public
as $$
    with approved as materialized (
        select id, created_at, kingdom, recipient, sender_alias, message, ornament, photo_path
        from public.christmas_wishes where status = 'approved'
    ), recent as (
        select * from approved order by created_at desc, id desc limit 35
    ), older as (
        select * from approved
        where id not in (select id from recent)
        order by md5(id::text || coalesce(p_seed, 0)::text)
        limit 105
    ), selected as (
        select * from recent union all select * from older
    )
    select jsonb_build_object(
        'total', (select count(*) from approved),
        'pending', (select count(*) from public.christmas_wishes where status = 'pending'),
        'counts', coalesce((
            select jsonb_object_agg(kingdom, n)
            from (select kingdom, count(*) as n from approved group by kingdom) c
        ), '{}'::jsonb),
        'rows', coalesce((
            select jsonb_agg(jsonb_build_object(
                'id', id, 'created_at', created_at, 'kingdom', kingdom,
                'recipient', recipient, 'sender_alias', sender_alias,
                'message', message, 'ornament', ornament, 'photo_path', photo_path
            ) order by created_at, id) from selected
        ), '[]'::jsonb)
    );
$$;
revoke all on function public.get_christmas_tree_state(integer) from public, anon, authenticated;
grant execute on function public.get_christmas_tree_state(integer) to anon, authenticated;

create or replace function public.search_christmas_wishes(
    p_query text,
    p_limit integer default 30,
    p_offset integer default 0
)
returns table (
    id uuid, created_at timestamptz, kingdom text, recipient text,
    sender_alias text, message text, ornament text, photo_path text
)
language plpgsql stable security definer
set search_path = public
as $$
declare
    v_query text := left(btrim(coalesce(p_query, '')), 60);
begin
    if char_length(v_query) < 2 then return; end if;
    return query
        select w.id, w.created_at, w.kingdom, w.recipient,
               w.sender_alias, w.message, w.ornament, w.photo_path
        from public.christmas_wishes w
        where w.status = 'approved'
          and (position(lower(v_query) in lower(w.recipient)) > 0
            or position(lower(v_query) in lower(w.sender_alias)) > 0
            or position(lower(v_query) in lower(w.message)) > 0)
        order by w.created_at desc, w.id desc
        limit least(greatest(coalesce(p_limit, 30), 1), 50)
        offset greatest(coalesce(p_offset, 0), 0);
end;
$$;
revoke all on function public.search_christmas_wishes(text, integer, integer) from public, anon, authenticated;
grant execute on function public.search_christmas_wishes(text, integer, integer) to anon, authenticated;

-- The council passphrase is never stored in the website source.
create table if not exists public.christmas_council_settings (
    singleton boolean primary key default true check (singleton),
    secret_hash text not null
);
alter table public.christmas_council_settings enable row level security;
revoke all on public.christmas_council_settings from public, anon, authenticated;

create or replace function public.set_christmas_council_password(p_secret text)
returns void
language plpgsql security definer
set search_path = public, extensions
as $$
begin
    if p_secret is null or octet_length(p_secret) not between 8 and 72 then
        raise exception 'รหัสสภาเมืองต้องยาว 8–72 ตัวอักษร';
    end if;
    insert into public.christmas_council_settings (singleton, secret_hash)
    values (true, crypt(p_secret, gen_salt('bf', 10)))
    on conflict (singleton) do update set secret_hash = excluded.secret_hash;
end;
$$;
revoke all on function public.set_christmas_council_password(text) from public, anon, authenticated;

create or replace function public.generate_christmas_council_password()
returns text
language plpgsql security definer
set search_path = public, extensions
as $$
declare
    v_secret text := encode(gen_random_bytes(16), 'hex');
begin
    insert into public.christmas_council_settings (singleton, secret_hash)
    values (true, crypt(v_secret, gen_salt('bf', 10)))
    on conflict (singleton) do update set secret_hash = excluded.secret_hash;
    return v_secret;
end;
$$;
revoke all on function public.generate_christmas_council_password() from public, anon, authenticated;

create or replace function public.christmas_council_check(p_secret text)
returns boolean
language sql stable security definer
set search_path = public, extensions
as $$
    select exists (
        select 1 from public.christmas_council_settings
        where p_secret is not null and octet_length(p_secret) between 8 and 72
          and secret_hash = crypt(p_secret, secret_hash)
    );
$$;
revoke all on function public.christmas_council_check(text) from public, anon, authenticated;
grant execute on function public.christmas_council_check(text) to anon, authenticated;

create or replace function public.list_christmas_wishes_for_review(
    p_secret text,
    p_status text default 'pending',
    p_limit integer default 50,
    p_offset integer default 0
)
returns setof public.christmas_wishes
language plpgsql security definer
set search_path = public
as $$
begin
    if not public.christmas_council_check(p_secret) then
        raise exception 'ไม่มีสิทธิ์ตรวจคำอวยพร';
    end if;
    if p_status not in ('pending', 'approved', 'rejected', 'hidden') then
        raise exception 'สถานะไม่ถูกต้อง';
    end if;
    return query
        select * from public.christmas_wishes
        where status = p_status
        order by created_at desc, id desc
        limit least(greatest(coalesce(p_limit, 50), 1), 100)
        offset greatest(coalesce(p_offset, 0), 0);
end;
$$;
revoke all on function public.list_christmas_wishes_for_review(text, text, integer, integer) from public, anon, authenticated;
grant execute on function public.list_christmas_wishes_for_review(text, text, integer, integer) to anon, authenticated;

create or replace function public.moderate_christmas_wish(p_secret text, p_id uuid, p_status text)
returns boolean
language plpgsql security definer
set search_path = public
as $$
begin
    if not public.christmas_council_check(p_secret) then
        raise exception 'ไม่มีสิทธิ์ตรวจคำอวยพร';
    end if;
    if p_status not in ('approved', 'rejected', 'hidden') then
        raise exception 'สถานะไม่ถูกต้อง';
    end if;
    update public.christmas_wishes
    set status = p_status, reviewed_at = now()
    where id = p_id;
    return found;
end;
$$;
revoke all on function public.moderate_christmas_wish(text, uuid, text) from public, anon, authenticated;
grant execute on function public.moderate_christmas_wish(text, uuid, text) to anon, authenticated;

-- Photos are saved with unpredictable UUID names. Public URLs only work if known;
-- pending photo paths are not returned by the public wish-tree query.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('christmas-wish-photos', 'christmas-wish-photos', true, 524288, array['image/jpeg'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.christmas_wish_photo_slot(p_path text)
returns boolean
language sql stable security definer
set search_path = public
as $$
    select exists (
        select 1 from public.christmas_wishes
        where photo_path = p_path and status in ('pending', 'approved')
    );
$$;
revoke all on function public.christmas_wish_photo_slot(text) from public, anon, authenticated;
grant execute on function public.christmas_wish_photo_slot(text) to anon, authenticated;

drop policy if exists "Upload Christmas wish photos" on storage.objects;
create policy "Upload Christmas wish photos"
    on storage.objects for insert to anon, authenticated
    with check (
        bucket_id = 'christmas-wish-photos'
        and name ~ '^2026/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
        and public.christmas_wish_photo_slot(name)
    );

commit;

-- Before publishing, set a council password in a separate SQL Editor query.
-- Do not store that query or the password in this repository.
-- select public.set_christmas_council_password('type-your-private-password-here');
-- Alternatively, generate a random 32-character password:
-- select public.generate_christmas_council_password();
