begin;

create function public.account_storage_files(account uuid)
returns table(bucket_id text, name text)
language sql security definer set search_path = '' as $$
  select o.bucket_id, o.name from storage.objects o
  where o.owner_id = account::text
     or (o.bucket_id in ('timelapses','thumbnails') and lower(split_part(o.name,'/',1)) = account::text)
     or (o.bucket_id = 'avatars' and lower(o.name) = account::text || '.jpg')
  limit 100;
$$;

create function public.erase_pigeon_account(account uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.account_storage_files(account)) then
    raise exception 'Storage cleanup pending';
  end if;
  delete from public.friend_requests where sender_uid = account or receiver_uid = account;
  delete from public.group_invites where lower(inviter_uid::text) = account::text or lower(invitee_uid::text) = account::text;
  update public.study_groups set member_uids = array(select v from unnest(member_uids) v where lower(v::text) <> account::text)
    where exists (select from unnest(member_uids) v where lower(v::text) = account::text);
  update public.study_groups set creator_uid = member_uids[1] where lower(creator_uid::text) = account::text and cardinality(member_uids) > 0;
  delete from public.study_groups where lower(creator_uid::text) = account::text;

  update public.fantasy_leagues set draft_order = array(select v from unnest(draft_order) v where lower(v) <> account::text)
    where exists (select from unnest(draft_order) v where lower(v) = account::text);
  update public.fantasy_punishments set approval_votes = array(select v from unnest(approval_votes) v where lower(v) <> account::text)
    where exists (select from unnest(approval_votes) v where lower(v) = account::text);
  delete from public.fantasy_roster_slots where lower(player_uid) = account::text;
  delete from public.fantasy_draft_picks where lower(player_uid) = account::text;
  delete from public.fantasy_manager_ratings where lower(manager_uid) = account::text;
  delete from public.fantasy_league_invites where lower(inviter_uid) = account::text or lower(invitee_uid) = account::text;
  delete from public.fantasy_punishments where lower(target_uid) = account::text;
  update public.fantasy_teams set owner_uid = 'deleted-' || id, team_name = 'Former member' where lower(owner_uid) = account::text;
  update public.fantasy_leagues set member_uids = array(select v from unnest(member_uids) v where lower(v) <> account::text)
    where exists (select from unnest(member_uids) v where lower(v) = account::text);
  update public.fantasy_leagues set commissioner_uid = coalesce(member_uids[1], 'deleted-' || id) where lower(commissioner_uid) = account::text;

  delete from public.timelapses where author_id = account;
  update public.timelapses set liked_by_uids = array(select v from unnest(liked_by_uids) v where lower(v::text) <> account::text),
    like_count = greatest(like_count - 1, 0) where exists (select from unnest(liked_by_uids) v where lower(v::text) = account::text);
  update public.users set friend_uids = array(select v from unnest(friend_uids) v where lower(v::text) <> account::text)
    where exists (select from unnest(friend_uids) v where lower(v::text) = account::text);
  update public.users set pending_friend_request_uids = array(select v from unnest(pending_friend_request_uids) v where lower(v::text) <> account::text)
    where exists (select from unnest(pending_friend_request_uids) v where lower(v::text) = account::text);
  delete from public.users where uid = account;
  delete from auth.users where id = account;
end;
$$;

revoke all on function public.account_storage_files(uuid), public.erase_pigeon_account(uuid) from public, anon, authenticated;
grant execute on function public.account_storage_files(uuid), public.erase_pigeon_account(uuid) to service_role;
commit;
