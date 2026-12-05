-- Anonymous feedback intake. Users can insert messages but can never read other submissions.
create table if not exists public.feedback (
  id uuid primary key default gen_random_uuid(),
  message text not null check (char_length(btrim(message)) between 10 and 4000),
  reply_to text null check (reply_to is null or char_length(reply_to) <= 320),
  app_version text not null check (char_length(app_version) between 1 and 32),
  created_at timestamptz not null default now()
);

alter table public.feedback enable row level security;
revoke all on public.feedback from public, anon, authenticated;
grant insert on public.feedback to anon, authenticated;

drop policy if exists feedback_insert_public on public.feedback;
create policy feedback_insert_public on public.feedback for insert to anon, authenticated
  with check (
    char_length(btrim(message)) between 10 and 4000
    and char_length(app_version) between 1 and 32
    and (reply_to is null or char_length(reply_to) <= 320)
  );
