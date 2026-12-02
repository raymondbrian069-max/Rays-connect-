-- Rays Connect core backend schema
-- Run in Supabase SQL Editor once. Safe to re-run.

create extension if not exists pgcrypto;

create table if not exists public.user_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique,
  full_name text not null default '',
  bio text not null default '',
  avatar_url text,
  created_at timestamptz not null default now()
);
create unique index if not exists user_profiles_username_lower_idx on public.user_profiles (lower(username));

create table if not exists public.posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  content text not null default '',
  image_url text,
  created_at timestamptz not null default now(),
  constraint posts_content_or_image check (length(trim(content)) > 0 or image_url is not null)
);
create index if not exists posts_created_at_idx on public.posts(created_at desc);

create table if not exists public.likes (
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(post_id,user_id)
);

create table if not exists public.comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  parent_comment_id uuid references public.comments(id) on delete cascade,
  content text not null check(length(trim(content)) > 0),
  created_at timestamptz not null default now()
);
create index if not exists comments_post_created_idx on public.comments(post_id,created_at);

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now()
);
create table if not exists public.conversation_members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key(conversation_id,user_id)
);
create index if not exists conversation_members_user_idx on public.conversation_members(user_id);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  content text,
  media_path text,
  media_type text,
  media_name text,
  duration_seconds integer,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  constraint messages_have_content_or_media check (
    (content is not null and length(trim(content)) > 0) or media_path is not null
  )
);
create index if not exists messages_conversation_created_idx on public.messages(conversation_id,created_at);

create table if not exists public.music_tracks (
  id uuid primary key default gen_random_uuid(),
  artist_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  artist_name text not null,
  file_path text not null unique,
  created_at timestamptz not null default now()
);
create index if not exists music_tracks_created_idx on public.music_tracks(created_at desc);

-- Stories and short-form video records are ready for the app's next UI release.
create table if not exists public.stories (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  media_path text not null,
  media_type text not null check(media_type in ('image','video')),
  caption text not null default '',
  expires_at timestamptz not null default (now() + interval '24 hours'),
  created_at timestamptz not null default now()
);
create index if not exists stories_active_idx on public.stories(expires_at desc);

create table if not exists public.reels (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  video_path text not null,
  caption text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists reels_created_idx on public.reels(created_at desc);

-- Create profile records from signup metadata (the app can also create a fallback profile).
create or replace function public.rays_create_profile()
returns trigger language plpgsql security definer set search_path=public
as $$
declare candidate text;
begin
  candidate := coalesce(nullif(regexp_replace(lower(coalesce(new.raw_user_meta_data->>'username','')), '[^a-z0-9_]', '', 'g'), ''), 'member');
  candidate := left(candidate, 30);
  if exists(select 1 from public.user_profiles p where lower(p.username)=lower(candidate)) then
    candidate := left(candidate, 24) || '_' || left(replace(new.id::text,'-',''),5);
  end if;
  insert into public.user_profiles(id,username)
  values(new.id,candidate)
  on conflict(id) do nothing;
  return new;
end;
$$;
drop trigger if exists rays_auth_user_profile on auth.users;
create trigger rays_auth_user_profile after insert on auth.users
for each row execute function public.rays_create_profile();

-- Direct-message creation is atomic and only returns a conversation the caller belongs to.
create or replace function public.create_direct_conversation(target_user uuid)
returns uuid language plpgsql security definer set search_path=public
as $$
declare existing_id uuid; new_id uuid;
begin
  if auth.uid() is null then raise exception 'You must be signed in.'; end if;
  if target_user is null or target_user = auth.uid() then raise exception 'Choose another member.'; end if;
  if not exists(select 1 from public.user_profiles where id=target_user) then raise exception 'Member not found.'; end if;
  select cm1.conversation_id into existing_id
  from public.conversation_members cm1
  join public.conversation_members cm2 on cm1.conversation_id=cm2.conversation_id
  where cm1.user_id=auth.uid() and cm2.user_id=target_user
    and (select count(*) from public.conversation_members cm3 where cm3.conversation_id=cm1.conversation_id)=2
  limit 1;
  if existing_id is not null then return existing_id; end if;
  insert into public.conversations default values returning id into new_id;
  insert into public.conversation_members(conversation_id,user_id)
  values(new_id,auth.uid()),(new_id,target_user);
  return new_id;
end;
$$;
revoke all on function public.create_direct_conversation(uuid) from public;
grant execute on function public.create_direct_conversation(uuid) to authenticated;

alter table public.user_profiles enable row level security;
alter table public.posts enable row level security;
alter table public.likes enable row level security;
alter table public.comments enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;
alter table public.music_tracks enable row level security;
alter table public.stories enable row level security;
alter table public.reels enable row level security;

-- SECURITY DEFINER avoids recursive RLS checks when policies inspect membership.
create or replace function public.rays_is_conversation_member(check_conversation uuid, check_user uuid default auth.uid())
returns boolean language sql stable security definer set search_path=public
as $ select exists(select 1 from public.conversation_members where conversation_id=check_conversation and user_id=check_user) $;
revoke all on function public.rays_is_conversation_member(uuid,uuid) from public;
grant execute on function public.rays_is_conversation_member(uuid,uuid) to authenticated;

drop policy if exists "profiles are visible to members" on public.user_profiles;
create policy "profiles are visible to members" on public.user_profiles for select to authenticated using(true);
drop policy if exists "members create their profile" on public.user_profiles;
create policy "members create their profile" on public.user_profiles for insert to authenticated with check(id=auth.uid());
drop policy if exists "members update their profile" on public.user_profiles;
create policy "members update their profile" on public.user_profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());

drop policy if exists "posts visible to members" on public.posts;
create policy "posts visible to members" on public.posts for select to authenticated using(true);
drop policy if exists "members publish posts" on public.posts;
create policy "members publish posts" on public.posts for insert to authenticated with check(user_id=auth.uid());
drop policy if exists "authors update posts" on public.posts;
create policy "authors update posts" on public.posts for update to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
drop policy if exists "authors delete posts" on public.posts;
create policy "authors delete posts" on public.posts for delete to authenticated using(user_id=auth.uid());

drop policy if exists "likes visible to members" on public.likes;
create policy "likes visible to members" on public.likes for select to authenticated using(true);
drop policy if exists "members like as themselves" on public.likes;
create policy "members like as themselves" on public.likes for insert to authenticated with check(user_id=auth.uid());
drop policy if exists "members remove own likes" on public.likes;
create policy "members remove own likes" on public.likes for delete to authenticated using(user_id=auth.uid());

drop policy if exists "comments visible to members" on public.comments;
create policy "comments visible to members" on public.comments for select to authenticated using(true);
drop policy if exists "members add comments" on public.comments;
create policy "members add comments" on public.comments for insert to authenticated with check(user_id=auth.uid());
drop policy if exists "authors delete comments" on public.comments;
create policy "authors delete comments" on public.comments for delete to authenticated using(user_id=auth.uid());

drop policy if exists "members read their conversations" on public.conversations;
create policy "members read their conversations" on public.conversations for select to authenticated
using(public.rays_is_conversation_member(id,auth.uid()));
drop policy if exists "members read conversation membership" on public.conversation_members;
create policy "members read conversation membership" on public.conversation_members for select to authenticated using(public.rays_is_conversation_member(conversation_id,auth.uid()));
drop policy if exists "members read conversation messages" on public.messages;
create policy "members read conversation messages" on public.messages for select to authenticated using(
  public.rays_is_conversation_member(messages.conversation_id,auth.uid())
);
drop policy if exists "members send their own messages" on public.messages;
create policy "members send their own messages" on public.messages for insert to authenticated with check(
  sender_id=auth.uid() and exists(select 1 from public.conversation_members m where m.conversation_id=messages.conversation_id and m.user_id=auth.uid())
);
drop policy if exists "members mark received messages read" on public.messages;
create policy "members mark received messages read" on public.messages for update to authenticated using(
  exists(select 1 from public.conversation_members m where m.conversation_id=messages.conversation_id and m.user_id=auth.uid())
) with check(
  exists(select 1 from public.conversation_members m where m.conversation_id=messages.conversation_id and m.user_id=auth.uid())
);

drop policy if exists "music visible to members" on public.music_tracks;
create policy "music visible to members" on public.music_tracks for select to authenticated using(true);
drop policy if exists "artists add their tracks" on public.music_tracks;
create policy "artists add their tracks" on public.music_tracks for insert to authenticated with check(artist_id=auth.uid());
drop policy if exists "artists remove their tracks" on public.music_tracks;
create policy "artists remove their tracks" on public.music_tracks for delete to authenticated using(artist_id=auth.uid());

drop policy if exists "active stories visible to members" on public.stories;
create policy "active stories visible to members" on public.stories for select to authenticated using(expires_at>now());
drop policy if exists "members publish stories" on public.stories;
create policy "members publish stories" on public.stories for insert to authenticated with check(user_id=auth.uid());
drop policy if exists "members delete own stories" on public.stories;
create policy "members delete own stories" on public.stories for delete to authenticated using(user_id=auth.uid());

drop policy if exists "reels visible to members" on public.reels;
create policy "reels visible to members" on public.reels for select to authenticated using(true);
drop policy if exists "members publish reels" on public.reels;
create policy "members publish reels" on public.reels for insert to authenticated with check(user_id=auth.uid());
drop policy if exists "members delete own reels" on public.reels;
create policy "members delete own reels" on public.reels for delete to authenticated using(user_id=auth.uid());

-- Storage buckets used by the current application.
insert into storage.buckets(id,name,public,file_size_limit)
values
 ('profile-photos','profile-photos',true,5242880),
 ('message-media','message-media',false,10485760),
 ('rays-music','rays-music',true,20971520),
 ('social-media','social-media',true,104857600)
on conflict(id) do update set public=excluded.public,file_size_limit=excluded.file_size_limit;

drop policy if exists "public can view profile photos" on storage.objects;
create policy "public can view profile photos" on storage.objects for select using(bucket_id='profile-photos');
drop policy if exists "members upload own profile photos" on storage.objects;
create policy "members upload own profile photos" on storage.objects for insert to authenticated with check(bucket_id='profile-photos' and (storage.foldername(name))[2]=auth.uid()::text);
drop policy if exists "members update own profile photos" on storage.objects;
create policy "members update own profile photos" on storage.objects for update to authenticated using(bucket_id='profile-photos' and (storage.foldername(name))[2]=auth.uid()::text) with check(bucket_id='profile-photos' and (storage.foldername(name))[2]=auth.uid()::text);

drop policy if exists "conversation members access shared media" on storage.objects;
create policy "conversation members access shared media" on storage.objects for select to authenticated using(
  bucket_id='message-media' and exists(
    select 1 from public.conversation_members m
    where m.conversation_id=((storage.foldername(name))[1])::uuid and m.user_id=auth.uid()
  )
);
drop policy if exists "conversation members upload own media" on storage.objects;
create policy "conversation members upload own media" on storage.objects for insert to authenticated with check(
  bucket_id='message-media' and (storage.foldername(name))[2]=auth.uid()::text and exists(
    select 1 from public.conversation_members m
    where m.conversation_id=((storage.foldername(name))[1])::uuid and m.user_id=auth.uid()
  )
);

drop policy if exists "members view music" on storage.objects;
create policy "members view music" on storage.objects for select to authenticated using(bucket_id='rays-music');
drop policy if exists "artists upload own music" on storage.objects;
create policy "artists upload own music" on storage.objects for insert to authenticated with check(bucket_id='rays-music' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "artists delete own music" on storage.objects;
create policy "artists delete own music" on storage.objects for delete to authenticated using(bucket_id='rays-music' and (storage.foldername(name))[1]=auth.uid()::text);

drop policy if exists "public can view social media" on storage.objects;
create policy "public can view social media" on storage.objects for select using(bucket_id='social-media');
drop policy if exists "members upload own social media" on storage.objects;
create policy "members upload own social media" on storage.objects for insert to authenticated with check(bucket_id='social-media' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "members delete own social media" on storage.objects;
create policy "members delete own social media" on storage.objects for delete to authenticated using(bucket_id='social-media' and (storage.foldername(name))[1]=auth.uid()::text);

-- Notifications and triggers.
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  message text not null default 'interacted with you.',
  type text not null default 'activity',
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists notifications_recipient_created_idx on public.notifications(recipient_id,created_at desc);
alter table public.notifications enable row level security;
drop policy if exists "Users can read their own notifications" on public.notifications;
create policy "Users can read their own notifications" on public.notifications for select to authenticated using(recipient_id=auth.uid());
drop policy if exists "Users can mark their own notifications read" on public.notifications;
create policy "Users can mark their own notifications read" on public.notifications for update to authenticated using(recipient_id=auth.uid()) with check(recipient_id=auth.uid());

create or replace function public.rays_notify_post_like()
returns trigger language plpgsql security definer set search_path=public
as $$
declare owner_id uuid;
begin
  select user_id into owner_id from public.posts where id=new.post_id;
  if owner_id is not null and owner_id<>new.user_id then
    insert into public.notifications(recipient_id,actor_id,message,type) values(owner_id,new.user_id,'liked your post.','like');
  end if;
  return new;
end;
$$;
create or replace function public.rays_notify_comment()
returns trigger language plpgsql security definer set search_path=public
as $$
declare owner_id uuid; parent_owner uuid;
begin
  select user_id into owner_id from public.posts where id=new.post_id;
  if new.parent_comment_id is not null then
    select user_id into parent_owner from public.comments where id=new.parent_comment_id;
    if parent_owner is not null and parent_owner<>new.user_id then
      insert into public.notifications(recipient_id,actor_id,message,type) values(parent_owner,new.user_id,'replied to your comment.','reply');
    end if;
  end if;
  if owner_id is not null and owner_id<>new.user_id and owner_id is distinct from parent_owner then
    insert into public.notifications(recipient_id,actor_id,message,type) values(owner_id,new.user_id,'commented on your post.','comment');
  end if;
  return new;
end;
$$;
drop trigger if exists rays_notify_post_like_trigger on public.likes;
create trigger rays_notify_post_like_trigger after insert on public.likes for each row execute function public.rays_notify_post_like();
drop trigger if exists rays_notify_comment_trigger on public.comments;
create trigger rays_notify_comment_trigger after insert on public.comments for each row execute function public.rays_notify_comment();

do $$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='notifications') then
    execute 'alter publication supabase_realtime add table public.notifications';
  end if;
end $$;
