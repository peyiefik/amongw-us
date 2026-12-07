alter table public.game_rooms add column commander uuid;
alter table public.game_players add column investigated_week int not null default 0, add column investigations jsonb not null default '[]';
create or replace function public.game_action(action text, room_code text default null, player_secret uuid default null, nickname text default null, target uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.game_rooms%rowtype; p public.game_players%rowtype; n int; result jsonb; c text; leaders uuid[]; tally jsonb; eliminated uuid; finish boolean := false; outcome text;
begin
 if action in ('create','create_persistent') then
   c := upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
   insert into public.game_rooms(code,mode) values(c,case when action='create_persistent' then 'persistent' else 'classic' end) returning * into r;
 else
   select * into r from public.game_rooms where code=upper(trim(room_code)) for update;
   if not found then raise exception 'Room not found'; end if;
 end if;
 if action in ('create','create_persistent','join') then
   if r.phase <> 'lobby' then raise exception 'Lobby closed'; end if;
   if nickname is null or length(trim(nickname)) not between 1 and 30 then raise exception 'Invalid nickname'; end if;
   if (select count(*) from public.game_players where room=r.code)>=10 then raise exception 'Squad full'; end if;
   if exists(select 1 from public.game_players where room=r.code and lower(name)=lower(trim(nickname))) then raise exception 'Nickname taken'; end if;
   insert into public.game_players(room,name) values(r.code,trim(nickname)) returning * into p;
   if r.host is null then update public.game_rooms set host=p.id where code=r.code returning * into r; end if;
 else
   select * into p from public.game_players where room=r.code and secret=player_secret;
   if not found then raise exception 'Session expired'; end if;
   if action in ('start','voting','reveal','reset','next','attendance') and p.id<>r.host then raise exception 'Host only'; end if;
   case action
   when 'state' then null;
   when 'attendance' then
     if r.mode<>'persistent' or r.phase not in ('lobby','between') then raise exception 'Attendance is locked'; end if;
     if not exists(select 1 from public.game_players where room=r.code and id=target and not banished) then raise exception 'Invalid attendee'; end if;
     update public.game_players set present=not present where room=r.code and id=target;
   when 'start' then
     if r.phase<>'lobby' or (select count(*) from public.game_players where room=r.code)<3 then raise exception 'Need at least three players in lobby'; end if;
     if r.mode='persistent' and (select count(*) from public.game_players where room=r.code and not banished and present)<3 then raise exception 'At least three active attendees required'; end if;
     update public.game_rooms set phase='raid',impostor=(select id from public.game_players where room=r.code order by random() limit 1) where code=r.code returning * into r;
     if r.mode='persistent' then
       update public.game_rooms set commander=(select id from public.game_players where room=r.code and id<>r.impostor order by random() limit 1) where code=r.code returning * into r;
     end if;
   when 'next' then
     if r.mode<>'persistent' or r.phase<>'between' then raise exception 'Season not waiting'; end if;
     if (select count(*) from public.game_players where room=r.code and not banished and present)<3 then raise exception 'At least three active attendees required'; end if;
     update public.game_players set vote=null where room=r.code;
     update public.game_rooms set phase='raid',week=week+1,kill_used=false,pending_victim=null,tied='{}'::uuid[],tie_round=0 where code=r.code returning * into r;
   when 'investigate' then
     if r.mode<>'persistent' or r.phase<>'raid' or p.banished or not (p.id=r.impostor or p.id=coalesce(r.commander,'00000000-0000-0000-0000-000000000000'::uuid)) then raise exception 'Investigation unavailable'; end if;
     if p.investigated_week=r.week or (p.id=r.impostor and r.kill_used) then raise exception 'Weekly ability already used'; end if;
     if target is null or target=p.id or not exists(select 1 from public.game_players where room=r.code and id=target and not banished) then raise exception 'Invalid investigation target'; end if;
     update public.game_players set investigated_week=r.week,investigations=investigations||jsonb_build_array(jsonb_build_object('week',r.week,'target',target,'match',case when p.id=r.impostor then coalesce(target=r.commander,false) else target=r.impostor end)) where id=p.id returning * into p;
     if p.id=r.impostor then update public.game_rooms set kill_used=true where code=r.code returning * into r; end if;
   when 'kill' then
     if r.mode<>'persistent' or r.phase<>'raid' or p.id<>r.impostor or not p.present or p.banished or r.kill_used then raise exception 'Elimination unavailable'; end if;
     if target is null or target=p.id or not exists(select 1 from public.game_players where room=r.code and id=target and present and not banished) then raise exception 'Invalid victim'; end if;
     update public.game_rooms set kill_used=true,pending_victim=target where code=r.code returning * into r;
   when 'voting' then
     if r.phase<>'raid' then raise exception 'Raid not active'; end if;
     if r.mode='persistent' and r.pending_victim is not null then
       update public.game_players set banished=true where room=r.code and id=r.pending_victim;
       select count(*) into n from public.game_players where room=r.code and not banished;
       update public.game_rooms set phase=case when n<=2 then 'results' else 'voting' end,
       winner=case when n<=2 then 'impostor' else null end,
       history=history||jsonb_build_array(jsonb_build_object('week',r.week,'player',r.pending_victim,'role',case when r.pending_victim=r.commander then 'commander' else 'raider' end,'reason','kill')),
       pending_victim=null where code=r.code returning * into r;
     else
       update public.game_rooms set phase='voting' where code=r.code returning * into r;
     end if;
   when 'vote' then
     if r.phase<>'voting' or p.vote is not null or p.banished or not p.present then raise exception 'Voting unavailable'; end if;
     if target is null or target=p.id or (target='00000000-0000-0000-0000-000000000000'::uuid and r.mode<>'persistent') or (target<>'00000000-0000-0000-0000-000000000000'::uuid and not exists(select 1 from public.game_players where room=r.code and id=target and not banished and present)) or (cardinality(r.tied)>0 and not (target=any(r.tied))) then raise exception 'Invalid target'; end if;
     update public.game_players set vote=target where id=p.id returning * into p;
     if not exists(select 1 from public.game_players where room=r.code and not banished and present and vote is null) then finish:=true; end if;
   when 'reveal' then
     if r.phase<>'voting' then raise exception 'Voting not active'; end if;
     if r.mode='persistent' then raise exception 'All active players must vote'; end if; finish:=true;
   when 'reset' then
     if r.phase<>'results' then raise exception 'Round not finished'; end if;
     update public.game_players set vote=null,banished=false,present=true,investigated_week=0,investigations='[]'::jsonb where room=r.code;
     update public.game_rooms set phase='lobby',impostor=null,commander=null,week=1,kill_used=false,pending_victim=null,history='[]'::jsonb,tied='{}'::uuid[],tie_round=0,winner=null where code=r.code returning * into r;
     p.vote := null;
   else raise exception 'Unknown action';
   end case;
 end if;
 if finish then
   if r.mode='classic' then
     update public.game_rooms set phase='results' where code=r.code returning * into r;
   else
     select array_agg(vote order by vote) into leaders from
       (select vote,count(*) as cnt from public.game_players where room=r.code and not banished and present and vote is not null group by vote) q
       where cnt=(select max(cnt) from (select count(*) as cnt from public.game_players where room=r.code and not banished and present and vote is not null group by vote) z);
     select coalesce(jsonb_object_agg(vote::text,cnt),'{}'::jsonb) into tally from
       (select vote,count(*) as cnt from public.game_players where room=r.code and not banished and present and vote is not null group by vote) q;
     if cardinality(leaders)>1 and r.tie_round=0 then
       update public.game_players set vote=null where room=r.code;
       update public.game_rooms set tied=leaders,tie_round=1 where code=r.code returning * into r;
     elsif cardinality(leaders)>1 or leaders[1]='00000000-0000-0000-0000-000000000000'::uuid then
       update public.game_rooms set phase='between',tied='{}'::uuid[],tie_round=0,
       history=history||jsonb_build_array(jsonb_build_object('week',r.week,'player',null,'role',null,'tally',tally,'reason',case when cardinality(leaders)>1 then 'tie' else 'skip' end))
       where code=r.code returning * into r;
     else
       eliminated:=leaders[1];
       update public.game_players set banished=true where id=eliminated;
       select count(*) into n from public.game_players where room=r.code and not banished;
       outcome:=case when eliminated=r.impostor then 'raiders' when n<=2 then 'impostor' else null end;
       update public.game_rooms set phase=case when outcome is null then 'between' else 'results' end,winner=outcome,tied='{}'::uuid[],tie_round=0,
       history=history||jsonb_build_array(jsonb_build_object('week',r.week,'player',eliminated,'role',case when eliminated=r.impostor then 'impostor' when eliminated=r.commander then 'commander' else 'raider' end,'tally',tally))
       where code=r.code returning * into r;
     end if;
   end if;
 end if;
 select * into p from public.game_players where id=p.id;
 select jsonb_build_object('code',r.code,'phase',r.phase,'mode',r.mode,'week',r.week,'history',r.history,'tied',to_jsonb(r.tied),'winner',r.winner,'banished',p.banished,'present',p.present,'can_kill',(r.mode='persistent' and r.phase='raid' and p.id=r.impostor and p.present and not p.banished and not r.kill_used),'kill_locked',case when p.id=r.impostor then r.kill_used and p.investigated_week<>r.week else false end,'can_investigate',(r.mode='persistent' and r.phase='raid' and not p.banished and p.investigated_week<>r.week and (p.id=coalesce(r.commander,'00000000-0000-0000-0000-000000000000'::uuid) or (p.id=r.impostor and not r.kill_used))),'investigations',p.investigations,'host',r.host=p.id,'me',p.id,'secret',p.secret,
 'players',(select jsonb_agg(jsonb_build_object('id',id,'name',name,'voted',vote is not null,'banished',banished,'present',present) order by name) from public.game_players where room=r.code),
 'role',case when r.phase='lobby' or p.banished then null when r.impostor=p.id then 'impostor' when r.commander=p.id then 'commander' else 'raider' end,
 'vote',p.vote,
 'results',case when r.phase='results' then jsonb_build_object('impostor',r.impostor,'commander',r.commander,'votes',coalesce((select jsonb_object_agg(id::text,vote) from public.game_players where room=r.code and vote is not null),'{}'::jsonb)) else null end)
 into result;
 return result;
end $$;
revoke all on function public.game_action(text,text,uuid,text,uuid) from public;
grant execute on function public.game_action(text,text,uuid,text,uuid) to anon,authenticated;
