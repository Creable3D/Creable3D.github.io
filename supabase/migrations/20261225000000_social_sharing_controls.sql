begin;

alter table public.social_posts
    add column if not exists share_key text;

alter table public.public_reviews
    add column if not exists share_key text;

create unique index if not exists social_posts_user_share_key_idx
    on public.social_posts (user_id, share_key)
    where share_key is not null;

create unique index if not exists public_reviews_user_share_key_idx
    on public.public_reviews (user_id, share_key)
    where share_key is not null;

alter table public.social_posts enable row level security;
alter table public.public_reviews enable row level security;
alter table public.review_comments enable row level security;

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

drop policy if exists "Reviews are public" on public.public_reviews;
create policy "Reviews are public"
    on public.public_reviews for select
    using (true);

drop policy if exists "Readers can publish their own reviews" on public.public_reviews;
create policy "Readers can publish their own reviews"
    on public.public_reviews for insert to authenticated
    with check (auth.uid() = user_id);

drop policy if exists "Readers can delete their own reviews" on public.public_reviews;
create policy "Readers can delete their own reviews"
    on public.public_reviews for delete to authenticated
    using (auth.uid() = user_id);

drop policy if exists "Review comments are public" on public.review_comments;
create policy "Review comments are public"
    on public.review_comments for select
    using (true);

drop policy if exists "Readers can publish their own review comments" on public.review_comments;
create policy "Readers can publish their own review comments"
    on public.review_comments for insert to authenticated
    with check (auth.uid() = user_id);

drop policy if exists "Readers can delete their own review comments" on public.review_comments;
create policy "Readers can delete their own review comments"
    on public.review_comments for delete to authenticated
    using (auth.uid() = user_id);

grant select on public.social_posts, public.public_reviews, public.review_comments to anon, authenticated;
grant insert, delete on public.social_posts, public.public_reviews, public.review_comments to authenticated;

with historical_activity as (
    select
        user_state.user_id,
        activity.activity_date_text::date as activity_date,
        coalesce(nullif(user_state.data::jsonb ->> 'userName', ''), 'Lector') as reader_name,
        case when (activity.activity ->> 'p') ~ '^[0-9]+$' then (activity.activity ->> 'p')::bigint else 0 end as pages_read,
        case when (activity.activity ->> 'r') ~ '^[0-9]+$' then (activity.activity ->> 'r')::bigint else 0 end as reading_seconds,
        case when (activity.activity ->> 'b') ~ '^[0-9]+$' then (activity.activity ->> 'b')::bigint else 0 end as books_read
    from public.user_states as user_state
    cross join lateral jsonb_each(
        case
            when jsonb_typeof(user_state.data::jsonb -> 'dailyLog') = 'object'
                then user_state.data::jsonb -> 'dailyLog'
            else '{}'::jsonb
        end
    ) as activity(activity_date_text, activity)
    where activity.activity_date_text ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
)
insert into public.reader_daily_stats (
    user_id, activity_date, reader_name, pages_read, reading_seconds, books_read, updated_at
)
select
    user_id, activity_date, reader_name,
    greatest(0, pages_read), greatest(0, reading_seconds), greatest(0, books_read), now()
from historical_activity
where pages_read > 0 or reading_seconds > 0 or books_read > 0
on conflict (user_id, activity_date) do update set
    reader_name = excluded.reader_name,
    pages_read = greatest(reader_daily_stats.pages_read, excluded.pages_read),
    reading_seconds = greatest(reader_daily_stats.reading_seconds, excluded.reading_seconds),
    books_read = greatest(reader_daily_stats.books_read, excluded.books_read),
    updated_at = greatest(reader_daily_stats.updated_at, excluded.updated_at);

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
security definer
set search_path = public, pg_temp
as $$
    with daily_totals as (
        select
            stats.user_id,
            (array_agg(stats.reader_name order by stats.updated_at desc))[1] as reader_name,
            sum(stats.pages_read)::bigint as pages_read,
            sum(stats.reading_seconds)::bigint as reading_seconds,
            sum(stats.books_read)::bigint as books_read
        from public.reader_daily_stats as stats
        where (p_start_date is null or stats.activity_date >= p_start_date)
          and (p_end_date is null or stats.activity_date <= p_end_date)
        group by stats.user_id
    ),
    legacy_totals as (
        select
            stats.user_id,
            stats.reader_name,
            coalesce(stats.pages_read, 0)::bigint as pages_read,
            coalesce(stats.timer_seconds, 0)::bigint as reading_seconds,
            coalesce(stats.books_read, 0)::bigint as books_read
        from public.reader_stats as stats
        where p_start_date is null and p_end_date is null
    ),
    combined_totals as (
        select
            coalesce(daily.user_id, legacy.user_id) as user_id,
            coalesce(daily.reader_name, legacy.reader_name, 'Lector') as reader_name,
            greatest(coalesce(daily.pages_read, 0), coalesce(legacy.pages_read, 0)) as pages_read,
            greatest(coalesce(daily.reading_seconds, 0), coalesce(legacy.reading_seconds, 0)) as reading_seconds,
            greatest(coalesce(daily.books_read, 0), coalesce(legacy.books_read, 0)) as books_read
        from daily_totals as daily
        full outer join legacy_totals as legacy on daily.user_id = legacy.user_id
    )
    select
        combined.reader_name,
        combined.pages_read,
        combined.reading_seconds,
        combined.books_read
    from combined_totals as combined
    order by combined.pages_read desc,
             combined.reading_seconds desc,
             combined.books_read desc
    limit 50;
$$;

grant execute on function public.reader_period_rankings(date, date) to anon, authenticated;

commit;
