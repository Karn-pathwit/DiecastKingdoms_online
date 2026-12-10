-- Add a public count of pending Christmas wishes for the council notification dot.
-- Only the count is exposed; pending messages, senders, and photos remain private.
-- Existing wish rows and moderation decisions are untouched.

begin;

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

commit;
