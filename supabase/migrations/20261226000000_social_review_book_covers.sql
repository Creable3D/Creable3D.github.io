begin;

alter table public.public_reviews
    add column if not exists cover_url text;

commit;
