-- 185 — Keep pg_cron's run history to 14 days (2026-12-08).
--
-- WHY: cron.job_run_details records every run of every scheduled job and
-- pg_cron never trims it. With 14 jobs (several every 5 minutes) it gained
-- ~1,000 rows a day: 176k rows / 32 MB by 2026-12-08, the third-largest table
-- in the database and the only one growing for no product reason. The owner is
-- moving the project to the Supabase Free plan (500 MB database quota), where
-- an unbounded log table is a slow route to a restricted project.
--
-- WHAT: a daily job deletes run history older than 14 days, so the table holds
-- a steady ~14 days instead of everything since July. Daily-with-14-day-window
-- rather than "wipe every 14 days": the table stays flat instead of swinging
-- between 14 and 28 days, and the last two weeks are always there to debug a
-- job that failed.
--
-- The one-off backlog delete runs here too. Reclaiming the disk the deleted
-- rows occupied needs `vacuum full cron.job_run_details;`, which cannot run
-- inside a transaction or DO block, so it is NOT in this file — run it once
-- by hand after this migration (it takes a few seconds on a 32 MB table).
--
-- Guarded: where pg_cron is absent (local from-zero rebuilds) the file is a
-- no-op with a NOTICE. Safe to re-run. Not self-transacting.

do $$
declare
  v_has_cron boolean;
  v_deleted  bigint;
begin
  select exists (select 1 from pg_extension where extname = 'pg_cron') into v_has_cron;
  if not v_has_cron then
    raise notice '185: pg_cron absent — cron history pruning not scheduled.';
    return;
  end if;

  -- Backlog: everything older than the retention window.
  delete from cron.job_run_details
   where start_time < now() - interval '14 days';
  get diagnostics v_deleted = row_count;
  raise notice '185: deleted % cron run-history rows older than 14 days.', v_deleted;

  perform cron.unschedule(jobid) from cron.job where jobname = 'olympiq_prune_cron_history';
  perform cron.schedule(
    'olympiq_prune_cron_history',
    '50 20 * * *',                                   -- 00:50 Asia/Baku, daily
    $job$delete from cron.job_run_details where start_time < now() - interval '14 days'$job$
  );
  raise notice '185: pg_cron job olympiq_prune_cron_history scheduled (daily, 14-day retention).';
end $$;
