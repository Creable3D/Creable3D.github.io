begin;

insert into public.reader_profiles (
    user_id,
    currently_reading,
    recent_books,
    updated_at
)
select
    user_state.user_id,
    coalesce(current_books.books, '[]'::jsonb),
    coalesce(recent_books.books, '[]'::jsonb),
    coalesce(user_state.updated_at, now())
from public.user_states as user_state
cross join lateral (
    select jsonb_agg(
        jsonb_build_object(
            'title', active.book ->> 'title',
            'author', coalesce(active.book ->> 'author', ''),
            'current_page', case
                when coalesce(active.book ->> 'currentPage', '') ~ '^[0-9]+$'
                    then (active.book ->> 'currentPage')::bigint
                else 0
            end,
            'total_pages', case
                when coalesce(active.book ->> 'totalPages', '') ~ '^[0-9]+$'
                    then (active.book ->> 'totalPages')::bigint
                else 0
            end,
            'reading_seconds', case
                when coalesce(active.book ->> 'timerSeconds', '') ~ '^[0-9]+([.][0-9]+)?$'
                    then floor(greatest(0, (active.book ->> 'timerSeconds')::numeric) / 60) * 60
                else 0
            end
        )
        order by active.ordinality
    ) as books
    from jsonb_array_elements(
        case
            when jsonb_typeof(user_state.data::jsonb -> 'activeBooks') = 'array'
                then user_state.data::jsonb -> 'activeBooks'
            else '[]'::jsonb
        end
    ) with ordinality as active(book, ordinality)
    where nullif(btrim(active.book ->> 'title'), '') is not null
) as current_books
cross join lateral (
    select jsonb_agg(
        jsonb_build_object(
            'title', recent.book ->> 'title',
            'author', coalesce(recent.book ->> 'author', ''),
            'total_pages', case
                when coalesce(recent.book ->> 'totalPages', '') ~ '^[0-9]+$'
                    then (recent.book ->> 'totalPages')::bigint
                else 0
            end,
            'reading_seconds', case
                when coalesce(recent.book ->> 'timerSeconds', '') ~ '^[0-9]+([.][0-9]+)?$'
                    then greatest(0, (recent.book ->> 'timerSeconds')::numeric)
                else 0
            end,
            'finish_date', coalesce(recent.book ->> 'finishDate', '')
        )
        order by recent.ordinality
    ) as books
    from (
        select finished.book, finished.ordinality
        from jsonb_array_elements(
            case
                when jsonb_typeof(user_state.data::jsonb -> 'finishedBooks') = 'array'
                    then user_state.data::jsonb -> 'finishedBooks'
                else '[]'::jsonb
            end
        ) with ordinality as finished(book, ordinality)
        where nullif(btrim(finished.book ->> 'title'), '') is not null
        order by finished.ordinality
        limit 5
    ) as recent
) as recent_books
on conflict (user_id) do update set
    currently_reading = excluded.currently_reading,
    recent_books = excluded.recent_books,
    updated_at = excluded.updated_at
where public.reader_profiles.updated_at <= excluded.updated_at;

commit;
