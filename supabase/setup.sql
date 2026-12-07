-- Run once in a new Supabase project.
create table public.game_rooms (
 code text primary key, phase text not null default 'lobby',
 host uuid, impostor uuid, created_at timestamptz not null default now()
);
create table public.game_players (
 id uuid primary key default gen_random_uuid(), room text not null references public.game_rooms(code) on delete cascade,
 secret uuid not null unique default gen_random_uuid(), name text not null, vote uuid,
 unique(room,name)
);
alter table public.game_rooms enable row level security;
alter table public.game_players enable row level security;
revoke all on public.game_rooms, public.game_players from anon, authenticated;
create or replace function public.game_action(action text, room_code text default null, player_secret uuid default null, nickname text default null, target uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.game_rooms%rowtype; p public.game_players%rowtype; n int; result jsonb; c text;
begin
 if action = 'create' then
   c := upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
   insert into public.game_rooms(code) values(c) returning * into r;
 else
   select * into r from public.game_rooms where code=upper(trim(room_code)) for update;
   if not found then raise exception 'Room not found'; end if;
 end if;
 if action in ('create','join') then
   if r.phase <> 'lobby' then raise exception 'Lobby closed'; end if;
   if nickname is null or length(trim(nickname)) not between 1 and 30 then raise exception 'Invalid nickname'; end if;
   if (select count(*) from public.game_players where room=r.code)>=10 then raise exception 'Squad full'; end if;
   if exists(select 1 from public.game_players where room=r.code and lower(name)=lower(trim(nickname))) then raise exception 'Nickname taken'; end if;
   insert into public.game_players(room,name) values(r.code,trim(nickname)) returning * into p;
   if r.host is null then update public.game_rooms set host=p.id where code=r.code returning * into r; end if;
 else
   select * into p from public.game_players where room=r.code and secret=player_secret;
   if not found then raise exception 'Session expired'; end if;
   if action in ('start','voting','reveal','reset') and p.id<>r.host then raise exception 'Commander only'; end if;
   case action
   when 'state' then null;
   when 'start' then
     if r.phase<>'lobby' or (select count(*) from public.game_players where room=r.code)<3 then raise exception 'Need at least three players in lobby'; end if;
     update public.game_rooms set phase='raid',impostor=(select id from public.game_players where room=r.code order by random() limit 1) where code=r.code returning * into r;
   when 'voting' then
     if r.phase<>'raid' then raise exception 'Raid not active'; end if;
     update public.game_rooms set phase='voting' where code=r.code returning * into r;
   when 'vote' then
     if r.phase<>'voting' or p.vote is not null then raise exception 'Voting unavailable'; end if;
     if target is null or target=p.id or not exists(select 1 from public.game_players where room=r.code and id=target) then raise exception 'Invalid target'; end if;
     update public.game_players set vote=target where id=p.id returning * into p;
     if not exists(select 1 from public.game_players where room=r.code and vote is null) then update public.game_rooms set phase='results' where code=r.code returning * into r; end if;
   when 'reveal' then
     if r.phase<>'voting' then raise exception 'Voting not active'; end if;
     update public.game_rooms set phase='results' where code=r.code returning * into r;
   when 'reset' then
     if r.phase<>'results' then raise exception 'Round not finished'; end if;
     update public.game_players set vote=null where room=r.code;
     update public.game_rooms set phase='lobby',impostor=null where code=r.code returning * into r;
     p.vote := null;
   else raise exception 'Unknown action';
   end case;
 end if;
 select jsonb_build_object('code',r.code,'phase',r.phase,'host',r.host=p.id,'me',p.id,'secret',p.secret,
 'players',(select jsonb_agg(jsonb_build_object('id',id,'name',name,'voted',vote is not null) order by name) from public.game_players where room=r.code),
 'role',case when r.phase='lobby' then null when r.impostor=p.id then 'impostor' else 'raider' end,
 'vote',p.vote,
 'results',case when r.phase='results' then jsonb_build_object('impostor',r.impostor,'votes',coalesce((select jsonb_object_agg(id::text,vote) from public.game_players where room=r.code and vote is not null),'{}'::jsonb)) else null end)
 into result;
 return result;
end $$;
revoke all on function public.game_action(text,text,uuid,text,uuid) from public;
grant execute on function public.game_action(text,text,uuid,text,uuid) to anon,authenticated;
