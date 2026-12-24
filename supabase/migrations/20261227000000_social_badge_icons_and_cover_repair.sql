begin;

alter table public.social_posts
    add column if not exists badge_icon text;

drop policy if exists "Readers can update their own review covers" on public.public_reviews;
create policy "Readers can update their own review covers"
    on public.public_reviews for update to authenticated
    using (auth.uid() = user_id)
    with check (auth.uid() = user_id);

grant update (cover_url) on public.public_reviews to authenticated;

commit;
