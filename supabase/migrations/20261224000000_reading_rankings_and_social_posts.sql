alter table public.reader_stats
    add column if not exists pages_read bigint not null default 0;

create table if not exists public.reader_daily_stats (
    user_id uuid not null references auth.users(id) on delete cascade,
    activity_date date not null,
    reader_name text not null default 'Lector',
    pages_read bigint not null default 0 check (pages_read >= 0),
    reading_seconds bigint not null default 0 check (reading_seconds >= 0),
    books_read integer not null default 0 check (books_read >= 0),
    updated_at timestamptz not null default now(),
    primary key (user_id, activity_date)
);

create index if not exists reader_daily_stats_activity_date_idx
    on public.reader_daily_stats (activity_date);

alter table public.reader_daily_stats enable row level security;

drop policy if exists "Daily reading stats are public" on public.reader_daily_stats;
create policy "Daily reading stats are public"
    on public.reader_daily_stats for select
    using (true);

drop policy if exists "Readers can insert their own daily stats" on public.reader_daily_stats;
create policy "Readers can insert their own daily stats"
    on public.reader_daily_stats for insert to authenticated
    with check (auth.uid() = user_id);

drop policy if exists "Readers can update their own daily stats" on public.reader_daily_stats;
create policy "Readers can update their own daily stats"
    on public.reader_daily_stats for update to authenticated
    using (auth.uid() = user_id)
    with check (auth.uid() = user_id);

grant select on public.reader_daily_stats to anon, authenticated;
grant insert, update on public.reader_daily_stats to authenticated;

create or replace function public.reader_period_rankings(
    p_start_date date default null,
    p_end_date date default null
)
returns table (
    reader_name text,
    pages_read bigint,
    reading_seconds bigint,
    books_read bigint
)
language sql
stable
security invoker
set search_path = public, pg_temp
as $$
    select
        (array_agg(stats.reader_name order by stats.updated_at desc))[1],
        sum(stats.pages_read)::bigint,
        sum(stats.reading_seconds)::bigint,
        sum(stats.books_read)::bigint
    from public.reader_daily_stats as stats
    where (p_start_date is null or stats.activity_date >= p_start_date)
      and (p_end_date is null or stats.activity_date <= p_end_date)
    group by stats.user_id
    order by sum(stats.pages_read) desc,
             sum(stats.reading_seconds) desc,
             sum(stats.books_read) desc
    limit 50;
$$;

grant execute on function public.reader_period_rankings(date, date) to anon, authenticated;

create table if not exists public.social_posts (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    reader_name text not null default 'Lector',
    post_type text not null check (post_type in ('book_started', 'badge_unlocked', 'level_up')),
    title text not null,
    details text not null default '',
    book_title text,
    book_author text,
    created_at timestamptz not null default now()
);

create index if not exists social_posts_created_at_idx
    on public.social_posts (created_at desc);

alter table public.social_posts enable row level security;

drop policy if exists "Social posts are public" on public.social_posts;
create policy "Social posts are public"
    on public.social_posts for select
    using (true);

drop policy if exists "Readers can publish their own social posts" on public.social_posts;
create policy "Readers can publish their own social posts"
    on public.social_posts for insert to authenticated
    with check (auth.uid() = user_id);

drop policy if exists "Readers can delete their own social posts" on public.social_posts;
create policy "Readers can delete their own social posts"
    on public.social_posts for delete to authenticated
    using (auth.uid() = user_id);

grant select on public.social_posts to anon, authenticated;
grant insert, delete on public.social_posts to authenticated;
