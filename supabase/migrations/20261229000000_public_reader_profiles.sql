begin;

create table if not exists public.reader_profiles (
    user_id uuid primary key references auth.users(id) on delete cascade,
    currently_reading jsonb not null default '[]'::jsonb
        check (jsonb_typeof(currently_reading) = 'array'),
    recent_books jsonb not null default '[]'::jsonb
        check (jsonb_typeof(recent_books) = 'array'),
    updated_at timestamptz not null default now()
);

alter table public.reader_profiles enable row level security;

drop policy if exists "Reader profiles are public" on public.reader_profiles;

drop policy if exists "Readers can insert their own profile" on public.reader_profiles;
create policy "Readers can insert their own profile"
    on public.reader_profiles for insert to authenticated
    with check (auth.uid() = user_id);

drop policy if exists "Readers can update their own profile" on public.reader_profiles;
create policy "Readers can update their own profile"
    on public.reader_profiles for update to authenticated
    using (auth.uid() = user_id)
    with check (auth.uid() = user_id);

grant insert, update on public.reader_profiles to authenticated;

create or replace function public.reader_period_rankings_with_user(
    p_start_date date default null,
    p_end_date date default null
)
returns table (
    user_id uuid,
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
        combined.user_id,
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

grant execute on function public.reader_period_rankings_with_user(date, date) to anon, authenticated;

create or replace function public.reader_public_profile(
    p_user_id uuid,
    p_start_date date default null,
    p_end_date date default null
)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select jsonb_build_object(
        'currently_reading', profile.currently_reading,
        'recent_books', profile.recent_books
    )
    from public.reader_profiles as profile
    where profile.user_id = p_user_id
      and exists (
          select 1
          from public.reader_period_rankings_with_user(p_start_date, p_end_date) as ranking
          where ranking.user_id = p_user_id
      );
$$;

grant execute on function public.reader_public_profile(uuid, date, date) to anon, authenticated;

commit;
