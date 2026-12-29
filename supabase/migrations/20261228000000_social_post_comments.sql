begin;

create table if not exists public.social_post_comments (
    id uuid primary key default gen_random_uuid(),
    post_id uuid not null references public.social_posts(id) on delete cascade,
    user_id uuid not null references auth.users(id) on delete cascade,
    author_name text not null default 'Lector',
    comment text not null check (length(btrim(comment)) between 1 and 400),
    created_at timestamptz not null default now()
);

create index if not exists social_post_comments_post_created_at_idx
    on public.social_post_comments (post_id, created_at);

alter table public.social_post_comments enable row level security;

drop policy if exists "Social post comments are public" on public.social_post_comments;
create policy "Social post comments are public"
    on public.social_post_comments for select
    using (true);

drop policy if exists "Readers can publish their own social post comments" on public.social_post_comments;
create policy "Readers can publish their own social post comments"
    on public.social_post_comments for insert to authenticated
    with check (auth.uid() = user_id);

drop policy if exists "Readers can delete their own social post comments" on public.social_post_comments;
create policy "Readers can delete their own social post comments"
    on public.social_post_comments for delete to authenticated
    using (auth.uid() = user_id);

grant select on public.social_post_comments to anon, authenticated;
grant insert, delete on public.social_post_comments to authenticated;

commit;
