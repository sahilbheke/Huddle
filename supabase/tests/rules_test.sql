-- Rules engine tests. Run with: npm run db:test (plain Postgres 15+, no Supabase needed).
\set ON_ERROR_STOP on

insert into auth.users (id, phone) values
  ('00000000-0000-0000-0000-00000000000a', '+919800000001'),
  ('00000000-0000-0000-0000-00000000000b', '+919800000002'),
  ('00000000-0000-0000-0000-00000000000c', '+919800000003');

create function pg_temp.as_user(p text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', p, false) $$;
create function pg_temp.expect_error(p_sql text, p_msg text) returns void language plpgsql as $$
begin
  execute p_sql;
  raise exception 'expected error "%" but the statement succeeded: %', p_msg, p_sql;
exception when others then
  if sqlerrm not like '%' || p_msg || '%' then
    raise exception 'expected error "%", got "%"', p_msg, sqlerrm;
  end if;
end $$;
grant execute on all functions in schema pg_temp to authenticated;

set role authenticated;

-- Profiles are created from auth users, with the phone hashed
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
do $$ begin
  assert (select phone_hash from profiles where id = auth.uid()) = encode(sha256('919800000001'::bytea), 'hex'), 'phone hash';
end $$;
update profiles set name = 'Sahil' where id = auth.uid();

-- Owner creates a fitness space: six activity types are seeded
select set_config('t.space', create_space('Daily Movement', 'fitness', 2, 2, true)::text, false);
select set_config('t.code', (select invite_code from spaces where id = current_setting('t.space')::uuid), false);
do $$ begin
  assert (select count(*) from activity_types where space_id = current_setting('t.space')::uuid) = 6, 'six types';
  assert (select role from space_members where user_id = auth.uid()) = 'owner', 'owner role';
end $$;
select set_config('t.run', (select id::text from activity_types where key = 'run'), false);
select set_config('t.swim', (select id::text from activity_types where key = 'swim'), false);

-- An outsider sees nothing and cannot post
select pg_temp.as_user('00000000-0000-0000-0000-00000000000c');
do $$ begin
  assert (select count(*) from spaces) = 0, 'outsider sees no spaces';
  assert (select count(*) from activity_types) = 0, 'outsider sees no types';
end $$;
select pg_temp.expect_error(format($q$select create_checkin(%L, %L, '{"dist":5}')$q$, current_setting('t.space'), current_setting('t.run')), 'not a member');

-- A friend joins with the invite code
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select join_space(current_setting('t.code'));
update profiles set name = 'Priya' where id = auth.uid();
do $$ begin
  assert (select count(*) from spaces) = 1, 'member sees the space';
  assert (select count(*) from profiles) = 2, 'member sees space mates';
end $$;

-- Required field missing: refused, and the message names the field
select pg_temp.expect_error(format($q$select create_checkin(%L, %L, '{"time":30}')$q$, current_setting('t.space'), current_setting('t.run')), 'missing_fields');
select pg_temp.expect_error(format($q$select create_checkin(%L, %L, '{"dist":0}')$q$, current_setting('t.space'), current_setting('t.run')), 'missing_fields');

-- A 5 km run in 24 minutes: accepted, day marked done, fastest 5K = 1440 s
select create_checkin(current_setting('t.space')::uuid, current_setting('t.run')::uuid, '{"dist":5,"time":24,"junk":"x"}', 'Tempo run');
do $$ begin
  assert (select vals from checkins limit 1) = '{"dist":5,"time":24}'::jsonb, 'unknown keys dropped';
  assert (select status from day_status where user_id = auth.uid()) = 'done', 'day done';
  assert (select value from records where kind = 'fastest_5k') = 1440, 'fastest 5k';
  assert (select value from records where kind = 'best:run') = 5, 'longest run';
end $$;

-- Group chat is never rate-limited, whatever the hourly setting.
select send_message(current_setting('t.space')::uuid, 'Who is up for Sunday?');
select send_message(current_setting('t.space')::uuid, 'and Monday?');
select send_message(current_setting('t.space')::uuid, 'and Tuesday?');
-- The hourly limit (2) applies to activity check-ins only. b already has one run;
-- a second is fine, the third is refused.
select create_checkin(current_setting('t.space')::uuid, current_setting('t.run')::uuid, '{"dist":5,"time":26}');
select pg_temp.expect_error(format($q$select create_checkin(%L, %L, '{"dist":5,"time":27}')$q$,
  current_setting('t.space'), current_setting('t.run')), 'hourly_limit');

-- Members cannot change the rules
update spaces set posts_per_hour = 0 where id = current_setting('t.space')::uuid;
do $$ begin
  assert (select posts_per_hour from spaces) = 2, 'member update ignored';
end $$;

-- Owner turns the limit off (0) and hides nothing on swim except laps, which is dropped
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
update spaces set posts_per_hour = 0 where id = current_setting('t.space')::uuid;
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select send_message(current_setting('t.space')::uuid, 'no limit now');
select create_checkin(current_setting('t.space')::uuid, current_setting('t.swim')::uuid, '{"dist":800,"time":20,"laps":32}');
do $$ begin
  assert (select vals from checkins where type_id = current_setting('t.swim')::uuid) = '{"dist":800,"time":20}'::jsonb, 'hidden field dropped';
end $$;

-- A slower 5K does not replace the record
select create_checkin(current_setting('t.space')::uuid, current_setting('t.run')::uuid, '{"dist":5,"time":30}');
do $$ begin
  assert (select value from records where kind = 'fastest_5k') = 1440, 'record kept';
end $$;

-- Owner chat off: messages refused
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
update spaces set chat_enabled = false where id = current_setting('t.space')::uuid;
select pg_temp.expect_error(format($q$select send_message(%L, 'hi')$q$, current_setting('t.space')), 'chat_off');

-- Only the owner grants admin access
select set_member_role(current_setting('t.space')::uuid, '00000000-0000-0000-0000-00000000000b', 'admin');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select pg_temp.expect_error(format($q$select set_member_role(%L, %L, 'member')$q$, current_setting('t.space'), '00000000-0000-0000-0000-00000000000a'), 'only the owner');

-- Admin cannot hide the primary field (database constraint)
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select pg_temp.expect_error($q$update activity_fields set state = 'hidden' where is_primary$q$, 'check constraint');

reset role;

-- Closing days: rest days first, then missed. Owner (a) has not posted today.
do $$
declare s uuid := current_setting('t.space')::uuid; d date := (now() at time zone 'Asia/Kolkata')::date;
begin
  update space_members set joined_at = now() - interval '10 days' where space_id = s;
  perform close_day(s, d);
  perform close_day(s, d); -- idempotent
  assert (select status from day_status where user_id = '00000000-0000-0000-0000-00000000000a' and local_date = d) = 'rest', 'first miss uses a rest day';
  assert (select status from day_status where user_id = '00000000-0000-0000-0000-00000000000b' and local_date = d) = 'done', 'done stays done';
  update spaces set rest_days_per_week = 1 where id = s;
  -- a second empty day in the same week has no rest day left
  if extract(isodow from d) > 1 then
    perform close_day(s, d - 1);
    if extract(isodow from d) > 2 then
      perform close_day(s, d - 2);
      assert (select count(*) from day_status where user_id = '00000000-0000-0000-0000-00000000000a'
              and local_date in (d - 1, d - 2) and status = 'missed') >= 1, 'missed after rest days run out';
    end if;
  end if;
end $$;

-- Board numbers
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
do $$ declare r record; begin
  select * into r from space_board(current_setting('t.space')::uuid) where name = 'Priya';
  assert r.streak >= 1 and r.done_today and r.kept_pct > 0, format('board for Priya: %s', r);
end $$;
reset role;


-- Feed, today numbers, cheers and photo paths (milestone 3)
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
do $$ declare s uuid := current_setting('t.space')::uuid; r record; n int; c uuid; begin
  select count(*) into n from space_feed(s);
  assert n = (select count(*) from checkins where space_id = s) + (select count(*) from messages where space_id = s), 'feed has every item';
  select * into r from space_feed(s) where kind = 'checkin' and type_key = 'run' limit 1;
  assert r.name = 'Priya' and r.type_label = 'Running' and jsonb_array_length(r.fields) = 2 and r.cheers = 0, format('feed check-in row: %s', r);
  assert (select bool_and(a.created_at >= b.created_at) from
           (select created_at, row_number() over () i from space_feed(s)) a
           join (select created_at, row_number() over () i from space_feed(s)) b on b.i = a.i + 1), 'feed newest first';
  assert (select count(*) from space_feed(s, null, 2)) = 2, 'feed limit';
  c := r.id;
  assert toggle_cheer(c) = true, 'cheer on';
  assert (select cheers from space_feed(s) where id = c) = 1 and (select cheered from space_feed(s) where id = c), 'cheer counted';
  assert toggle_cheer(c) = false, 'cheer off';
  assert (select cheers from space_feed(s) where id = c) = 0, 'cheer removed';
  select * into r from space_today(s);
  assert r.members = 2 and r.done >= 1, format('today: %s', r);
end $$;
select pg_temp.as_user('00000000-0000-0000-0000-00000000000c');
do $$ begin
  assert (select count(*) from space_feed(current_setting('t.space')::uuid)) = 0, 'outsider sees no feed';
  assert (select count(*) from space_today(current_setting('t.space')::uuid)) = 0, 'outsider sees no numbers';
end $$;
select pg_temp.expect_error(format($q$select toggle_cheer(%L)$q$, (select id from checkins limit 1)), 'not a member');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select pg_temp.expect_error(format($q$select create_checkin(%L, %L, '{"dist":3}', null, 'someone-else/x.jpg')$q$,
  current_setting('t.space'), current_setting('t.run')), 'photo does not belong');
select create_checkin(current_setting('t.space')::uuid, current_setting('t.run')::uuid, '{"dist":3}', null,
  current_setting('t.space') || '/00000000-0000-0000-0000-00000000000b/run.jpg');
reset role;


-- Board grid, records and admin settings (milestone 4+5)
set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
do $$ declare s uuid := current_setting('t.space')::uuid; n int; t int; begin
  select count(distinct user_id) into n from space_grid(s);
  assert n = 2, format('grid covers every member: %s', n);
  select count(*) into t from space_grid(s, 21) where user_id = '00000000-0000-0000-0000-00000000000b';
  assert t = 21, format('21 rows per member: %s', t);
  assert (select status from space_grid(s, 21) where user_id = '00000000-0000-0000-0000-00000000000b'
          order by day desc limit 1) in ('done','today'), 'latest day is today or done';
  assert exists (select 1 from space_records(s) where kind = 'fastest_5k'), 'records listed';
end $$;

-- A member of a second space still gets one row per day (the grid used to repeat
-- each day once per space the person belonged to), and the window reaches 3 months.
select create_space('Second space', 'study', 2, 2, true);
do $$ declare s uuid := current_setting('t.space')::uuid; t int; begin
  select count(*) into t from space_grid(s, 21) where user_id = '00000000-0000-0000-0000-00000000000b';
  assert t = 21, format('21 rows per member with two spaces: %s', t);
  select count(*) into t from space_grid(s, 92) where user_id = '00000000-0000-0000-0000-00000000000b';
  assert t = 92, format('92 rows for a three-month calendar: %s', t);
end $$;

-- A plain member cannot change settings; an admin can.
select pg_temp.expect_error(format($q$select update_space_rules(%L, 1, 1, true, true, true, true, true)$q$,
  current_setting('t.space')), 'only an admin');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');  -- owner
select update_space_rules(current_setting('t.space')::uuid, 3, 0, false, false, true, true, true);
do $$ declare r spaces; begin
  select * into r from spaces where id = current_setting('t.space')::uuid;
  assert r.rest_days_per_week = 3 and r.posts_per_hour = 0 and not r.chat_enabled and not r.photos_enabled, format('rules saved: %s', r);
end $$;
select pg_temp.expect_error(format($q$select update_space_rules(%L, 9, 1, true, true, true, true, true)$q$,
  current_setting('t.space')), 'rest days must be');
-- owner makes b an admin; b can then change an activity and a field
select set_member_role(current_setting('t.space')::uuid, '00000000-0000-0000-0000-00000000000b', 'admin');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
do $$ declare s uuid := current_setting('t.space')::uuid; v_type uuid; v_field uuid; begin
  select id into v_type from activity_types where space_id = s and key = 'swim';
  perform set_type_enabled(v_type, false);
  assert not (select enabled from activity_types where id = v_type), 'type disabled by admin';
  select f.id into v_field from activity_fields f join activity_types t on t.id = f.type_id
    where t.space_id = s and t.key = 'run' and f.key = 'time';
  perform set_field_state(v_field, 'required');
  assert (select state from activity_fields where id = v_field) = 'required', 'field state changed';
  -- the primary field cannot be hidden
  perform null;
end $$;
select pg_temp.expect_error(
  format($q$select set_field_state((select f.id from activity_fields f join activity_types t on t.id=f.type_id
    where t.space_id=%L and t.key='run' and f.is_primary), 'hidden')$q$, current_setting('t.space')),
  'main field cannot be hidden');
-- ---------------------------------------------------------------------------
-- Direct messages (milestone 7)
-- ---------------------------------------------------------------------------
-- a (owner) and b (member) share a space; c is an outsider.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
-- cannot message someone you share no space with, or yourself
select pg_temp.expect_error($q$select dm_open('00000000-0000-0000-0000-00000000000c')$q$, 'from your spaces');
select pg_temp.expect_error($q$select dm_open('00000000-0000-0000-0000-00000000000a')$q$, 'yourself');
-- open a thread with b, and opening again returns the same thread
select set_config('t.dm', dm_open('00000000-0000-0000-0000-00000000000b')::text, false);
do $$ begin
  assert dm_open('00000000-0000-0000-0000-00000000000b')::text = current_setting('t.dm'), 'dm_open is idempotent';
  assert (select count(*) from dm_threads) = 1, 'one thread';
end $$;
-- a sends two messages
select dm_send(current_setting('t.dm')::uuid, 'hey Priya');
select dm_send(current_setting('t.dm')::uuid, 'ready for today?');
-- b sees the thread with 2 unread, and the latest body
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
do $$ declare r record; begin
  select * into r from dm_list() where thread_id = current_setting('t.dm')::uuid;
  assert r.other_name = 'Sahil', format('other is Sahil: %s', r.other_name);
  assert r.unread = 2, format('two unread for b: %s', r.unread);
  assert r.last_body = 'ready for today?', format('last body: %s', r.last_body);
  assert (select count(*) from dm_thread_messages(current_setting('t.dm')::uuid)) = 2, 'b reads both messages';
end $$;
-- b reads the thread, then unread clears; b replies
select dm_mark_read(current_setting('t.dm')::uuid);
do $$ begin
  assert (select unread from dm_list() where thread_id = current_setting('t.dm')::uuid) = 0, 'unread cleared after read';
end $$;
select dm_send(current_setting('t.dm')::uuid, 'always');
-- a now has 1 unread (b''s reply)
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
do $$ begin
  assert (select unread from dm_list() where thread_id = current_setting('t.dm')::uuid) = 1, 'a has one unread reply';
end $$;
-- the outsider c cannot read the thread or its messages
select pg_temp.as_user('00000000-0000-0000-0000-00000000000c');
do $$ begin
  assert (select count(*) from dm_threads) = 0, 'outsider sees no threads';
  assert (select count(*) from dm_thread_messages(current_setting('t.dm')::uuid)) = 0, 'outsider reads no messages';
end $$;
select pg_temp.expect_error(format($q$select dm_send(%L, 'intrude')$q$, current_setting('t.dm')), 'not your conversation');
-- dm_contacts lists space mates, not the caller or outsiders
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
do $$ begin
  assert (select count(*) from dm_contacts()) = 1, 'a has one contact (b)';
  assert (select user_id from dm_contacts()) = '00000000-0000-0000-0000-00000000000b', 'contact is b';
end $$;

-- Space unread indicator: marking a space read clears its count.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select mark_space_read(current_setting('t.space')::uuid);
do $$ begin
  assert coalesce((select unread from space_unreads() where space_id = current_setting('t.space')::uuid), 0) = 0,
    'no unread right after marking read';
end $$;

-- ---------------------------------------------------------------------------
-- Leaving, forgetting, removing and deleting (milestone 8), on a fresh space
-- ---------------------------------------------------------------------------
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select set_config('t.ms', create_space('Temp Crew', 'custom', 2, 0, true)::text, false);
select set_config('t.mc', (select invite_code from spaces where id = current_setting('t.ms')::uuid), false);
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select join_space(current_setting('t.mc'));
select pg_temp.as_user('00000000-0000-0000-0000-00000000000c');
select join_space(current_setting('t.mc'));

-- b posts, then leaves: stays able to read, cannot post, shows as left.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select send_message(current_setting('t.ms')::uuid, 'hi from b');
select leave_space(current_setting('t.ms')::uuid);
do $$ declare s uuid := current_setting('t.ms')::uuid; begin
  assert not is_active_member(s), 'b is inactive after leaving';
  assert (select count(*) from space_feed(s)) >= 1, 'b still reads the history';
  assert (select left_at from space_members where space_id = s and user_id = auth.uid()) is not null, 'left_at set';
  assert (select left_at from my_spaces() where id = s) is not null, 'my_spaces shows the space as left';
  assert (select unread from my_spaces() where id = s) = 0, 'left space shows no unread';
end $$;
select pg_temp.expect_error(format($q$select send_message(%L, 'again')$q$, current_setting('t.ms')), 'not a member');
-- b forgets the space: it leaves their list.
select forget_space(current_setting('t.ms')::uuid);
do $$ begin assert (select count(*) from my_spaces() where id = current_setting('t.ms')::uuid) = 0, 'forgotten space is gone from the list'; end $$;

-- The owner cannot leave.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select pg_temp.expect_error(format($q$select leave_space(%L)$q$, current_setting('t.ms')), 'owner_cannot_leave');

-- An admin (c) can remove members, but not the owner or themselves.
select set_member_role(current_setting('t.ms')::uuid, '00000000-0000-0000-0000-00000000000c', 'admin');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000c');
select pg_temp.expect_error(format($q$select remove_member(%L, '00000000-0000-0000-0000-00000000000a')$q$, current_setting('t.ms')), 'owner cannot be removed');
select pg_temp.expect_error(format($q$select remove_member(%L, '00000000-0000-0000-0000-00000000000c')$q$, current_setting('t.ms')), 'remove yourself');
-- A plain member cannot remove anyone.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select remove_member(current_setting('t.ms')::uuid, '00000000-0000-0000-0000-00000000000c');
do $$ begin assert (select count(*) from space_members where space_id = current_setting('t.ms')::uuid and user_id = '00000000-0000-0000-0000-00000000000c') = 0, 'admin removed by owner'; end $$;

-- Only the owner deletes the space; then it is gone for everyone.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select pg_temp.expect_error(format($q$select delete_space(%L)$q$, current_setting('t.ms')), 'only the owner');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select delete_space(current_setting('t.ms')::uuid);
do $$ begin assert (select count(*) from spaces where id = current_setting('t.ms')::uuid) = 0, 'space deleted'; end $$;

-- Photo sharing: photo messages, deleting messages, removing check-in photos
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select set_config('t.ps', create_space('Photo Club', 'fitness', 2, 0, true)::text, false);
select set_config('t.pcode', (select invite_code from spaces where id = current_setting('t.ps')::uuid), false);
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select join_space(current_setting('t.pcode'));
-- A photo with no text is fine; a message with neither is refused.
select send_message(current_setting('t.ps')::uuid, null, current_setting('t.ps') || '/00000000-0000-0000-0000-00000000000b/a.jpg');
select send_message(current_setting('t.ps')::uuid, '  look  ', current_setting('t.ps') || '/00000000-0000-0000-0000-00000000000b/b.jpg');
select send_message(current_setting('t.ps')::uuid, 'text only');
select pg_temp.expect_error(format($q$select send_message(%L, '   ')$q$, current_setting('t.ps')), 'empty message');
select pg_temp.expect_error(format($q$select send_message(%L, 'hi', 'someone-else/x.jpg')$q$, current_setting('t.ps')), 'photo does not belong');
do $$ declare s uuid := current_setting('t.ps')::uuid; begin
  assert (select count(*) from space_feed(s) where kind = 'message' and photo_path is not null) = 2, 'feed has message photos';
  assert (select body from space_feed(s) where photo_path like '%/b.jpg') = 'look', 'caption trimmed';
  assert (select body from space_feed(s) where photo_path like '%/a.jpg') is null, 'photo-only message has no body';
end $$;
-- Someone else cannot delete b's message; b can, and gets the photo path back.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000c');
select join_space(current_setting('t.pcode'));
select pg_temp.expect_error(format($q$select delete_message(%L)$q$,
  (select id from messages where photo_path like '%/a.jpg')), 'only delete your own');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
do $$ begin
  assert delete_message((select id from messages where photo_path like '%/a.jpg')) like '%/a.jpg', 'delete returns photo path';
  assert (select count(*) from messages where photo_path like '%/a.jpg') = 0, 'message deleted';
end $$;
-- The owner (an admin) can delete anyone's message.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
do $$ begin
  assert delete_message((select id from messages where body = 'text only' and space_id = current_setting('t.ps')::uuid)) is null, 'no photo path';
end $$;
-- Check-in photo removal keeps the check-in.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select set_config('t.pc', (create_checkin(current_setting('t.ps')::uuid,
  (select id from activity_types where space_id = current_setting('t.ps')::uuid and key = 'run'), '{"dist":2}', null,
  current_setting('t.ps') || '/00000000-0000-0000-0000-00000000000b/run.jpg')).id::text, false);
select pg_temp.as_user('00000000-0000-0000-0000-00000000000c');
select pg_temp.expect_error(format($q$select remove_checkin_photo(%L)$q$, current_setting('t.pc')), 'only remove photos');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
do $$ begin
  assert remove_checkin_photo(current_setting('t.pc')::uuid) like '%/run.jpg', 'remove returns path';
  assert (select photo_path from checkins where id = current_setting('t.pc')::uuid) is null, 'photo cleared, check-in kept';
end $$;
-- Photos work in every space, even one whose old photos setting is off.
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
update spaces set photos_enabled = false where id = current_setting('t.ps')::uuid;
select pg_temp.as_user('00000000-0000-0000-0000-00000000000b');
select send_message(current_setting('t.ps')::uuid, null, current_setting('t.ps') || '/00000000-0000-0000-0000-00000000000b/c.jpg');
-- Photo upload rule
do $$ declare s text := current_setting('t.ps'); begin
  assert can_upload_photo(s || '/00000000-0000-0000-0000-00000000000b/x.jpg'), 'member can upload to own folder';
  assert not can_upload_photo(s || '/00000000-0000-0000-0000-00000000000a/x.jpg'), 'not into someone else''s folder';
  assert not can_upload_photo('not-a-uuid/00000000-0000-0000-0000-00000000000b/x.jpg'), 'bad path refused';
  assert not can_upload_photo(s || '/x.jpg'), 'path too short refused';
end $$;
do $$ begin
  assert can_upload_photo(current_setting('t.ps') || '/00000000-0000-0000-0000-00000000000b/x.jpg'), 'upload allowed with old setting off';
end $$;
-- Only the owner can list a space's files for cleanup.
select pg_temp.expect_error(format($q$select space_photo_paths(%L)$q$, current_setting('t.ps')), 'only the owner');
select pg_temp.as_user('00000000-0000-0000-0000-00000000000a');
select count(*) from space_photo_paths(current_setting('t.ps')::uuid);

reset role;

\echo 'All rules tests passed'
