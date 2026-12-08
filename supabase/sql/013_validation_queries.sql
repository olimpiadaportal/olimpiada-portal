-- =============================================================================
-- 013_validation_queries.sql
-- =============================================================================
-- OlympIQ — canonical root SQL file 013 of 013.
--
-- Responsibility : Read-only validation and smoke checks for the schema, RLS,
--                  seeds, security helpers, and storage.
-- Run order      : Last. After 001-012.
-- Safe to rerun  : Yes. READ-ONLY. No INSERT/UPDATE/DELETE/DDL.
-- Usage          : Run in the Supabase SQL editor (or psql) after applying
--                  001-012 to a development/staging project. Each query returns a
--                  labelled result; investigate any row whose "status" is 'FAIL'
--                  or whose list of problems is non-empty.
--
-- These are diagnostics only. Full RLS behavior (student A vs student B, parent
-- linked vs unlinked, content manager denial) must additionally be tested with
-- real authenticated sessions per the RLS Testing Checklist in
-- docs/master/03_AUTH_RBAC_SECURITY_AND_AUDIT.md.
-- =============================================================================

-- 1) Core tables exist (expect every name listed, missing => problem). -----------
with expected(name) as (
  values
    ('profiles'),('roles'),('permissions'),('role_permissions'),('profile_roles'),
    ('parents'),('students'),('parent_student_links'),('child_login_attempts'),
    ('districts'),('city_districts'),('schools'),('grades'),('subjects'),('topics'),('subtopics'),
    ('subject_translations'),('topic_translations'),('subtopic_translations'),
    ('question_types'),('difficulty_levels'),('olympiad_types'),('sources'),
    ('questions'),('question_translations'),('answer_options'),
    ('answer_option_translations'),('question_explanations'),('tests'),('test_questions'),
    ('question_imports'),
    ('test_attempts'),('test_attempt_answers'),('daily_rounds'),('progress_snapshots'),
    ('leaderboard_periods'),('leaderboard_entries'),('leaderboard_snapshots'),
    ('achievements'),('student_achievements'),('question_analytics'),
    ('subscription_plans'),('subscriptions'),('payments'),('payment_events'),
    ('coupons'),('coupon_redemptions'),
    ('media_assets'),('notification_templates'),('notifications'),('notification_deliveries'),
    ('support_requests'),('audit_logs'),('admin_actions'),('content_reviews'),
    ('system_settings'),('feature_flags')
)
select '1_missing_tables' as check_name,
       coalesce(string_agg(e.name, ', '), '(none)') as missing_tables,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status
from expected e
left join information_schema.tables t
  on t.table_schema = 'public' and t.table_name = e.name
where t.table_name is null;

-- 2) RLS enabled on all public tables (any with rls off => problem). -------------
select '2_rls_disabled_tables' as check_name,
       coalesce(string_agg(c.relname, ', '), '(none)') as tables_without_rls,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind = 'r'
  and c.relrowsecurity = false;

-- 3) Every public table is reachable ONLY through a policy, or not at all. -------
--
-- The danger this check exists for is a table that CLIENTS CAN REACH but that no
-- policy constrains: RLS is on, someone holds a grant, and every row is exposed
-- to whoever asks. That is the shape to fail on.
--
-- A table with RLS on, NO policies AND NO grants to `anon`/`authenticated` is the
-- OPPOSITE of that — it is deny-all twice over, and the absence of policies IS
-- the security posture rather than an omission. Migration 176 uses exactly this
-- for `parent_link_invites` and `parent_link_redeem_attempts`: a co-parent invite
-- code and its rate-limit ledger are written and read ONLY by SECURITY DEFINER
-- functions running as `service_role`, which bypasses RLS. Giving those tables a
-- policy would be the regression, because a policy only matters once a grant
-- exists, and adding one is how a client-reachable path gets opened by accident.
--
-- So the predicate is "no policies AND a client grant", not "no policies". A
-- deliberately sealed table passes; the day someone grants SELECT on it to
-- `authenticated` without writing a policy, this check goes red — which is the
-- moment that actually matters.
select '3_tables_without_policies' as check_name,
       coalesce(string_agg(c.relname, ', '), '(none)') as tables_without_policy,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind = 'r'
  and c.relrowsecurity = true
  and not exists (
    select 1 from pg_policies p
    where p.schemaname = 'public' and p.tablename = c.relname
  )
  -- Reachable by a client at all? Any of the four DML privileges is enough.
  and (
       has_table_privilege('anon',          c.oid, 'SELECT')
    or has_table_privilege('anon',          c.oid, 'INSERT')
    or has_table_privilege('anon',          c.oid, 'UPDATE')
    or has_table_privilege('anon',          c.oid, 'DELETE')
    or has_table_privilege('authenticated', c.oid, 'SELECT')
    or has_table_privilege('authenticated', c.oid, 'INSERT')
    or has_table_privilege('authenticated', c.oid, 'UPDATE')
    or has_table_privilege('authenticated', c.oid, 'DELETE')
  );

-- 4) Expected enum types exist. --------------------------------------------------
with expected(name) as (
  values ('account_status'),('content_locale'),('catalog_status'),('link_status'),
         ('content_status'),('review_status'),('attempt_status'),('task_progress_status'),
         ('subscription_status'),('payment_status'),('plan_interval'),('discount_type'),
         ('notification_channel'),('delivery_status'),('leaderboard_period_type'),
         ('leaderboard_scope_type'),('support_status'),('audit_severity'),
         ('media_visibility'),('scoring_policy'),('child_access_status')
)
select '4_missing_enums' as check_name,
       coalesce(string_agg(e.name, ', '), '(none)') as missing_enums,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status
from expected e
left join pg_type t on t.typname = e.name
where t.typname is null;

-- 5) Security helper functions exist. --------------------------------------------
with expected(name) as (
  values ('current_profile_id'),('has_role'),('is_admin'),('has_permission'),
         ('is_parent_linked_to_student'),('set_updated_at'),('fn_audit_row'),
         ('allocate_child_unique_id'),('create_child_account'),
         ('is_child_login_locked'),('record_child_login_attempt'),
         ('bulk_insert_questions'),('setup_parent'),
         ('quote_child_subscription'),('create_child_subscription'),
         ('add_subscription_subject'),('remove_subscription_subject'),
         ('start_practice_attempt'),('get_practice_attempt'),('grade_practice_attempt'),
         ('purchase_olympiad'),('start_olympiad_attempt'),
         ('bulk_insert_olympiad_package_questions'),
         ('advance_student_grades'),
         ('get_child_subject_dashboard'),
         ('get_admin_platform_overview'),
         ('get_mobile_config'),
         ('get_mobile_content')
)
select '5_missing_functions' as check_name,
       coalesce(string_agg(e.name, ', '), '(none)') as missing_functions,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status
from expected e
left join pg_proc p on p.proname = e.name
left join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
where p.proname is null;

-- 6) Seed: 4 system roles and 18 permissions present. ---------------------------
select '6_seed_roles_permissions' as check_name,
       (select count(*) from public.roles)       as roles_count,
       (select count(*) from public.permissions) as permissions_count,
       case when (select count(*) from public.roles) >= 4
             and (select count(*) from public.permissions) >= 18
            then 'PASS' else 'FAIL' end as status;

-- 7) Administrator role is granted every permission. -----------------------------
select '7_admin_has_all_permissions' as check_name,
       (select count(*) from public.permissions) as total_permissions,
       (select count(*) from public.role_permissions rp
          join public.roles r on r.id = rp.role_id where r.code = 'administrator') as admin_grants,
       case when (select count(*) from public.role_permissions rp
                    join public.roles r on r.id = rp.role_id where r.code = 'administrator')
               = (select count(*) from public.permissions)
            then 'PASS' else 'FAIL' end as status;

-- 8) Content Manager has NO sensitive permissions (payments/settings/audit/etc). -
select '8_content_manager_boundary' as check_name,
       coalesce(string_agg(p.code, ', '), '(none)') as leaked_permissions,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status
from public.role_permissions rp
join public.roles r on r.id = rp.role_id
join public.permissions p on p.id = rp.permission_id
where r.code = 'content_manager'
  and p.code in ('payments.read','payments.manage','subscriptions.manage',
                 'settings.manage','feature_flags.manage','audit.read',
                 'users.manage','content.publish');

-- 9) Payment webhook idempotency: UNIQUE(provider, event_id) exists. -------------
select '9_payment_event_idempotency' as check_name,
       case when exists (
         select 1 from pg_constraint where conname = 'uq_payment_event'
       ) then 'PASS' else 'FAIL' end as status;

-- 10) Leaderboard NULL-safe unique index exists. --------------------------------
select '10_leaderboard_unique_index' as check_name,
       case when exists (
         select 1 from pg_indexes
         where schemaname = 'public' and indexname = 'uq_leaderboard_entry_scope'
       ) then 'PASS' else 'FAIL' end as status;

-- 11) Storage buckets exist (8 expected incl. Stage 7 wallpaper/news/olympiad). --
select '11_storage_buckets' as check_name,
       coalesce(string_agg(b.id, ', ' order by b.id), '(none)') as buckets,
       case when count(*) = 8 then 'PASS' else 'FAIL' end as status
from storage.buckets b
where b.id in ('question-media','explanation-media','profile-avatars','admin-imports','reports',
               'wallpaper-assets','news-media','olympiad-media');

-- 12) Grades 1..11 and starter subjects seeded. ---------------------------------
select '12_taxonomy_seed' as check_name,
       (select count(*) from public.grades)   as grades_count,
       (select count(*) from public.subjects) as subjects_count,
       case when (select count(*) from public.grades) = 11
             and (select count(*) from public.subjects) >= 1
            then 'PASS' else 'FAIL' end as status;

-- -----------------------------------------------------------------------------
-- Stage 7 — Business-Model Database Foundation checks (child accounts,
-- subscriptions/payments, News, Olympiad Preparation).
-- -----------------------------------------------------------------------------

-- 13) Child-account tables + the parent-created student columns exist. -----------
with expected(name) as (
  values ('child_unique_ids'),('child_credentials'),('wallpapers'),('child_wallpaper_selections')
)
select '13_child_account_tables' as check_name,
       coalesce(string_agg(e.name, ', '), '(none)') as missing_tables,
       case when count(*) = 0
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='child_unique_id')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='created_by_parent_profile_id')
            then 'PASS' else 'FAIL' end as status
from expected e
left join information_schema.tables t
  on t.table_schema='public' and t.table_name=e.name
where t.table_name is null;

-- 14) Child subscription/payment tables + the 3 payments link columns exist. -----
with expected(name) as (
  values ('subjects_pricing'),('launch_promo_config'),('child_subscriptions'),
         ('subscription_subjects'),('checkout_sessions'),('sibling_discounts')
)
select '14_subscription_tables' as check_name,
       coalesce(string_agg(e.name, ', '), '(none)') as missing_tables,
       case when count(*) = 0
             and (select count(*) from information_schema.columns
                   where table_schema='public' and table_name='payments'
                     and column_name in
                     ('child_subscription_id','checkout_session_id','olympiad_purchase_id')) = 3
            then 'PASS' else 'FAIL' end as status
from expected e
left join information_schema.tables t
  on t.table_schema='public' and t.table_name=e.name
where t.table_name is null;

-- 15) News module tables + news-media bucket exist. ------------------------------
with expected(name) as ( values ('news'),('news_translations') )
select '15_news_module' as check_name,
       coalesce(string_agg(e.name, ', '), '(none)') as missing_tables,
       case when count(*) = 0
             and exists (select 1 from storage.buckets where id='news-media')
            then 'PASS' else 'FAIL' end as status
from expected e
left join information_schema.tables t
  on t.table_schema='public' and t.table_name=e.name
where t.table_name is null;

-- 16) Olympiad module tables + bucket + purchased-package lifetime FK (RESTRICT). -
with expected(name) as (
  values ('olympiad_packages'),('olympiad_package_translations'),
         ('olympiad_package_questions'),('olympiad_purchases')
)
select '16_olympiad_module' as check_name,
       coalesce(string_agg(e.name, ', '), '(none)') as missing_tables,
       case when count(*) = 0
             and exists (select 1 from storage.buckets where id='olympiad-media')
             and exists (select 1 from pg_constraint con
                          join pg_class child on child.oid = con.conrelid
                          join pg_class parent on parent.oid = con.confrelid
                          join pg_namespace n on n.oid = child.relnamespace
                          where n.nspname='public'
                            and child.relname='olympiad_purchases'
                            and parent.relname='olympiad_packages'
                            and con.confdeltype='r')  -- on delete restrict
            then 'PASS' else 'FAIL' end as status
from expected e
left join information_schema.tables t
  on t.table_schema='public' and t.table_name=e.name
where t.table_name is null;

-- -----------------------------------------------------------------------------
-- Stage 8 — Child Authentication & Account Model checks (provisioning security).
-- -----------------------------------------------------------------------------

-- 17) Child provisioning is secure: the lockout log table exists AND the atomic
--     create_child_account() function is NOT EXECUTE-grantable by clients
--     (authenticated/anon) — it is service_role only. (Signature = the 12-arg
--     form since migration 178, which carries p_gender.)
--
--     RESOLVED THROUGH to_regprocedure, NOT a text signature passed straight to
--     has_function_privilege. The latter casts to regprocedure internally and
--     RAISES when the function is absent, so when migration 178 dropped the
--     11-arg overload this check stopped failing and started ERRORING - which
--     aborted its statement and quietly removed it from the run. A check that
--     deletes itself the moment its subject changes is worse than one that goes
--     red, so existence is now tested first and privileges only on what exists.
select '17_child_provisioning_secure' as check_name,
       case when exists (select 1 from information_schema.tables
                          where table_schema='public' and table_name='child_login_attempts')
             and to_regprocedure('public.create_child_account(uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,uuid,text)') is not null
             and has_function_privilege('authenticated',
                   to_regprocedure('public.create_child_account(uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,uuid,text)'), 'EXECUTE') = false
             and has_function_privilege('anon',
                   to_regprocedure('public.create_child_account(uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,uuid,text)'), 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- -----------------------------------------------------------------------------
-- Stage 6 — Bulk question import checks (import-history + secure DEFINER RPC).
-- -----------------------------------------------------------------------------

-- 18) Bulk import is secure: the question_imports history table exists AND the
--     bulk_insert_questions() DEFINER function is NOT EXECUTE-grantable by anon
--     (content authors run it as authenticated; never anon/public).
select '18_bulk_import_secure' as check_name,
       case when exists (select 1 from information_schema.tables
                          where table_schema='public' and table_name='question_imports')
             and has_function_privilege('anon',
                   'public.bulk_insert_questions(jsonb,text)', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- -----------------------------------------------------------------------------
-- Stage 10 — Parent self-registration checks (secure DEFINER RPC).
-- -----------------------------------------------------------------------------

-- 19) Parent setup is secure: the atomic setup_parent() function is NOT
--     EXECUTE-grantable by clients (authenticated/anon) — it is service_role
--     only (the web-app registration server action runs it as service_role,
--     after admin.createUser).
select '19_parent_setup_secure' as check_name,
       case when has_function_privilege('anon',
                   'public.setup_parent(uuid,text)', 'EXECUTE') = false
             and has_function_privilege('authenticated',
                   'public.setup_parent(uuid,text)', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- -----------------------------------------------------------------------------
-- Stage 11 — Child subscription engine checks (secure DEFINER pricing/creation).
-- -----------------------------------------------------------------------------

-- 20) Subscription engine is secure: the atomic create_child_subscription()
--     function is NOT EXECUTE-grantable by clients (authenticated/anon) — it is
--     service_role only (the parent server action runs it as service_role, after
--     authorizing the parent + child). Pricing/discount/trial are computed here.
select '20_subscription_engine_secure' as check_name,
       case when has_function_privilege('anon',
                   'public.create_child_subscription(uuid,public.plan_interval,uuid[])', 'EXECUTE') = false
             and has_function_privilege('authenticated',
                   'public.create_child_subscription(uuid,public.plan_interval,uuid[])', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- -----------------------------------------------------------------------------
-- Stage 13 — Test & daily task engine checks (secure DEFINER grading RPC).
-- -----------------------------------------------------------------------------

-- 21) Test engine is secure: the auto-grading grade_practice_attempt() function
--     is NOT EXECUTE-grantable by anon — only the authenticated student (whose
--     ownership is verified inside) and service_role may run it, so scores are
--     never client-forgeable via an anonymous session.
select '21_test_engine_secure' as check_name,
       case when has_function_privilege('anon',
                   'public.grade_practice_attempt(uuid,jsonb)', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- -----------------------------------------------------------------------------
-- Stage 14 — Olimpiada Preparation engine checks (secure DEFINER purchase RPC).
-- -----------------------------------------------------------------------------

-- 22) Olympiad engine is secure: the one-time LIFETIME purchase_olympiad()
--     function is NOT EXECUTE-grantable by clients (authenticated/anon) — it is
--     service_role only (the parent server action runs it as service_role, after
--     authorizing the parent + child). Payment is stubbed until a provider is
--     chosen, so a purchase must never be client-activated.
select '22_olympiad_engine_secure' as check_name,
       case when has_function_privilege('anon',
                   'public.purchase_olympiad(uuid,uuid)', 'EXECUTE') = false
             and has_function_privilege('authenticated',
                   'public.purchase_olympiad(uuid,uuid)', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- 23) Olympiad PRIVATE pool (Batch D): questions.olympiad_package_id column +
--     index exist, and the private-pool bulk importer is content-gated (not
--     anon-executable). Private questions are kept out of the general pool by
--     the start_practice_attempt / admin-list filters (behavioral, tested in UI).
select '23_olympiad_private_pool' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='questions'
                            and column_name='olympiad_package_id')
             and exists (select 1 from pg_indexes
                          where schemaname='public' and indexname='idx_questions_olympiad_package')
             and has_function_privilege('anon',
                   'public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)', 'EXECUTE') = false
             and has_function_privilege('authenticated',
                   'public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)', 'EXECUTE') = true
            then 'PASS' else 'FAIL' end as status;

-- -----------------------------------------------------------------------------
-- Cities + Schools + Grade Promotion + structured Add-Child (migration 017).
-- -----------------------------------------------------------------------------

-- 24) Cities/schools/promotion foundation: students.graduated column exists, the
--     service-role-only advance_student_grades() function exists, the districts
--     table is seeded with cities (Bakı present), and schools.district_id is
--     MANDATORY (NOT NULL — a school must belong to a city).
select '24_cities_schools_grade_promotion' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='graduated')
             and exists (select 1 from pg_proc p
                          join pg_namespace n on n.oid = p.pronamespace
                          where n.nspname='public' and p.proname='advance_student_grades')
             and exists (select 1 from public.districts
                          where country_code='AZ' and name='Bakı' and status='active')
             and (select is_nullable from information_schema.columns
                   where table_schema='public' and table_name='schools'
                     and column_name='district_id') = 'NO'
            then 'PASS' else 'FAIL' end as status;

-- 25) Grade promotion is secure: advance_student_grades() is NOT EXECUTE-grantable
--     by clients (authenticated/anon) — it is service_role only (it mutates every
--     student's grade and must run only from the scheduled service-role job).
select '25_grade_promotion_secure' as check_name,
       case when has_function_privilege('anon',
                   'public.advance_student_grades()', 'EXECUTE') = false
             and has_function_privilege('authenticated',
                   'public.advance_student_grades()', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- 26) News view counter: column exists + bump_news_view present and callable by
--     readers (anon + authenticated) so public "Most Viewed" can register views.
select '26_news_view_count' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='news'
                            and column_name='view_count')
             and exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
                          where n.nspname='public' and p.proname='bump_news_view')
             and has_function_privilege('anon', 'public.bump_news_view(uuid)', 'EXECUTE')
            then 'PASS' else 'FAIL' end as status;

-- 27) News likes (Round 6, migration 019): news_likes table with RLS ON + its 3
--     own-row policies, like_count column, counter trigger present, and the
--     Round-6 settings/flags seeds in place (maintenance mode + launch_promo/
--     news_public/olympiad_module flags). No anon INSERT privilege on likes.
select '27_news_likes_round6' as check_name,
       case when exists (select 1 from pg_tables where schemaname='public'
                          and tablename='news_likes' and rowsecurity)
             and (select count(*) from pg_policies
                   where schemaname='public' and tablename='news_likes') = 3
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='news'
                            and column_name='like_count')
             and exists (select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid
                          where c.relname='news_likes' and t.tgname='trg_news_like_count')
             and has_table_privilege('anon', 'public.news_likes', 'INSERT') = false
             and exists (select 1 from public.system_settings
                          where key='platform.maintenance_mode')
             and (select count(*) from public.feature_flags
                   where key in ('launch_promo','news_public','olympiad_module')) = 3
            then 'PASS' else 'FAIL' end as status;

-- 28) Scheduled jobs (016): report-only. NOTE: plain SQL cannot reference
--     cron.job on databases where pg_cron is absent (missing relation fails at
--     PLAN time even inside an untaken CASE branch), so this check reports the
--     extension's presence; the actual job row is asserted manually on dev:
--       select jobname, schedule from cron.job
--        where jobname = 'olympiq_advance_student_grades';   -- renamed R12 (migration 032)
select '28_pg_cron_grade_promotion' as check_name,
       case when exists (select 1 from pg_extension where extname='pg_cron')
            then 'PASS (pg_cron present; job managed by 016)'
            else 'SKIP (pg_cron absent — 016 skipped safely)' end as status;

-- 29) Round 8 (migration 021): olympiad event date column + the 6 playful
--     gradient wallpaper presets for the student background selector.
select '29_round8_olympiad_event_wallpaper_presets' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='olympiad_packages'
                            and column_name='event_starts_at')
             and (select count(*) from public.wallpapers
                   where code in ('preset_race','preset_space','preset_ocean',
                                  'preset_jungle','preset_candy','preset_night_drive')) = 6
            then 'PASS' else 'FAIL' end as status;

-- 30) Round 9 (migration 022): EXACTLY ONE foreign key between wallpapers and
--     media_assets. A duplicate FK makes every PostgREST embed on that pair
--     ambiguous (PGRST201) and silently breaks the admin Wallpapers list and
--     the student background picker.
select '30_wallpapers_single_media_fk' as check_name,
       case when (select count(*) from pg_constraint c
                   where c.contype = 'f'
                     and c.conrelid = 'public.wallpapers'::regclass
                     and c.confrelid = 'public.media_assets'::regclass) = 1
            then 'PASS' else 'FAIL' end as status;

-- 31) Round 9 (migration 023): analytics RPCs exist (checked in #5) and are NOT
--     executable by anon.
select '31_analytics_rpcs_secure' as check_name,
       case when has_function_privilege('anon',
                   'public.get_child_subject_dashboard(uuid,uuid,int,text,text)', 'EXECUTE') = false
             and has_function_privilege('anon',
                   'public.get_admin_platform_overview()', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- 32) Round 10 (migration 024) / migration 160: Bakı carries a full set of
--     numbered schools (≥ 300) + the per-district duplicate guard index.
--
--     THIS CHECK USED TO ASSERT A NAME SHAPE, AND MIGRATION 160 CHANGED THAT
--     SHAPE ON PURPOSE. It matched `name like 'Bak% n%mr%li tam orta m%kt%b'`,
--     which fitted the terse seeded form ("Bakı 54 nömrəli tam orta məktəb").
--     Migration 160 reconciled those rows against the Ministry of Education's
--     register and adopted the OFFICIAL names, which carry an honorific and the
--     word ümumtəhsil ("Bakı şəhəri Abdulla Şaiq adına 54 nömrəli tam orta
--     ümumtəhsil məktəbi"). The old LIKE cannot match that — "tam orta" is no
--     longer followed immediately by "məktəb" — so the check failed the moment
--     the data got BETTER.
--
--     A validation check should assert the invariant, not the wording. What
--     actually matters is that Bakı still has its full complement of numbered
--     general-education schools and that the duplicate guard is armed. Counting
--     on school_number survives any future renaming, official or otherwise.
select '32_baku_schools_seed' as check_name,
       case when (select count(*) from public.schools s
                    join public.districts d on d.id = s.district_id
                   where d.country_code = 'AZ'
                     and d.name = 'Bak' || chr(305)
                     and s.school_number is not null) >= 300
             and exists (select 1 from pg_indexes
                          where schemaname = 'public'
                            and indexname = 'uq_schools_district_name')
            then 'PASS' else 'FAIL' end as status;

-- 33) Round 11 (migration 025) / migration 121 / migration 135: payment-mode
--     PAIR seeded + exclusivity trigger present.
--
--     THE INVARIANT HERE WAS INVERTED BY MIGRATION 135 AND THIS CHECK WAS NOT
--     UPDATED WITH IT. Until 135, payments and giveaway_period were mutually
--     exclusive and this asserted `enabled <= 1`. Migration 135 redefined a
--     campaign as a MODIFIER ON AN OPEN PAYMENT RAIL rather than an alternative
--     to one — free subscriptions still need the rail for everything a campaign
--     does not cover (olympiad packages), and an operator must never read
--     "Payments: OFF" while cards are being charged. fn_payment_mode_exclusivity
--     enforces exactly that: enabling giveaway_period while payments is off
--     RAISES (hint `giveaway_requires_payments`), and turning payments off ends
--     a running campaign rather than being refused.
--
--     So `payments AND giveaway_period` both enabled is the CORRECT state for a
--     live campaign, and the old assertion failed on production every time one
--     ran. The invariant is now implication, not exclusivity: a giveaway may
--     never be on without payments. Both off remains valid (mode `off`).
--     The third flag (demo_payments) was deleted with the demo mode — check 108
--     asserts it stays gone.
select '33_payment_mode_exclusivity' as check_name,
       case when (select count(*) from public.feature_flags
                   where key in ('payments','giveaway_period')) = 2
             and not exists (select 1 from public.feature_flags g
                              where g.key = 'giveaway_period' and g.enabled
                                and not coalesce((select p.enabled
                                                    from public.feature_flags p
                                                   where p.key = 'payments'), false))
             and exists (select 1 from pg_trigger
                          where tgname = 'trg_payment_mode_exclusivity'
                            and tgrelid = 'public.feature_flags'::regclass)
             and (select count(*) from public.system_settings
                   where key in ('giveaway.duration_days','giveaway.started_at')) = 2
            then 'PASS' else 'FAIL' end as status;

-- 34) Round 11 (migration 025): free-access grant RPCs exist and are NOT
--     executable by anon/authenticated (service_role only).
select '34_admin_grant_rpcs_secure' as check_name,
       case when has_function_privilege('anon',
                   'public.admin_grant_child_access(uuid,public.plan_interval,uuid[],int)', 'EXECUTE') = false
             and has_function_privilege('authenticated',
                   'public.admin_grant_child_access(uuid,public.plan_interval,uuid[],int)', 'EXECUTE') = false
             and has_function_privilege('anon',
                   'public.activate_child_login_id(uuid)', 'EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- 35) Round 11 (migration 025): profiles.phone exists with the E.164 check
--     constraint (parent registration stores +<country><number> only).
select '35_profiles_phone_e164' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema = 'public' and table_name = 'profiles'
                            and column_name = 'phone')
             and exists (select 1 from pg_constraint
                          where conname = 'chk_profiles_phone_e164'
                            and conrelid = 'public.profiles'::regclass)
            then 'PASS' else 'FAIL' end as status;

-- 36) Round 11 (migration 026; threshold raised to 6 in migration 028):
--     Character Sticker schema — 3 tables with RLS, both guard triggers
--     enforcing the min-SIX rule (asserted in the function bodies), EXACTLY ONE
--     sticker_images→media_assets FK (duplicate-FK/PGRST201 guard, same class as
--     #30), and the sticker-assets bucket restricted to transparent-capable
--     types (png/webp only).
select '36_sticker_themes' as check_name,
       case when (select count(*) from pg_tables
                   where schemaname = 'public'
                     and tablename in ('sticker_themes','sticker_images','child_sticker_selections')) = 3
             and (select bool_and(rowsecurity) from pg_tables
                   where schemaname = 'public'
                     and tablename in ('sticker_themes','sticker_images','child_sticker_selections'))
             and exists (select 1 from pg_trigger
                          where tgname = 'trg_sticker_theme_enable_guard'
                            and tgrelid = 'public.sticker_themes'::regclass)
             and exists (select 1 from pg_trigger
                          where tgname = 'trg_sticker_image_delete_guard'
                            and tgrelid = 'public.sticker_images'::regclass)
             and pg_get_functiondef('public.fn_sticker_theme_enable_guard()'::regprocedure)
                 like '%< 6%'
             and pg_get_functiondef('public.fn_sticker_image_delete_guard()'::regprocedure)
                 like '%< 6%'
             and (select count(*) from pg_constraint
                   where contype = 'f'
                     and conrelid = 'public.sticker_images'::regclass
                     and confrelid = 'public.media_assets'::regclass) = 1
             and exists (select 1 from storage.buckets
                          where id = 'sticker-assets'
                            and allowed_mime_types = array['image/png','image/webp'])
            then 'PASS' else 'FAIL' end as status;

-- 37) Round 11 (migration 027) + owner ruling (migration 038) + migration 124:
--     the giveaway window opens SUBJECTS only. is_giveaway_active() still
--     exists and anon still cannot execute it — but since 124 the call site is
--     has_subject_access(), the ONE reader the three subject gates share, so
--     the assertion follows it there instead of into each gate. The OLYMPIAD
--     guard must still not mention it, and now structurally cannot:
--     live_package_entitlement() consults no window at all.
select '37_giveaway_attempt_access' as check_name,
       case when has_function_privilege('anon', 'public.is_giveaway_active()', 'EXECUTE') = false
             and pg_get_functiondef('public.has_subject_access(uuid,uuid)'::regprocedure)
                 like '%is_giveaway_active%'
             and pg_get_functiondef('public.start_practice_attempt(uuid,int)'::regprocedure)
                 like '%has_subject_access%'
             and pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)
                 not like '%is_giveaway_active%'
            then 'PASS' else 'FAIL' end as status;

-- 38) Round 12 (migration 029): schools carry is_private + numeric school_number,
--     the display-ordering index exists, private schools are seeded, and the
--     numeric sort key is backfilled (so "2" sorts before "10", not lexically).
select '38_schools_private_and_number' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='schools'
                            and column_name='is_private')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='schools'
                            and column_name='school_number')
             and exists (select 1 from pg_indexes
                          where schemaname='public' and indexname='ix_schools_display_order')
             and (select count(*) from public.schools where is_private) >= 1
             and (select count(*) from public.schools where school_number is not null) >= 300
            then 'PASS' else 'FAIL' end as status;

-- 39) Migration 110 (widened from 030): students.palette exists and its CHECK
--     whitelist really carries the 26-slug catalogue. Both a NEW slug and an
--     OLD one are probed, so a half-applied migration fails here instead of
--     silently rejecting a palette the UI offers.
select '39_student_palette' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='palette')
             and (select position('graphite' in pg_get_constraintdef(oid)) > 0
                     and position('sky' in pg_get_constraintdef(oid)) > 0
                    from pg_constraint
                   where conname='students_palette_chk'
                     and conrelid='public.students'::regclass)
            then 'PASS' else 'FAIL' end as status;

-- 40) Round 12 (migration 031): admin-managed Site Content & Design — site_content
--     table with RLS ON + admin-only policy, and the 7 design.* token settings.
select '40_site_content_and_design' as check_name,
       case when to_regclass('public.site_content') is not null
             and (select relrowsecurity from pg_class where oid='public.site_content'::regclass)
             and exists (select 1 from pg_policies
                          where schemaname='public' and tablename='site_content'
                            and policyname='site_content_admin')
             -- Round 12 (migration 033): hierarchical section/menu columns added.
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='site_content' and column_name='section')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='site_content' and column_name='menu')
            then 'PASS' else 'FAIL' end as status;

-- 41) Round 12 (migration 033): the design/font/colour editor was REMOVED — the
--     Website Content Management module is TEXT-ONLY, so no design.* settings exist.
select '41_design_tokens_removed' as check_name,
       case when (select count(*) from public.system_settings where key like 'design.%') = 0
            then 'PASS' else 'FAIL' end as status;

-- 42) Round 12 (migration 033) + migration 124: per-parent/child free-access
--     intervals — table with RLS ON + admin-only policy; the SECURITY DEFINER
--     helpers are NOT anon-executable; the free-access window is still honoured
--     by the subject gates and still NOT by the olympiad gate (migration 038:
--     packages are purchase-only). Since 124 the honouring happens inside
--     has_subject_access(), so the assertion follows it there — and the two new
--     readers join the "takes an arbitrary student id, therefore service_role
--     only" list, which is the property that stops one family probing another's
--     access state.
select '42_free_access_intervals' as check_name,
       case when to_regclass('public.free_access_intervals') is not null
             and (select relrowsecurity from pg_class where oid='public.free_access_intervals'::regclass)
             and exists (select 1 from pg_policies
                          where schemaname='public' and tablename='free_access_intervals'
                            and policyname='fai_admin')
             and has_function_privilege('anon','public.is_free_access_active_for_student(uuid)','EXECUTE') = false
             -- Round 12 pass-2 (migration 034): base helper is not even authenticated-executable;
             -- the caller-scoped is_child_free_access_active is the authenticated entrypoint.
             and has_function_privilege('authenticated','public.is_free_access_active_for_student(uuid)','EXECUTE') = false
             and has_function_privilege('anon','public.is_child_free_access_active(uuid)','EXECUTE') = false
             and has_function_privilege('anon','public.current_parent_free_access()','EXECUTE') = false
             -- Migration 124: same rule, same reason, for the two entitlement readers.
             and has_function_privilege('anon','public.has_subject_access(uuid,uuid)','EXECUTE') = false
             and has_function_privilege('authenticated','public.has_subject_access(uuid,uuid)','EXECUTE') = false
             and has_function_privilege('anon','public.live_package_entitlement(uuid,uuid)','EXECUTE') = false
             and has_function_privilege('authenticated','public.live_package_entitlement(uuid,uuid)','EXECUTE') = false
             -- ...and the caller-scoped entrypoint that IS authenticated-executable.
             and has_function_privilege('anon','public.my_accessible_subjects()','EXECUTE') = false
             and has_function_privilege('authenticated','public.my_accessible_subjects()','EXECUTE') = true
             and pg_get_functiondef('public.has_subject_access(uuid,uuid)'::regprocedure)
                 like '%is_free_access_active_for_student%'
             and pg_get_functiondef('public.start_practice_attempt(uuid,int)'::regprocedure)
                 like '%has_subject_access%'
             and pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)
                 not like '%is_free_access_active_for_student%'
            then 'PASS' else 'FAIL' end as status;

-- 43) Audit Batch 1 (migration 035, H1+M26): the 8-digit ID allocator is
--     service-role only — the ONE DEFINER RPC that previously had no revoke.
select '43_child_id_allocator_locked' as check_name,
       case when has_function_privilege('anon','public.allocate_child_unique_id(uuid)','EXECUTE') = false
             and has_function_privilege('authenticated','public.allocate_child_unique_id(uuid)','EXECUTE') = false
             and has_function_privilege('service_role','public.allocate_child_unique_id(uuid)','EXECUTE') = true
            then 'PASS' else 'FAIL' end as status;

-- 44) Audit Batch 1 (migration 035, H2+H4): the olympiad bulk-pool RPC is
--     Administrator-only (no content.create fallback a content manager holds),
--     and no attempt RPC references the phantom catalog_status column.
select '44_olympiad_rpc_hardening' as check_name,
       case when position('content.create' in
                 pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) = 0
             and position('catalog_status = ' in
                 pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) = 0
            then 'PASS' else 'FAIL' end as status;

-- 45) Audit Batch 1 (migration 035, H3): learners cannot SELECT answer_options
--     (is_correct is the answer key) — the read policy no longer opens published
--     rows; options reach students only via the DEFINER attempt RPCs.
select '45_answer_key_not_readable' as check_name,
       case when exists (select 1 from pg_policies
                          where schemaname='public' and tablename='answer_options'
                            and policyname='aopt_select'
                            and qual not like '%published%')
            then 'PASS' else 'FAIL' end as status;

-- 46) Audit Batch 1 (migration 035, C2+H6) + migration 124: one live
--     subscription per child is still DB-enforced, and the per-subject,
--     lazily-dated access rule still exists — but it has MOVED. Since 124 the
--     subscription join and its date arithmetic live in the entitlement mirror,
--     not in the gate: start_practice_attempt calls has_subject_access(), and
--     has_subject_access() reads public.entitlements. Asserting the old
--     substrings here would fail the file for the exact change it was meant to
--     verify, so the two body clauses are re-pointed rather than dropped.
select '46_subscription_invariants' as check_name,
       case when exists (select 1 from pg_indexes
                          where schemaname='public' and indexname='uq_child_subscriptions_live')
             and pg_get_functiondef('public.start_practice_attempt(uuid,int)'::regprocedure)
                 like '%has_subject_access%'
             and pg_get_functiondef('public.has_subject_access(uuid,uuid)'::regprocedure)
                 like '%public.entitlements%'
             -- The rule the join used to express now lives in the mapper, which
             -- is the only place it is written down.
             and pg_get_functiondef('public.fn_entitlement_map_subject(uuid,uuid)'::regprocedure)
                 like '%subscription_subjects%'
             and pg_get_functiondef('public.fn_entitlement_map_subject(uuid,uuid)'::regprocedure)
                 like '%current_period_end%'
            then 'PASS' else 'FAIL' end as status;

-- 47) Audit Batch 1 (migration 035, M23+L12): questions list indexes exist, and
--     leaderboard entries/snapshots are no longer world-readable.
select '47_indexes_and_leaderboard_rls' as check_name,
       case when exists (select 1 from pg_indexes where schemaname='public' and indexname='idx_questions_pool_created')
             and exists (select 1 from pg_indexes where schemaname='public' and indexname='idx_questions_type')
             and exists (select 1 from pg_indexes where schemaname='public' and indexname='idx_questions_subtopic')
             and not exists (select 1 from pg_policies
                              where schemaname='public' and tablename='leaderboard_entries'
                                and policyname='leaderboard_entries_select' and qual = 'true')
             and exists (select 1 from pg_policies
                          where schemaname='public' and tablename='leaderboard_snapshots'
                            and policyname='leaderboard_snapshots_select' and qual like '%is_admin%')
            then 'PASS' else 'FAIL' end as status;

-- 48) Audit Batch 2 (migration 036, C1+M13): the access-lifecycle recompute
--     function exists (service-role only), and financial records survive account
--     deletion (payments/olympiad_purchases FKs are ON DELETE SET NULL).
select '48_access_lifecycle_and_retention' as check_name,
       case when to_regprocedure('public.recompute_child_access()') is not null
             and has_function_privilege('authenticated','public.recompute_child_access()','EXECUTE') = false
             and exists (select 1 from pg_constraint
                          where conname = 'payments_profile_id_fkey' and confdeltype = 'n')
             and exists (select 1 from pg_constraint
                          where conname = 'olympiad_purchases_student_profile_id_fkey' and confdeltype = 'n')
             and exists (select 1 from pg_constraint
                          where conname = 'olympiad_purchases_owner_parent_profile_id_fkey' and confdeltype = 'n')
            then 'PASS' else 'FAIL' end as status;

-- 49) Test engine T0 + MCQ-only launch (migration 037; single_choice = the
--     5-option MCQ since migration 055): the six learner RPCs + expiry sweep
--     exist with the right grant posture; the single-open index and attempt
--     columns exist; the MCQ (single_choice) is the ONLY active question type
--     (exactly 5 options / 1 correct) and both bulk RPCs enforce the per-type
--     structure rules.
select '49_test_engine_and_mcq_rules' as check_name,
       case when to_regprocedure('public.start_topic_test_attempt(uuid,uuid[],uuid[])') is not null
             and to_regprocedure('public.get_test_attempt(uuid,text)') is not null
             and to_regprocedure('public.save_test_answers(uuid,jsonb)') is not null
             and to_regprocedure('public.submit_test_attempt(uuid,jsonb,text)') is not null
             and to_regprocedure('public.cancel_test_attempt(uuid)') is not null
             and to_regprocedure('public.get_test_review(uuid,text)') is not null
             and has_function_privilege('anon','public.start_topic_test_attempt(uuid,uuid[],uuid[])','EXECUTE') = false
             and has_function_privilege('authenticated','public.expire_stale_test_attempts()','EXECUTE') = false
             and has_function_privilege('authenticated','public.test_attempt_result(uuid,text)','EXECUTE') = false
             and exists (select 1 from pg_indexes
                          where schemaname='public' and indexname='uq_test_attempts_open_test')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='test_attempts' and column_name='deadline_at')
             and exists (select 1 from public.question_types
                          where code='single_choice' and status='active'
                            and options_required=5 and correct_required=1)
             and not exists (select 1 from public.question_types
                              where code <> 'single_choice' and status='active')
             and position('assert_question_type_rules' in
                   pg_get_functiondef('public.bulk_insert_questions(jsonb,text)'::regprocedure)) > 0
             and position('assert_question_type_rules' in
                   pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 50) Leaderboard engine (migration 039) — ledger + activity tables with RLS ON,
--     the once-per-attempt uniqueness, the single-writer trigger on the graded
--     transition, and the students column-protection trigger (row RLS alone
--     cannot protect the cached points/streak columns).
select '50_leaderboard_engine' as check_name,
       case when to_regclass('public.student_points_ledger') is not null
             and to_regclass('public.student_activity_days') is not null
             and (select relrowsecurity from pg_class where oid='public.student_points_ledger'::regclass)
             and (select relrowsecurity from pg_class where oid='public.student_activity_days'::regclass)
             and exists (select 1 from pg_constraint
                          where conname='uq_points_per_attempt'
                            and conrelid='public.student_points_ledger'::regclass)
             and exists (select 1 from pg_trigger
                          where tgname='trg_award_points_on_graded'
                            and tgrelid='public.test_attempts'::regclass)
             and exists (select 1 from pg_trigger
                          where tgname='trg_protect_student_progress'
                            and tgrelid='public.students'::regclass)
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='points_all_time')
            then 'PASS' else 'FAIL' end as status;

-- 51) Leaderboard privileges + config — board reads are authenticated-only (not
--     anon); the writer and admin reset are service-role only; the formula
--     settings are seeded (difficulty weights come from difficulty_levels.weight).
--     Round 48 (migration 088): the floor dropped 3 -> 2 because
--     leaderboard.points.olympiad_multiplier was DELETED — purchased olympiads
--     are practice-only, so the multiplier could only ever be dead config.
select '51_leaderboard_privileges' as check_name,
       case when has_function_privilege('anon', 'public.get_leaderboard(text,text,uuid,text,int)', 'EXECUTE') = false
             and has_function_privilege('authenticated', 'public.get_leaderboard(text,text,uuid,text,int)', 'EXECUTE') = true
             and has_function_privilege('anon', 'public.get_my_leaderboard_rank(text,text,uuid,text)', 'EXECUTE') = false
             and has_function_privilege('anon', 'public.get_streak_status()', 'EXECUTE') = false
             and has_function_privilege('authenticated', 'public.award_attempt_points(uuid)', 'EXECUTE') = false
             and has_function_privilege('authenticated', 'public.admin_reset_leaderboard(text)', 'EXECUTE') = false
             and has_function_privilege('authenticated', 'public.lb_rows(text,text,uuid,text)', 'EXECUTE') = false
             and (select count(*) from public.system_settings where key like 'leaderboard.points.%') >= 2
             and not exists (select 1 from public.system_settings
                              where key = 'leaderboard.points.olympiad_multiplier')
            then 'PASS' else 'FAIL' end as status;

-- 52) Content lifecycle = 3 statuses (migration 040): questions & news default
--     to 'in_review'; MCQ (multiple_choice) requires exactly 4 options / 1 correct.
select '52_status_and_mcq' as check_name,
       case when (select column_default from information_schema.columns
                   where table_schema='public' and table_name='questions' and column_name='status')
                 like '%in_review%'
             and (select column_default from information_schema.columns
                   where table_schema='public' and table_name='news' and column_name='status')
                 like '%in_review%'
             and (select options_required from public.question_types where code='multiple_choice') = 4
             and (select correct_required from public.question_types where code='multiple_choice') = 1
             and pg_get_functiondef('public.bulk_insert_questions(jsonb,text)'::regprocedure) like '%''in_review''%'
            then 'PASS' else 'FAIL' end as status;

-- 53) Leaderboard seasons (migration 041): table with admin-only RLS; season CRUD
--     RPCs are service-role only; the parent child-summary RPC is authenticated
--     (not anon); the 'leaderboard' feature flag is enabled.
select '53_leaderboard_seasons' as check_name,
       case when to_regclass('public.leaderboard_seasons') is not null
             and (select relrowsecurity from pg_class where oid='public.leaderboard_seasons'::regclass)
             and exists (select 1 from pg_policies where schemaname='public'
                          and tablename='leaderboard_seasons' and policyname='lseasons_admin')
             and has_function_privilege('authenticated','public.create_leaderboard_season(text,timestamptz,timestamptz)','EXECUTE') = false
             and has_function_privilege('authenticated','public.close_leaderboard_season(uuid)','EXECUTE') = false
             and has_function_privilege('authenticated','public.get_season_standings(uuid,int)','EXECUTE') = false
             and has_function_privilege('anon','public.get_child_leaderboard_summary(uuid)','EXECUTE') = false
             and has_function_privilege('authenticated','public.get_child_leaderboard_summary(uuid)','EXECUTE') = true
             and (select enabled from public.feature_flags where key='leaderboard') = true
            then 'PASS' else 'FAIL' end as status;

-- 54) Notifications engine (migration 042): new tables + non-forgeable posture —
--     no client INSERT/UPDATE policy on notifications; the producer + processor
--     RPCs are service-role only; end-user mark-read is authenticated.
select '54_notifications_engine' as check_name,
       case when to_regclass('public.admin_notifications') is not null
             and to_regclass('public.notification_preferences') is not null
             and to_regclass('public.push_tokens') is not null
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='notifications' and column_name='idempotency_key')
             and not exists (select 1 from pg_policies where schemaname='public'
                              and tablename='notifications' and policyname in ('notif_insert','notif_update'))
             and has_function_privilege('authenticated','public.create_notification(uuid,text,text,text,jsonb,text[],text,int,text,text,timestamptz)','EXECUTE') = false
             and has_function_privilege('authenticated','public.claim_pending_deliveries(int,text)','EXECUTE') = false
             and has_function_privilege('anon','public.mark_notification_read(uuid)','EXECUTE') = false
             and has_function_privilege('authenticated','public.mark_notification_read(uuid)','EXECUTE') = true
            then 'PASS' else 'FAIL' end as status;

-- 55) Notifications config: 'notifications.send' permission exists (admin has it,
--     content_manager does NOT); flags 'notifications'(on)/'notifications_push'(off);
--     retention settings + trilingual templates seeded; 'push' channel enum value.
select '55_notifications_config' as check_name,
       case when exists (select 1 from public.permissions where code='notifications.send')
             and exists (select 1 from public.role_permissions rp
                          join public.roles r on r.id=rp.role_id
                          join public.permissions p on p.id=rp.permission_id
                          where r.code='administrator' and p.code='notifications.send')
             and not exists (select 1 from public.role_permissions rp
                          join public.roles r on r.id=rp.role_id
                          join public.permissions p on p.id=rp.permission_id
                          where r.code='content_manager' and p.code='notifications.send')
             and (select enabled from public.feature_flags where key='notifications') = true
             and exists (select 1 from public.feature_flags where key='notifications_push')
             and exists (select 1 from public.system_settings where key='notifications.retention_days')
             and (select count(*) from public.notification_templates where code='attempt_graded') >= 3
             and 'push' = any (enum_range(null::public.notification_channel)::text[])
            then 'PASS' else 'FAIL' end as status;

-- 56) Mobile control plane (Stage M1, migration 045): mobile_app_versions exists
--     with RLS + the admin-only policy + both platforms seeded; the two whitelist
--     readers exist and are ANON-executable (the mobile app has no service role);
--     the table itself has no anon path (RLS admin policy only).
select '56_mobile_control_plane' as check_name,
       case when to_regclass('public.mobile_app_versions') is not null
             and (select relrowsecurity from pg_class where oid='public.mobile_app_versions'::regclass)
             and exists (select 1 from pg_policies where schemaname='public'
                          and tablename='mobile_app_versions' and policyname='mobile_app_versions_admin')
             and (select count(*) from pg_policies where schemaname='public'
                          and tablename='mobile_app_versions') = 1
             and (select count(*) from public.mobile_app_versions where platform in ('ios','android')) = 2
             and has_function_privilege('anon','public.get_mobile_config()','EXECUTE') = true
             and has_function_privilege('anon','public.get_mobile_content(text)','EXECUTE') = true
            then 'PASS' else 'FAIL' end as status;

-- 57) get_mobile_config() whitelist shape: EXACTLY the eight documented top-level
--     keys, a complete per-platform version block, and a valid resolved payment
--     mode — the function must never grow into a `select *` settings dump.
--     `privacy` joined the list in migration 097.
select '57_mobile_config_shape' as check_name,
       case when (select array_agg(k order by k)
                    from jsonb_object_keys(public.get_mobile_config()) k)
               = array['contact','flags','locales','maintenance','payment','privacy','social','version']
             and public.get_mobile_config()->'version'->'ios' is not null
             and public.get_mobile_config()->'version'->'android' is not null
             and (public.get_mobile_config()->'payment'->>'mode') in ('real','giveaway','off')
            then 'PASS' else 'FAIL' end as status;

-- 57e) Migration 100 — the olympiad PACKAGE owns the olympiad type. The pool
--      importer must derive it from olympiad_packages and must NOT read
--      meta.olympiad_type from the uploaded rows; the GENERAL importer keeps
--      that lookup, because it has no package to inherit from.
select '57e_olympiad_type_from_package' as check_name,
       -- The needle is CONCATENATED on purpose. Spelled as one literal, the
       -- Supabase SQL Editor's linter reads the "into v_oly" inside it as a
       -- SELECT ... INTO — which in plain SQL CREATES A TABLE — and blocks
       -- every run of this file behind an "enable RLS?" dialog. 013 creates
       -- nothing; it is read-only. The concatenation produces the identical
       -- needle at runtime while keeping that token pair out of the source.
       case when position('olympiad_type_id ' || 'into v_oly' in
                pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) > 0
             and position('where name = (v_item->''meta''->>''olympiad_type'')' in
                pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) = 0
             and position('where name = (v_item->''meta''->>''olympiad_type'')' in
                pg_get_functiondef('public.bulk_insert_questions(jsonb,text)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 57d) Migration 099 — the duplicate-email check exists, answers correctly, and
--      is NOT reachable by anon/authenticated (it is an account-existence
--      oracle; Supabase's default privileges would otherwise publish it).
select '57d_email_is_registered' as check_name,
       case when to_regprocedure('public.email_is_registered(text)') is not null
             and has_function_privilege('service_role','public.email_is_registered(text)','EXECUTE')
             and not has_function_privilege('anon','public.email_is_registered(text)','EXECUTE')
             and not has_function_privilege('authenticated','public.email_is_registered(text)','EXECUTE')
             and public.email_is_registered('nobody-9f3a2b@example.invalid') = false
            then 'PASS' else 'FAIL' end as status;

-- 57c) Migration 098 — no orphaned children. The cascade trigger is armed, and
--      no student is unreachable (a student with neither a creator nor a parent
--      link cannot be listed by any parent or admin surface, yet can still sign
--      in — which is precisely the state the trigger exists to prevent).
select '57c_parent_child_cascade' as check_name,
       case when exists (
              select 1 from pg_trigger
               where tgname = 'trg_parents_cascade_children'
                 and tgrelid = 'public.parents'::regclass
                 and not tgisinternal)
             and not exists (
              select 1 from public.students s
               where s.created_by_parent_profile_id is null
                 and not exists (select 1 from public.parent_student_links l
                                  where l.student_profile_id = s.profile_id))
            then 'PASS' else 'FAIL' end as status;

-- 57b) Migration 097 — privacy metadata. The eight admin-owned facts are seeded
--      and exposed, and the two DERIVED booleans agree with the switches they
--      describe. That agreement is the whole reason they are not settings: a
--      free-typed copy could tell parents no push data is collected while the
--      pipeline is live. `payments_live` is 'real' ONLY — a giveaway window
--      moves no money, so §8 must keep describing payments in the future tense.
select '57b_privacy_metadata' as check_name,
       case when (select count(*) from public.system_settings where key like 'privacy.%') = 8
             and (select array_agg(k order by k)
                    from jsonb_object_keys(public.get_mobile_config()->'privacy') k)
               = array['backup_retention','contact_email','effective_date','hosting_region',
                       'last_updated','learning_data_retention','payments_live','push_live',
                       'server_log_retention','website_url']
             and (public.get_mobile_config()->'privacy'->>'push_live')::boolean
                 = (public.get_mobile_config()->'flags'->>'notifications_push')::boolean
             and (public.get_mobile_config()->'privacy'->>'payments_live')::boolean
                 = (public.get_mobile_config()->'payment'->>'mode' = 'real')
            then 'PASS' else 'FAIL' end as status;

-- 58) Round 18 engine guarantees (migrations 046/047/048): question-scope
--     separation filters stay in BOTH general draw RPCs and the olympiad draw
--     stays package-scoped; olympiad attempts are TIMED (jsonb return + package
--     duration column); analytics separates answered/skipped; leaderboard rows
--     are named with context (no anonymization tag).
select '58_round18_engine_guarantees' as check_name,
       case when position('olympiad_package_id is null'
                          in pg_get_functiondef('public.start_practice_attempt(uuid,int)'::regprocedure)) > 0
             and position('olympiad_package_id is null'
                          in pg_get_functiondef('public.start_topic_test_attempt(uuid,uuid[],uuid[])'::regprocedure)) > 0
             and position('olympiad_package_id = p_package_id'
                          in pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) > 0
             and pg_get_function_result('public.start_olympiad_attempt(uuid)'::regprocedure) = 'jsonb'
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='olympiad_packages'
                            and column_name='duration_minutes')
             and position('skipped' in pg_get_functiondef('public.get_child_subject_dashboard(uuid,uuid,int,text,text)'::regprocedure)) > 0
             and pg_get_function_result('public.get_leaderboard(text,text,uuid,text,int)'::regprocedure) not like '%anon_tag%'
             and pg_get_function_result('public.get_leaderboard(text,text,uuid,text,int)'::regprocedure) like '%grade_level%'
            then 'PASS' else 'FAIL' end as status;

-- 59) Taxonomy module scope (migration 050): topics.scope exists; the general
--     bulk import resolves/creates ONLY exam-scoped topics and the olympiad
--     package import ONLY olympiad-scoped ones; no olympiad-scoped topic may
--     ever be referenced by a general-bank question.
select '59_taxonomy_module_scope' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='topics'
                            and column_name='scope')
             and position('scope = ''exam'''
                          in pg_get_functiondef('public.bulk_insert_questions(jsonb,text)'::regprocedure)) > 0
             and position('scope = ''olympiad'''
                          in pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) > 0
             and not exists (select 1
                               from public.topics t
                               join public.questions q on q.topic_id = t.id
                              where t.scope = 'olympiad'
                                and q.olympiad_package_id is null)
            then 'PASS' else 'FAIL' end as status;

-- 60) Analytics module scope (migration 051): exactly ONE dashboard signature
--     (PostgREST rejects ambiguous overloads); it filters attempts by kind per
--     scope, defaults unknown scopes to 'tests', and carries the olympiad
--     per_package breakdown.
select '60_analytics_module_scope' as check_name,
       case when (select count(*) from pg_proc p
                    join pg_namespace n on n.oid = p.pronamespace
                   where n.nspname = 'public'
                     and p.proname = 'get_child_subject_dashboard') = 1
             and position('ta.kind = ''olympiad'''
                          in pg_get_functiondef('public.get_child_subject_dashboard(uuid,uuid,int,text,text)'::regprocedure)) > 0
             and position('ta.kind <> ''olympiad'''
                          in pg_get_functiondef('public.get_child_subject_dashboard(uuid,uuid,int,text,text)'::regprocedure)) > 0
             and position('per_package'
                          in pg_get_functiondef('public.get_child_subject_dashboard(uuid,uuid,int,text,text)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 61) Daily rounds engine (migrations 052/056/057/083): per-student rated
--     rounds — the graded-only consumption index exists, the legacy
--     any-outcome index is GONE, the locked practice-set table exists,
--     points fire only for RATED attempts; topic tests stay untimed and
--     olympiad attempts draw the whole pool.
select '61_daily_rounds_engine' as check_name,
       case when to_regclass('public.daily_rounds') is not null
             and to_regclass('public.daily_practice_sets') is not null
             and to_regprocedure('public.start_daily_round_attempt(uuid,text)') is not null
             and exists (select 1 from pg_indexes
                          where schemaname='public' and indexname='uq_rated_daily_live_per_day')
             and not exists (select 1 from pg_indexes
                          where schemaname='public' and indexname='uq_rated_attempt_per_round')
             and position('is_rated' in
                   pg_get_functiondef('public.award_attempt_points(uuid)'::regprocedure)) > 0
             and position('c_duration' in
                   pg_get_functiondef('public.start_topic_test_attempt(uuid,uuid[],uuid[])'::regprocedure)) = 0
             and position('limit greatest' in
                   pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) = 0
            then 'PASS' else 'FAIL' end as status;

-- 62) City districts + leaderboard cluster (migrations 053/058): city_districts
--     table + schools.city_district_id exist; board rows carry the DISTRICT
--     column (derived through the school); the landing-page top-10 is
--     anon-callable; the city/district consistency guard trigger is attached.
select '62_city_districts_and_leaderboard' as check_name,
       case when to_regclass('public.city_districts') is not null
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='schools'
                            and column_name='city_district_id')
             and pg_get_function_result('public.get_leaderboard(text,text,uuid,text,int)'::regprocedure)
                 like '%district%'
             and has_function_privilege('anon','public.get_public_leaderboard(int)','EXECUTE') = true
             and exists (select 1 from pg_trigger
                          where tgname='trg_school_district_guard'
                            and tgrelid='public.schools'::regclass)
            then 'PASS' else 'FAIL' end as status;

-- 63) Academic terms + five options (migrations 054/055/059): term columns on
--     topics + questions; single_choice requires exactly 5 options; the term
--     guard/cascade + taxonomy guard triggers are attached; the bulk import
--     REQUIRES a term (1..4) on every item.
select '63_terms_and_five_options' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='topics'
                            and column_name='term')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='questions'
                            and column_name='term')
             and (select options_required from public.question_types where code='single_choice') = 5
             and exists (select 1 from pg_trigger
                          where tgname='trg_question_term_guard'
                            and tgrelid='public.questions'::regclass)
             and exists (select 1 from pg_trigger
                          where tgname='trg_topic_term_cascade'
                            and tgrelid='public.topics'::regclass)
             and exists (select 1 from pg_trigger
                          where tgname='trg_question_taxonomy_guard'
                            and tgrelid='public.questions'::regclass)
             and position('term (1..4) is required' in
                   pg_get_functiondef('public.bulk_insert_questions(jsonb,text)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 64) Notification audiences (migration 060): the resolver serves the two new
--     Round-20 audiences ('all_users' deduped union; 'olympiad_buyers' from
--     active purchases) and the composer whitelists + validates olympiad_buyers
--     package ids before anything is stored.
select '64_notification_audiences' as check_name,
       case when position('all_users' in
                   pg_get_functiondef('public.lb_notify_audience(text,jsonb)'::regprocedure)) > 0
             and position('olympiad_buyers' in
                   pg_get_functiondef('public.lb_notify_audience(text,jsonb)'::regprocedure)) > 0
             and position('olympiad_buyers' in
                   pg_get_functiondef('public.admin_send_notification(text,text,text[],text,jsonb,timestamptz,text,text)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 65) Question delete guard (migration 063): answered questions can never be
--     hard-deleted (attempt history would cascade away); the guard trigger is
--     attached and its lookup index exists.
select '65_question_delete_guard' as check_name,
       case when exists (select 1 from pg_trigger
                          where tgname='trg_question_delete_guard'
                            and tgrelid='public.questions'::regclass)
             and to_regclass('public.idx_answers_question') is not null
            then 'PASS' else 'FAIL' end as status;

-- 66) Student city-district (migration 064): the rayon is stored on students
--     with the consistency guard attached; create_child_account is the 12-arg
--     form (rayon validated + required when the city has rayons, plus p_gender
--     since migration 178) and stays service-role-only; leaderboard rows fall
--     back to the stored rayon. BOTH superseded arities are pinned as absent:
--     restoring either would silently write no gender.
select '66_student_city_district' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='city_district_id')
             and exists (select 1 from pg_trigger
                          where tgname='trg_student_district_guard'
                            and tgrelid='public.students'::regclass)
             and to_regprocedure('public.create_child_account(uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,uuid,text)') is not null
             and to_regprocedure('public.create_child_account(uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,uuid)') is null
             and to_regprocedure('public.create_child_account(uuid,uuid,text,text,text,text,text,uuid,uuid,uuid)') is null
             and has_function_privilege('authenticated',
                   'public.create_child_account(uuid,uuid,text,text,text,text,text,uuid,uuid,uuid,uuid,text)','EXECUTE') = false
             and position('st.city_district_id' in
                   pg_get_functiondef('public.lb_rows(text,text,uuid,text)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 67) Daily-round draw + pool counts (migrations 065/082/083): the per-attempt
--     draw accepts shared (grade NULL) questions and is SUBTOPIC-BALANCED; the
--     retired shared-generation/readiness fns are GONE; RLS lets a student read
--     only their own locked practice sets; the olympiad pool-count RPC keeps
--     its Round-34 posture.
select '67_daily_round_pool_counts' as check_name,
       case when position('grade_id is null' in
                   pg_get_functiondef('public.draw_daily_questions(uuid,uuid,int)'::regprocedure)) > 0
             and position('bucket_rank' in
                   pg_get_functiondef('public.draw_daily_questions(uuid,uuid,int)'::regprocedure)) > 0
             and to_regprocedure('public.get_or_create_daily_round(uuid,uuid,date)') is null
             and to_regprocedure('public.build_round_snapshot(uuid[])') is null
             and to_regprocedure('public.get_my_round_readiness()') is null
             and to_regprocedure('public.daily_round_readiness()') is null
             and exists (select 1 from pg_policies where schemaname='public'
                          and tablename='daily_practice_sets'
                          and policyname='daily_practice_sets_select_own')
             and to_regprocedure('public.get_olympiad_pool_counts(uuid[],uuid)') is not null
             and to_regprocedure('public.get_olympiad_pool_counts(uuid[])') is null
             and has_function_privilege('authenticated','public.get_olympiad_pool_counts(uuid[],uuid)','EXECUTE')
             and has_function_privilege('anon','public.get_olympiad_pool_counts(uuid[],uuid)','EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- 68) Notification template kind (migration 067): broadcast fan-outs derive
--     type/category from the template code (news broadcasts file under "news"),
--     both the immediate and the scheduled path use the mapping, the mapping
--     itself resolves news_published → news, and the helper stays out of
--     client reach.
select '68_notification_template_kind' as check_name,
       case when to_regprocedure('public.notify_template_kind(text)') is not null
             and position('notify_template_kind' in
                   pg_get_functiondef('public.admin_send_notification(text,text,text[],text,jsonb,timestamptz,text,text)'::regprocedure)) > 0
             and position('notify_template_kind' in
                   pg_get_functiondef('public.dispatch_scheduled_notifications()'::regprocedure)) > 0
             and (select k.n_type = 'news_published' and k.n_category = 'news'
                    from public.notify_template_kind('news_published') k)
             and has_function_privilege('authenticated','public.notify_template_kind(text)','EXECUTE') = false
             and has_function_privilege('anon','public.notify_template_kind(text)','EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- 69) Attempt-graded notification trigger (migration 068): grading notifies
--     from the DB so EVERY grading path (web action, mobile direct RPC, legacy
--     practice) notifies exactly once. The trigger is attached to
--     test_attempts on the -> 'graded' transition, references the DEFINER
--     trigger fn, and the fn keeps web parity: the IDENTICAL idempotency key
--     format ('attempt:' || new.id::text), the attempt_graded type, the
--     result-page action_url and the progress category, all through
--     create_notification.
select '69_attempt_graded_trigger' as check_name,
       case when exists (select 1 from pg_trigger
                          where tgname='trg_notify_attempt_graded'
                            and tgrelid='public.test_attempts'::regclass
                            and tgfoid='public.notify_attempt_graded_tg()'::regprocedure)
             and to_regprocedure('public.notify_attempt_graded_tg()') is not null
             and position('''attempt:'' || new.id::text' in
                   pg_get_functiondef('public.notify_attempt_graded_tg()'::regprocedure)) > 0
             and position('attempt_graded' in
                   pg_get_functiondef('public.notify_attempt_graded_tg()'::regprocedure)) > 0
             and position('/child/test/result/' in
                   pg_get_functiondef('public.notify_attempt_graded_tg()'::regprocedure)) > 0
             and position('create_notification' in
                   pg_get_functiondef('public.notify_attempt_graded_tg()'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 70) Admin subject pricing RPC (migration 069): the ONLY admin write path
--     into subjects_pricing exists, anon can never execute it, and the body
--     carries the Administrator-only guard (is_admin — content managers never
--     pass) plus the audit_logs write.
select '70_admin_subject_pricing' as check_name,
       case when to_regprocedure('public.admin_upsert_subject_price(uuid,text,numeric)') is not null
             and has_function_privilege('anon','public.admin_upsert_subject_price(uuid,text,numeric)','EXECUTE') = false
             and has_function_privilege('authenticated','public.admin_upsert_subject_price(uuid,text,numeric)','EXECUTE') = true
             and position('is_admin' in
                   pg_get_functiondef('public.admin_upsert_subject_price(uuid,text,numeric)'::regprocedure)) > 0
             and position('audit_logs' in
                   pg_get_functiondef('public.admin_upsert_subject_price(uuid,text,numeric)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 71) Olympiad sales window (migration 070; extended by 072): the window
--     columns + sanity CHECK exist; the canonical predicate, the shared
--     visibility helper and the anon-callable public listing RPC are all
--     present (anon EXECUTE on the listing; the helper feeds BOTH select
--     policies so packages and translations can never drift);
--     purchase_olympiad carries the package_not_on_sale guard;
--     start_olympiad_attempt stays window-free (purchasers keep LIFETIME
--     attempts after the window). Plus the contact.support_whatsapp config
--     surfaced by get_mobile_config. Migration 072: the listing RPC is the
--     SINGLE (p_limit int default null) function — the zero-arg overload is
--     gone, so no-args callers resolve via the default — with the
--     least(p_limit, 100) cap; and contact.support_address is seeded +
--     surfaced by get_mobile_config alongside email/phone/whatsapp.
select '71_olympiad_sales_window' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='olympiad_packages'
                            and column_name='sale_starts_at')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='olympiad_packages'
                            and column_name='sale_ends_at')
             and exists (select 1 from pg_constraint
                          where conname='chk_olympiad_sales_window'
                            and conrelid='public.olympiad_packages'::regclass)
             and to_regprocedure('public.olympiad_package_on_sale(public.catalog_status,timestamptz,timestamptz)') is not null
             and to_regprocedure('public.get_public_olympiad_packages(integer)') is not null
             and to_regprocedure('public.get_public_olympiad_packages()') is null
             and (select count(*) from pg_proc p
                  join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname='public'
                    and p.proname='get_public_olympiad_packages') = 1
             and has_function_privilege('anon','public.get_public_olympiad_packages(integer)','EXECUTE') = true
             and position('olympiad_package_on_sale' in
                   pg_get_functiondef('public.get_public_olympiad_packages(integer)'::regprocedure)) > 0
             and position('least(p_limit, 100)' in
                   pg_get_functiondef('public.get_public_olympiad_packages(integer)'::regprocedure)) > 0
             and position('package_not_on_sale' in
                   pg_get_functiondef('public.purchase_olympiad(uuid,uuid)'::regprocedure)) > 0
             and position('olympiad_package_on_sale' in
                   pg_get_functiondef('public.can_view_olympiad_package(uuid)'::regprocedure)) > 0
             and exists (select 1 from pg_policies
                          where schemaname='public' and tablename='olympiad_packages'
                            and policyname='olympiad_packages_select'
                            and qual like '%can_view_olympiad_package%')
             and exists (select 1 from pg_policies
                          where schemaname='public' and tablename='olympiad_package_translations'
                            and policyname='olympiad_pkg_tr_select'
                            and qual like '%can_view_olympiad_package%')
             and position('olympiad_package_on_sale' in
                   pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) = 0
             and exists (select 1 from public.system_settings where key='contact.support_whatsapp')
             and position('contact.support_whatsapp' in
                   pg_get_functiondef('public.get_mobile_config()'::regprocedure)) > 0
             -- 072: address seeded as a JSON string (non-empty by default;
             -- admins may later blank it, so only shape is asserted here).
             and exists (select 1 from public.system_settings
                          where key='contact.support_address'
                            and jsonb_typeof(value_json) = 'string')
             and position('contact.support_address' in
                   pg_get_functiondef('public.get_mobile_config()'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 72) Child avatars (migration 071): the students avatar columns + kind CHECK
--     exist; the child-avatars bucket is PRIVATE; all four family-gated
--     storage policies are present and none is reachable by anon (the DEFINER
--     path/ownership helper is also out of anon reach).
select '72_child_avatars' as check_name,
       case when (select count(*) from information_schema.columns
                   where table_schema='public' and table_name='students'
                     and column_name in ('avatar_kind','avatar_key','avatar_media_path')) = 3
             and exists (select 1 from pg_constraint
                          where conname='chk_students_avatar_kind'
                            and conrelid='public.students'::regclass)
             and exists (select 1 from storage.buckets
                          where id='child-avatars' and public = false)
             and (select count(*) from pg_policies
                   where schemaname='storage' and tablename='objects'
                     and policyname in ('read child-avatars','insert child-avatars',
                                        'update child-avatars','delete child-avatars')) = 4
             and not exists (select 1 from pg_policies
                              where schemaname='storage' and tablename='objects'
                                and policyname like '%child-avatars%'
                                and roles::text[] && array['anon','public'])
             and to_regprocedure('public.can_access_child_avatar(text,boolean)') is not null
             and has_function_privilege('anon','public.can_access_child_avatar(text,boolean)','EXECUTE') = false
             and has_function_privilege('authenticated','public.can_access_child_avatar(text,boolean)','EXECUTE') = true
            then 'PASS' else 'FAIL' end as status;

-- 73) Audit trigger coverage (migration 073): the money trail (subscriptions,
--     payments, child_subscriptions), payment sessions, accounts (students,
--     profiles, child_credentials) and config (system_settings, feature_flags,
--     subjects_pricing) all carry an audit trigger firing on INSERT or UPDATE;
--     the three money-trail triggers specifically now fire on INSERT (they were
--     UPDATE-only before), so new subscription/payment rows are captured.
select '73_audit_trigger_coverage' as check_name,
       case when (select count(*) from pg_trigger
                   where tgname in ('trg_audit_subscriptions','trg_audit_payments',
                     'trg_audit_child_subscriptions','trg_audit_checkout_sessions',
                     'trg_audit_students','trg_audit_profiles','trg_audit_child_credentials',
                     'trg_audit_system_settings','trg_audit_feature_flags','trg_audit_subjects_pricing')
                     and (tgtype & 4 > 0 or tgtype & 16 > 0)) = 10
             -- money-trail INSERT is now captured (was UPDATE-only)
             and (select bool_and(tgtype & 4 > 0) from pg_trigger
                   where tgname in ('trg_audit_subscriptions','trg_audit_payments',
                                    'trg_audit_child_subscriptions'))
            then 'PASS' else 'FAIL' end as status;

-- 74) Notification producers (migration 074; revised by 076): the progress-
--     milestones trigger + the two cron scanner functions exist and stay
--     service-role only. The R74 admin operational-alert triggers + notify_admins
--     were REMOVED in 076 — assert they are GONE (admins get self-scoped sends).
select '74_notification_producers' as check_name,
       case when to_regprocedure('public.notify_expiring_subscriptions()') is not null
             and to_regprocedure('public.notify_giveaway_ending()') is not null
             and to_regprocedure('public.notify_admins(text,text,text,jsonb,text,text,text,int)') is null
             and has_function_privilege('authenticated','public.notify_expiring_subscriptions()','EXECUTE') = false
             and exists (select 1 from pg_trigger where tgname='trg_notify_progress_milestones'
                          and tgrelid='public.test_attempts'::regclass)
             and not exists (select 1 from pg_trigger where tgname in
                   ('trg_notify_admin_new_parent','trg_notify_admin_new_purchase','trg_notify_admin_new_subscription'))
            then 'PASS' else 'FAIL' end as status;

-- 75) Contact map (migration 075): the precise-map setting is seeded and
--     get_mobile_config surfaces it under contact.map_query.
select '75_contact_map' as check_name,
       case when exists (select 1 from public.system_settings where key='contact.support_map_query')
             and (public.get_mobile_config()->'contact') ? 'map_query'
            then 'PASS' else 'FAIL' end as status;

-- 76) Admin notification scope (migration 076): notif_select is self-only (no
--     is_admin leak), the staff audiences are wired into both the resolver and
--     the composer whitelist, and the package-published trigger is attached.
select '76_admin_notification_scope' as check_name,
       case when (select position('is_admin' in pg_get_expr(polqual, polrelid)) = 0
                    from pg_policy where polname='notif_select')
             and position('administrators' in pg_get_functiondef('public.lb_notify_audience(text,jsonb)'::regprocedure)) > 0
             and position('content_managers' in pg_get_functiondef('public.admin_send_notification(text,text,text[],text,jsonb,timestamptz,text,text)'::regprocedure)) > 0
             and exists (select 1 from pg_trigger where tgname='trg_notify_package_published'
                          and tgrelid='public.olympiad_packages'::regclass)
            then 'PASS' else 'FAIL' end as status;

-- 77) Admin subscription lifecycle (migration 077): the centralized admin RPC
--     exists, is NOT anon-executable, carries the is_admin guard + transition
--     validation + its own audit write.
select '77_admin_subscription_lifecycle' as check_name,
       case when to_regprocedure('public.admin_manage_child_subscription(uuid,text,int)') is not null
             and has_function_privilege('anon','public.admin_manage_child_subscription(uuid,text,int)','EXECUTE') = false
             and has_function_privilege('authenticated','public.admin_manage_child_subscription(uuid,text,int)','EXECUTE') = true
             and position('is_admin' in pg_get_functiondef('public.admin_manage_child_subscription(uuid,text,int)'::regprocedure)) > 0
             and position('invalid_transition' in pg_get_functiondef('public.admin_manage_child_subscription(uuid,text,int)'::regprocedure)) > 0
             and position('audit_logs' in pg_get_functiondef('public.admin_manage_child_subscription(uuid,text,int)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 78) Mid-cycle plan-change billing (migration 078, per-subject since 109):
--     the scheduled-removal column and the immutable change ledger (+ its
--     self-scoped RLS and replay guard).
--
--     The two RPCs this check used to pin — quote_subject_change and
--     apply_subject_change — were DROPPED by migration 118 with the proration
--     model they implemented. Check 105 now asserts they stay gone and that
--     the plan pair which replaced them keeps its posture.
select '78_subject_change_ledger' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='subscription_subjects'
                            and column_name='remove_at')
             and to_regclass('public.subscription_changes') is not null
             and exists (select 1 from pg_policies where schemaname='public'
                          and tablename='subscription_changes' and policyname='sub_changes_select')
             and to_regclass('public.uq_sub_changes_idem') is not null
            then 'PASS' else 'FAIL' end as status;


-- 79) Round 34 (migration 079): multi-grade olympiad packages — the grades
--     join table + legacy-sync/pool-guard triggers, the purchase grade
--     snapshot, per-grade RPC signatures (old overloads GONE — ambiguity),
--     the role-aware catalog RPC (never anon), and the backfill invariants.
select '79_olympiad_multigrade' as check_name,
       case when to_regclass('public.olympiad_package_grades') is not null
             and exists (select 1 from pg_trigger where tgname='trg_sync_oly_legacy_grade'
                          and tgrelid='public.olympiad_package_grades'::regclass)
             and exists (select 1 from pg_trigger where tgname='trg_olympiad_pool_grade_guard'
                          and tgrelid='public.questions'::regclass)
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='olympiad_purchases'
                            and column_name='grade_id')
             and to_regprocedure('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)') is not null
             and to_regprocedure('public.bulk_insert_olympiad_package_questions(uuid,jsonb)') is null
             and to_regprocedure('public.get_olympiad_pool_counts(uuid[],uuid)') is not null
             and to_regprocedure('public.get_olympiad_pool_counts(uuid[])') is null
             and to_regprocedure('public.get_my_olympiad_catalog(uuid)') is not null
             and to_regprocedure('public.get_my_olympiad_catalog()') is null
             and has_function_privilege('anon','public.get_my_olympiad_catalog(uuid)','EXECUTE') = false
             and to_regprocedure('public.remove_olympiad_package_grade(uuid,uuid)') is not null
             and has_function_privilege('anon','public.remove_olympiad_package_grade(uuid,uuid)','EXECUTE') = false
             and position('grade_levels' in pg_get_functiondef('public.get_public_olympiad_packages(int)'::regprocedure)) > 0
             and position('package_not_for_grade' in pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) > 0
             and position('package_not_for_grade' in pg_get_functiondef('public.purchase_olympiad(uuid,uuid)'::regprocedure)) > 0
             and not exists (select 1 from public.olympiad_packages p
                              where p.grade_id is not null
                                and not exists (select 1 from public.olympiad_package_grades g
                                                 where g.olympiad_package_id = p.id
                                                   and g.grade_id = p.grade_id))
             and not exists (select 1 from public.olympiad_packages p
                              where p.grade_id is not null
                                and (select count(*) from public.olympiad_package_grades g
                                      where g.olympiad_package_id = p.id) <> 1)
            then 'PASS' else 'FAIL' end as status;


-- 80) Public media metadata (migration 080): anon reads ONLY public-visibility
--     media_assets rows (news/olympiad covers on the logged-out website); the
--     authenticated policy is untouched.
select '80_public_media_anon_read' as check_name,
       case when exists (select 1 from pg_policies
                          where schemaname='public' and tablename='media_assets'
                            and policyname='media_select_anon'
                            and roles = '{anon}'
                            and qual like '%visibility%public%')
            then 'PASS' else 'FAIL' end as status;


-- 81) Round 36 (migration 081): percentage leaderboard — ledger snapshot
--     columns, student caches, participation settings, rewritten board fns
--     (percent value + provisional + competition ranks), percent season/
--     rollover standings, grant posture, and the num<=den invariant.
select '81_percentage_leaderboard' as check_name,
       case when exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='student_points_ledger'
                            and column_name='weighted_den')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='pct_den_all')
             and exists (select 1 from public.system_settings where key='leaderboard.rank.min_attempts')
             and not exists (select 1 from public.system_settings where key='leaderboard.rank.min_questions')
             and to_regprocedure('public.lb_rows(text,text,uuid,text)') is not null
             and has_function_privilege('authenticated','public.lb_rows(text,text,uuid,text)','EXECUTE') = false
             and position('is_provisional' in pg_get_functiondef('public.get_leaderboard(text,text,uuid,text,int)'::regprocedure)) > 0
             and position('rank() over' in pg_get_functiondef('public.get_leaderboard(text,text,uuid,text,int)'::regprocedure)) > 0
             and position('weighted_num' in pg_get_functiondef('public.award_attempt_points(uuid)'::regprocedure)) > 0
             and position('percent' in pg_get_functiondef('public.get_public_leaderboard(int)'::regprocedure)) > 0
             and position('metric' in pg_get_functiondef('public.close_leaderboard_season(uuid)'::regprocedure)) > 0
             and not exists (select 1 from public.student_points_ledger
                              where pct_valid and weighted_num > weighted_den)
            then 'PASS' else 'FAIL' end as status;


-- 82) Round 39 (migration 084): mandatory Rüb — the merged term guard enforces
--     the general-bank requirement (bank questions can never end up termless;
--     olympiad pool exempt) on top of the 054 inheritance/mismatch rules; the
--     daily-pool index exists; taxonomy term columns stay in place.
select '82_mandatory_term' as check_name,
       case when exists (select 1 from pg_trigger where tgname='trg_question_term_guard'
                          and tgrelid='public.questions'::regclass)
             and position('required for bank questions' in
                   pg_get_functiondef('public.question_term_guard()'::regprocedure)) > 0
             and position('v_topic_term' in
                   pg_get_functiondef('public.question_term_guard()'::regprocedure)) > 0
             and exists (select 1 from pg_indexes where schemaname='public'
                          and indexname='idx_questions_daily_pool')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='topics' and column_name='term')
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='subtopics' and column_name='term')
            then 'PASS' else 'FAIL' end as status;

-- 83) Round 48 (migration 088): purchased olympiads are PRACTICE-ONLY. The
--     award function must bail out for kind='olympiad' BEFORE the ledger
--     insert (everything else - percentage weight, cached counters, activity
--     day, streak - is downstream of it), no olympiad row may survive in the
--     points ledger, and the now-dead olympiad multiplier setting must be gone.
select '83_olympiads_practice_only' as check_name,
       case when position('v_kind = ''olympiad''' in
                   pg_get_functiondef('public.award_attempt_points(uuid)'::regprocedure)) > 0
             and position('olympiad_multiplier' in
                   pg_get_functiondef('public.award_attempt_points(uuid)'::regprocedure)) = 0
             and not exists (select 1 from public.student_points_ledger where kind = 'olympiad')
             and not exists (select 1 from public.system_settings
                              where key = 'leaderboard.points.olympiad_multiplier')
            then 'PASS' else 'FAIL' end as status;

-- 84) Round 48 (migration 089): the PAYMENTS KILL SWITCH is enforced in the
--     database, not only in TypeScript. current_payment_mode() exists and is
--     not anon-callable, assert_payments_enabled() is service-role only, and
--     every paid mutation calls it. apply_plan_change guards ADDS and CYCLE
--     changes only — a removal stays legal, so a parent can always stop paying.
select '84_payments_kill_switch' as check_name,
       case when has_function_privilege('anon', 'public.current_payment_mode()', 'EXECUTE') = false
             and has_function_privilege('authenticated', 'public.assert_payments_enabled()', 'EXECUTE') = false
             and position('assert_payments_enabled' in
                   pg_get_functiondef('public.create_child_subscription(uuid,plan_interval,uuid[])'::regprocedure)) > 0
             and position('assert_payments_enabled' in
                   pg_get_functiondef('public.purchase_olympiad(uuid,uuid)'::regprocedure)) > 0
             and position('assert_payments_enabled' in
                   pg_get_functiondef('public.add_subscription_subject(uuid,uuid)'::regprocedure)) > 0
             and position('v_adds > 0 or v_changes > 0' in
                   pg_get_functiondef('public.apply_plan_change(uuid,jsonb,text)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 85) Round 51 (migrations 090/092): olympiad question ROTATION. The rotation
--     table + its NULLS NOT DISTINCT lock-key index exist, the activation
--     pool guard is armed on olympiad_packages, start_olympiad_attempt draws
--     under a row lock (for update) with the live per-attempt count
--     (v_pkg.n_per) and creates PRACTICE attempts (is_rated = false — no
--     legacy rated olympiad row may survive), and questions_per_attempt is
--     bounded 1..500.
select '85_olympiad_question_rotation' as check_name,
       case when to_regclass('public.olympiad_question_rotations') is not null
             and exists (select 1 from pg_indexes where schemaname='public'
                          and indexname='uq_olympiad_rotation_student_pkg_grade')
             and exists (select 1 from pg_trigger
                          where tgname='trg_olympiad_activation_pool_guard'
                            and tgrelid='public.olympiad_packages'::regclass)
             and position('for update' in
                   pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) > 0
             and position('v_pkg.n_per' in
                   pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) > 0
             and position('v_duration, false' in
                   pg_get_functiondef('public.start_olympiad_attempt(uuid)'::regprocedure)) > 0
             and not exists (select 1 from public.test_attempts
                              where kind = 'olympiad' and is_rated = true)
             and exists (select 1 from pg_constraint
                          where conrelid='public.olympiad_packages'::regclass
                            and conname='olympiad_packages_questions_per_attempt_check'
                            and pg_get_constraintdef(oid) like '%500%')
            then 'PASS' else 'FAIL' end as status;

-- 86) Round 51 (migration 091): payment-mode PARITY. The two SQL resolvers
--     (current_payment_mode and get_mobile_config) must agree on the mode for
--     the CURRENT flag state, and the kill switch must raise with the stable
--     hint the app error mappers translate (payments_disabled).
select '86_payment_mode_parity' as check_name,
       case when public.current_payment_mode()
                 = (public.get_mobile_config()->'payment'->>'mode')
             and position('payments_disabled' in
                   pg_get_functiondef('public.assert_payments_enabled()'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status;

-- 87) Round 52 (migration 093): the server-side answer PAYLOAD CAP clears the
--     500-question questions_per_attempt ceiling in BOTH writer RPCs, and the
--     old 100 cap — which silently discarded every answer past item 100 with a
--     200 OK — is gone from both.
select '87_answer_payload_cap' as check_name,
       case when position('v_n > 1000;' in
                 pg_get_functiondef('public.submit_test_attempt(uuid,jsonb,text)'::regprocedure)) > 0
             and position('v_n > 1000;' in
                 pg_get_functiondef('public.save_test_answers(uuid,jsonb)'::regprocedure)) > 0
             and position('v_n > 100;' in
                 pg_get_functiondef('public.submit_test_attempt(uuid,jsonb,text)'::regprocedure)) = 0
             and position('v_n > 100;' in
                 pg_get_functiondef('public.save_test_answers(uuid,jsonb)'::regprocedure)) = 0
            then 'PASS' else 'FAIL' end as status;

-- 88) Import-media orphans (Round 53). Bulk-import images are uploaded BEFORE
--     the questions that reference them exist, so an abandoned or failed import
--     can leave assets nobody points at. Two independent counts, because they
--     mean different things:
--
--       row_orphans    media_assets rows under imports/ that no consumer
--                      references — an import was verified but never submitted.
--       object_orphans storage objects under imports/ with no media_assets row
--                      at all — the verify step failed AFTER the upload. These
--                      are invisible to any join, so they are counted here or
--                      not at all.
--
--     A one-off non-zero count is normal (an admin abandoned an import); the
--     signal is a count that GROWS. The 24h floor keeps a concurrently-open
--     import out of the numbers. Read-only — safe against either database.
--
--     Every media_assets consumer is checked, not just question_translations
--     (option images via answer_option_translations included since migration 102 —
--     omitting them counted LIVE option images as orphans and failed on healthy data):
--     the FKs are ON DELETE SET NULL, so treating a referenced row as an orphan
--     would silently blank a live image rather than fail.
select '88_import_media_orphans' as check_name,
       case when (
              select count(*) from public.media_assets ma
               where ma.bucket = 'question-media'
                 and ma.path like 'imports/%'
                 and ma.created_at < now() - interval '24 hours'
                 and not exists (select 1 from public.question_translations x where x.media_asset_id = ma.id)
                 and not exists (select 1 from public.question_explanations x where x.media_asset_id = ma.id)
                 and not exists (select 1 from public.answer_option_translations x where x.media_asset_id = ma.id)
                 and not exists (select 1 from public.profiles x where x.avatar_media_id = ma.id)
                 and not exists (select 1 from public.wallpapers x where x.media_asset_id = ma.id)
                 and not exists (select 1 from public.sticker_images x where x.media_asset_id = ma.id)
                 and not exists (select 1 from public.news x where x.cover_media_id = ma.id)
                 and not exists (select 1 from public.olympiad_packages x where x.cover_media_id = ma.id)
            ) = 0
            and (
              select count(*) from storage.objects o
               where o.bucket_id = 'question-media'
                 and o.name like 'imports/%'
                 and o.created_at < now() - interval '24 hours'
                 and not exists (
                   select 1 from public.media_assets ma
                    where ma.bucket = 'question-media' and ma.path = o.name)
            ) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from public.media_assets ma
         where ma.bucket = 'question-media'
           and ma.path like 'imports/%'
           and ma.created_at < now() - interval '24 hours'
           and not exists (select 1 from public.question_translations x where x.media_asset_id = ma.id)
           and not exists (select 1 from public.question_explanations x where x.media_asset_id = ma.id)
           and not exists (select 1 from public.answer_option_translations x where x.media_asset_id = ma.id)
           and not exists (select 1 from public.profiles x where x.avatar_media_id = ma.id)
           and not exists (select 1 from public.wallpapers x where x.media_asset_id = ma.id)
           and not exists (select 1 from public.sticker_images x where x.media_asset_id = ma.id)
           and not exists (select 1 from public.news x where x.cover_media_id = ma.id)
           and not exists (select 1 from public.olympiad_packages x where x.cover_media_id = ma.id)
       ) as row_orphans,
       (select count(*) from storage.objects o
         where o.bucket_id = 'question-media'
           and o.name like 'imports/%'
           and o.created_at < now() - interval '24 hours'
           and not exists (
             select 1 from public.media_assets ma
              where ma.bucket = 'question-media' and ma.path = o.name)
       ) as object_orphans;

-- 89. Per-grade olympiad config (migrations 106/107) — READ-ONLY.
--
--     Four things have to hold together, and each one has broken in practice:
--
--     a) the resolver exists — every reader coalesces through it, so its
--        absence means the attempt engine and the guards are free to disagree;
--     b) start_olympiad_attempt actually CALLS it after resolving the entitled
--        grade. It used to read both numbers from the package BEFORE knowing
--        which grade's pool applied, which is why every grade shared one
--        question count and one clock;
--     c) the validator checks each grade against ITS OWN count, not one number
--        for all of them — otherwise a 40-question grade with a 12-question
--        pool can go ACTIVE and fails at ATTEMPT time instead;
--     d) the grade rows are guarded, since per-grade counts live on a table the
--        package-level activation trigger never fires for.
select '89_per_grade_olympiad_config' as check_name,
       case when to_regprocedure('public.olympiad_grade_config(uuid,uuid)') is not null
             and position('olympiad_grade_config(p_package_id, v_pool_grade)' in
                   replace(pg_get_functiondef(
                     'public.start_olympiad_attempt(uuid)'::regprocedure), chr(13), '')) > 0
             and position('coalesce(g.questions_per_attempt, v_fallback)' in
                   replace(pg_get_functiondef(
                     'public.assert_olympiad_pool_meets_per_attempt(uuid,int,uuid)'::regprocedure),
                     chr(13), '')) > 0
             and exists (
                   select 1 from pg_trigger
                    where tgname = 'trg_olympiad_grade_pool_guard'
                      and tgrelid = 'public.olympiad_package_grades'::regclass
                      and not tgisinternal)
            then 'PASS' else 'FAIL' end as status,
       (to_regprocedure('public.olympiad_grade_config(uuid,uuid)') is not null) as resolver_exists,
       (position('olympiad_grade_config(p_package_id, v_pool_grade)' in
          replace(pg_get_functiondef(
            'public.start_olympiad_attempt(uuid)'::regprocedure), chr(13), '')) > 0)
         as attempt_uses_grade_config,
       (position('coalesce(g.questions_per_attempt, v_fallback)' in
          replace(pg_get_functiondef(
            'public.assert_olympiad_pool_meets_per_attempt(uuid,int,uuid)'::regprocedure),
            chr(13), '')) > 0) as guard_is_per_grade,
       (select count(*) from pg_trigger
         where tgname = 'trg_olympiad_grade_pool_guard'
           and tgrelid = 'public.olympiad_package_grades'::regclass
           and not tgisinternal) as grade_row_guard_armed;

-- 90. No target grade may promise more questions than its pool can serve
--     (migration 107). The guards make this unreachable going forward; this
--     catches an ACTIVE package whose pool was emptied afterwards — the
--     2026-07-30 curriculum purge did exactly that to eight packages, and a
--     student opening one gets a failed attempt, not an empty screen.
--
--     Only ACTIVE packages count: a draft with an unfinished pool is normal.
select '90_active_grade_pool_serves_attempt' as check_name,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status,
       count(*) as short_grades
from public.olympiad_package_grades g
join public.olympiad_packages p on p.id = g.olympiad_package_id
where p.status = 'active'
  and (select count(*) from public.questions q
        where q.olympiad_package_id = p.id
          and q.status = 'published'
          and q.grade_id = g.grade_id)
      < greatest(coalesce(g.questions_per_attempt, p.questions_per_attempt, 1), 1);

-- 91. Per-subject billing (migration 109) — SCHEMA + WIRING.
--
--     Six things have to hold together here, and five of them have a specific
--     way of going wrong:
--
--     a) the columns exist at all — everything else reads through them;
--     b) subscription_changes accepts 'plan_change', or a scheduled cycle
--        change fails at write time instead of at review time;
--     c) trg_sync_subscription_period is armed. It is the SINGLE writer of
--        child_subscriptions' current_period_end / next_renewal_at /
--        base / discount / total_amount — unarmed, those five silently freeze;
--     d) the four RPCs exist and are NOT reachable by anon/authenticated (they
--        are service-role only; every caller authorizes the parent first);
--     e) the two SUBSCRIPTION-level legacy signatures still exist
--        (quote_child_subscription / create_child_subscription, which checks
--        20/46 pin). The subject-CHANGE wrappers are deliberately NOT here any
--        more: migration 118 dropped them, and check 105 asserts their absence;
--     f) the per-subject expiry is actually WIRED into the attempt gate. The
--        subscription now outlives its shortest-cycle subject, so the
--        subscription-level date alone over-grants.
select '91_per_subject_billing_interval' as check_name,
       case when (select count(*) from information_schema.columns
                   where table_schema = 'public' and table_name = 'subscription_subjects'
                     and column_name in ('interval','pending_interval','price_amount',
                                         'current_period_start','current_period_end')) = 5
             and exists (select 1 from information_schema.columns
                          where table_schema = 'public' and table_name = 'child_subscriptions'
                            and column_name = 'next_renewal_at')
             and exists (select 1 from pg_constraint
                          where conname = 'subscription_changes_change_type_check'
                            and conrelid = 'public.subscription_changes'::regclass
                            and position('plan_change' in pg_get_constraintdef(oid)) > 0)
             and exists (select 1 from pg_trigger
                          where tgname = 'trg_sync_subscription_period'
                            and tgrelid = 'public.subscription_subjects'::regclass
                            and not tgisinternal)
             and to_regprocedure('public.quote_child_plan(uuid,jsonb)') is not null
             and to_regprocedure('public.create_child_plan(uuid,jsonb)') is not null
             and to_regprocedure('public.quote_plan_change(uuid,jsonb)') is not null
             and to_regprocedure('public.apply_plan_change(uuid,jsonb,text)') is not null
             and has_function_privilege('authenticated',
                   'public.create_child_plan(uuid,jsonb)', 'EXECUTE') = false
             and has_function_privilege('authenticated',
                   'public.apply_plan_change(uuid,jsonb,text)', 'EXECUTE') = false
             and has_function_privilege('anon',
                   'public.quote_child_plan(uuid,jsonb)', 'EXECUTE') = false
             and has_function_privilege('anon',
                   'public.quote_plan_change(uuid,jsonb)', 'EXECUTE') = false
             and to_regprocedure('public.quote_child_subscription(uuid,public.plan_interval,uuid[])') is not null
             and to_regprocedure('public.create_child_subscription(uuid,public.plan_interval,uuid[])') is not null
             -- Migration 124 re-pointed this anchor. The RULE is unchanged --
             -- a practice attempt must consult the subject's OWN coverage end,
             -- not the subscription's -- but the mechanism moved: the gate now
             -- reads `entitlements`, the single access authority, instead of
             -- reaching into subscription_subjects. Pinning the retired text
             -- would have made this check FAIL on every database the moment 124
             -- landed, which is exactly what it did.
             and position('entitlements' in
                   replace(pg_get_functiondef(
                     'public.start_practice_attempt(uuid,int)'::regprocedure), chr(13), '')) > 0
            then 'PASS' else 'FAIL' end as status,
       ((select count(*) from information_schema.columns
          where table_schema = 'public' and table_name = 'subscription_subjects'
            and column_name in ('interval','pending_interval','price_amount',
                                'current_period_start','current_period_end')) = 5
        and exists (select 1 from information_schema.columns
                     where table_schema = 'public' and table_name = 'child_subscriptions'
                       and column_name = 'next_renewal_at')) as columns_present,
       exists (select 1 from pg_constraint
                where conname = 'subscription_changes_change_type_check'
                  and conrelid = 'public.subscription_changes'::regclass
                  and position('plan_change' in pg_get_constraintdef(oid)) > 0)
         as plan_change_allowed,
       exists (select 1 from pg_trigger
                where tgname = 'trg_sync_subscription_period'
                  and tgrelid = 'public.subscription_subjects'::regclass
                  and not tgisinternal) as period_trigger_armed,
       (to_regprocedure('public.quote_child_plan(uuid,jsonb)') is not null
        and to_regprocedure('public.create_child_plan(uuid,jsonb)') is not null
        and to_regprocedure('public.quote_plan_change(uuid,jsonb)') is not null
        and to_regprocedure('public.apply_plan_change(uuid,jsonb,text)') is not null
        and has_function_privilege('authenticated',
              'public.create_child_plan(uuid,jsonb)', 'EXECUTE') = false
        and has_function_privilege('authenticated',
              'public.apply_plan_change(uuid,jsonb,text)', 'EXECUTE') = false
        and has_function_privilege('anon',
              'public.quote_child_plan(uuid,jsonb)', 'EXECUTE') = false
        and has_function_privilege('anon',
              'public.quote_plan_change(uuid,jsonb)', 'EXECUTE') = false) as plan_rpcs_locked,
       (to_regprocedure('public.quote_child_subscription(uuid,public.plan_interval,uuid[])') is not null
        and to_regprocedure('public.create_child_subscription(uuid,public.plan_interval,uuid[])') is not null)
         as legacy_subscribe_wrappers_intact,
       (position('coalesce(ss.current_period_end' in
          replace(pg_get_functiondef(
            'public.start_practice_attempt(uuid,int)'::regprocedure), chr(13), '')) > 0)
         as per_subject_expiry_wired;

-- 92. Per-subject period INTEGRITY (migration 109) — READ-ONLY data check, and
--     the drift alarm for trg_sync_subscription_period.
--
--     Three ways this goes wrong, all silent:
--       * a live subject row with NO period of its own while its subscription
--         HAS one — it would inherit through coalesce and outlive its cycle;
--       * child_subscriptions.current_period_end drifting off the MAX. If it
--         ever became the MIN, recompute_child_access would expire a whole
--         subscription — a paid yearly subject with it — the moment the
--         shortest-cycle subject lapsed;
--       * next_renewal_at drifting off the MIN, i.e. the wrong charge date and
--         the wrong "next invoice" amount everywhere it is displayed.
--     A subject cannot carry an interval outside the enum (the column IS the
--     enum), so what is checked instead is the only remaining contradiction: a
--     subject period reaching PAST its subscription's coverage end.
select '92_subject_period_integrity' as check_name,
       case when (select count(*) from public.subscription_subjects ss
                   join public.child_subscriptions cs on cs.id = ss.child_subscription_id
                  where cs.status in ('trialing','active','past_due')
                    and cs.current_period_end is not null
                    and ss.current_period_end is null) = 0
             and (select count(*) from public.child_subscriptions cs
                   where cs.status in ('trialing','active','past_due')
                     and exists (select 1 from public.subscription_subjects ss
                                  where ss.child_subscription_id = cs.id)
                     and (cs.current_period_end is distinct from
                            (select max(ss.current_period_end)
                               from public.subscription_subjects ss
                              where ss.child_subscription_id = cs.id)
                          or cs.next_renewal_at is distinct from
                            (select min(ss.current_period_end)
                               from public.subscription_subjects ss
                              where ss.child_subscription_id = cs.id
                                and ss.remove_at is null))) = 0
             and (select count(*) from public.subscription_subjects ss
                   join public.child_subscriptions cs on cs.id = ss.child_subscription_id
                  where ss.current_period_end > cs.current_period_end) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from public.subscription_subjects ss
         join public.child_subscriptions cs on cs.id = ss.child_subscription_id
        where cs.status in ('trialing','active','past_due')
          and cs.current_period_end is not null
          and ss.current_period_end is null) as live_rows_without_period,
       (select count(*) from public.child_subscriptions cs
         where cs.status in ('trialing','active','past_due')
           and exists (select 1 from public.subscription_subjects ss
                        where ss.child_subscription_id = cs.id)
           and (cs.current_period_end is distinct from
                  (select max(ss.current_period_end)
                     from public.subscription_subjects ss
                    where ss.child_subscription_id = cs.id)
                or cs.next_renewal_at is distinct from
                  (select min(ss.current_period_end)
                     from public.subscription_subjects ss
                    where ss.child_subscription_id = cs.id
                      and ss.remove_at is null))) as trigger_drift,
       (select count(*) from public.subscription_subjects ss
         join public.child_subscriptions cs on cs.id = ss.child_subscription_id
        where ss.current_period_end > cs.current_period_end) as subject_past_coverage;

-- 93. Migration 108: an olympiad grade pool is APPENDABLE (the creation-only
--     raise is gone) and the append is duplicate-guarded against the
--     PRE-EXISTING pool only — the snapshot must never be extended inside the
--     row loop, or two identical rows in one file would collide and roll back a
--     package creation that used to succeed. norm_import_text is the key's text
--     normalizer and must stay service-internal — Supabase's default privileges
--     hand EXECUTE to anon/authenticated unless revoked.
select '93_olympiad_bulk_append' as check_name,
       case when position('can only be bulk uploaded once' in
                 pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) = 0
             and position('v_dup_keys' in
                 pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) > 0
             and position('v_dup_keys || v_key' in
                 pg_get_functiondef('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'::regprocedure)) = 0
             and to_regprocedure('public.norm_import_text(text)') is not null
             and has_function_privilege('anon','public.norm_import_text(text)','EXECUTE') = false
             and has_function_privilege('authenticated','public.norm_import_text(text)','EXECUTE') = false
            then 'PASS' else 'FAIL' end as status;

-- 94. Migration 110: the palette whitelist matches the shipped catalogue (26
--     slugs), no student holds a palette outside it, and the SECOND appearance
--     preference exists as its own NOT NULL, CHECK-guarded column. The two are
--     deliberately independent: dark mode overrides a palette visually and must
--     never clear it.
--
--     Note on the last column: it is REPORT-ONLY, not a PASS/FAIL input. It is 0
--     immediately after the migration's intent backfill, but a child may
--     legitimately re-enable dark afterwards while keeping their palette — a
--     later non-zero value is normal, not a failure.
with cat(slug) as (
  select unnest(array[
    'sky','ocean','cyan','aqua','teal','arctic','navy','indigo','violet',
    'lavender','rainbow','aurora','bubblegum','sakura','rose','berry','coral',
    'peach','sunset','amber','sand','lime','mint','emerald','forest','graphite'])
), def(d) as (
  select pg_get_constraintdef(oid)
    from pg_constraint
   where conname='students_palette_chk'
     and conrelid='public.students'::regclass
)
select '94_palette_catalogue_and_theme_pref' as check_name,
       case when (select count(*) from def) = 1
             -- every catalogue slug is accepted …
             and (select count(*) from cat, def where position(cat.slug in def.d) = 0) = 0
             -- … and the whitelist is EXACTLY the catalogue size: each slug
             -- contributes two single quotes to the rendered definition, so a
             -- 26-slug whitelist renders exactly 52 of them. A stale extra slug
             -- would pass the containment test above but fails here.
             and (select (length(d) - length(replace(d, '''', ''))) from def) = 26 * 2
             and (select count(*) from public.students s
                   where s.palette is not null
                     and not exists (select 1 from cat where cat.slug = s.palette)) = 0
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='theme_pref' and is_nullable='NO')
             and exists (select 1 from pg_constraint
                          where conname='students_theme_pref_chk'
                            and conrelid='public.students'::regclass)
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from public.students
         where palette is not null and theme_pref <> 'light') as palette_rows_now_dark;


-- 95. Migration 109: a SCHEDULED cycle change is not write-only. pending_interval
--     is written by apply_plan_change and promoted into subscription_subjects.
--     interval by apply_due_plan_changes() at the subject's OWN period boundary;
--     016 schedules it hourly. Without that function the column is stored and
--     never applied, which is the single defect this check exists to catch.
--
--     Deliberately does NOT read cron.job — see check 28: a missing relation
--     fails at PARSE time on databases without pg_cron, so the schedule itself
--     is verified by hand there:
--       select jobname, schedule from cron.job where jobname like 'olympiq_%';
--
--     The last two columns are REPORT-ONLY. A positive overdue_promotions with a
--     live cron job simply means the job has not run since the boundary passed.
select '95_pending_interval_rollover' as check_name,
       case when to_regprocedure('public.apply_due_plan_changes()') is not null
             and has_function_privilege('anon','public.apply_due_plan_changes()','EXECUTE') = false
             and has_function_privilege('authenticated','public.apply_due_plan_changes()','EXECUTE') = false
             -- The CANCEL branch: choosing the cycle a subject is already paid
             -- on must CLEAR the schedule, never store a no-op — otherwise a
             -- mis-clicked 'yearly' can never be undone.
             and position('then null else v_row.to_iv end' in
                   pg_get_functiondef('public.apply_plan_change(uuid,jsonb,text)'::regprocedure)) > 0
             -- Renewal sentences must be priced from the DESIRED basket, with
             -- the stored rows supplying ONLY each subject's own period end;
             -- reading those rows for the CYCLE is what quoted the pre-change
             -- amount back to the parent.
             --
             -- Migration 120 re-pointed this anchor. The rule is unchanged; its
             -- mechanism is. The renewals CTE used to reach the stored rows
             -- through `left join public.subscription_subjects ss`, and now
             -- reads them through `plan_change_states`, the single classifier
             -- that both plan RPCs share — which returns `period_end` per
             -- subject for exactly this purpose. Pinning the retired join text
             -- would have made this check FAIL on every database the moment 120
             -- landed, so it pins the surviving guarantee instead: the CTE is
             -- fed by the classifier, and it prices from `subjects_pricing`
             -- joined on the DESIRED interval rather than a stored one.
             and position('from public.plan_change_states(v_sub.id, p_items) s' in
                   pg_get_functiondef('public.quote_plan_change(uuid,jsonb)'::regprocedure)) > 0
             and position('on sp.subject_id = s.subject_id and sp.interval = s.interval' in
                   pg_get_functiondef('public.quote_plan_change(uuid,jsonb)'::regprocedure)) > 0
             and position('else s.period_end' in
                   pg_get_functiondef('public.quote_plan_change(uuid,jsonb)'::regprocedure)) > 0
             -- The clause that used to sit here probed apply_subject_change for
             -- "coalesce(ss.pending_interval, ss.interval, v_sub.interval)" — the
             -- rule that an add/remove must carry a SCHEDULED cycle through
             -- instead of silently cancelling it. Migration 118 dropped that
             -- wrapper (pg_get_functiondef on it now RAISES, which would fail
             -- this whole file), and the rule moved into TypeScript, where it is
             -- covered by subscriptionCore's derivation tests. What remains
             -- database-side is quote_plan_change's own use of the scheduled
             -- cycle as the comparison basis, asserted just above.
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from public.subscription_subjects
         where pending_interval is not null) as scheduled_changes,
       (select count(*) from public.subscription_subjects ss
         join public.child_subscriptions cs on cs.id = ss.child_subscription_id
        where ss.pending_interval is not null
          and ss.remove_at is null
          and ss.current_period_end is not null
          and ss.current_period_end <= now()
          and cs.status in ('trialing','active','past_due')) as overdue_promotions;

-- 96. Migration 111: the guarded-deletion surface exists, is shaped the way the
--     panel assumes, and still enforces every finding the review raised.
--
--     PART ONE — CONFIGURATION, for each of the twelve functions:
--       * SECURITY DEFINER — questions, test_attempts and subscription_subjects
--         are RLS-protected, so a blocking count taken as the caller could come
--         back 0 because rows were HIDDEN. A silent 0 here deletes a subject
--         somebody is paying for;
--       * a pinned search_path — on a definer function an unpinned one is
--         privilege escalation, not a style preference;
--       * anon reaches none of them;
--       * the split between the eight admin RPCs (called AS the signed-in
--         admin, so 'authenticated' is required and is_admin() inside is the
--         real gate) and the four service-internal helpers ('authenticated'
--         must NOT reach those — purge_question_set deletes questions).
--
--     PART TWO — BEHAVIOUR, probed inside the SHIPPED body with
--     pg_get_functiondef, so a later hand-edit in the Dashboard SQL editor
--     cannot quietly undo a review finding while leaving the signature intact.
--     Each probe is one sentence a data query cannot catch until after the
--     damage is done:
--       * the two operations that destroy the MOST rows — a subject's entire
--         general question bank, and a whole olympiad grade pool — demand the
--         row's own code, exactly like the two container deletes. Both are
--         granted to 'authenticated', i.e. both are PostgREST endpoints an
--         admin session can POST directly, so the dialog is not the control;
--       * the subject preview reports how many children are actively
--         subscribed. The purge is deliberately NOT blocked by a subscription
--         (curriculum replacement is its legitimate use), but an emptied bank
--         leaves draw_daily_questions unable to assemble a set and
--         start_daily_round_attempt raising no_data_found for every one of
--         those children — so the number has to reach the admin;
--       * subject deletion blocks on TOPICS and on GENERAL-BANK QUESTIONS.
--         These are the only two blocks that also fire for a seeded,
--         never-played subject — precisely the state in which the CASCADE would
--         otherwise take the whole curriculum tree and SET NULL the bank;
--       * an attempt pinned to one of the subject's daily rounds is a COUNTED
--         reason. daily_rounds.subject_id is CASCADE while
--         test_attempts.daily_round_id is RESTRICT, so without the block the
--         delete aborts on a bare 23503 with no hint — the generic "server
--         error" migration 111 exists to remove;
--       * the orphaned-media list considers EVERY media_assets consumer. The
--         caller hands that array to a Storage delete and every one of those
--         columns is ON DELETE SET NULL, so a missing consumer does not fail —
--         it sweeps a live avatar, wallpaper, sticker or news cover out of the
--         bucket;
--       * the DESTRUCTIVE grade path counts purchases in ANY status while the
--         restorable archive path keeps its active-only predicate. Asserted in
--         BOTH directions, because "copy the safe path" is exactly what caused
--         the bug: olympiad_purchases also allows 'pending' and 'refunded', and
--         purchase_olympiad re-activates a refunded row IN PLACE keeping its
--         grade_id — onto a pool that would no longer exist.
with fns (sig, admin_facing) as (values
  ('public.admin_preview_olympiad_package_deletion(uuid)', true),
  ('public.admin_preview_olympiad_grade_pool_deletion(uuid,uuid)', true),
  ('public.admin_preview_subject_deletion(uuid)', true),
  ('public.admin_delete_olympiad_package(uuid)', true),
  ('public.admin_delete_olympiad_grade_pool(uuid,uuid,text,boolean)', true),
  ('public.admin_purge_subject_questions(uuid,text)', true),
  ('public.admin_delete_subject(uuid,text)', true),
  ('public.admin_unarchive_olympiad_package(uuid)', true),
  ('public.purge_question_set(uuid[])', false),
  ('public.subject_deletion_blocks(uuid)', false),
  ('public.olympiad_package_deletion_blocks(uuid)', false),
  ('public.olympiad_grade_pool_blocks(uuid,uuid,boolean)', false)
), probes (sig, needle, must_exist) as (values
  ('public.admin_purge_subject_questions(uuid,text)', 'confirmation_mismatch', true),
  ('public.admin_delete_olympiad_grade_pool(uuid,uuid,text,boolean)', 'confirmation_mismatch', true),
  ('public.admin_preview_subject_deletion(uuid)', 'subject_purge_active_subscribers', true),
  ('public.subject_deletion_blocks(uuid)', 'subject_has_topics', true),
  ('public.subject_deletion_blocks(uuid)', 'subject_has_questions', true),
  ('public.subject_deletion_blocks(uuid)', 'subject_has_round_attempts', true),
  ('public.purge_question_set(uuid[])', 'x.avatar_media_id = c.m', true),
  ('public.purge_question_set(uuid[])', 'public.wallpapers', true),
  ('public.purge_question_set(uuid[])', 'public.sticker_images', true),
  ('public.purge_question_set(uuid[])', 'public.news', true),
  ('public.olympiad_grade_pool_blocks(uuid,uuid,boolean)', 'pu.status = ''active''', false),
  ('public.remove_olympiad_package_grade(uuid,uuid)', 'pu.status = ''active''', true),
  -- The token-less arities must be GONE, not merely unused: an overload that
  -- destroys the same rows without a confirmation is the bypass itself.
  ('public.admin_purge_subject_questions(uuid)', '', false),
  ('public.admin_delete_olympiad_grade_pool(uuid,uuid,boolean)', '', false)
), fn_ok as (
  select f.sig,
         -- CASE, not AND: has_function_privilege() errors on a missing
         -- function, and this check has to REPORT that, not abort the file.
         case when to_regprocedure(f.sig) is null then false
              else (select p.prosecdef
                      and coalesce(p.proconfig, '{}'::text[])
                            @> array['search_path=public, pg_temp']
                      and not has_function_privilege('anon', p.oid, 'EXECUTE')
                      and has_function_privilege('authenticated', p.oid, 'EXECUTE')
                          = f.admin_facing
                    from pg_proc p where p.oid = to_regprocedure(f.sig))
         end as ok
  from fns f
), probe_ok as (
  select p.sig, p.needle,
         -- An absent function makes a must_exist probe fail and an absent-arity
         -- probe (needle '') pass, which is exactly the intent in both cases.
         case when to_regprocedure(p.sig) is null then not p.must_exist
              else (position(p.needle in
                      pg_get_functiondef(to_regprocedure(p.sig))) > 0) = p.must_exist
         end as ok
  from probes p
)
select '96_guarded_deletion_functions' as check_name,
       case when (select count(*) filter (where ok) from fn_ok) = 12
             and (select count(*) filter (where not ok) from probe_ok) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) filter (where to_regprocedure(sig) is null) from fns)
         as missing_functions,
       (select count(*) filter (where not ok) from fn_ok) as misconfigured,
       (select count(*) filter (where not ok) from probe_ok) as failed_invariants;

-- 97. The three BEFORE DELETE guards are ARMED (migration 111 + Round 21).
--
--     tgenabled is checked, not just existence: 'D' (disabled) leaves the
--     trigger in the catalog while it stops firing, which is exactly what a
--     hurried `alter table … disable trigger` during a data fix leaves behind.
--     CLAUDE.md bans that manoeuvre precisely because it also suspends FK
--     enforcement — this check is how a forgotten re-enable gets caught.
--
--     trg_question_delete_guard is the load-bearing one: every destructive path
--     in migration 111 hard-deletes only the UNANSWERED questions of a set and
--     archives the rest, and it is this guard that turns a mistake in that split
--     into an aborted transaction instead of silently destroyed graded history.
--     The function-body probe catches a rewrite that keeps the trigger but drops
--     the raise.
select '97_deletion_guard_triggers_armed' as check_name,
       case when count(*) filter (where armed) = 3
             and position('question_has_attempts' in
                   pg_get_functiondef('public.question_delete_guard()'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status,
       count(*) filter (where not armed) as missing_or_disabled,
       (position('question_has_attempts' in
          pg_get_functiondef('public.question_delete_guard()'::regprocedure)) > 0)
         as answered_questions_still_protected
from (values
  ('trg_question_delete_guard', 'public.questions'),
  ('trg_subject_delete_guard', 'public.subjects'),
  ('trg_olympiad_package_delete_guard', 'public.olympiad_packages')
) as t(tg, tbl)
cross join lateral (
  select exists (select 1 from pg_trigger g
                  where g.tgname = t.tg
                    and g.tgrelid = t.tbl::regclass
                    and not g.tgisinternal
                    and g.tgenabled = 'O') as armed
) a;

-- 98. Orphaned question references — REPORT-ONLY except for the last column.
--
--     questions.subject_id is ON DELETE SET NULL, so a subject deleted around
--     the guards leaves the bank silently untagged rather than failing loudly.
--     admin_delete_subject purges the general bank itself so this stays 0 by
--     construction; a non-zero count means something deleted a subject another
--     way. It is reported, not FAILed, because a subject-less question is a
--     legitimate transient state during import repair.
--
--     The last column IS a failure: olympiad_package_questions rows whose
--     question is gone would make a pool count questions that cannot be served.
select '98_no_orphaned_questions' as check_name,
       case when (select count(*) from public.olympiad_package_questions opq
                   where not exists (select 1 from public.questions q
                                      where q.id = opq.question_id)) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from public.questions
         where subject_id is null and olympiad_package_id is null)
         as general_bank_without_subject,
       (select count(*) from public.questions
         where topic_id is null and olympiad_package_id is null)
         as general_bank_without_topic,
       (select count(*) from public.olympiad_package_questions opq
         where not exists (select 1 from public.questions q
                            where q.id = opq.question_id)) as pool_rows_without_question;

-- 99. Lifetime access survived (CLAUDE.md, non-negotiable). Every purchase must
--     still resolve to a package row.
--
--     olympiad_purchases.olympiad_package_id is ON DELETE RESTRICT and migration
--     111 adds trg_olympiad_package_delete_guard in front of it, so this is
--     doubly unreachable by design — which is exactly why it is worth asserting:
--     the failure it would catch (a purchaser whose package evaporated) is
--     invisible until that parent opens the app.
--
--     The second column is the GRADE-level version of the same harm and is
--     REPORT-ONLY. admin_delete_olympiad_grade_pool can detach a grade, and it
--     now blocks on a purchase entitled to that grade in ANY status — because
--     purchase_olympiad re-activates a refunded row IN PLACE, keeping its
--     grade_id, so a dormant purchase becomes a live entitlement onto a pool
--     that must therefore still exist. It is reported rather than FAILed
--     because remove_olympiad_package_grade (the older, archive-only path)
--     only ever blocked on ACTIVE purchases, so a pre-111 estate can hold rows
--     this column counts and none of them is a new defect. A number that GROWS
--     after 111 is.
select '99_purchased_packages_intact' as check_name,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as status,
       count(*) as purchases_without_package,
       (select count(*) from public.olympiad_purchases pu
         where pu.grade_id is not null
           and exists (select 1 from public.olympiad_packages p
                        where p.id = pu.olympiad_package_id)
           and not exists (select 1 from public.olympiad_package_grades pg
                            where pg.olympiad_package_id = pu.olympiad_package_id
                              and pg.grade_id = pu.grade_id)) as purchases_off_target_grade
from public.olympiad_purchases pu
where not exists (select 1 from public.olympiad_packages p
                   where p.id = pu.olympiad_package_id);

-- 100. Subscription baskets are intact — the exact corruption a CASCADEd
--      subject delete produces (migration 111).
--
--      subscription_subjects.subject_id is ON DELETE CASCADE, so deleting a
--      subject removes the paid line item and leaves the subscription itself
--      behind. The result is a LIVE subscription covering nothing: the parent
--      keeps being billed, the child sees no subject, and nothing errors.
--      Only trialing/active/past_due count — an ended subscription legitimately
--      keeps no rows.
select '100_subscription_subjects_intact' as check_name,
       case when (select count(*) from public.subscription_subjects ss
                   where not exists (select 1 from public.subjects s
                                      where s.id = ss.subject_id)) = 0
             and (select count(*) from public.child_subscriptions cs
                   where cs.status in ('trialing', 'active', 'past_due')
                     and not exists (select 1 from public.subscription_subjects ss
                                      where ss.child_subscription_id = cs.id)) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from public.subscription_subjects ss
         where not exists (select 1 from public.subjects s
                            where s.id = ss.subject_id)) as lines_without_subject,
       (select count(*) from public.child_subscriptions cs
         where cs.status in ('trialing', 'active', 'past_due')
           and not exists (select 1 from public.subscription_subjects ss
                            where ss.child_subscription_id = cs.id)) as live_subs_without_subjects;

-- 101. The olympiad BULK question purge is scoped, confirmed, and still
--      delegates (migration 112).
--
--      admin_delete_olympiad_questions exists for exactly one reason:
--      purge_question_set applies the answered-question policy to ANY question
--      in the platform, takes a bare uuid[] and knows nothing about packages or
--      callers. The wrapper is what binds an admin-supplied id list to ONE
--      olympiad package. Five things have to hold, and none of them is visible
--      in a browser click-through:
--
--        * purge_question_set must stay unreachable by `authenticated`. The
--          moment a signed-in session can call it, the scope check above it is
--          decoration and any admin session can POST an arbitrary array straight
--          at PostgREST. It is asserted here as well as in check 96 so this
--          check stands on its own;
--        * the wrapper must still CALL it. A body that inlined the split would
--          be a SECOND definition of the one policy CLAUDE.md pins — and the
--          copy is the one that quietly starts hard-deleting answered questions.
--          The negative probe is the same claim from the other side: the only
--          rows this function may remove itself are rotation cache rows, so a
--          question delete in its own body is the drift, not an optimisation;
--        * THE TOKEN-LESS ARITY MUST BE GONE, not merely unused. Adding
--          p_expected_code created a new OVERLOAD rather than replacing the
--          signature, and the old one destroys the same 500 rows with no
--          confirmation at all — the bypass, sitting next to the control;
--        * THE PURCHASED-POOL RULE MUST STILL BE APPLIED, and it must be applied
--          from the SHARED predicate. CLAUDE.md: purchasers keep lifetime
--          access, and emptying a purchased grade's pool revokes it silently.
--          olympiad_grade_pool_blocks refuses that for a whole pool; this
--          function must refuse the selection that reaches the same end state.
--          Check 96 probes olympiad_grade_pool_blocks for the active-only
--          purchase predicate it must NOT carry — a probe that now passes
--          trivially because the predicate MOVED into
--          olympiad_grade_purchase_count. So the delegation is asserted from
--          both sides here, and the any-status rule is re-asserted on the
--          helper that now owns it;
--        * the per-row Delete button must go through the same body. A guarded
--          bulk path next to an unguarded single-row path is not a guard.
--
--      is_admin() is probed too: olympiad pools are an Admin-only module, and a
--      body that lost its gate would still work for every admin who tested it.
with fns (sig, admin_facing) as (values
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', true),
  ('public.admin_delete_olympiad_pool_question(uuid,uuid)', true),
  ('public.purge_question_set(uuid[])', false),
  ('public.olympiad_grade_purchase_count(uuid,uuid)', false),
  ('public.olympiad_pool_purchase_blocks(uuid,uuid[])', false)
), probes (sig, needle, must_exist) as (values
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'public.is_admin()', true),
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'public.purge_question_set(', true),
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'question_not_in_package', true),
  -- A stale id and a foreign id are different accidents; conflating them sends
  -- the admin hunting a selection bug that does not exist.
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'question_gone', true),
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'too_many_questions', true),
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'confirmation_mismatch', true),
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'public.olympiad_pool_purchase_blocks(', true),
  ('public.admin_delete_olympiad_questions(uuid,uuid[],text,boolean)', 'delete from public.questions', false),
  -- The per-row button is a wrapper, never a second implementation.
  ('public.admin_delete_olympiad_pool_question(uuid,uuid)', 'public.admin_delete_olympiad_questions(', true),
  ('public.admin_delete_olympiad_pool_question(uuid,uuid)', 'delete from public.questions', false),
  -- ONE definition of "what counts as a purchase", asserted from both callers…
  ('public.olympiad_grade_pool_blocks(uuid,uuid,boolean)', 'public.olympiad_grade_purchase_count(', true),
  ('public.olympiad_pool_purchase_blocks(uuid,uuid[])', 'public.olympiad_grade_purchase_count(', true),
  -- …and ANY status still counts, now that the predicate lives in the helper.
  ('public.olympiad_grade_purchase_count(uuid,uuid)', 'pu.status', false),
  -- ONE definition of the per-grade requirement too: migration 106's override
  -- is resolved by olympiad_grade_config, and a hand-rolled coalesce would
  -- silently ignore it.
  ('public.olympiad_pool_purchase_blocks(uuid,uuid[])', 'public.olympiad_grade_config(', true),
  -- The token-less arity must be GONE. Empty needle: an existing function
  -- trivially contains '' and therefore FAILS this must_exist = false probe,
  -- while an absent one is reported as missing by the CASE below.
  ('public.admin_delete_olympiad_questions(uuid,uuid[])', '', false)
), fn_ok as (
  select f.sig,
         -- CASE, not AND: has_function_privilege() errors on a missing function,
         -- and this check has to REPORT that, not abort the file.
         case when to_regprocedure(f.sig) is null then false
              else (select p.prosecdef
                      and coalesce(p.proconfig, '{}'::text[])
                            @> array['search_path=public, pg_temp']
                      and not has_function_privilege('anon', p.oid, 'EXECUTE')
                      and has_function_privilege('authenticated', p.oid, 'EXECUTE')
                          = f.admin_facing
                    from pg_proc p where p.oid = to_regprocedure(f.sig))
         end as ok
  from fns f
), probe_ok as (
  select p.sig, p.needle,
         -- A missing function fails every POSITIVE probe — an absent wrapper is
         -- not a passing result — but SATISFIES a negative one, which is how the
         -- token-less-arity row above reports "correctly gone".
         case when to_regprocedure(p.sig) is null then not p.must_exist
              else (position(p.needle in
                      pg_get_functiondef(to_regprocedure(p.sig))) > 0) = p.must_exist
         end as ok
  from probes p
)
select '101_olympiad_bulk_purge_scoped' as check_name,
       case when (select count(*) filter (where ok) from fn_ok) = 5
             and (select count(*) filter (where not ok) from probe_ok) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) filter (where to_regprocedure(sig) is null) from fns)
         as missing_functions,
       (select count(*) filter (where not ok) from fn_ok) as misconfigured,
       (select count(*) filter (where not ok) from probe_ok) as failed_invariants;

-- 102) Trilingual curriculum (migration 114). topics.name / subtopics.name stay
--      the AZ source of truth; topic_translations / subtopic_translations carry
--      EN and RU only. What each part of this check defends:
--
--        * the two tables must exist WITH RLS and the SAME public-read /
--          admin-write posture as their parent tables — a narrower SELECT would
--          make anon and public surfaces silently fall back to Azerbaijani,
--          which is precisely the bug 114 exists to fix;
--        * ck_*_not_az is the whole "one home per locale" design. An az row here
--          would be a second, drifting copy of topics.name — and the fallback
--          would then depend on which copy a reader happened to hit;
--        * ck_*_name_not_blank is what makes coalesce(tr.name, base.name) unable
--          to render an EMPTY label (the admin action deletes an emptied EN/RU
--          field instead of storing '');
--        * HALF a translation is worse than none: a node carrying en but no ru
--          reads correctly in English and silently Azerbaijani in Russian, and
--          nothing in the product reports it;
--        * the three RPCs must exist at their NEW arities AND actually join the
--          translations tables. A body that kept the signature but lost the join
--          passes every signature probe and still returns Azerbaijani. The OLD
--          arities must be gone: a defaulted parameter ADDS an overload, and
--          every existing caller then fails with "function is not unique".
with cons (c) as (values
  ('uq_topic_locale'), ('ck_topic_tr_not_az'), ('ck_topic_tr_name_not_blank'),
  ('uq_subtopic_locale'), ('ck_subtopic_tr_not_az'), ('ck_subtopic_tr_name_not_blank')
), fns (sig, auth_exec) as (values
  -- test_attempt_result stays service-role only; the other two are learner /
  -- parent facing and are authorized in-body.
  ('public.test_attempt_result(uuid,text)', false),
  ('public.submit_test_attempt(uuid,jsonb,text)', true),
  ('public.get_child_subject_dashboard(uuid,uuid,int,text,text)', true)
), old_sigs (sig) as (values
  ('public.test_attempt_result(uuid)'),
  ('public.submit_test_attempt(uuid,jsonb)'),
  ('public.get_child_subject_dashboard(uuid,uuid,int,text)')
), probes (sig, needle) as (values
  ('public.test_attempt_result(uuid,text)', 'topic_translations'),
  ('public.get_child_subject_dashboard(uuid,uuid,int,text,text)', 'topic_translations'),
  ('public.get_child_subject_dashboard(uuid,uuid,int,text,text)', 'subtopic_translations'),
  -- The mistakes breakdown must group on IDS: a name-based key is
  -- locale-dependent and merges two distinct same-named subtopics.
  ('public.get_child_subject_dashboard(uuid,uuid,int,text,text)', 'group by t.id, st.id'),
  -- submit does not join anything itself — it must PASS the locale on.
  ('public.submit_test_attempt(uuid,jsonb,text)', 'test_attempt_result(p_attempt_id, p_locale)')
), fn_ok as (
  select f.sig,
         -- CASE, not AND: has_function_privilege() errors on a missing function,
         -- and this check has to REPORT that, not abort the file.
         case when to_regprocedure(f.sig) is null then false
              else (select not has_function_privilege('anon', p.oid, 'EXECUTE')
                      and has_function_privilege('authenticated', p.oid, 'EXECUTE') = f.auth_exec
                    from pg_proc p where p.oid = to_regprocedure(f.sig))
         end as ok
  from fns f
), probe_ok as (
  select p.sig, p.needle,
         case when to_regprocedure(p.sig) is null then false
              else position(p.needle in pg_get_functiondef(to_regprocedure(p.sig))) > 0
         end as ok
  from probes p
)
select '102_curriculum_translations' as check_name,
       case when to_regclass('public.topic_translations') is not null
             and to_regclass('public.subtopic_translations') is not null
             and (select count(*) from pg_class c
                    join pg_namespace ns on ns.oid = c.relnamespace
                   where ns.nspname = 'public'
                     and c.relname in ('topic_translations', 'subtopic_translations')
                     and c.relrowsecurity) = 2
             and (select count(*) from pg_policies
                   where schemaname = 'public'
                     and tablename in ('topic_translations', 'subtopic_translations')) = 4
             and (select count(*) from cons
                   where exists (select 1 from pg_constraint pc where pc.conname = cons.c)) = 6
             -- az lives in topics.name / subtopics.name and nowhere else.
             and not exists (select 1 from public.topic_translations where locale = 'az')
             and not exists (select 1 from public.subtopic_translations where locale = 'az')
             -- No empty label can reach a reader.
             and not exists (select 1 from public.topic_translations where btrim(name) = '')
             and not exists (select 1 from public.subtopic_translations where btrim(name) = '')
             -- Every translated node carries BOTH en and ru.
             and not exists (select 1 from public.topic_translations
                              group by topic_id having count(distinct locale) <> 2)
             and not exists (select 1 from public.subtopic_translations
                              group by subtopic_id having count(distinct locale) <> 2)
             -- Coverage of the 2026 curriculum tree (260 / 1077). Olympiad-scoped
             -- topics are importer artefacts and are deliberately NOT counted.
             and (select count(*) from public.topics t
                   where t.scope = 'exam'
                     and exists (select 1 from public.topic_translations tr
                                  where tr.topic_id = t.id and tr.locale = 'en')
                     and exists (select 1 from public.topic_translations tr
                                  where tr.topic_id = t.id and tr.locale = 'ru')) >= 260
             and (select count(*) from public.subtopics st
                    join public.topics t on t.id = st.topic_id and t.scope = 'exam'
                   where exists (select 1 from public.subtopic_translations sr
                                  where sr.subtopic_id = st.id and sr.locale = 'en')
                     and exists (select 1 from public.subtopic_translations sr
                                  where sr.subtopic_id = st.id and sr.locale = 'ru')) >= 1077
             and (select count(*) filter (where ok) from fn_ok) = 3
             and (select count(*) filter (where not ok) from probe_ok) = 0
             and (select count(*) from old_sigs
                   where to_regprocedure(old_sigs.sig) is not null) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) filter (where not ok) from fn_ok)    as rpc_misconfigured,
       (select count(*) filter (where not ok) from probe_ok) as failed_invariants,
       (select count(*) from old_sigs
         where to_regprocedure(old_sigs.sig) is not null)    as stale_overloads;


-- 103) Question reports (migration 115). The feature's whole safety argument is
--      that the CLIENT supplies only a question id, a message and two
--      enum-constrained hints, so this check defends the machinery that makes
--      that true:
--
--        * both enums must carry EXACTLY their label sets. Application code
--          whitelists against these values and nothing else, so a widened enum
--          is a widened trust boundary;
--        * RLS must be on with EXACTLY three policies and NO delete policy, and
--          `authenticated` must not hold the blanket DELETE grant 010 hands out
--          — a report is evidence, and its subject is the person who filed it;
--        * uq_question_reports_open_per_reporter must keep its
--          status in ('new','in_review') PREDICATE. Without it the index still
--          exists and still looks right, but it blocks a second report on the
--          same question FOREVER, long after the first was resolved;
--        * both triggers must be ATTACHED. A dropped derive trigger fails
--          nothing visible: inserts keep succeeding and every context column
--          becomes whatever the client sent, reporter_profile_id included;
--        * question_report_derive and submit_question_report must stay SECURITY
--          DEFINER with a pinned search_path and no anon EXECUTE (derive reads
--          questions/test_attempts with RLS bypassed, which is exactly why).
--          question_report_freeze is deliberately NOT definer — it touches no
--          table — but its search_path is pinned all the same;
--        * body probes, because a body can lose a guard while keeping its
--          signature: current_profile_id( proves the reporter is still resolved
--          server-side, 'rate limited' proves the throttle survived, and
--          old.message proves an admin still cannot rewrite a report.
with enums (typname, labels) as (values
  ('question_report_status', 'dismissed,in_review,new,resolved'),
  ('report_platform', 'android,ios,web')
), enum_ok as (
  select e.typname,
         coalesce((select string_agg(l.enumlabel, ',' order by l.enumlabel)
                     from pg_enum l
                     join pg_type ty on ty.oid = l.enumtypid
                     join pg_namespace ns on ns.oid = ty.typnamespace
                    where ns.nspname = 'public' and ty.typname = e.typname), '')
           = e.labels as ok
  from enums e
), fns (sig, definer) as (values
  ('public.submit_question_report(uuid,uuid,text,text,text,text)', true),
  ('public.question_report_derive()', true),
  -- Least privilege: the freeze trigger reads no table, so it stays INVOKER.
  ('public.question_report_freeze()', false)
), fn_ok as (
  select f.sig,
         -- CASE, not AND: has_function_privilege() errors on a missing
         -- function, and this check has to REPORT that, not abort the file.
         case when to_regprocedure(f.sig) is null then false
              else (select p.prosecdef = f.definer
                      and coalesce(p.proconfig, '{}'::text[])
                            @> array['search_path=public, pg_temp']
                      and not has_function_privilege('anon', p.oid, 'EXECUTE')
                    from pg_proc p where p.oid = to_regprocedure(f.sig))
         end as ok
  from fns f
), probes (sig, needle) as (values
  ('public.question_report_derive()', 'current_profile_id('),
  ('public.question_report_derive()', 'rate limited'),
  ('public.question_report_freeze()', 'old.message')
), probe_ok as (
  select p.sig, p.needle,
         case when to_regprocedure(p.sig) is null then false
              else position(p.needle in pg_get_functiondef(to_regprocedure(p.sig))) > 0
         end as ok
  from probes p
), tbl_ok as (
  -- has_table_privilege() RAISES on a missing table, so it is guarded the
  -- same way: a missing table has to FAIL this check, not abort the file.
  select case when to_regclass('public.question_reports') is null then false
              else not has_table_privilege('authenticated',
                                           'public.question_reports', 'DELETE')
         end as ok
)
select '103_question_reports_hardened' as check_name,
       case when to_regclass('public.question_reports') is not null
             and (select count(*) filter (where not ok) from enum_ok) = 0
             and (select count(*) from pg_class c
                    join pg_namespace ns on ns.oid = c.relnamespace
                   where ns.nspname = 'public'
                     and c.relname = 'question_reports'
                     and c.relrowsecurity) = 1
             and (select count(*) from pg_policies
                   where schemaname = 'public' and tablename = 'question_reports') = 3
             and (select count(*) from pg_policies
                   where schemaname = 'public' and tablename = 'question_reports'
                     and policyname in
                         ('qreports_select','qreports_insert','qreports_update')) = 3
             and not exists (select 1 from pg_policies
                              where schemaname = 'public'
                                and tablename = 'question_reports' and cmd = 'DELETE')
             and (select ok from tbl_ok)
             -- The partial predicate IS the duplicate rule.
             and exists (select 1 from pg_indexes
                          where schemaname = 'public'
                            and indexname = 'uq_question_reports_open_per_reporter'
                            and indexdef like '%in_review%')
             and (select count(*) from pg_trigger
                   where tgrelid = to_regclass('public.question_reports')
                     and tgname in ('trg_question_report_derive',
                                    'trg_question_report_freeze',
                                    'trg_set_updated_at')) = 3
             and (select count(*) filter (where not ok) from fn_ok) = 0
             and (select count(*) filter (where not ok) from probe_ok) = 0
             -- The one function an app is supposed to call.
             and to_regprocedure(
                   'public.submit_question_report(uuid,uuid,text,text,text,text)')
                 is not null
             and has_function_privilege('authenticated',
                   'public.submit_question_report(uuid,uuid,text,text,text,text)',
                   'EXECUTE')
            then 'PASS' else 'FAIL' end as status,
       (select count(*) filter (where not ok) from enum_ok)  as bad_enums,
       (select count(*) filter (where not ok) from fn_ok)    as misconfigured_functions,
       (select count(*) filter (where not ok) from probe_ok) as failed_invariants,
       (select count(*) from pg_policies
         where schemaname = 'public' and tablename = 'question_reports') as policy_count;


-- 104) Bug reports WITHDRAWN + the question-report reply loop (migration 117).
--      This check previously asserted that public.bug_reports existed and was
--      hardened. The owner retired that feature on 2026-08-17 — the platform
--      keeps ONE reports section, question reports ("Sual bildirişləri"), and a
--      report never sends outbound email — so the check is INVERTED. It now
--      proves three things:
--
--        * THE REMOVAL HAPPENED. A half-applied withdrawal is invisible: a
--          surviving bug_report_derive() or a surviving bug_report_status enum
--          breaks nothing at runtime and is therefore never noticed — until
--          someone reads 001 or 008, finds the leftovers, and rebuilds a
--          feature the owner deliberately removed;
--        * IT TOOK NOTHING ELSE WITH IT. public.report_platform is the casualty
--          this removal invites: migration 116's rollback notes name it as one
--          of "its" types, but it belongs to migration 115 and
--          question_reports.platform is defined on it — dropping it breaks the
--          feature the withdrawal exists to keep. The two contact settings are
--          asserted for the opposite reason: the website's mailto links are now
--          the ONLY way to write in, so a blank address is worse after this
--          change than it was before it, and get_mobile_config() must still
--          carry info_email or the mobile contact screen can never show it;
--        * THE REPLACEMENT IS ARMED. The in-app reply loop is the entire
--          user-visible half of the change: taking a report into review,
--          resolving it or dismissing it notifies the reporter. It must be
--          attached to question_reports, go through create_notification (the
--          single insert path), keep its per-(report, status) idempotency key
--          so one transition is one notification, skip reports whose reporter
--          profile is NULL (anonymous, or an account since deleted), and carry
--          all three languages. Its posture matters as much as its presence:
--          SECURITY DEFINER because create_notification is service-role only
--          while the administrator firing the trigger is `authenticated`,
--          search_path pinned, and NO end-user EXECUTE — a caller who could
--          invoke a trigger function directly could forge its notification.
with gone_types (typname) as (values
  ('bug_report_status'), ('bug_report_priority'), ('report_reporter_role')
), gone_fns (sig) as (values
  ('public.submit_bug_report(text,text,text,text,text,text,text,text,text,text,text,text)'),
  ('public.bug_report_derive()'),
  ('public.bug_report_freeze()')
), settings (key) as (values
  ('contact.info_email'), ('contact.support_email')
), setting_ok as (
  -- Present AND non-blank. Migration 019 seeded support_email as '""', and that
  -- blank is what the placeholder address on the live contact page was.
  select s.key,
         coalesce((select btrim(coalesce(ss.value_json->>0, ''))
                     from public.system_settings ss
                    where ss.key = s.key), '') <> '' as ok
  from settings s
), notifier as (
  select to_regprocedure('public.notify_question_report_status_tg()') as fn
), notifier_ok as (
  -- CASE, not AND: has_function_privilege() errors on a missing function, and
  -- this check has to REPORT that, not abort the file.
  select case when (select fn from notifier) is null then false
              else (select p.prosecdef
                      and coalesce(p.proconfig, '{}'::text[])
                            @> array['search_path=public, pg_temp']
                      and not has_function_privilege('anon', p.oid, 'EXECUTE')
                      and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
                    from pg_proc p where p.oid = (select fn from notifier))
         end as ok
), probes (needle) as (values
  -- The single insert path, never a second one.
  ('create_notification'),
  -- The idempotency key format IS the once-per-transition guarantee.
  ('''qreport:'' || new.id::text'),
  -- An anonymous or deleted reporter has no inbox to write to.
  ('reporter_profile_id is null'),
  -- One needle per language: copy that lost a branch is not trilingual copy.
  ('Bildirişin'), ('Your report'), ('сообщение')
), probe_ok as (
  select p.needle,
         case when (select fn from notifier) is null then false
              else position(p.needle in
                     pg_get_functiondef((select fn from notifier))) > 0
         end as ok
  from probes p
)
select '104_bug_reports_withdrawn' as check_name,
       case when to_regclass('public.bug_reports') is null
             and not exists (select 1 from pg_type t
                               join pg_namespace n on n.oid = t.typnamespace
                              where n.nspname = 'public'
                                and t.typname in (select g.typname from gone_types g))
             and (select count(*) from gone_fns g
                   where to_regprocedure(g.sig) is not null) = 0
             and not exists (select 1 from pg_policies
                              where schemaname = 'public' and tablename = 'bug_reports')
             -- The survivor half.
             and (select string_agg(l.enumlabel, ',' order by l.enumlabel)
                    from pg_enum l
                    join pg_type ty on ty.oid = l.enumtypid
                    join pg_namespace ns on ns.oid = ty.typnamespace
                   where ns.nspname = 'public' and ty.typname = 'report_platform')
                 = 'android,ios,web'
             and to_regclass('public.question_reports') is not null
             and exists (select 1 from information_schema.columns
                          where table_schema = 'public'
                            and table_name = 'question_reports'
                            and column_name = 'platform'
                            and udt_name = 'report_platform')
             and to_regprocedure(
                   'public.submit_question_report(uuid,uuid,text,text,text,text)')
                 is not null
             and (select count(*) filter (where not ok) from setting_ok) = 0
             and (public.get_mobile_config()->'contact' ? 'info_email')
             -- The replacement half.
             and exists (select 1 from pg_trigger
                          where tgname = 'trg_notify_question_report_status'
                            and tgrelid = to_regclass('public.question_reports')
                            and tgfoid = (select fn from notifier)
                            and not tgisinternal)
             and (select ok from notifier_ok)
             and (select count(*) filter (where not ok) from probe_ok) = 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from pg_type t
          join pg_namespace n on n.oid = t.typnamespace
         where n.nspname = 'public'
           and t.typname in (select g.typname from gone_types g)) as surviving_bug_enums,
       (select count(*) from gone_fns g
         where to_regprocedure(g.sig) is not null)                 as surviving_bug_functions,
       (select count(*) filter (where not ok) from setting_ok)     as blank_contact_settings,
       (select count(*) filter (where not ok) from probe_ok)       as failed_invariants;

-- 105. PRORATION AND THE SHARED CHILD CYCLE ARE RETIRED (owner, 2026-08-17;
--      migration 118). Every subject is billed on its OWN cycle, starting the
--      day it is added.
--
--      This check exists because the retired model is easy to bring back by
--      accident. Its two functions were thin wrappers, so re-creating either
--      one looks harmless in review — and the moment it exists, a caller that
--      omits the per-subject cycles reaches it again, composes a basket by a
--      SECOND rule, and mis-bills silently. So: they must be gone, under any
--      overload, and the pair that replaced them must still be locked down and
--      still behave the way the parent-facing copy promises.
--
--      The three body probes are the promises the UI now prints:
--        * adds and CYCLE CHANGES are gated by the payment kill switch while a
--          removal stays legal (a parent can always stop paying);
--        * an added subject opens a FULL period at now() — "the cycle starts
--          today and is charged in full" is false if this ever changes;
--        * the quote reports prorated = false, i.e. the preview and the charge
--          agree that nothing is split by days.
--
--      prorated_add_rows is REPORT-ONLY: ledger rows written BEFORE this
--      decision legitimately carry a fractional remaining_ratio and must stay
--      readable exactly as they were. A rising count on a live database is the
--      signal that a prorating writer came back.
select '105_subject_change_proration_retired' as check_name,
       case when to_regprocedure('public.quote_subject_change(uuid,uuid[],uuid[])') is null
             and to_regprocedure('public.apply_subject_change(uuid,uuid[],uuid[],text)') is null
             and not exists (select 1 from pg_proc p
                               join pg_namespace n on n.oid = p.pronamespace
                              where n.nspname = 'public'
                                and p.proname in ('quote_subject_change',
                                                  'apply_subject_change'))
             and to_regprocedure('public.quote_plan_change(uuid,jsonb)') is not null
             and to_regprocedure('public.apply_plan_change(uuid,jsonb,text)') is not null
             and has_function_privilege('anon','public.quote_plan_change(uuid,jsonb)','EXECUTE') = false
             and has_function_privilege('authenticated','public.apply_plan_change(uuid,jsonb,text)','EXECUTE') = false
             and position('v_adds > 0 or v_changes > 0' in
                   pg_get_functiondef('public.apply_plan_change(uuid,jsonb,text)'::regprocedure)) > 0
             and position('now() + case v_row.iv' in
                   pg_get_functiondef('public.apply_plan_change(uuid,jsonb,text)'::regprocedure)) > 0
             and position('''prorated'',               false' in
                   pg_get_functiondef('public.quote_plan_change(uuid,jsonb)'::regprocedure)) > 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from pg_proc p
          join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public'
           and p.proname in ('quote_subject_change','apply_subject_change'))
         as surviving_wrappers,
       (select count(*) from public.subscription_changes
         where change_type = 'add'
           and (remaining_ratio is distinct from 1 or period_days is not null))
         as prorated_add_rows;


-- 106) TRILINGUAL EXPLANATIONS (migration 119). question_explanations has been
--      trilingual BY SHAPE since 004 -- per-locale rows, a unique (question,
--      locale) key, locale-agnostic RLS. What was missing was a write path that
--      preserved a translation and a read path that admitted when it had none.
--
--      This check pins three things that are individually invisible when they
--      break:
--
--        * THE IMPORTER MUST NOT COUPLE EXPLANATION TO BODY. Both bulk RPCs
--          used to nest the question_explanations insert inside the
--          `... and translations->loc->>'body' <> ''` guard, so a row carrying
--          an en explanation but no en body lost it with NO row and NO error --
--          not even an entry in the per-item errors array. That is the failure
--          mode worth pinning: a silent drop looks exactly like a successful
--          import, and the loss is only discovered by a reader months later.
--
--        * get_test_review MUST DISCLOSE THE FALLBACK IN BOTH BRANCHES. It
--          resolves reader-locale-then-az from the live tables AND from a
--          daily round's frozen content_snapshot. One hit instead of two means
--          half the readers are shown Azerbaijani text labelled as their own
--          language. The az fallback itself is pinned too: 'fixing' the
--          disclosure by serving only the reader's locale would blank the
--          explanation for every en/ru reader.
--
--        * THE PAYLOAD SHAPE MUST NOT MOVE. `explanation` stays a nullable
--          STRING. The shipped mobile binary casts this payload without
--          validating it, and expo-updates cannot reach a build whose
--          runtimeVersion differs from the app version -- reshaping the key
--          into an object would strand every installed app with no way back.
--          The new keys are additive for exactly that reason.
--
--      The az/en/ru counts are REPORT-ONLY and never gate PASS: on a from-zero
--      rebuild they are all 0, and on a live database they are the coverage
--      gap this work exists to close (they moved from 2897/0/0 the moment real
--      translations landed). Read them from an ADMIN session -- qexpl_select
--      hides another author's in-review explanations from a Content Manager
--      without content.review, so a non-admin undercount is RLS doing its job,
--      not missing data.
with sigs(sig) as (
  values ('public.bulk_insert_questions(jsonb,text)'),
         ('public.bulk_insert_olympiad_package_questions(uuid,jsonb,uuid)'),
         ('public.get_test_review(uuid,text)')
),
fn_ok as (
  select sig,
         to_regprocedure(sig) is not null as present,
         -- Guarded exactly like checks 103/104: has_function_privilege raises
         -- on a missing function, so a regression would abort 013 instead of
         -- reporting FAIL.
         case when to_regprocedure(sig) is null then false
              else not has_function_privilege('anon', sig, 'EXECUTE') end as anon_blocked,
         case when to_regprocedure(sig) is null then false
              else has_function_privilege('authenticated', sig, 'EXECUTE')
               and has_function_privilege('service_role', sig, 'EXECUTE') end as granted
  from sigs
),
importers as (
  select sig,
         case when to_regprocedure(sig) is null then null
              else pg_get_functiondef(sig::regprocedure) end as def
  from sigs where sig <> 'public.get_test_review(uuid,text)'
),
importer_ok as (
  select sig,
         coalesce(
           def is not null
         -- the OLD coupled guard is gone ...
         and position($p$'az','en','ru') and coalesce(v_item->'translations'->v_loc->>'body'$p$
                      in def) = 0
         -- ... the explanation is still written ...
         and position('insert into public.question_explanations' in def) > 0
         -- ... and the payload contract is unchanged, so legacy az-only files
         -- still import exactly as they always did.
         and position($p$->'translations'->v_loc->>'explanation'$p$ in def) > 0,
           false) as ok
  from importers
),
review as (
  select case when to_regprocedure('public.get_test_review(uuid,text)') is null then null
              else pg_get_functiondef('public.get_test_review(uuid,text)'::regprocedure)
         end as def
),
review_ok as (
  select coalesce(
           def is not null
         -- two branches: live tables + frozen daily-round snapshot
         and (length(def) - length(replace(def, 'explanation_is_fallback', '')))
             / length('explanation_is_fallback') = 2
         and (length(def) - length(replace(def, 'explanation_locale', '')))
             / length('explanation_locale') = 2
         and position('e.loc_ex, e.az_ex' in def) > 0
         and position($p$'explanation', coalesce(e.loc_ex, e.az_ex)$p$ in def) > 0,
           false) as ok
  from review
),
cov as (
  select count(*) filter (where qe.locale = 'az') as az_rows,
         count(*) filter (where qe.locale = 'en') as en_rows,
         count(*) filter (where qe.locale = 'ru') as ru_rows
    from public.question_explanations qe
    join public.questions q on q.id = qe.question_id
   where q.olympiad_package_id is null   -- general bank only, as the admin UI counts
)
select '106_trilingual_explanations' as check_name,
       case when (select count(*) filter (where not present) from fn_ok) = 0
             and (select count(*) filter (where not anon_blocked) from fn_ok) = 0
             and (select count(*) filter (where not granted) from fn_ok) = 0
             and (select count(*) filter (where not ok) from importer_ok) = 0
             and (select ok from review_ok)
             -- The abuse ceiling. Inline+VALID from 004 on a fresh build,
             -- NOT VALID when migration 119 added it to a live database, so
             -- convalidated deliberately is NOT asserted -- only that it exists.
             and exists (select 1 from pg_constraint
                          where conrelid = 'public.question_explanations'::regclass
                            and conname = 'ck_qexpl_body_len')
            then 'PASS' else 'FAIL' end as status,
       (select count(*) filter (where not present or not anon_blocked or not granted)
          from fn_ok)                                as misconfigured_functions,
       (select count(*) filter (where not ok) from importer_ok) as coupled_importers,
       (select az_rows from cov)                     as explanations_az,
       (select en_rows from cov)                     as explanations_en,
       (select ru_rows from cov)                     as explanations_ru;


-- 107) REINSTATING A CANCELLED SUBJECT (migration 120). Removing a subject
--      schedules it for THAT subject's own period end and refunds nothing --
--      the parent keeps access until then. Choosing it again before that date
--      is therefore an UN-CANCEL, and it used to be billed as a brand-new add:
--      a full second period charged today for coverage already paid for, and
--      current_period_start/end reset to now(), destroying the remaining
--      prepaid time. Both halves came from the SAME hand-copied predicate
--      (`not exists (... and ss.remove_at is null)`) appearing once in the
--      preview and once in the apply.
--
--      So the check pins the SHAPE that makes the defect unreachable rather
--      than the wording of any one query:
--
--        * ONE CLASSIFIER, READ BY BOTH. plan_change_states() owns the
--          add/reinstate/covered split, and both RPCs call it. Two copies of a
--          billing rule mis-bill silently the day they drift, and
--          "preview == charged" is an audited invariant (H7). A regression here
--          most likely looks like someone inlining the predicate back into one
--          of the two functions.
--        * THE NOT-LAPSED PREDICATE ITSELF still lives in that classifier.
--          Delete it and every reinstatement silently becomes an add again --
--          which is exactly the bug, restored, with no error anywhere.
--        * due_now IS BUILT FROM TRUE ADDS ONLY (`where s.state = 'add'`) and
--          the quote still reports prorated = false (migration 118's posture is
--          untouched -- nothing is split by days).
--        * THE LEDGER VOCABULARY ACCEPTS 'reinstate', exactly once. A leftover
--          narrow duplicate CHECK would reject every reinstatement at INSERT
--          time, i.e. the whole save would fail rather than mis-bill.
--        * THE ORDERING. apply_plan_change's reinstatement loop must precede
--          the cycle-change loop, which filters on remove_at is null -- undoing
--          a removal and moving that subject to another cycle in one save must
--          not silently drop the cycle change.
--
--      reinstate_rows and reinstatable_subjects are REPORT-ONLY. The second is
--      how many subjects are sitting in the un-cancellable window right now
--      (scheduled for removal, period not yet lapsed); on a from-zero rebuild
--      both are 0. bad_reinstate_rows, however, GATES: a reinstatement that
--      carries money is a ledger that lies to the payment provider that will
--      read it.
with con as (
  select count(*) as n_checks,
         coalesce(bool_or(pg_get_constraintdef(oid) like '%reinstate%'), false) as accepts,
         coalesce(bool_and(pg_get_constraintdef(oid) like '%plan_change%'), false) as keeps_legacy
  from pg_constraint
  where conrelid = 'public.subscription_changes'::regclass
    and contype = 'c'
    and pg_get_constraintdef(oid) like '%change_type%'
),
fns as (
  select to_regprocedure('public.plan_change_states(uuid,jsonb)')   as states,
         to_regprocedure('public.quote_plan_change(uuid,jsonb)')    as quote,
         to_regprocedure('public.apply_plan_change(uuid,jsonb,text)') as apply
),
defs as (
  -- pg_get_functiondef raises on a missing function, so every body probe is
  -- guarded: a dropped RPC must report FAIL, never abort the whole 013 run.
  select case when states is null then null else pg_get_functiondef(states) end as states_def,
         case when quote  is null then null else pg_get_functiondef(quote)  end as quote_def,
         case when apply  is null then null else pg_get_functiondef(apply)  end as apply_def
  from fns
),
locked as (
  select case when (select states from fns) is null then false
              else not has_function_privilege('anon',
                     'public.plan_change_states(uuid,jsonb)', 'EXECUTE')
               and not has_function_privilege('authenticated',
                     'public.plan_change_states(uuid,jsonb)', 'EXECUTE')
               and has_function_privilege('service_role',
                     'public.plan_change_states(uuid,jsonb)', 'EXECUTE') end as ok
),
shape as (
  select coalesce(
           states_def is not null
       and position('coalesce(ss.current_period_end, cs.current_period_end) > now()'
                     in states_def) > 0
       and position('''reinstate''' in states_def) > 0
       and quote_def is not null
       and position('public.plan_change_states(v_sub.id, p_items)' in quote_def) > 0
       and position('where s.state = ''add''' in quote_def) > 0
       and position('''reinstatements''' in quote_def) > 0
       and position('''prorated'',               false' in quote_def) > 0
       and apply_def is not null
       and position('public.plan_change_states(v_sub.id, p_items)' in apply_def) > 0
       and position('where s.state = ''reinstate''' in apply_def) > 0
       and position('''reinstate'',' in apply_def) > 0
       and position('if v_left < 1 and v_adds < 1 and v_restores < 1 then' in apply_def) > 0
       -- the kill switch still gates adds and cycle changes, and only those
       and position('if v_adds > 0 or v_changes > 0 then' in apply_def) > 0
       -- reinstatement BEFORE the cycle-change loop (which filters remove_at is
       -- null) and BEFORE the add loop (which would otherwise buy it again).
       -- Anchored on the STATEMENTS, not on the `where s.state = ...` filters:
       -- those also appear in the counts query at the top of the function,
       -- where 'add' legitimately comes first.
       and position('set remove_at = null' in apply_def)
             < position('set pending_interval =' in apply_def)
       and position('set remove_at = null' in apply_def)
             < position('insert into public.subscription_subjects' in apply_def),
           false) as ok
  from defs
)
select '107_reinstate_cancelled_subject' as check_name,
       case when (select n_checks from con) = 1
             and (select accepts from con)
             and (select keeps_legacy from con)
             and (select ok from locked)
             and (select ok from shape)
             and not exists (select 1 from public.subscription_changes
                              where change_type = 'reinstate' and prorated_amount <> 0)
            then 'PASS' else 'FAIL' end as status,
       (select n_checks from con)                    as change_type_checks,
       (select count(*) from public.subscription_changes
         where change_type = 'reinstate')            as reinstate_rows,
       (select count(*) from public.subscription_changes
         where change_type = 'reinstate' and prorated_amount <> 0)
                                                     as bad_reinstate_rows,
       (select count(*)
          from public.subscription_subjects ss
          join public.child_subscriptions cs on cs.id = ss.child_subscription_id
         where ss.remove_at is not null
           and coalesce(ss.current_period_end, cs.current_period_end) > now())
                                                     as reinstatable_subjects;

-- 108) Migration 121 — the DEMO PAYMENT MODE IS GONE, and cannot come back.
--      Three separate guarantees, because each fails differently:
--        a) no `demo_payments` flag row exists (a disabled row would still
--           render as a selectable payment mode in the admin panel);
--        b) the exclusivity function no longer treats it as A MODE — the
--           mutual-exclusion list is the PAIR — while still naming it in the
--           re-insert guard (hint `demo_payments_removed`), and the trigger's
--           WHEN clause routes a demo row into that guard REGARDLESS of
--           `enabled`, so an insert of a disabled row is rejected too;
--        c) neither SQL resolver resolves a demo mode any more, and the pair
--           exclusivity still holds on the live rows.
--      `off` is deliberately still a mode: it is the kill switch and the
--      fail-closed fallback, not a payment method.
with defs as (
  select pg_get_functiondef('public.fn_payment_mode_exclusivity()'::regprocedure) as excl,
         pg_get_functiondef('public.current_payment_mode()'::regprocedure)        as cpm,
         pg_get_functiondef('public.get_mobile_config()'::regprocedure)           as cfg,
         pg_get_triggerdef((select oid from pg_trigger
                             where tgname = 'trg_payment_mode_exclusivity'
                               and tgrelid = 'public.feature_flags'::regclass
                               and not tgisinternal))                             as trg
)
select '108_demo_payment_mode_removed' as check_name,
       case when not exists (select 1 from public.feature_flags
                              where key = 'demo_payments')
             -- (b) MIGRATION 135: the pair is no longer mutually exclusive —
             --     a campaign is a MODIFIER on an open payment rail, so the
             --     guard asserted here is the DEPENDENCY that replaced the
             --     exclusivity: a giveaway may not start while payments are
             --     off. (The old assertion required the force-disable list
             --     that used to switch the sibling off; keeping it would
             --     fail forever.)
             and position('giveaway_requires_payments'
                   in (select excl from defs)) > 0
             and position($q$'payments', 'demo_payments'$q$
                   in (select excl from defs)) = 0
             and position('demo_payments_removed' in (select excl from defs)) > 0
             and position($q$new.key = 'demo_payments'$q$
                   in (select trg from defs)) > 0
             -- (c) neither resolver knows the mode; both agree on the result
             and (select cpm from defs) !~ $q$v_demo([^A-Za-z0-9_]|$)$q$
             and (select cfg from defs) !~ $q$v_demo([^A-Za-z0-9_]|$)$q$
             and position('demo_payments' in (select cpm from defs)) = 0
             and position('demo_payments' in (select cfg from defs)) = 0
             and public.current_payment_mode() in ('real','giveaway','off')
             and public.current_payment_mode()
                 = (public.get_mobile_config()->'payment'->>'mode')
             -- MIGRATION 135: BOTH flags may now be enabled at once — that is
             -- the point of the change. What must never hold is a campaign
             -- running with no payment rail beneath it: subscriptions would be
             -- free while olympiad packages had no way to be bought, and the
             -- panel would be describing a state no resolver produces.
             and not (
               (select coalesce(enabled, false) from public.feature_flags
                 where key = 'giveaway_period')
               and not (select coalesce(enabled, false) from public.feature_flags
                         where key = 'payments'))
            then 'PASS' else 'FAIL' end as status,
       public.current_payment_mode() as resolved_mode;

-- 109) THE ADMINISTRATOR WRITES THE ANSWER (migration 122). Resolving or
--      dismissing a question report no longer sends fixed copy: an admin writes
--      the body, the database frames it with a generated opening line (naming
--      the date and time the report was FILED) and a generated closing line in
--      the language of the REPORT, and the three parts go out as one in-app
--      notification joined by blank lines.
--
--      Four things break silently here, so all four are asserted:
--
--        * THE COLUMN AND ITS SHAPE. resolution_message must exist and its
--          CHECK must still TRIM before measuring. Without the trim, ten spaces
--          is a ten-character answer and a student receives a blank explanation
--          wrapped in two polite sentences.
--        * THE FRAME IS ONE DEFINITION, CHECKED BY ITS OUTPUT. The admin panel
--          shows a live preview of the assembled message, and that preview is a
--          TypeScript port of question_report_reply_text. A preview that
--          disagreed with the send would be worse than no preview — the admin
--          would approve one message and the student would read another — so
--          this asserts the exact text the function returns for one fixed
--          instant, in all three languages. 05:30 UTC must render as 09:30:
--          Asia/Baku is the convention in this schema and UTC would show every
--          student a moment four hours before the one they remember. A missing
--          function makes THIS STATEMENT error out rather than report, which is
--          why check 109 is last in the file — there is nothing behind it to
--          skip, and a missing frame is not a subtle failure.
--        * THE FREEZE STILL LETS THE REPLY THROUGH. question_report_freeze
--          restores a FIXED list of columns and resolution_message is writable
--          precisely because it is NOT in that list. "Completing" the list
--          looks like tidying and breaks nothing visible — the UPDATE still
--          succeeds, the status still moves — but every reply is discarded on
--          its way to the notifier, which reads new.resolution_message.
--        * THE SEND IS STILL REQUIRED AND STILL UNSWALLOWED (owner rule). A
--          failed send must abort the status change, so the notifier carries NO
--          `exception when others` handler and no `raise warning`, and it must
--          still raise when a closing transition has nothing to say. A restored
--          swallow would read as defensive programming and would re-create the
--          exact failure the rule exists to prevent: a report marked answered
--          with nothing delivered. The md5 discriminator on the idempotency key
--          is asserted for the mirror-image failure — without it a corrected
--          answer after a reopen is deduped against the wrong one and never
--          arrives.
with cst as (
  select coalesce((select pg_get_constraintdef(c.oid)
                     from pg_constraint c
                    where c.conrelid = to_regclass('public.question_reports')
                      and c.conname  = 'chk_question_reports_resolution_message'), '') as def
), fr as (
  select case when to_regprocedure('public.question_report_freeze()') is null then ''
              else pg_get_functiondef(to_regprocedure('public.question_report_freeze()'))
         end as def
), nt as (
  select case when to_regprocedure('public.notify_question_report_status_tg()') is null then ''
              else pg_get_functiondef(to_regprocedure('public.notify_question_report_status_tg()'))
         end as def
), frame_ok as (
  -- STABLE (the zone is a literal but to_char depends on lc_time), search_path
  -- pinned, and callable by nobody: the SECURITY DEFINER trigger reaches it as
  -- the owner, and an end user who could call it directly gains nothing but is
  -- one grant closer to a surface nobody reviewed.
  select case when to_regprocedure(
                    'public.question_report_reply_text(text, timestamptz, text)') is null
              then false
              else (select p.provolatile = 's'
                      and coalesce(p.proconfig, '{}'::text[])
                            @> array['search_path=public, pg_temp']
                      and not has_function_privilege('anon', p.oid, 'EXECUTE')
                      and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
                      from pg_proc p
                     where p.oid = to_regprocedure(
                       'public.question_report_reply_text(text, timestamptz, text)'))
         end as ok
)
select '109_question_report_reply' as check_name,
       case when (select def from cst) <> ''
             and position('btrim' in (select def from cst)) > 0
             and position('10' in (select def from cst)) > 0
             and position('1000' in (select def from cst)) > 0
             and exists (select 1 from information_schema.columns
                          where table_schema = 'public'
                            and table_name   = 'question_reports'
                            and column_name  = 'resolution_message')
             and (select ok from frame_ok)
             -- The frame, by its output. Body deliberately padded: the trim is
             -- part of the contract, not a convenience.
             and public.question_report_reply_text(
                   'az', timestamptz '2026-08-19 05:30:00+00', '  Sual düzəldildi.  ')
                 = '19.08.2026 tarixində saat 09:30-də ünvanladığınız sorğu araşdırılmışdır.'
                   || E'\n\n' || 'Sual düzəldildi.'
                   || E'\n\n' || 'Diqqətiniz və anlayışınız üçün təşəkkür edirik.'
             and public.question_report_reply_text(
                   'en', timestamptz '2026-08-19 05:30:00+00', 'The answer key is fixed.')
                 = 'Your report submitted on 19.08.2026 at 09:30 has been reviewed.'
                   || E'\n\n' || 'The answer key is fixed.'
                   || E'\n\n' || 'Thank you for your attention and understanding.'
             and public.question_report_reply_text(
                   'ru', timestamptz '2026-08-19 05:30:00+00', 'Ключ ответа исправлен.')
                 = 'Ваше обращение, направленное 19.08.2026 в 09:30, было рассмотрено.'
                   || E'\n\n' || 'Ключ ответа исправлен.'
                   || E'\n\n' || 'Благодарим за внимание и понимание.'
             -- An unrecognised locale falls back to az, never to an empty frame.
             and public.question_report_reply_text(
                   'tr', timestamptz '2026-08-19 05:30:00+00', 'On karakterden uzun.')
                 = public.question_report_reply_text(
                   'az', timestamptz '2026-08-19 05:30:00+00', 'On karakterden uzun.')
             -- The freeze leaves the reply writable (and kept its own guard).
             and position('new.resolution_message :=' in (select def from fr)) = 0
             and position('old.message' in (select def from fr)) > 0
             -- The notifier composes it, demands it, and does not swallow.
             and position('question_report_reply_text' in (select def from nt)) > 0
             and position('resolution_message' in (select def from nt)) > 0
             and position('exception when others' in (select def from nt)) = 0
             and position('raise warning' in (select def from nt)) = 0
             and position('md5(v_body)' in (select def from nt)) > 0
            then 'PASS' else 'FAIL' end as status,
       (select def from cst) <> ''                                        as has_resolution_check,
       position('new.resolution_message :=' in (select def from fr)) = 0  as reply_is_writable,
       position('exception when others' in (select def from nt)) = 0      as send_failure_aborts_triage;

-- -----------------------------------------------------------------------------
-- 110) AZERICARD ORDER UNIQUENESS + THE PROTOCOL-TEST CHECKOUT KIND
--      (migration 123). Two assertions, and both of them are about money.
--
--        * THE UNIQUE INDEX. The gateway spec makes the last six digits of a
--          merchant ORDER the system trace audit number and requires them to be
--          unique per terminal per day. We mint YYYYMMDD + six CSPRNG digits, so
--          only the six digits are left to chance -- roughly a 39% chance of at
--          least one collision at a thousand orders a day. A collision is not
--          cosmetic: two checkouts would share an order id, the TRTYPE 90 status
--          query for one would answer about the other, and money would be
--          attributed to the wrong session. The mint loop inserts and retries on
--          23505, which is only correct while this index exists. It must be
--          UNIQUE, on (provider, provider_session_id), and PARTIAL -- a
--          non-partial index would make a second null-session row impossible for
--          every other provider.
--
--        * THE KIND WHITELIST. 'protocol_test' must be accepted and the CHECK
--          must still be exactly ONE constraint with the auto-generated name, so
--          a from-zero build from 007 and a live database patched by 123 agree.
--          A duplicated CHECK here is the classic backport failure: the table
--          would silently keep enforcing the OLD, narrower list as well.
-- -----------------------------------------------------------------------------
with idx as (
  select coalesce((select pg_get_indexdef(i.indexrelid)
                     from pg_index i
                     join pg_class c on c.oid = i.indexrelid
                    where c.relname = 'uq_checkout_provider_session'
                      and i.indrelid = to_regclass('public.checkout_sessions')), '') as def
), kindchk as (
  -- One row: the CHECK definitions that mention `kind`, joined, plus how many
  -- of them there are. A SECOND one is the classic backport failure -- the table
  -- would silently keep enforcing the OLD, narrower list alongside the new one.
  select coalesce(string_agg(pg_get_constraintdef(c.oid), ' | '), '') as def,
         count(*)                                                     as n
    from pg_constraint c
   where c.conrelid = to_regclass('public.checkout_sessions')
     and c.contype  = 'c'
     -- Matched on the COLUMN, not on the word 'kind' anywhere in the text.
     -- The substring form counted migration 125's ck_checkout_intent_shape and
     -- ck_checkout_redemption too, because both legitimately mention
     -- `intent_kind` -- so this check turned FAIL on a correct change and would
     -- have masked the real thing it exists for: a SECOND constraint on `kind`
     -- itself, left behind by a bad backport, silently enforcing the old
     -- narrower list alongside the new one.
     and c.conkey = array[
           (select a.attnum from pg_attribute a
             where a.attrelid = c.conrelid and a.attname = 'kind')]
), namedchk as (
  select count(*) as n
    from pg_constraint c
   where c.conrelid = to_regclass('public.checkout_sessions')
     and c.conname  = 'checkout_sessions_kind_check'
)
select '110_azericard_order_uniqueness' as check_name,
       case when (select def from idx) <> ''
             and position('UNIQUE INDEX' in (select def from idx)) > 0
             and position('provider, provider_session_id' in (select def from idx)) > 0
             -- Partial: providers that write no session id keep working.
             and position('provider_session_id IS NOT NULL' in (select def from idx)) > 0
             and (select n from namedchk) = 1
             and (select n from kindchk) = 1
             and position('protocol_test' in (select def from kindchk)) > 0
             and position('subscription'  in (select def from kindchk)) > 0
             and position('olympiad'      in (select def from kindchk)) > 0
            then 'PASS' else 'FAIL' end as status,
       (select def from idx) <> ''  as order_index_present,
       (select n from namedchk)     as named_kind_checks,
       (select n from kindchk)      as kind_checks_total;

-- -----------------------------------------------------------------------------
-- 111) THE ENTITLEMENT TABLE'S SHAPE (migration 124).
--      docs/STORE_PAYMENTS_COMPLIANCE.md §4.1 requires access to be governed by
--      a provider-agnostic table with ABB as ONE producer of rows. This check
--      asserts the parts of that shape a well-meaning edit could quietly undo.
--
--        * THE SEVEN CHECKS, EXACTLY ONCE EACH, BY NAME. A duplicated CHECK
--          after a backport is the classic silent failure this file already
--          guards for checkout_sessions_kind_check (check 110): the table would
--          keep enforcing an old, narrower rule alongside the new one, and
--          nothing would say so. Naming them explicitly is also what makes a
--          from-zero build (007 + 015) and a live database patched by 124 end
--          up with identical object names.
--
--        * THE TWO DEFERRED FKs AND THEIR DELETE ACTIONS. package_id is
--          RESTRICT, mirroring olympiad_purchases.olympiad_package_id exactly —
--          a package with a grant behind it can never be deleted out from under
--          it. olympiad_purchase_id is CASCADE, because that link is the mirror
--          scope and a grant whose producer is gone must not survive as free
--          access; cascade is the fail-closed direction.
--
--        * THE ABSENCE OF A (STUDENT, PRODUCT) UNIQUE INDEX. THIS ABSENCE IS
--          THE INVARIANT. On forced-IAP day the same child+subject must be able
--          to hold a live abb_web grant AND a live apple_iap grant; a
--          well-meaning future "dedup" index would make that unrepresentable
--          and the failure would surface only under the deadline it exists to
--          survive. uq_entitlements_source_ref (the producer idempotency key
--          and the upsert conflict target) is the ONLY unique index besides the
--          primary key.
-- -----------------------------------------------------------------------------
with wanted (name) as (values
  ('ck_entitlement_target'), ('ck_entitlement_bounded'), ('ck_entitlement_lifetime'),
  ('ck_entitlement_grade'),  ('ck_entitlement_window'),  ('ck_entitlement_ref'),
  ('ck_entitlement_reason')
), ckcount as (
  select w.name,
         (select count(*) from pg_constraint c
           where c.conrelid = to_regclass('public.entitlements')
             and c.contype  = 'c'
             and c.conname  = w.name) as n
  from wanted w
), fk as (
  select c.conname, c.confdeltype
    from pg_constraint c
   where c.conrelid = to_regclass('public.entitlements') and c.contype = 'f'
), uq as (
  select coalesce((select pg_get_indexdef(i.indexrelid)
                     from pg_index i
                     join pg_class cl on cl.oid = i.indexrelid
                    where cl.relname = 'uq_entitlements_source_ref'
                      and i.indrelid = to_regclass('public.entitlements')), '') as def
), dedup as (
  select count(*) as n
    from pg_index i
    join pg_class cl on cl.oid = i.indexrelid
   where i.indrelid = to_regclass('public.entitlements')
     and i.indisunique
     and cl.relname not in ('entitlements_pkey', 'uq_entitlements_source_ref')
), srcvals (v) as (values
  ('abb_web'), ('apple_iap'), ('google_play'), ('giveaway'), ('manual'), ('school_license')
), srcok as (
  select count(*) as n from srcvals s
   where exists (select 1 from pg_enum en
                  join pg_type t on t.oid = en.enumtypid
                 where t.typname = 'entitlement_source' and en.enumlabel = s.v)
)
select '111_entitlements_shape' as check_name,
       case when to_regclass('public.entitlements') is not null
             and (select count(*) from ckcount where n = 1) = 7
             and (select confdeltype from fk where conname = 'fk_entitlements_package')  = 'r'
             and (select confdeltype from fk where conname = 'fk_entitlements_purchase') = 'c'
             and position('UNIQUE INDEX' in (select def from uq)) > 0
             and position('(source, external_ref)' in (select def from uq)) > 0
             and (select n from dedup) = 0
             and (select n from srcok) = 6
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from ckcount where n <> 1) as checks_not_exactly_once,
       (select n from dedup)                       as forbidden_unique_indexes,
       (select n from srcok)                       as source_enum_values_present;

-- -----------------------------------------------------------------------------
-- 112) ENTITLEMENT RLS AND PRIVILEGES (migration 124).
--      The write posture here is deliberately STRICTER than every comparable
--      table: child_subs_write and olympiad_purchases_write both allow
--      is_admin(), and this allows NOBODY. An admin with a direct INSERT can
--      mint free lifetime access with no reason string and no producer row
--      behind it; comps go through admin_grant_entitlement() instead, which
--      records granted_by and leaves an audit row.
--
--      The mapper/reader/producer functions all take an ARBITRARY student id,
--      so none of them may be executable by anon OR authenticated — otherwise
--      any signed-in session could probe another family's access state. That is
--      the same split is_free_access_active_for_student already lives under;
--      the caller-scoped entrypoint is my_accessible_subjects().
-- -----------------------------------------------------------------------------
with sigs (sig) as (values
  ('public.has_subject_access(uuid,uuid)'),
  ('public.live_package_entitlement(uuid,uuid)'),
  ('public.fn_entitlement_map_subject(uuid,uuid)'),
  ('public.fn_entitlement_map_purchase(uuid)'),
  ('public.entitlements_reconcile()'),
  ('public.entitlement_grant(uuid,public.entitlement_scope,public.entitlement_source,text,uuid,uuid,uuid,text,timestamptz,timestamptz,uuid,text)'),
  ('public.entitlement_revoke(public.entitlement_source,text,text)'),
  ('public.admin_grant_entitlement(uuid,public.entitlement_scope,uuid,uuid,uuid,timestamptz,text)'),
  ('public.admin_revoke_entitlement(uuid,text)')
), locked as (
  -- to_regprocedure() rather than the text form of has_function_privilege():
  -- the text form ERRORS on a missing function, and this check has to REPORT
  -- that rather than abort the file.
  select count(*) as n from sigs s
   where to_regprocedure(s.sig) is not null
     and not has_function_privilege('anon',          to_regprocedure(s.sig)::oid, 'EXECUTE')
     and not has_function_privilege('authenticated', to_regprocedure(s.sig)::oid, 'EXECUTE')
), pol as (
  select count(*) filter (where cmd = 'SELECT')  as n_select,
         count(*) filter (where cmd <> 'SELECT') as n_write
    from pg_policies where schemaname = 'public' and tablename = 'entitlements'
)
select '112_entitlements_rls_acl' as check_name,
       case when coalesce((select relrowsecurity from pg_class
                            where oid = to_regclass('public.entitlements')), false)
             and (select n_select from pol) = 1
             and (select n_write  from pol) = 0
             and has_table_privilege('anon',          'public.entitlements', 'SELECT') = false
             and has_table_privilege('authenticated', 'public.entitlements', 'SELECT') = true
             and has_table_privilege('authenticated', 'public.entitlements', 'INSERT') = false
             and has_table_privilege('authenticated', 'public.entitlements', 'UPDATE') = false
             and has_table_privilege('authenticated', 'public.entitlements', 'DELETE') = false
             and (select n from locked) = (select count(*) from sigs)
            then 'PASS' else 'FAIL' end as status,
       (select n_write from pol)                        as write_policies,
       (select count(*) from sigs) - (select n from locked) as functions_not_locked;

-- -----------------------------------------------------------------------------
-- 113) THE PRODUCER MIRROR IS ARMED (migration 124).
--      The three triggers are the single point of SILENT failure in this
--      design: if one stops firing, access disappears — or worse, persists —
--      with no error anywhere. tgenabled = 'O' is the "assert the guard is
--      still armed" pattern migration 094 established, and it catches the two
--      realistic ways a trigger dies quietly (ALTER TABLE ... DISABLE TRIGGER,
--      and a replica-role session that left it 'D').
--
--      It also asserts the reconciler's scope predicates are still STRUCTURAL.
--      entitlements_reconcile() re-maps producer rows and sweeps orphans; it is
--      scoped on `child_subscription_id is not null` / `olympiad_purchase_id is
--      not null`, which makes an apple_iap, google_play, school_license or
--      manual-comp row (both links NULL) unreachable BY CONSTRUCTION. Scoping
--      it on `source = 'abb_web'` instead would put one editable literal
--      between that job and deleting every Apple entitlement.
--
--      Deliberately does NOT read cron.job — see check 28: a missing relation
--      fails at PLAN time on databases without pg_cron. Verify the schedule by
--      hand there:
--        select jobname, schedule from cron.job
--         where jobname = 'olympiq_entitlements_reconcile';   -- expect '22 * * * *'
-- -----------------------------------------------------------------------------
with trg (name, tbl) as (values
  ('trg_entitlements_from_sub_subjects', 'public.subscription_subjects'),
  ('trg_entitlements_from_child_subs',   'public.child_subscriptions'),
  ('trg_entitlements_from_purchases',    'public.olympiad_purchases')
), armed as (
  select t.name,
         coalesce((select g.tgenabled = 'O' and not g.tgisinternal
                     from pg_trigger g
                    where g.tgrelid = to_regclass(t.tbl) and g.tgname = t.name), false) as ok
    from trg t
), rec as (
  select coalesce((select pg_get_functiondef(to_regprocedure('public.entitlements_reconcile()'))
                    where to_regprocedure('public.entitlements_reconcile()') is not null), '') as def
)
select '113_entitlements_producer_armed' as check_name,
       case when (select count(*) filter (where ok) from armed) = 3
             and position('child_subscription_id is not null' in (select def from rec)) > 0
             and position('olympiad_purchase_id is not null'  in (select def from rec)) > 0
             and position('source = ' in (select def from rec)) = 0
            then 'PASS' else 'FAIL' end as status,
       (select string_agg(name, ', ') from armed where not ok) as triggers_not_armed,
       case when exists (select 1 from pg_extension where extname = 'pg_cron')
            then 'pg_cron present; olympiq_entitlements_reconcile managed by 016'
            else 'SKIP (pg_cron absent — 016 skipped safely)' end as reconcile_schedule;

-- -----------------------------------------------------------------------------
-- 114) ENTITLEMENT PARITY — THE PERMANENT DRIFT ALARM (migration 124).
--      Set equality, both directions, between the access the OLD rule granted
--      and the access the entitlement table grants. Row COUNTS prove nothing
--      here: twelve rows on each side can be twelve different rows.
--
--      The old subject rule is quoted verbatim from the three attempt gates as
--      they stood before 124; the old package rule is start_olympiad_attempt's
--      `olympiad_purchases ... status = 'active'` lookup. Neither is dead code
--      in this file — this check is the ONLY remaining place either predicate
--      is written down, and it is what would catch the mirror trigger failing
--      silently between hourly reconciles.
--
--      IT COMPARES THE MIRROR, NOT THE WHOLE TABLE (amended by migration 125).
--      As first written, the `new_*` sides read EVERY live entitlement, so the
--      first legitimate non-producer grant — a manual comp, a school licence,
--      the first apple_iap row on forced-IAP day — appeared in `new except old`
--      and turned this check FAIL. Permanently: nothing removes such a row, and
--      the design REQUIRES it to exist (§4.1, and the deliberate absence of any
--      (student, product) uniqueness is what makes it representable). A check
--      that goes red on a correct state and stays red is not an alarm; it is a
--      light somebody learns to ignore, and it would have masked the real drift
--      this exists to catch.
--
--      So both `new_*` sides are scoped to rows carrying a PRODUCER LINK
--      (child_subscription_id / olympiad_purchase_id) — exactly the set
--      fn_entitlement_map_* writes and entitlements_reconcile() re-maps. A
--      mirrored row can never be missing that link, so nothing the mirror could
--      get wrong escapes: a trigger that stopped firing, a period computed
--      wrongly, a revocation that did not propagate, all still land in
--      access_rows_differing. What no longer lands there is the EXISTENCE of a
--      grant this check was never measuring — that is reported, deliberately
--      unasserted, in grants_with_no_producer_link.
--
--      THE LAST THREE COLUMNS ARE REPORT-ONLY, NEVER ASSERTED ZERO:
--        * grants_with_no_producer_link is where a future apple_iap /
--          google_play / school_license / manual grant lands. The number MUST
--          be allowed to move visibly instead of turning this check red.
--        * students_with_multiple_live_package_grants is 0 until IAP exists,
--          and is a genuinely new state no existing code contemplates —
--          Round-49's rotation is keyed on (student, package, grade), so a
--          second source with a different grade snapshot starts a fresh cycle.
--          live_package_entitlement pins oldest-grant-wins for stability; this
--          column makes the day it first happens visible rather than leaving it
--          to be discovered as a rotation anomaly.
--        * remove_at_would_disagree_with_db_gate is 0 today and reports the
--          pre-existing web-app/src/lib/childSubjects.ts drift: that file
--          honours subscription_subjects.remove_at and the DB gate never has.
-- -----------------------------------------------------------------------------
with old_subject as (
  select cs.student_profile_id as sid, ss.subject_id as pid
  from public.child_subscriptions cs
  join public.subscription_subjects ss on ss.child_subscription_id = cs.id
  where cs.status in ('trialing', 'active', 'canceled')
    and cs.current_period_end is not null
    and cs.current_period_end > now()
    and coalesce(ss.current_period_end, cs.current_period_end) > now()
), new_subject as (
  -- PRODUCER-MIRRORED ROWS ONLY. See the note above: an apple_iap / manual /
  -- school_license grant is not drift, it is the point of the table.
  select e.student_profile_id as sid, e.subject_id as pid
  from public.entitlements e
  where e.scope = 'subject' and e.revoked_at is null
    and e.child_subscription_id is not null
    and e.starts_at <= now() and e.ends_at > now()
), old_pkg as (
  select pu.student_profile_id as sid, pu.olympiad_package_id as pid
  from public.olympiad_purchases pu
  where pu.status = 'active' and pu.student_profile_id is not null
), new_pkg as (
  select e.student_profile_id as sid, e.package_id as pid
  from public.entitlements e
  where e.scope = 'olympiad_package' and e.revoked_at is null
    and e.olympiad_purchase_id is not null
    and e.starts_at <= now() and (e.ends_at is null or e.ends_at > now())
), drift as (
  select count(*) as n from (
    (table old_subject except table new_subject) union all
    (table new_subject except table old_subject) union all
    (table old_pkg     except table new_pkg)     union all
    (table new_pkg     except table old_pkg)) d
), unlinked as (
  select count(*) as n from public.entitlements
   where child_subscription_id is null and olympiad_purchase_id is null
), multi as (
  select count(*) as n from (
    select e.student_profile_id, e.package_id
      from public.entitlements e
     where e.scope = 'olympiad_package' and e.revoked_at is null
       and e.starts_at <= now() and (e.ends_at is null or e.ends_at > now())
     group by 1, 2 having count(*) > 1) m
), removedrift as (
  select count(*) as n
    from public.subscription_subjects ss
    join public.child_subscriptions cs on cs.id = ss.child_subscription_id
   where ss.remove_at is not null
     and ss.remove_at < coalesce(ss.current_period_end, cs.current_period_end)
)
select '114_entitlements_parity' as check_name,
       case when (select n from drift) = 0 then 'PASS' else 'FAIL' end as status,
       (select n from drift)       as access_rows_differing,
       (select n from unlinked)    as grants_with_no_producer_link,
       (select n from multi)       as students_with_multiple_live_package_grants,
       (select n from removedrift) as remove_at_would_disagree_with_db_gate;

-- -----------------------------------------------------------------------------
-- 115) THE GATES READ ENTITLEMENTS AND NOTHING ELSE (migration 124).
--      The anti-regression device that makes §4.1 self-enforcing. It is not
--      enough that the gates call has_subject_access today; the point of the
--      whole exercise is that a subscription row must never AGAIN be consulted
--      for access, because the day Apple forces IAP the subscription table
--      stops being the record of who may play. So each gate is asserted to
--      mention the reader AND to mention neither producer table.
-- -----------------------------------------------------------------------------
with defs (name, def) as (
  select s.name,
         coalesce((select pg_get_functiondef(to_regprocedure(s.sig))
                    where to_regprocedure(s.sig) is not null), '')
  from (values
    ('start_practice_attempt',   'public.start_practice_attempt(uuid,int)'),
    ('start_topic_test_attempt', 'public.start_topic_test_attempt(uuid,uuid[],uuid[])'),
    ('start_daily_round_attempt','public.start_daily_round_attempt(uuid,text)')
  ) as s(name, sig)
), oly as (
  select coalesce((select pg_get_functiondef(to_regprocedure('public.start_olympiad_attempt(uuid)'))
                    where to_regprocedure('public.start_olympiad_attempt(uuid)') is not null), '') as def
), bad as (
  select count(*) as n from defs
   where def = ''
      or position('has_subject_access'    in def) = 0
      or position('subscription_subjects' in def) > 0
      or position('child_subscriptions'   in def) > 0
)
select '115_gates_read_entitlements' as check_name,
       case when (select n from bad) = 0
             and position('live_package_entitlement' in (select def from oly)) > 0
             and position('olympiad_purchases'       in (select def from oly)) = 0
            then 'PASS' else 'FAIL' end as status,
       (select string_agg(name, ', ') from defs
         where def = '' or position('has_subject_access' in def) = 0
            or position('subscription_subjects' in def) > 0
            or position('child_subscriptions' in def) > 0) as subject_gates_still_reading_producers;

-- -----------------------------------------------------------------------------
-- 116) LIFETIME OLYMPIAD ACCESS SURVIVED THE CUTOVER (migration 124).
--      A CLAUDE.md non-negotiable: purchased olympiad packages keep LIFETIME
--      access, INCLUDING for an ARCHIVED package. Two halves.
--
--      THE DEFINITION HALF. can_view_olympiad_package must still carry the
--      original purchase branch (olympiad_purchases.student_profile_id is ON
--      DELETE SET NULL per audit M13, while entitlements.student_profile_id is
--      NOT NULL and CASCADEs — so a parent who deletes a child can only be kept
--      seeing the package they bought through the purchase row). It must read
--      the package's own catalog status EXACTLY ONCE, inside
--      olympiad_package_on_sale(), and never as a second condition — that is
--      what keeps an archived-but-purchased package visible. And the new
--      entitlement branch must filter on NEITHER withdrawal NOR expiry: the
--      purchase branch is status-blind today, so filtering would silently strip
--      a refunded family's catalog row, and a package grant is lifetime anyway.
--
--      THE DATA HALF. Every active purchase of an ARCHIVED package must still
--      hold a live, unbounded entitlement. This is the assertion that would
--      catch a mapper that quietly learned to read a package's status.
-- -----------------------------------------------------------------------------
with cv as (
  select coalesce((select pg_get_functiondef(to_regprocedure('public.can_view_olympiad_package(uuid)'))
                    where to_regprocedure('public.can_view_olympiad_package(uuid)') is not null), '') as def
), pstatus as (
  select case when (select def from cv) = '' then -1
              else (length((select def from cv))
                    - length(replace((select def from cv), 'p.status', ''))) / length('p.status')
         end as n
), arch as (
  select count(*) as n
    from public.olympiad_purchases pu
    join public.olympiad_packages p on p.id = pu.olympiad_package_id
   where p.status = 'archived'
     and pu.status = 'active'
     and pu.student_profile_id is not null
     and not exists (select 1 from public.entitlements e
                      where e.olympiad_purchase_id = pu.id
                        and e.scope = 'olympiad_package'
                        and e.revoked_at is null
                        and e.ends_at is null)
), bounded as (
  select count(*) as n from public.entitlements
   where scope = 'olympiad_package' and ends_at is not null
)
select '116_olympiad_lifetime_preserved' as check_name,
       case when position('pu.owner_parent_profile_id' in (select def from cv)) > 0
             and position('public.olympiad_purchases'  in (select def from cv)) > 0
             and position('public.entitlements'        in (select def from cv)) > 0
             and (select n from pstatus) = 1
             and position('revoked_at' in (select def from cv)) = 0
             and position('e.ends_at'  in (select def from cv)) = 0
             and has_function_privilege('anon', 'public.can_view_olympiad_package(uuid)', 'EXECUTE') = true
             and (select n from arch)    = 0
             and (select n from bounded) = 0
            then 'PASS' else 'FAIL' end as status,
       (select n from pstatus) as package_status_reads,
       (select n from arch)    as archived_purchases_without_live_entitlement,
       (select n from bounded) as package_grants_with_an_end_date;


-- -----------------------------------------------------------------------------
-- 117) THE CHECKOUT INTENT IS PRESENT, FROZEN AND LOCKED DOWN (migration 125).
--      The structural half of "the payment causes the grant". Three properties,
--      each of which fails silently if it regresses.
--
--      THE INTENT EXISTS. Eight columns and two CHECKs. Without them a session
--      records an AMOUNT and not a PURCHASE, a verified payment has nothing to
--      act on, and the only way to ship is the one this replaced: apply the plan
--      first and ask for money afterwards, which makes the money optional.
--
--      THE FREEZE IS ARMED. tgenabled = 'O' is the "assert the guard is still
--      armed" pattern migration 094 established. If trg_checkout_intent_immutable
--      stops firing, the basket and the amount a parent authorised become
--      editable while the gateway signature over that amount still verifies —
--      i.e. a signed payment could deliver something else.
--
--      NOTHING HERE IS REACHABLE FROM A BROWSER. checkout_redeem_plan is a GRANT
--      path. An EXECUTE grant to anon or authenticated would reintroduce the
--      original defect wearing a different hat, so all four are asserted locked.
--
--      It also pins quote_child_plan's `due_now`, which is what makes the
--      "due today" on the start-a-plan screen the same number the gateway is
--      asked for (audit invariant H7: preview == charged).
-- -----------------------------------------------------------------------------
with cols as (
  select count(*) as n
    from information_schema.columns
   where table_schema = 'public' and table_name = 'checkout_sessions'
     and column_name in ('intent_kind', 'student_profile_id', 'intent_items',
                         'intent_quote', 'expires_at', 'redeemed_at',
                         'redemption_status', 'redemption_note')
), cons as (
  select count(*) as n
    from pg_constraint
   where conrelid = to_regclass('public.checkout_sessions')
     and conname in ('ck_checkout_intent_shape', 'ck_checkout_redemption')
), idx as (
  select count(*) as n
    from pg_class
   where relkind = 'i'
     and relname in ('idx_checkout_intent_student', 'idx_checkout_paid_unredeemed',
                     'idx_checkout_needs_review')
), armed as (
  select coalesce((select g.tgenabled = 'O' and not g.tgisinternal
                     from pg_trigger g
                    where g.tgrelid = to_regclass('public.checkout_sessions')
                      and g.tgname = 'trg_checkout_intent_immutable'), false) as ok
), sigs (sig) as (values
  ('public.checkout_intent_open(uuid,public.checkout_intent_kind,jsonb,text,int)'),
  ('public.checkout_intent_price(text)'),
  ('public.checkout_redeem_plan(text)'),
  ('public.checkout_flag_redemption(text,text)')
), locked as (
  -- to_regprocedure() rather than the text form of has_function_privilege():
  -- the text form ERRORS on a missing function, and this check has to REPORT
  -- that rather than abort the file.
  select count(*) as n from sigs s
   where to_regprocedure(s.sig) is not null
     and not has_function_privilege('anon',          to_regprocedure(s.sig)::oid, 'EXECUTE')
     and not has_function_privilege('authenticated', to_regprocedure(s.sig)::oid, 'EXECUTE')
), quote as (
  select coalesce((select pg_get_functiondef(to_regprocedure('public.quote_child_plan(uuid,jsonb)'))
                    where to_regprocedure('public.quote_child_plan(uuid,jsonb)') is not null), '') as def
)
select '117_checkout_intent_armed' as check_name,
       case when (select n  from cols)   = 8
             and (select n  from cons)   = 2
             and (select n  from idx)    = 3
             and (select ok from armed)
             and (select n  from locked) = (select count(*) from sigs)
             and position('due_now'   in (select def from quote)) > 0
             and position('v_had_any' in (select def from quote)) > 0
            then 'PASS' else 'FAIL' end as status,
       (select n from cols)                                as intent_columns,
       (select count(*) from sigs) - (select n from locked) as functions_not_locked,
       case when (select ok from armed) then 'armed' else 'NOT ARMED' end as intent_freeze;

-- -----------------------------------------------------------------------------
-- 118) MONEY AND DELIVERY AGREE (migration 125).
--      The behavioural half. Everything asserted here is 0 in a healthy system
--      and each non-zero value names a family that is owed something.
--
--      grants_without_a_paid_session IS THE INVARIANT THIS WHOLE CHANGE EXISTS
--      FOR. A redemption marked 'applied' on a session that is not 'paid' is a
--      plan granted without money — the exact defect that shipped, restated as a
--      query. checkout_redeem_plan refuses to run unless status = 'paid', so a
--      non-zero here means either that guard was edited out or a status was
--      moved backwards afterwards.
--
--      applied_without_a_payments_row is the same statement from the ledger's
--      side: recordOutcome writes `payments` BEFORE it advances the session to
--      'paid', so an applied redemption with no succeeded payment row is a grant
--      whose money nobody can find.
--
--      paid_but_never_redeemed is the OTHER direction, and the one a family
--      notices: money taken, nothing delivered. The 30-minute grace covers a
--      callback that arrived while the redeem transaction was still in flight;
--      beyond that it is stuck and someone has to look.
--
--      needs_a_human_older_than_7_days is what keeps this from becoming the
--      next permanent alarm. Opening one is a legitimate, expected state — a
--      price moved, a subject was withdrawn, a subscription was cancelled in
--      another tab — so the OPEN COUNT is reported and never asserted. What is
--      asserted is that nobody is ignoring them: an unresolved one a week later
--      means we are holding money, or holding a child out of their account, and
--      have said nothing.
--
--      "NEEDS A HUMAN" IS TWO THINGS, AND THE STATUS ONLY NAMES ONE. A
--      `needs_review` row is money we have not delivered on. An APPLIED row
--      carrying a `redemption_note` is the other kind: the plan WAS delivered
--      and a follow-up failed (today, only `child_login_email_failed` — the
--      Auth-admin call SQL cannot make, which leaves a paid-for child unable to
--      sign in). Flipping such a row to `needs_review` would have been the easy
--      move and a lie; two problems that need two different answers must not
--      share one word. So the status keeps saying what happened to the MONEY,
--      and the presence of a note is what says a person is needed.
--
--      Deliberately report-only: expired_pending_intents. An intent nobody paid
--      is harmless BY CONSTRUCTION (it granted nothing), and the number is here
--      only so a sudden spike — a checkout that silently stopped working — is
--      visible rather than invisible.
-- -----------------------------------------------------------------------------
with granted_unpaid as (
  select count(*) as n from public.checkout_sessions
   where redemption_status = 'applied' and status <> 'paid'
), granted_unbilled as (
  select count(*) as n
    from public.checkout_sessions cs
   where cs.redemption_status = 'applied'
     and not exists (select 1 from public.payments p
                      where p.provider = cs.provider
                        and p.provider_ref = cs.provider_session_id
                        -- 'refunded' counts as BILLED. A payment that was taken
                        -- and later reversed is a completed, correct lifecycle:
                        -- checkout_revoke_reversed marks the payment refunded
                        -- AND revokes the grant. Requiring 'succeeded' alone
                        -- made the FIRST genuine gateway reversal turn this
                        -- check FAIL forever, with no way to clear it — and a
                        -- permanently failing alarm hides the thing it exists
                        -- to catch: a grant with NO money behind it at all.
                        and p.status in ('succeeded', 'refunded'))
), stuck as (
  select count(*) as n from public.checkout_sessions
   where status = 'paid' and intent_kind is not null and redeemed_at is null
     and created_at < now() - interval '30 minutes'
), needs_human as (
  -- MIGRATION 127 amends this CTE with the `resolved:` exclusion, and the
  -- reason is that without one this alarm could never be switched off. There
  -- are only TWO redemption statuses, both terminal, and neither of them means
  -- "a person has dealt with this" — so an operator settling a case (delivering
  -- by hand, or refunding) had no way to say so, and every settled case would
  -- have gone permanently red at the seven-day mark. Moving the STATUS to
  -- 'applied' would have been the other option and would have been a lie: the
  -- status records what happened to the MONEY at redemption time, and a refunded
  -- case is not an applied one.
  --
  -- The admin action therefore writes `resolved:<what was done>` into the note
  -- and leaves the status alone; the audit row and payment_events keep the
  -- detail. A row is counted here until a human has written that sentence.
  select redeemed_at from public.checkout_sessions
   where (redemption_status = 'needs_review'
          or (redemption_status = 'applied' and redemption_note is not null))
     and coalesce(redemption_note, '') not like 'resolved:%'
), stale_review as (
  select count(*) as n from needs_human
   where redeemed_at < now() - interval '7 days'
), open_review as (
  select count(*) as n from needs_human
), expired_pending as (
  select count(*) as n from public.checkout_sessions
   where intent_kind is not null and status = 'pending'
     and redeemed_at is null and expires_at < now()
)
select '118_checkout_money_matches_delivery' as check_name,
       case when (select n from granted_unpaid)   = 0
             and (select n from granted_unbilled) = 0
             and (select n from stuck)            = 0
             and (select n from stale_review)     = 0
            then 'PASS' else 'FAIL' end as status,
       (select n from granted_unpaid)   as grants_without_a_paid_session,
       (select n from granted_unbilled) as applied_without_a_payments_row,
       (select n from stuck)            as paid_but_never_redeemed,
       (select n from stale_review)     as needs_a_human_older_than_7_days,
       (select n from open_review)      as needs_a_human_open,
       (select n from expired_pending)  as expired_pending_intents;


-- -----------------------------------------------------------------------------
-- 119) THE PURCHASE-SILENT SURFACE CANNOT BUY (migration 126).
--      The structural half of finding A. The mobile apps are purchase-silent BY
--      ARCHITECTURE (docs/STORE_PAYMENTS_COMPLIANCE.md section 4) -- and that
--      was true of everything they RENDER and false of what their BFF could
--      CALL: both plan routes reached create_child_plan / apply_plan_change
--      directly, so a parent bearer token reached a full paid plan for free the
--      moment the payment mode became `real`.
--
--      THE FOUR FUNCTIONS ARE THE FIX AND THE ALARM. *_if_free do the work and
--      then RAISE if the apply's own answer priced it above zero, which rolls
--      back the apply, its ledger rows and the entitlement rows the producer
--      triggers wrote. checkout_reconcile_candidates / checkout_redeem_sweep
--      are the lost-callback half. All four are GRANT paths (the sweep is a
--      grant path wearing a schedule), so an EXECUTE grant to anon or
--      authenticated on any of them is this whole migration undone.
--
--      THE TWO BODY PROBES ARE NOT DECORATION. Both halves of finding B are a
--      single line inside a function this repository re-issues often, and a
--      `create or replace` from an older copy of 011 would undo either one in
--      silence, leaving every other check green.
-- -----------------------------------------------------------------------------
with sigs (sig) as (values
  ('public.create_child_plan_if_free(uuid,jsonb)'),
  ('public.apply_plan_change_if_free(uuid,jsonb,text)'),
  ('public.checkout_reconcile_candidates(int)'),
  ('public.checkout_redeem_sweep(int)')
), locked as (
  -- to_regprocedure() rather than the text form of has_function_privilege():
  -- the text form ERRORS on a missing function, and this check has to REPORT
  -- that rather than abort the file.
  select count(*) as n from sigs s
   where to_regprocedure(s.sig) is not null
     and not has_function_privilege('anon',          to_regprocedure(s.sig)::oid, 'EXECUTE')
     and not has_function_privilege('authenticated', to_regprocedure(s.sig)::oid, 'EXECUTE')
), bodies as (
  select coalesce((select pg_get_functiondef(to_regprocedure('public.apply_plan_change(uuid,jsonb,text)'))
                    where to_regprocedure('public.apply_plan_change(uuid,jsonb,text)') is not null), '') as apply_def,
         coalesce((select pg_get_functiondef(to_regprocedure('public.create_child_plan(uuid,jsonb)'))
                    where to_regprocedure('public.create_child_plan(uuid,jsonb)') is not null), '') as create_def
)
select '119_purchase_silent_cannot_buy' as check_name,
       case when (select n from locked) = (select count(*) from sigs)
             and position('trial_ends_at' in (select apply_def  from bodies)) > 0
             and position('v_offer <= 0'  in (select create_def from bodies)) > 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from sigs) - (select n from locked) as functions_missing_or_open,
       case when position('trial_ends_at' in (select apply_def from bodies)) > 0
            then 'capped' else 'NOT CAPPED' end as trial_time_add,
       case when position('v_offer <= 0' in (select create_def from bodies)) > 0
            then 'guarded' else 'NOT GUARDED' end as zero_day_trial;

-- -----------------------------------------------------------------------------
-- 120) A TRIAL NEVER BECOMES A FREE PAID PERIOD (migration 126).
--      The behavioural half of finding B, and the one that costs money. Both
--      asserted numbers are 0 in a healthy system.
--
--      periods_outliving_their_trial WAS THE HOLE. quote_plan_change prices an
--      addition at ZERO while the plan is trialing and calls it 'riding the
--      trial'; apply_plan_change opened a FULL cycle at now() regardless. So a
--      yearly subject added on day one of a seven-day trial was a free year --
--      repeatable, with no obligation recorded and nothing in the platform that
--      charges at a trial end or a period end (there is no renewal path, and
--      card-on-file is not approved by the bank yet, AZCDF-100303). A non-zero
--      here means either the cap was edited out or a period was written by
--      something that does not know the rule.
--
--      trials_that_ended_when_they_started is the other half: with
--      launch_promo_config.trial_days = 0 the plan still took the `trialing`
--      branch and wrote trial_ends_at = now(), so the family was charged the
--      full total for a period that had ALREADY ENDED.
--
--      Report-only: trialing_without_a_trial_end. Legacy rows can be `trialing`
--      with no end date at all. The cap FAILS CLOSED for them (an add lands on
--      now() and grants nothing), so this is a number to watch, not an alarm.
--
--      THE ONE-MINUTE SLACK is deliberate. current_period_end and trial_ends_at
--      are written by different statements in the same transaction, and
--      asserting exact equality would turn clock granularity into a red board.
-- -----------------------------------------------------------------------------
with over_trial as (
  select count(*) as n
    from public.child_subscriptions cs
    join public.subscription_subjects ss on ss.child_subscription_id = cs.id
   where cs.status = 'trialing'
     and cs.trial_ends_at is not null
     and ss.remove_at is null
     and ss.current_period_end > cs.trial_ends_at + interval '1 minute'
), dead_on_arrival as (
  select count(*) as n
    from public.child_subscriptions
   where status = 'trialing'
     and trial_started_at is not null
     and trial_ends_at is not null
     and trial_ends_at <= trial_started_at
), no_end as (
  select count(*) as n
    from public.child_subscriptions
   where status = 'trialing' and trial_ends_at is null
)
select '120_trial_is_not_a_free_paid_period' as check_name,
       case when (select n from over_trial)      = 0
             and (select n from dead_on_arrival) = 0
            then 'PASS' else 'FAIL' end as status,
       (select n from over_trial)      as periods_outliving_their_trial,
       (select n from dead_on_arrival) as trials_that_ended_when_they_started,
       (select n from no_end)          as trialing_without_a_trial_end;

-- -----------------------------------------------------------------------------
-- 121) THE OLYMPIAD PACKAGE IS PAID FOR (migration 127).
--      The structural half of finding 1. Until 127 the WEB olympiad purchase ran
--      on a mock that returned success unconditionally: purchase_olympiad wrote
--      an ACTIVE purchase, migration 124 mirrored it into a LIFETIME
--      entitlement, and no `payments` row existed anywhere. Migration 126 closed
--      only the mobile half, so this was the single remaining reason the payment
--      mode could not be switched to `real`.
--
--      THE SEVEN FUNCTIONS ARE THE FIX. quote_olympiad_purchase is the one
--      computation the preview, the intent and the charge all read (audit H7);
--      purchase_olympiad_if_free is what every APPLICATION caller names, which
--      is what makes the priced purchase_olympiad reachable only from
--      checkout_redeem_plan; plan_change_delta / plan_delta_project are finding
--      5; checkout_alert_admins is finding 6; the reversal pair is finding 7.
--      Every one of them is a grant path or a revoke path, so an EXECUTE grant
--      to anon or authenticated on any of them is this migration undone.
--
--      THE BODY PROBES ARE NOT DECORATION. "The olympiad kind exists" and
--      "redemption knows what to do with it" are different claims, and only the
--      second one delivers a package.
--
--      THE LIFETIME RULE IS ASSERTED HERE TOO, deliberately. Making the package
--      payable is exactly the change most likely to tempt someone into giving a
--      package grant an expiry (a "subscription-shaped" product usually has
--      one). ck_entitlement_lifetime makes that unrepresentable, and CLAUDE.md
--      makes it non-negotiable.
--
--      paid_without_a_payments_row is the behavioural half: an olympiad
--      redemption marked applied whose money nobody can find.
--
--      THE MIRROR MUST NOTICE THE RAIL. fn_entitlement_map_purchase reads
--      olympiad_purchases.provider, and nothing else, to choose between an
--      `abb_web` grant and a comped `manual` one -- and
--      trg_entitlements_from_purchases is COLUMN-SCOPED. With `provider` off
--      that list the stamp checkout_redeem_plan writes after a verified payment
--      changes the row and re-fires nothing: the purchase says AzeriCard, the
--      entitlement still says manual, and every revenue report keyed on
--      `source` is blind to paid money. entitlement_filed_as_comped is the same
--      statement from the data's side.
-- -----------------------------------------------------------------------------
with sigs (sig) as (values
  ('public.quote_olympiad_purchase(uuid,uuid)'),
  ('public.purchase_olympiad_if_free(uuid,uuid)'),
  ('public.plan_change_delta(uuid,jsonb)'),
  ('public.plan_delta_project(uuid,jsonb)'),
  ('public.checkout_alert_admins(text,text)'),
  ('public.checkout_reversal_candidates(int)'),
  ('public.checkout_revoke_reversed(text,text)')
), locked as (
  -- to_regprocedure() rather than the text form of has_function_privilege():
  -- the text form ERRORS on a missing function, and this check has to REPORT
  -- that rather than abort the file.
  select count(*) as n from sigs s
   where to_regprocedure(s.sig) is not null
     and not has_function_privilege('anon',          to_regprocedure(s.sig)::oid, 'EXECUTE')
     and not has_function_privilege('authenticated', to_regprocedure(s.sig)::oid, 'EXECUTE')
), label as (
  select count(*) as n
    from pg_enum e join pg_type t on t.oid = e.enumtypid
   where t.typname = 'checkout_intent_kind' and e.enumlabel = 'olympiad'
), bodies as (
  select coalesce((select replace(pg_get_functiondef(
                     to_regprocedure('public.checkout_redeem_plan(text)')), chr(13), '')
                    where to_regprocedure('public.checkout_redeem_plan(text)') is not null), '') as redeem,
         coalesce((select replace(pg_get_functiondef(to_regprocedure(
                     'public.checkout_intent_open(uuid,public.checkout_intent_kind,jsonb,text,int)')), chr(13), '')
                    where to_regprocedure(
                     'public.checkout_intent_open(uuid,public.checkout_intent_kind,jsonb,text,int)') is not null), '') as opened,
         coalesce((select replace(pg_get_functiondef(
                     to_regprocedure('public.purchase_olympiad(uuid,uuid)')), chr(13), '')
                    where to_regprocedure('public.purchase_olympiad(uuid,uuid)') is not null), '') as buy
), lifetime as (
  select count(*) as n from pg_constraint
   where conrelid = to_regclass('public.entitlements')
     and conname = 'ck_entitlement_lifetime'
), unpaid as (
  select count(*) as n
    from public.checkout_sessions cs
   where cs.redemption_status = 'applied'
     and cs.kind = 'olympiad'
     and not exists (select 1 from public.payments p
                      where p.provider = cs.provider
                        and p.provider_ref = cs.provider_session_id
                        -- 'refunded' counts as BILLED. A payment that was taken
                        -- and later reversed is a completed, correct lifecycle:
                        -- checkout_revoke_reversed marks the payment refunded
                        -- AND revokes the grant. Requiring 'succeeded' alone
                        -- made the FIRST genuine gateway reversal turn this
                        -- check FAIL forever, with no way to clear it — and a
                        -- permanently failing alarm hides the thing it exists
                        -- to catch: a grant with NO money behind it at all.
                        and p.status in ('succeeded', 'refunded'))
), mirror as (
  select count(*) as n
   where position(' provider' in coalesce((
           select pg_get_triggerdef(t.oid) from pg_trigger t
            where t.tgrelid = to_regclass('public.olympiad_purchases')
              and t.tgname = 'trg_entitlements_from_purchases'), '')) > 0
), comped as (
  select count(*) as n
    from public.olympiad_purchases pu
    join public.entitlements e on e.olympiad_purchase_id = pu.id
   where pu.provider = 'azericard'
     and e.source <> 'abb_web'
)
select '121_olympiad_purchase_is_paid_for' as check_name,
       case when (select n from locked) = (select count(*) from sigs)
             and (select n from label) = 1
             and (select n from lifetime) = 1
             and (select n from unpaid) = 0
             and (select n from mirror) = 1
             and (select n from comped) = 0
             and position('quote_olympiad_purchase' in (select redeem from bodies)) > 0
             and position('quote_olympiad_purchase' in (select opened from bodies)) > 0
             and position('due_now' in (select buy from bodies)) > 0
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from sigs) - (select n from locked) as functions_missing_or_open,
       case when (select n from label) = 1 then 'present' else 'MISSING' end as olympiad_intent_kind,
       case when position('quote_olympiad_purchase' in (select redeem from bodies)) > 0
             and position('quote_olympiad_purchase' in (select opened from bodies)) > 0
            then 'wired' else 'NOT WIRED' end as intent_and_redeem,
       case when (select n from lifetime) = 1 then 'lifetime' else 'NOT ENFORCED' end as package_grant_expiry,
       case when (select n from mirror) = 1 then 'follows provider' else 'IGNORES PROVIDER' end as entitlement_mirror,
       (select n from comped) as entitlement_filed_as_comped,
       (select n from unpaid) as paid_without_a_payments_row;


-- -----------------------------------------------------------------------------
-- 122) THE PRICE WE QUOTED, THE CHANGE WE FROZE, THE TRIAL WE MEANT
--      (migration 127). Three findings, one check, because all three are single
--      lines inside functions this repository re-issues often — and a
--      `create or replace` from an older copy of 011 would undo any of them in
--      silence, with every other check still green.
--
--      honoured_frozen_price (finding 2, OWNER DECISION 2026-08-21). Redemption
--      used to demand EXACT EQUALITY between the re-price and the amount paid,
--      and send anything else to a human. That fired on ordinary behaviour:
--      paying for child A moves child B's sibling tier, so B's already-signed
--      intent re-priced differently, B's money was taken and a family waited on
--      a person over a few AZN. The rule is now "the price we quoted is the
--      price the parent pays". `price_changed` must therefore be ABSENT from
--      the redemption body — its presence means the old rule came back.
--
--      AND THE HONOUR RULE IS GATED ON THE DELIVERY, which is the half that is
--      easy to lose. Implemented as "the amounts differ, so the price moved" it
--      is wrong in both directions: a delivery that SHRANK (a second tab
--      delivered part of the basket first) re-prices lower and gets charged the
--      larger frozen amount, and one that GREW (a free reinstatement whose
--      coverage lapsed is now a paid add) re-prices higher and is handed over
--      at the smaller. So redemption must re-derive the change with
--      plan_change_delta and refuse `delivery_changed`; the amount is honoured
--      as a CONSEQUENCE of that answer, never in place of it. The same question
--      is asked before signing, where refusing costs the parent nothing.
--
--      delivered_items is the other side of the same sentence: what a payment
--      DELIVERED, written once at redemption, because a reversal that revokes
--      the frozen intent takes back a subject a DIFFERENT payment paid for.
--
--      WHAT MUST STILL REACH A HUMAN is asserted by its absence from that
--      sentence and by check 118: a re-price that FAILS, one that names a
--      different delivery, and one that comes back at zero are not price
--      differences.
--
--      plan_delta_project (finding 5). A plan_change intent froze the FULL
--      desired basket — an absolute claim about the whole plan at a past moment.
--      Redeeming it later un-cancelled a subject the parent had since cancelled,
--      and would have removed one they had since added. Redemption must project
--      the frozen CHANGE onto coverage as it is now.
--
--      The trial predicate (finding 4). `status = 'trialing'` alone was read as
--      "a trial is running", and the status is swept by a job rather than by the
--      clock — so a subscription whose trial had already ended priced every
--      addition at ZERO for as long as the row stayed stale. Both the quote and
--      the apply must test the CLOCK.
--
--      intent_delta must also be inside the FREEZE. It is now the field that
--      decides what is delivered; an UPDATE that moved it would let a signed
--      payment deliver something else with the signature still verifying.
--
--      Report-only: pre_127_intents_still_redeemable. A plan_change intent
--      opened before 127 carries no delta and falls back to its old behaviour,
--      which is correct — but it is the population finding 5 does not protect,
--      so the number is reported rather than assumed to be zero.
-- -----------------------------------------------------------------------------
with defs as (
  select coalesce((select replace(pg_get_functiondef(
                     to_regprocedure('public.checkout_redeem_plan(text)')), chr(13), '')
                    where to_regprocedure('public.checkout_redeem_plan(text)') is not null), '') as redeem,
         coalesce((select replace(pg_get_functiondef(
                     to_regprocedure('public.quote_plan_change(uuid,jsonb)')), chr(13), '')
                    where to_regprocedure('public.quote_plan_change(uuid,jsonb)') is not null), '') as quote,
         coalesce((select replace(pg_get_functiondef(
                     to_regprocedure('public.apply_plan_change(uuid,jsonb,text)')), chr(13), '')
                    where to_regprocedure('public.apply_plan_change(uuid,jsonb,text)') is not null), '') as applied,
         coalesce((select replace(pg_get_functiondef(
                     to_regprocedure('public.fn_checkout_intent_immutable()')), chr(13), '')
                    where to_regprocedure('public.fn_checkout_intent_immutable()') is not null), '') as freeze_def,
         coalesce((select replace(pg_get_functiondef(
                     to_regprocedure('public.checkout_intent_price(text)')), chr(13), '')
                    where to_regprocedure('public.checkout_intent_price(text)') is not null), '') as priced
), col as (
  select count(*) as n from information_schema.columns
   where table_schema = 'public' and table_name = 'checkout_sessions'
     and column_name in ('intent_delta', 'delivered_items')
), legacy as (
  select count(*) as n from public.checkout_sessions
   where intent_kind is not null and redeemed_at is null
     and status in ('pending', 'paid') and intent_delta is null
)
select '122_frozen_price_frozen_change_real_trial' as check_name,
       case when (select n from col) = 2
             and position('honoured_frozen_price' in (select redeem from defs)) > 0
             and position('price_changed'         in (select redeem from defs)) = 0
             and position('plan_delta_project'    in (select redeem from defs)) > 0
             and position('delivery_changed'      in (select redeem from defs)) > 0
             and position('public.plan_change_delta(' in (select redeem from defs)) > 0
             and position('delivered_items'       in (select redeem from defs)) > 0
             and position('delivery_changed'      in (select priced from defs)) > 0
             and position('v_sub.trial_ends_at > now()' in (select quote   from defs)) > 0
             and position('v_sub.trial_ends_at > now()' in (select applied from defs)) > 0
             and position('intent_delta' in (select freeze_def from defs)) > 0
            then 'PASS' else 'FAIL' end as status,
       case when position('honoured_frozen_price' in (select redeem from defs)) > 0
             and position('price_changed' in (select redeem from defs)) = 0
            then 'honoured' else 'NOT HONOURED' end as frozen_price,
       case when position('delivery_changed' in (select redeem from defs)) > 0
             and position('public.plan_change_delta(' in (select redeem from defs)) > 0
             and position('delivery_changed' in (select priced from defs)) > 0
            then 'checked' else 'AMOUNT ONLY' end as delivery_test,
       case when (select n from col) = 2
             and position('delivered_items' in (select redeem from defs)) > 0
            then 'recorded' else 'NOT RECORDED' end as delivered_set,
       case when position('plan_delta_project' in (select redeem from defs)) > 0
            then 'projected' else 'NOT PROJECTED' end as frozen_change,
       case when position('v_sub.trial_ends_at > now()' in (select quote from defs)) > 0
             and position('v_sub.trial_ends_at > now()' in (select applied from defs)) > 0
            then 'clock' else 'STATUS ONLY' end as trial_predicate,
       case when (select n from col) = 2
             and position('intent_delta' in (select freeze_def from defs)) > 0
             and position('delivered_items' in (select freeze_def from defs)) > 0
            then 'frozen' else 'NOT FROZEN' end as delta_column,
       (select n from legacy) as pre_127_intents_still_redeemable;


-- -----------------------------------------------------------------------------
-- 123) SILENCE IS THE FAILURE MODE (migration 127, findings 6 and 7).
--      Everything asserted here is 0 in a healthy system.
--
--      a_human_was_never_told. `needs_review` means we are holding a family's
--      money and have not delivered on it, and until 127 it reached exactly one
--      place: 013 check 118 — a file somebody runs when they ALREADY suspect
--      something. checkout_alert_admins now files a PRIORITY 1 notification (the
--      one level create_notification refuses to let a recipient silence) from
--      redemption, from a flagged follow-up and from a reversal. A decided
--      session that needs a human with no notification naming its order means
--      the alarm did not fire.
--
--      Scoped to the last 30 days ON PURPOSE: prune_notifications() removes old
--      rows, so an older session would fail this check for the wrong reason.
--
--      money_returned_access_kept is finding 7, and it is the one the live bank
--      test surfaced. We reversed a real transaction (RRN 623279219080,
--      TRTYPE=22) and discovered two undocumented facts: the gateway answers a
--      reversal with the single character `1`, and a status query with
--      TRAN_TRTYPE=1 keeps reporting the ORIGINAL authorisation as approved
--      FOREVER — the reversal is visible only to a TRAN_TRTYPE=22 query. So
--      reconciliation could never see one, and an entitlement stayed live for
--      money that had gone back. A refunded payment whose redemption still has
--      a LIVE entitlement behind it is that state, restated as a query.
--
--      the three call sites are structural: an alarm nothing calls is the same
--      silence with more code.
-- -----------------------------------------------------------------------------
with needs_human as (
  select cs.provider_session_id as ord
    from public.checkout_sessions cs
   where cs.redeemed_at > now() - interval '30 days'
     and (cs.redemption_status = 'needs_review'
          or (cs.redemption_status = 'applied' and cs.redemption_note is not null))
     -- Same exclusion check 118 makes: once an operator has written what they
     -- did, the row is settled and is not waiting on an alarm.
     and coalesce(cs.redemption_note, '') not like 'resolved:%'
), unalarmed as (
  select count(*) as n from needs_human h
   where not exists (
     select 1 from public.notifications n
      where n.type = 'checkout_needs_review'
        and n.data_json ->> 'order' = h.ord)
), reversed_live as (
  select count(*) as n
    from public.payments p
    join public.checkout_sessions cs
      on cs.provider = p.provider and cs.provider_session_id = p.provider_ref
   where p.provider = 'azericard'
     and p.status = 'refunded'
     and cs.redemption_status = 'applied'
     and (
       -- a package the reversed money bought, still granted
       (cs.kind = 'olympiad' and exists (
          select 1 from public.entitlements e
           where e.scope = 'olympiad_package'
             and e.student_profile_id = cs.student_profile_id
             and e.package_id = nullif(
                   coalesce(cs.delivered_items, cs.intent_items) -> 0 ->> 'package_id', '')::uuid
             and e.revoked_at is null))
       -- ...or a subject it bought, still inside its period. READ FROM WHAT WAS
       -- DELIVERED, never from the frozen intent: the two differ whenever the
       -- world moved between signing and redeeming, and the intent then names a
       -- subject a DIFFERENT payment paid for -- so reading it would both miss
       -- the access this refund left standing and accuse a payment nobody
       -- reversed.
       or exists (
          select 1
            from jsonb_array_elements(coalesce(cs.delivered_items, '[]'::jsonb)) as d(v)
            join public.entitlements e
              on e.scope = 'subject'
             and e.child_subscription_id = cs.child_subscription_id
             and e.subject_id = (d.v ->> 'subject_id')::uuid
           where d.v ->> 'op' = 'add'
             and e.revoked_at is null
             and (e.ends_at is null or e.ends_at > now()))
     )
), offswitch as (
  -- The alarm needs a way to be switched off by a person, or it goes red seven
  -- days after the first genuine case and stays red. Admin-only, and it must
  -- CHECK that itself rather than trust the panel.
  select count(*) as n
   where to_regprocedure('public.admin_resolve_checkout_review(text,text)') is not null
     and not has_function_privilege('anon',
           to_regprocedure('public.admin_resolve_checkout_review(text,text)')::oid, 'EXECUTE')
     and position('is_admin()' in replace(pg_get_functiondef(
           to_regprocedure('public.admin_resolve_checkout_review(text,text)')), chr(13), '')) > 0
), callers as (
  select
    (select coalesce((select replace(pg_get_functiondef(
              to_regprocedure('public.checkout_redeem_plan(text)')), chr(13), '')
             where to_regprocedure('public.checkout_redeem_plan(text)') is not null), '')) as redeem,
    (select coalesce((select replace(pg_get_functiondef(
              to_regprocedure('public.checkout_flag_redemption(text,text)')), chr(13), '')
             where to_regprocedure('public.checkout_flag_redemption(text,text)') is not null), '')) as flag,
    (select coalesce((select replace(pg_get_functiondef(
              to_regprocedure('public.checkout_revoke_reversed(text,text)')), chr(13), '')
             where to_regprocedure('public.checkout_revoke_reversed(text,text)') is not null), '')) as revoked
)
select '123_needs_review_reaches_a_person' as check_name,
       case when (select n from unalarmed)     = 0
             and (select n from reversed_live) = 0
             and (select n from offswitch)     = 1
             and position('checkout_alert_admins' in (select redeem  from callers)) > 0
             and position('checkout_alert_admins' in (select flag    from callers)) > 0
             and position('checkout_alert_admins' in (select revoked from callers)) > 0
            then 'PASS' else 'FAIL' end as status,
       (select n from unalarmed)     as a_human_was_never_told,
       (select n from reversed_live) as money_returned_access_kept,
       case when position('checkout_alert_admins' in (select redeem from callers)) > 0
            then 'wired' else 'SILENT' end as redemption_alarm,
       case when position('checkout_alert_admins' in (select flag from callers)) > 0
            then 'wired' else 'SILENT' end as follow_up_alarm,
       case when position('checkout_alert_admins' in (select revoked from callers)) > 0
            then 'wired' else 'SILENT' end as reversal_alarm,
       case when (select n from offswitch) = 1
            then 'admin only' else 'MISSING OR OPEN' end as resolve_action;


-- -----------------------------------------------------------------------------
-- 124 - ROUND 8 (migration 128): the reversal that told nobody, the price that
--       was not there, and the purchase that notified no one.
--
-- Five function invariants plus one trigger, all provable from the catalog, so a
-- FROM-ZERO build proves the CANONICAL files carry round 8 -- rather than the
-- migration having been applied to a live database and then forgotten in 011
-- and 015, which is the drift this file exists to catch.
--
-- BOUNDED ON PURPOSE. The counters below scope to 30 days, following check 123's
-- `reversed_live`, whose comment records why: an unbounded counter with no way
-- to reach zero goes permanently red on a historical backlog, and a permanently
-- failing alarm hides the condition it exists to detect. That lesson is already
-- written into checks 118, 121 and 122.
-- -----------------------------------------------------------------------------
with defs as (
  select pg_get_functiondef('public.quote_plan_change(uuid,jsonb)'::regprocedure)       as quote_def,
         pg_get_functiondef('public.checkout_reversal_candidates(int)'::regprocedure)   as window_def,
         pg_get_functiondef('public.checkout_revoke_reversed(text,text)'::regprocedure) as revoke_def,
         pg_get_functiondef('public.checkout_flag_redemption(text,text)'::regprocedure) as flag_def,
         pg_get_functiondef('public.checkout_alert_admins(text,text)'::regprocedure)    as alarm_def
),
notifier as (
  select count(*) as n
  from pg_trigger t
  join pg_proc p on p.oid = t.tgfoid
  where t.tgrelid = 'public.olympiad_purchases'::regclass
    and t.tgname  = 'trg_notify_olympiad_purchased'
    and not t.tgisinternal
    and p.prosecdef
    and p.proconfig @> array['search_path=public, pg_temp']
    and not has_function_privilege('anon',          p.oid, 'execute')
    and not has_function_privilege('authenticated', p.oid, 'execute')
),
-- Money returned, and the session never said so. This is the state that told an
-- operator "money held, nothing delivered" about a refund -- the exact sentence
-- that invites a manual grant after the money has already gone home.
silent_refund as (
  select count(*) as n
  from public.payments p
  join public.checkout_sessions cs
    on cs.provider = p.provider and cs.provider_session_id = p.provider_ref
  where p.status = 'refunded'
    and cs.intent_kind is not null
    and coalesce(cs.redemption_note, '') not like 'reversed:%'
    and coalesce(cs.redemption_note, '') not like 'resolved:%'
    and p.updated_at > now() - interval '30 days'
),
-- An ADD standing in a frozen intent whose price has since been withdrawn.
-- REPORTED, NOT ASSERTED: the guard refuses these at quote time from now on, but
-- a session signed before 128 can still redeem through the old hole until it
-- expires. Reported so that exposure is visible rather than assumed to be zero.
stale_priced_intent as (
  select count(*) as n
  from public.checkout_sessions cs
  cross join lateral jsonb_array_elements(coalesce(cs.intent_delta, '[]'::jsonb)) as e(v)
  where cs.intent_kind = 'plan_change'
    and cs.redeemed_at is null
    and cs.status in ('pending', 'paid')
    and jsonb_typeof(e.v) = 'object'
    and e.v ->> 'op' = 'add'
    and not exists (
      select 1 from public.subjects_pricing sp
      where sp.subject_id::text = e.v ->> 'subject_id'
        and sp.interval::text   = e.v ->> 'interval'
        and sp.status = 'active')
)
select '124_round8_reversal_delivery_and_pricing' as check_name,
       case when position('missing_pricing'       in (select quote_def  from defs)) > 0
             and position('p.updated_at > now()'  in (select window_def from defs)) > 0
             and position('|prev:'                in (select revoke_def from defs)) > 0
             and position('previous_note'         in (select flag_def   from defs)) > 0
             and position('bizdədir'                in (select alarm_def  from defs)) = 0
             and (select n from notifier)      = 1
             and (select n from silent_refund) = 0
            then 'PASS' else 'FAIL' end as status,
       case when position('missing_pricing' in (select quote_def from defs)) > 0
            then 'asserted' else 'BLIND' end as add_pricing_available,
       case when position('p.updated_at > now()' in (select window_def from defs)) > 0
            then 'authorisation' else 'INTENT (stale)' end as reversal_window_anchor,
       case when position('|prev:' in (select revoke_def from defs)) > 0
            then 'handled' else 'MISSING' end as decided_but_undelivered,
       case when position('previous_note' in (select flag_def from defs)) > 0
            then 'kept' else 'LOST' end as replaced_note_history,
       case when position('bizdədir' in (select alarm_def from defs)) = 0
            then 'neutral' else 'ASSERTS MONEY HELD' end as alarm_copy,
       case when (select n from notifier) = 1
            then 'attached' else 'MISSING OR OPEN' end as purchase_notifier,
       (select n from silent_refund)       as refund_not_on_session,
       (select n from stale_priced_intent) as pending_adds_now_unpriced;

-- -----------------------------------------------------------------------------
-- [125] The scheduled webhooks are SCHEDULED **and ANSWERED**.
--
-- Migration 129 gave the platform a reconcile sweep and 138 gave it a
-- notification drainer. Both fire through pg_net and DELIBERATELY do not read
-- the response -- a cron worker that waits on a network call blocks for its
-- duration. The cost of that choice is that a broken key is INVISIBLE: on
-- 2026-08-25 the reconcile endpoint answered 401 every five minutes for 75
-- minutes, pg_cron recorded every run as successful, the job stayed `active`,
-- and nothing alarmed. The sweep is the only automatic recovery for a lost
-- callback, so it was silently absent exactly when it mattered.
--
-- This check asks the one question the job cannot ask itself: is anything
-- coming BACK, and is it a 2xx?
--
-- WHAT EACH VERDICT MEANS
--   `not_scheduled`  - pg_cron is present but the job is missing or inactive.
--   `no_recent_calls`- scheduled, but net._http_response holds nothing from the
--                      last hour. Either pg_net pruned it (harmless) or the job
--                      is not really running (not harmless). Look at cron.job.
--   `answering_4xx`  - THE 2026-08-25 SHAPE. The key in Vault and the key in
--                      Vercel disagree. Fix both, redeploy, re-run.
--   `answering_5xx`  - the endpoint is deployed but erroring.
--
-- Passes on a fresh database where pg_cron/pg_net are absent: this is a
-- production-health check, not a schema invariant, and a bootstrap has neither
-- extension nor any history to judge.
-- -----------------------------------------------------------------------------
with ext as (
  select exists (select 1 from pg_extension where extname = 'pg_cron') as has_cron,
         exists (select 1 from pg_extension where extname = 'pg_net')  as has_net
),
jobs as (
  select
    (select count(*) from cron.job
      where jobname = 'olympiq_azericard_reconcile' and active) as reconcile_job,
    (select count(*) from cron.job
      where jobname = 'olympiq_notifications_process' and active) as notify_job,
    (select count(*) from cron.job
      where jobname = 'olympiq_notify_free_trial_ending' and active) as trial_job
  where (select has_cron from ext)
),
recent as (
  select
    count(*) filter (where status_code between 200 and 299) as ok,
    count(*) filter (where status_code between 400 and 499) as client_err,
    count(*) filter (where status_code >= 500)              as server_err,
    count(*)                                                as total
  from net._http_response
  where (select has_net from ext)
    and created > now() - interval '1 hour'
)
select '125_scheduled_webhooks_answered' as check_name,
       case
         when not (select has_cron from ext) then 'PASS'          -- fresh bootstrap
         when coalesce((select reconcile_job from jobs), 0) = 0
           or coalesce((select notify_job    from jobs), 0) = 0
           or coalesce((select trial_job     from jobs), 0) = 0   then 'FAIL'
         when coalesce((select client_err from recent), 0) > 0    then 'FAIL'
         when coalesce((select server_err from recent), 0) > 0    then 'FAIL'
         else 'PASS'
       end as status,
       coalesce((select reconcile_job from jobs), 0) as reconcile_scheduled,
       coalesce((select notify_job    from jobs), 0) as notifications_scheduled,
       coalesce((select trial_job     from jobs), 0) as free_trial_scheduled,
       case
         when not (select has_cron from ext)                    then 'no pg_cron (fresh db)'
         when coalesce((select reconcile_job from jobs), 0) = 0
           or coalesce((select notify_job    from jobs), 0) = 0
           or coalesce((select trial_job     from jobs), 0) = 0 then 'not_scheduled'
         when coalesce((select client_err from recent), 0) > 0  then 'answering_4xx'
         when coalesce((select server_err from recent), 0) > 0  then 'answering_5xx'
         when coalesce((select total      from recent), 0) = 0  then 'no_recent_calls'
         else 'answering_2xx'
       end as verdict,
       coalesce((select ok         from recent), 0) as responses_2xx_last_hour,
       coalesce((select client_err from recent), 0) as responses_4xx_last_hour,
       coalesce((select server_err from recent), 0) as responses_5xx_last_hour;

-- -----------------------------------------------------------------------------
-- 126) THE PURCHASE OFFER READS OWNERSHIP, NOT BORROWED ACCESS (migration 168).
--      An Apple in-app purchase writes exactly ONE row, into public.entitlements
--      -- no child_subscriptions row, no students.access_status change. So the
--      only honest answer to "has this child already BEEN GRANTED this subject"
--      comes from child_entitled_subjects(), and both parent purchase screens
--      union its ids into their covered-subject set to decide what to stop
--      offering. my_entitled_subjects() is the same answer for the signed-in
--      child's own session.
--
--      WHY THIS CHECK EXISTS. Migration 168 shipped two SECURITY DEFINER
--      functions and nothing in this file asserted either of them, so a database
--      that never received the migration read GREEN while every purchase screen
--      fell back to an empty offer filter. This app has already been rejected
--      once under Guideline 3.1.1; the visible symptom of that state is a
--      reviewer who finds no buy button, and no other check would notice.
--
--      THE GRANT HALF, AND WHY IT DIFFERS FROM CHECK 42. has_subject_access()
--      and live_package_entitlement() take an arbitrary student id and are
--      therefore service_role only. child_entitled_subjects() also takes one but
--      IS authenticated-executable on purpose: it restates the entitlements
--      reader set in its own body and fails closed to []. A parent screen holds
--      no service_role and could not call it otherwise. anon must still never
--      reach either -- that is one family probing another's purchases.
--
--      THE BODY HALF IS THE WHOLE POINT. Three properties together are what stop
--      BORROWED access from suppressing a purchase:
--        - no is_giveaway_active. While a giveaway runs has_subject_access()
--          answers true for EVERY subject, so a giveaway-aware reader decides the
--          child already owns all 21 products and offers nothing at all.
--        - no is_free_access_active_for_student. Same shape, admin-granted.
--        - source <> 'trial'. A trial DOES write real entitlement rows
--          (activate_free_trial -> entitlement_grant(..., 'trial', ...)), so
--          unlike the other two it arrives through this very query. Trial
--          everything and the panel renders nothing for exactly the hours the
--          trial exists to convert.
--      A `create or replace` from an older copy of 011 loses any of the three in
--      silence. my_entitled_subjects() is asserted to DELEGATE rather than
--      re-derive, which is what keeps the child's own screen behind the same
--      three properties instead of a second copy of them.
--
--      to_regprocedure() throughout, per check 119: the text form of
--      has_function_privilege() and the ::regprocedure cast both ERROR on a
--      missing function, and a check whose whole purpose is "168 was never
--      applied" must REPORT that rather than abort the file before check 102.
-- -----------------------------------------------------------------------------
with sigs (sig) as (values
  ('public.child_entitled_subjects(uuid)'),
  ('public.my_entitled_subjects()')
), granted as (
  select count(*) as n from sigs s
   where to_regprocedure(s.sig) is not null
     and not has_function_privilege('anon',          to_regprocedure(s.sig)::oid, 'EXECUTE')
     and     has_function_privilege('authenticated', to_regprocedure(s.sig)::oid, 'EXECUTE')
), defs as (
  select coalesce((select pg_get_functiondef(to_regprocedure('public.child_entitled_subjects(uuid)'))
                    where to_regprocedure('public.child_entitled_subjects(uuid)') is not null), '') as child_def,
         coalesce((select pg_get_functiondef(to_regprocedure('public.my_entitled_subjects()'))
                    where to_regprocedure('public.my_entitled_subjects()') is not null), '') as own_def
), verdict as (
  -- The source predicate is written with aligned padding in 011 and the stored
  -- body carries this file's CRs, so it is probed whitespace-free per check 89.
  -- Both spellings are accepted: firing on `!=` would be a false alarm, and a
  -- permanently red check hides the condition it exists to detect (check 123).
  select child_def = '' as child_missing,
         position('is_giveaway_active'                in child_def) = 0
           and position('is_free_access_active_for_student' in child_def) = 0 as borrowed_excluded,
         position('e.source<>''trial''' in replace(replace(child_def, chr(13), ''), ' ', '')) > 0
           or position('e.source!=''trial''' in replace(replace(child_def, chr(13), ''), ' ', '')) > 0
             as trial_excluded,
         position('child_entitled_subjects' in own_def) > 0 as own_delegates
  from defs
)
select '126_purchase_offer_reads_ownership' as check_name,
       case when (select n from granted) = (select count(*) from sigs)
             and (select borrowed_excluded from verdict)
             and (select trial_excluded    from verdict)
             and (select own_delegates     from verdict)
            then 'PASS' else 'FAIL' end as status,
       (select count(*) from sigs) - (select n from granted) as readers_missing_or_misgranted,
       case when (select child_missing     from verdict) then 'READER MISSING'
            when (select borrowed_excluded from verdict) then 'excluded'
            else 'SUPPRESSES OFFER' end as giveaway_and_free_access,
       case when (select child_missing  from verdict) then 'READER MISSING'
            when (select trial_excluded from verdict) then 'excluded'
            else 'SUPPRESSES OFFER' end as trial_grants,
       case when (select own_delegates from verdict) then 'delegates'
            else 'FORKED OR MISSING' end as own_session_reader;

-- -----------------------------------------------------------------------------
-- 127) STUDENT GENDER IS OPTIONAL, AND STAYS OPTIONAL (migration 169).
--      The admin Accounts export and the two account screens that feed it now
--      read students.gender, and a database rebuilt from canonical SQL that
--      predates the backport has neither the column nor the enum -- so every one
--      of those queries errors on a schema this file otherwise reports GREEN.
--      That silent gap is what this check closes.
--
--      THE SHAPE IS THE SEMANTICS, which is why it is asserted and not merely
--      documented. NULLABLE WITH NO DEFAULT is load-bearing: a default of
--      'unspecified' backfills a positive claim -- "asked, and declined to say"
--      -- onto every child whose parent was never shown the question, and no
--      report can separate the two afterwards. NOT NULL makes the field
--      mandatory at every write, which the migration forbids outright for a
--      minor's personal data. Either edit reads as harmless tidying in a diff.
--
--      The labels are pinned to exactly three, in order: the app's validation
--      schemas whitelist these strings, so a fourth value would admit a row no
--      client can render and no export can name.
--
--      Catalog-only throughout, per check 126: a check whose whole purpose is
--      "169 never reached this database" must REPORT that, and a query that
--      selected students.gender would instead abort the file before check 102.
-- -----------------------------------------------------------------------------
select '127_student_gender_optional' as check_name,
       case when (select string_agg(e.enumlabel::text, ',' order by e.enumsortorder)
                    from pg_enum e
                   where e.enumtypid = to_regtype('public.student_gender')::oid)
                 = 'female,male,unspecified'
             and exists (select 1 from information_schema.columns
                          where table_schema='public' and table_name='students'
                            and column_name='gender' and udt_name='student_gender'
                            and is_nullable='YES' and column_default is null)
            then 'PASS' else 'FAIL' end as status,
       coalesce((select string_agg(e.enumlabel::text, ',' order by e.enumsortorder)
                   from pg_enum e
                  where e.enumtypid = to_regtype('public.student_gender')::oid),
                'TYPE MISSING') as enum_labels,
       coalesce((select case when c.is_nullable = 'NO'         then 'MANDATORY'
                             when c.column_default is not null then 'HAS DEFAULT'
                             else 'optional' end
                   from information_schema.columns c
                  where c.table_schema='public' and c.table_name='students'
                    and c.column_name='gender'),
                'COLUMN MISSING') as column_state;

-- -----------------------------------------------------------------------------
-- 128) parent_student_links write policies are CREATOR-SCOPED (migration 170).
--
--      WHY THIS IS ASSERTED AND NOT MERELY DOCUMENTED. This table is, in its
--      own words (002), "the ONLY source of truth for parent access to a
--      student": is_parent_linked_to_student() is one EXISTS over it, and ~20
--      SELECT policies plus the private child-avatar storage gate read that
--      helper as their authorization fact. Until 170 the two write policies
--      constrained ONLY parent_profile_id -- they pinned who the row said the
--      parent was and never said which child it handed them -- so an ordinary
--      authenticated parent could INSERT an already-'active' link naming any
--      student_profile_id and inherit the whole parental view of another
--      family's minor, plus that child's password reset through the app's
--      parentOwnsChild helper. The FK to students(profile_id) meant the id had
--      to be real, so the only thing standing in the way was the unguessability
--      of a gen_random_uuid. That is obscurity, not access control, and it
--      fails silently the day any endpoint, log, export or support screen
--      echoes a student profile id.
--
--      A REGRESSION HERE IS INVISIBLE. Nothing breaks, no query errors, no
--      count moves; the policy simply stops constraining the column that
--      confers the privilege. So the assertion is on the STORED PREDICATE, and
--      it is deliberately shape-based rather than text-exact: pg_policies
--      renders the planner's normalized form, which legitimately differs from
--      the source spelling, and a check pinned to formatting would go red on a
--      harmless reformat and then be ignored (check 123).
--
--      BOTH HALVES OF THE UPDATE MATTER, which is why qual AND with_check are
--      probed separately: qual (the OLD row) is what stops promoting someone
--      else's link to 'active', with_check (the NEW row) is what stops
--      repointing student_profile_id at a foreign child. A fix applied to only
--      one of them looks done and is not.
--
--      psl_select and psl_delete are asserted present but NOT constrained here:
--      reading your own links and deleting your own link are not escalations,
--      and 170 deliberately left them alone.
-- -----------------------------------------------------------------------------
with psl as (
  select p.policyname,
         coalesce(p.qual, '')       as qual,
         coalesce(p.with_check, '') as wchk,
         p.cmd,
         p.roles::text[]            as roles
    from pg_policies p
   where p.schemaname = 'public' and p.tablename = 'parent_student_links'
), verdict as (
  select
    -- INSERT: the WITH CHECK must name the student column and tie it to the
    -- caller's own created children.
    (select count(*) from psl
      where policyname = 'psl_insert' and cmd = 'INSERT'
        and position('student_profile_id'           in wchk) > 0
        and position('created_by_parent_profile_id' in wchk) > 0
        and position('current_profile_id'           in wchk) > 0) = 1 as insert_scoped,
    -- UPDATE: the same, on the OLD row and the NEW row.
    (select count(*) from psl
      where policyname = 'psl_update' and cmd = 'UPDATE'
        and position('student_profile_id'           in qual) > 0
        and position('created_by_parent_profile_id' in qual) > 0
        and position('student_profile_id'           in wchk) > 0
        and position('created_by_parent_profile_id' in wchk) > 0) = 1 as update_scoped,
    -- Neither write policy may be reachable by anon, and both stay scoped to
    -- `authenticated` (an ALL-roles policy would also serve anon).
    (select count(*) from psl
      where policyname in ('psl_insert','psl_update')
        and (roles && array['anon','public'] or roles is null)) = 0 as no_anon_writer,
    -- No SECOND write policy may exist: policies are OR-ed, so one permissive
    -- leftover re-opens the hole while the tightened pair still reads correct.
    (select count(*) from psl where cmd in ('INSERT','UPDATE','ALL')) = 2 as no_extra_writer,
    -- The untouched pair is still present.
    (select count(*) from psl where policyname in ('psl_select','psl_delete')) = 2 as reader_intact,
    -- RLS is on at all -- the policies are decoration without it.
    (select relrowsecurity from pg_class
      where oid = 'public.parent_student_links'::regclass) as rls_on,
    -- The FK that forces a real student id (defence in depth, not the control).
    exists (select 1 from pg_constraint
             where conrelid = 'public.parent_student_links'::regclass
               and contype = 'f'
               and confrelid = 'public.students'::regclass) as fk_present,
    -- The legitimate writer must stay out of reach of the roles this check
    -- constrains; it is SECURITY DEFINER + service_role and bypasses RLS.
    -- Probed by OID over every overload, never by a text signature: a signature
    -- that no longer resolves makes has_function_privilege RAISE, which would
    -- abort this whole file instead of reporting one FAIL.
    coalesce((select bool_and(not has_function_privilege('authenticated', pr.oid, 'EXECUTE'))
                from pg_proc pr
                join pg_namespace n on n.oid = pr.pronamespace
               where n.nspname = 'public' and pr.proname = 'create_child_account'),
             true) as writer_locked
)
select '128_psl_write_policies_creator_scoped' as check_name,
       case when insert_scoped and update_scoped and no_anon_writer
                 and no_extra_writer and reader_intact and rls_on
                 and fk_present and writer_locked
            then 'PASS' else 'FAIL' end as status,
       case when insert_scoped then 'ok' else 'psl_insert UNCONSTRAINED' end as insert_policy,
       case when update_scoped then 'ok' else 'psl_update UNCONSTRAINED' end as update_policy,
       case when no_extra_writer and no_anon_writer then 'ok'
            else 'EXTRA OR ANON-REACHABLE WRITE POLICY' end as writer_surface,
       case when rls_on and fk_present and reader_intact and writer_locked then 'ok'
            else 'rls/fk/reader/definer regression' end as substrate
  from verdict;


-- 129) Subject display names are trilingual (migration 171). The defect this
--      guards is a SILENT one and it shipped once already: `subjects.name` held
--      one Azerbaijani string, the apps resolved the visible label from their
--      own `subj.<code>` dictionary FIRST, and the dictionary won -- so renaming
--      a seeded subject wrote the row, wrote the audit entry, and changed
--      nothing a family could see, in any of the three languages.
--
--      GUARDED AGAINST AN UNAPPLIED 171. Every row-level clause below reaches
--      the table through query_to_xml() instead of naming it in a FROM. A bare
--      `from public.subject_translations` is resolved at PARSE time, so on any
--      database where 171 has not run yet -- production, until it does -- this
--      one statement aborted the WHOLE file with `relation
--      "public.subject_translations" does not exist` and the checks after it
--      never ran. A to_regclass() guard alone does NOT fix that: the guard is
--      evaluated, the table reference is not. Same motive as check 103's tbl_ok
--      CTE, one step further because this check reads ROWS and not just
--      catalog. With the table absent the counters come back NULL and the
--      status is a clean FAIL.
--
--      What each part defends:
--
--        * the table must exist WITH RLS and the same public-read/admin-write
--          posture as `subjects` itself. The landing subject strip, /services,
--          /subjects and the public olympiad catalog are ANONYMOUS surfaces; a
--          narrower SELECT renames a subject only for signed-in readers, which
--          is the same class of bug with a smaller blast radius;
--        * the SELECT GRANT to anon and authenticated. RLS decides WHICH ROWS a
--          reader may see; the grant decides whether it may read the table AT
--          ALL, and the two fail differently -- with no grant PostgREST hands
--          the mobile app an empty set, subjectLabel() falls through to the
--          shipped `subj.<code>` dictionary, every subject keeps its old name
--          in all three languages and nothing errors anywhere. 010's `alter
--          default privileges` is GRANTOR-SCOPED and covers only tables created
--          by the role that ran it, which is why 171 and 003 grant explicitly
--          and why the grant is asserted here rather than assumed;
--        * ck_subject_tr_name_not_blank is what makes the read chain unable to
--          render an EMPTY label -- the admin action stores the az value when a
--          locale field is left blank rather than writing '';
--        * ALL THREE locales, for every subject that is not archived. Two out of
--          three is the worst outcome available: the product reads correctly in
--          two languages and silently Azerbaijani in the third, and nothing
--          anywhere reports it. `archived` subjects are excluded because they
--          are no longer shown to anyone and blocking a rebuild over a retired
--          row would be noise.
--
--      DELIBERATELY NOT ASSERTED: that the az row equals `subjects.name`. An
--      earlier draft did assert it, believing a rename writes both. It does not,
--      and must not -- three bulk-import RPCs in 011 (:3026, :3185, :6857)
--      resolve a subject BY NAME, so `subjects.name` is an import match key that
--      a rename deliberately leaves alone. The two are EXPECTED to diverge the
--      first time an admin renames a subject, and asserting equality would turn
--      every working rename into a FAIL here.
--
--      NOTE for a from-zero rebuild: 012 seeds the six canonical subjects with
--      the dictionary strings, so this passes on a schema-only database. It is
--      NOT a content-coverage check like 102 -- there is no row count here that
--      a fresh build cannot reach.
with tbl as (
  select to_regclass('public.subject_translations') as rel
), rowdoc as (
  -- One round trip, three counters, executed only when the table is there.
  select case when (select rel from tbl) is not null then
    query_to_xml($q$
      select
        (select count(*)
           from public.subjects s
          where s.status <> 'archived'
            and (select count(distinct t.locale)
                   from public.subject_translations t
                  where t.subject_id = s.id) <> 3)          as missing_locale,
        (select count(*) from public.subject_translations
          where btrim(name) = '')                           as blank_labels,
        (select count(*) from public.subject_translations)  as total_rows
    $q$, false, true, '')
  end as doc
), facts as (
  select (xpath('/row/missing_locale/text()', doc))[1]::text::int as subjects_missing_a_locale,
         (xpath('/row/blank_labels/text()',   doc))[1]::text::int as blank_labels,
         (xpath('/row/total_rows/text()',     doc))[1]::text::int as translation_rows
    from rowdoc
)
select '129_subject_translations_trilingual' as check_name,
       case when (select rel from tbl) is not null
             and (select relrowsecurity from pg_class where oid = (select rel from tbl))
             -- public read + admin write, exactly two policies, like `subjects`.
             and (select count(*) from pg_policies
                   where schemaname = 'public'
                     and tablename = 'subject_translations') = 2
             and exists (select 1 from pg_policies
                          where schemaname = 'public'
                            and tablename = 'subject_translations'
                            and cmd = 'SELECT' and qual = 'true')
             and exists (select 1 from pg_policies
                          where schemaname = 'public'
                            and tablename = 'subject_translations'
                            and cmd = 'ALL'
                            and position('is_admin' in coalesce(qual, '')) > 0
                            and position('is_admin' in coalesce(with_check, '')) > 0)
             -- Baseline privileges. The oid overload returns NULL rather than
             -- raising when `rel` is NULL, so it needs no guard of its own.
             and has_table_privilege('anon',          (select rel from tbl), 'SELECT')
             and has_table_privilege('authenticated', (select rel from tbl), 'SELECT')
             -- The shape constraints the read chain depends on.
             and exists (select 1 from pg_constraint where conname = 'uq_subject_locale')
             and exists (select 1 from pg_constraint
                          where conname = 'ck_subject_tr_name_not_blank')
             -- No blank label can reach a reader.
             and (select blank_labels from facts) = 0
             -- Every live subject carries az AND en AND ru.
             and (select subjects_missing_a_locale from facts) = 0
            then 'PASS' else 'FAIL' end as status,
       (select subjects_missing_a_locale from facts) as subjects_missing_a_locale,
       (select blank_labels from facts)              as blank_labels,
       (select translation_rows from facts)          as translation_rows;

-- -----------------------------------------------------------------------------
-- 130. MIGRATION 174 — A SHARED CHILD SURVIVES EITHER ADULT LEAVING.
--
-- WHY THIS IS A CHECK AND NOT A COMMENT. parent_student_links has always allowed
-- two adults per child; nothing has ever created the second row. Every deletion
-- path was therefore written against an assumption the schema does not enforce,
-- and the day a co-parent is minted is the day all four defects below become
-- live at once. Every one of them is invisible to a query until after the child
-- is gone, so the catalogue is the only place to catch a regression:
--
--   * the parents cascade must read ONE shared rule (parent_children_to_delete)
--     rather than its own inlined predicate — three copies is how the trigger and
--     the two application paths were able to disagree;
--   * it must PROMOTE a surviving co-parent before the parent row disappears, or
--     students.created_by_parent_profile_id goes NULL (002, ON DELETE SET NULL)
--     and the shared child becomes permanently unpurchasable;
--   * the students guard must be ARMED, because students_write (010) is FOR ALL
--     and hands the creating parent a raw DELETE that bypasses every app path;
--   * the guard must be SECURITY DEFINER, because under a client token the link
--     count is RLS-filtered to the caller's own rows — an invoker-rights guard
--     counts 1 for a child with four adults and waves the delete through.
--
-- FORWARD TRIPWIRE, reported as `link_role_unhandled`. The co-parent phases will
-- add a ROLE to parent_student_links (creator vs co-parent). Promotion must move
-- that role too, and a migration that adds the column without extending
-- promote_surviving_co_parent would leave a promoted co-parent owning the child
-- while still labelled a co-parent. This FAILS the moment the column appears and
-- the function does not mention it. It is a tripwire, not a proof — the word
-- `role` appearing anywhere in the body satisfies it.
-- -----------------------------------------------------------------------------
with fns as (
  select p.oid, p.proname, p.prosecdef, p.prosrc
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('parent_claimed_children', 'parent_children_to_delete',
                       'promote_surviving_co_parent',
                       'fn_cascade_delete_parent_children',
                       'fn_student_shared_delete_guard')
), facts as (
  select
    -- The students guard: present, BEFORE, ROW, DELETE. tgtype bits 1/2/8.
    exists (select 1 from pg_trigger
             where tgrelid = 'public.students'::regclass
               and tgname = 'trg_student_shared_delete_guard'
               and not tgisinternal
               and (tgtype & 1) = 1 and (tgtype & 2) = 2 and (tgtype & 8) = 8)
      as guard_armed,
    -- The parents cascade is still armed and still BEFORE (an AFTER trigger runs
    -- with the link rows already cascaded away, so promotion would find nothing).
    exists (select 1 from pg_trigger
             where tgrelid = 'public.parents'::regclass
               and tgname = 'trg_parents_cascade_children'
               and not tgisinternal
               and (tgtype & 1) = 1 and (tgtype & 2) = 2 and (tgtype & 8) = 8)
      as cascade_armed,
    -- All five functions exist.
    (select count(distinct proname) from fns) = 5 as all_present,
    -- All five are SECURITY DEFINER. For the guard that is the control itself;
    -- for the set functions it keeps the answer unfiltered by the caller's RLS.
    coalesce((select bool_and(prosecdef) from fns), false) as all_definer,
    -- The cascade reads the shared rule AND promotes. A body that quietly lost
    -- either call still looks installed.
    coalesce((select bool_and(position('parent_children_to_delete' in prosrc) > 0
                          and position('promote_surviving_co_parent' in prosrc) > 0)
                from fns where proname = 'fn_cascade_delete_parent_children'),
             false) as cascade_reads_shared_rule,
    -- Promotion moves BOTH columns: the creator, and the subscription owner
    -- (NOT NULL ON DELETE CASCADE, so leaving it behind DELETES the live row).
    coalesce((select bool_and(position('created_by_parent_profile_id' in prosrc) > 0
                          and position('child_subscriptions' in prosrc) > 0
                          and position('created_at asc' in prosrc) > 0)
                from fns where proname = 'promote_surviving_co_parent'),
             false) as promotion_complete,
    -- The guard counts ACTIVE links only, and refuses a user-token row delete.
    coalesce((select bool_and(position('''active''' in prosrc) > 0
                          and position('auth.uid()' in prosrc) > 0
                          and position('v_active > 1' in prosrc) > 0)
                from fns where proname = 'fn_student_shared_delete_guard'),
             false) as guard_complete,
    -- None of the five is reachable from a client token. Probed by OID over
    -- every overload, never by a text signature: a signature that no longer
    -- resolves makes has_function_privilege RAISE, aborting the whole file.
    coalesce((select bool_and(not has_function_privilege('anon', oid, 'EXECUTE')
                          and not has_function_privilege('authenticated', oid, 'EXECUTE'))
                from fns), true) as client_locked,
    -- Forward tripwire (see the header).
    (select count(*) from information_schema.columns
      where table_schema = 'public' and table_name = 'parent_student_links'
        and column_name = 'role') > 0
    and coalesce((select bool_and(position('role' in prosrc) = 0)
                    from fns where proname = 'promote_surviving_co_parent'),
                 false) as link_role_unhandled
)
select '130_shared_child_deletion_safety' as check_name,
       case when guard_armed and cascade_armed and all_present and all_definer
                 and cascade_reads_shared_rule and promotion_complete
                 and guard_complete and client_locked and not link_role_unhandled
            then 'PASS' else 'FAIL' end as status,
       case when guard_armed and guard_complete then 'ok'
            else 'students BEFORE DELETE guard MISSING OR WEAKENED' end as row_delete_guard,
       case when cascade_armed and cascade_reads_shared_rule then 'ok'
            else 'parents cascade does not read parent_children_to_delete' end as shared_rule,
       case when promotion_complete then 'ok'
            else 'promotion does not re-point creator + subscription owner' end as promotion,
       case when all_definer and client_locked then 'ok'
            else 'a deletion-rule function is invoker-rights or client-callable' end as privileges,
       case when link_role_unhandled
            then 'parent_student_links.role EXISTS but promotion ignores it'
            else 'ok' end as link_role
  from facts;

-- -----------------------------------------------------------------------------
-- 131. MIGRATION 174 — FINANCIAL HISTORY OUTLIVES THE PERSON, AND THE LIVE
--      SUBSCRIPTION IS HANDED OVER RATHER THAN NULLED.
--
-- Two halves, and they point in OPPOSITE directions on purpose, which is exactly
-- why they are checked together:
--
--   * checkout_sessions, sibling_discounts, free_trials and iap_purchase_intents
--     must be NULLABLE ON DELETE SET NULL. Each already carried a nullable SET
--     NULL student_profile_id for this reason ("deleting a child must not delete
--     the record of money that was taken"); the OWNER column never got the same
--     treatment, so deleting the PARENT did what deleting the child could not.
--     iap_purchase_intents is the sharpest: its own comment promises a surviving
--     row "carries the parent, the product and the transaction id — which is what
--     support needs to refund", and CASCADE meant there was no surviving row.
--
--   * child_subscriptions.owner_parent_profile_id must stay NOT NULL ON DELETE
--     CASCADE. A subscription is an ACCESS record for a child who is still here,
--     not a receipt: a NULL owner is a subscription nothing can renew, change or
--     cancel. It is handed to a real person by promote_surviving_co_parent
--     instead. "Harmonising" it with the four above would look like a tidy-up and
--     would silently produce ownerless live subscriptions.
--
--   * students.created_by_parent_profile_id must stay ON DELETE SET NULL — that
--     is the whole PREMISE of the promotion. If it ever became CASCADE, deleting
--     a parent would delete a shared child outright and the promotion would never
--     get the chance to run.
-- -----------------------------------------------------------------------------
with owner_fks as (
  -- relname, never conrelid::regclass::text: the regclass cast renders
  -- schema-qualified or not depending on search_path, so a bare IN-list of
  -- table names would silently match NOTHING under a different search_path and
  -- report a healthy database as broken.
  select cls.relname::text as tbl,
         c.confdeltype,
         a.attnotnull
    from pg_constraint c
    join pg_class cls on cls.oid = c.conrelid
    join pg_namespace ns on ns.oid = cls.relnamespace
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
   where c.contype = 'f'
     and ns.nspname = 'public'
     and c.confrelid = 'public.profiles'::regclass
     and array_length(c.conkey, 1) = 1
     and a.attname = 'owner_parent_profile_id'
), facts as (
  select
    (select count(*) from owner_fks
      where tbl in ('checkout_sessions', 'sibling_discounts',
                    'free_trials', 'iap_purchase_intents')
        and confdeltype = 'n' and attnotnull = false) as history_fks_set_null,
    (select count(*) from owner_fks
      where tbl in ('checkout_sessions', 'sibling_discounts',
                    'free_trials', 'iap_purchase_intents')
        and (confdeltype <> 'n' or attnotnull)) as history_fks_still_cascading,
    (select count(*) from owner_fks
      where tbl = 'child_subscriptions'
        and confdeltype = 'c' and attnotnull) as subscription_owner_required,
    (select count(*) from pg_constraint c
       join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
      where c.contype = 'f'
        and c.conrelid = 'public.students'::regclass
        and c.confrelid = 'public.profiles'::regclass
        and a.attname = 'created_by_parent_profile_id'
        and c.confdeltype = 'n') as creator_fk_set_null
)
select '131_parent_owner_fks_survive_deletion' as check_name,
       case when history_fks_set_null = 4
                 and history_fks_still_cascading = 0
                 and subscription_owner_required = 1
                 and creator_fk_set_null = 1
            then 'PASS' else 'FAIL' end as status,
       history_fks_set_null           as history_fks_set_null,
       history_fks_still_cascading    as history_fks_still_cascading,
       case when subscription_owner_required = 1 then 'ok'
            else 'child_subscriptions owner is NOT NOT-NULL/CASCADE' end as subscription_owner,
       case when creator_fk_set_null = 1 then 'ok'
            else 'students.created_by is NOT ON DELETE SET NULL' end as creator_fk
  from facts;

-- =============================================================================
-- End of 013_validation_queries.sql
-- =============================================================================

-- 132. Parent anonymization must pass, while re-pointing a signed checkout cannot.
select '132_checkout_owner_null_carveout' as check_name,
 case when position('and new.owner_parent_profile_id is not null' in
   coalesce((select prosrc from pg_proc where oid=to_regprocedure('public.fn_checkout_intent_immutable()')),''))>0
 then 'PASS' else 'FAIL' end as status;

-- 133. Co-parent access exists only behind the audited, approval-gated RPC;
-- direct client relationship writes and payer-ledger visibility stay closed.
with facts as (
 select
  to_regclass('public.parent_link_invites') is not null as invites_table,
  to_regprocedure('public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)') is not null as mutation_rpc,
  to_regprocedure('public.parent_link_state(uuid,uuid)') is not null as state_rpc,
  not has_table_privilege('authenticated','public.parent_student_links','INSERT,UPDATE,DELETE') as direct_writes_closed,
  coalesce((select position('is_parent_linked_to_student' in qual)=0 from pg_policies
    where schemaname='public' and tablename='subscription_changes' and policyname='sub_changes_select'),false) as ledger_private,
  has_function_privilege('service_role','public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)','EXECUTE')
   and not has_function_privilege('authenticated','public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)','EXECUTE') as service_only
)
select '133_coparent_linking_security' as check_name,
 case when invites_table and mutation_rpc and state_rpc and direct_writes_closed and ledger_private and service_only
  then 'PASS' else 'FAIL' end as status,
 invites_table,mutation_rpc,state_rpc,direct_writes_closed,ledger_private,service_only
from facts;

-- 133. Co-parent linking is invitation-only, approval-gated, and private.
select '133_coparent_linking_contract' as check_name,
 case when to_regclass('public.parent_link_invites') is not null
   and to_regclass('public.parent_link_redeem_attempts') is not null
   and to_regprocedure('public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)') is not null
   and to_regprocedure('public.parent_link_state(uuid,uuid)') is not null
   and not has_table_privilege('authenticated','public.parent_link_invites','SELECT')
   and not has_table_privilege('authenticated','public.parent_student_links','INSERT')
   and position('digest(v_code' in coalesce((select prosrc from pg_proc where oid=to_regprocedure(
     'public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)')),''))>0
 then 'PASS' else 'FAIL' end as status;

-- 135. There is exactly ONE way to add an adult to a child, and it announces
--      itself. (Migrations 176 -> 180 -> 181.)
--
--      THIS CHECK WAS INVERTED ON 2026-09-17 and that is the point of it. It
--      used to assert that the credential path (child id + child password) was
--      present, sealed and throttled. The owner withdrew that path the day
--      after it shipped, having never been used - production held 0
--      verification attempts and 0 grants - so the check now asserts the
--      opposite: that it is GONE and has not crept back.
--
--      WHY EACH HALF MATTERS. `one_link_path` is the security property: two
--      ways to mint a relationship means two places where the 4-adult cap, the
--      audit row and the notification can disagree, and the credential door
--      was the weaker of the two (a standing secret the CHILD also knows,
--      versus a one-time expiring code the CREATING parent issues on purpose).
--      `announces_itself` is the child-safety property: approval used to BE
--      the notification, and with approval gone a link that emits nothing
--      forms in total silence on the account owner.
with facts as (
  select
    -- The withdrawn path, and everything that existed only to guard it.
    to_regprocedure('public.link_child_by_verified_credentials(uuid,text,text)') is null
      and to_regprocedure('public.is_parent_link_verify_locked(uuid,text)') is null
      and to_regprocedure('public.record_parent_link_verify_attempt(uuid,text,text,boolean)') is null
      and to_regclass('public.parent_link_verify_attempts') is null
      as credential_path_retired,
    -- The surviving path. If this is ever false the product has NO way to
    -- share a child at all, which is a louder failure than it looks.
    to_regprocedure('public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)') is not null
      and to_regprocedure('public.child_access_adults(uuid,uuid)') is not null
      as invite_path_intact,
    -- Exactly one INSERT into parent_student_links in the whole function. The
    -- deleted 'approve' branch carried a second one; a dormant duplicate is how
    -- two paths drift apart the day somebody re-enables an action.
    (length(coalesce((select prosrc from pg_proc where oid=to_regprocedure(
        'public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)')),''))
     - length(replace(coalesce((select prosrc from pg_proc where oid=to_regprocedure(
        'public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)')),''),
        'insert into public.parent_student_links','')))
     / length('insert into public.parent_student_links') = 1
      as one_link_path,
    -- Approval is gone; the notification is what replaced it.
    position('create_notification' in coalesce((select prosrc from pg_proc where oid=to_regprocedure(
        'public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)')),''))>0
      as announces_itself,
    -- The cap must sit on the LINK. Checked only when a code is issued, it is
    -- outrun by codes issued before the fourth adult arrived.
    position('v_count>=4' in coalesce((select prosrc from pg_proc where oid=to_regprocedure(
        'public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)')),''))>0
      as adult_cap_present,
    -- Neither surviving RPC may be reachable by a client.
    not has_function_privilege('authenticated', to_regprocedure(
        'public.child_access_adults(uuid,uuid)'), 'EXECUTE')
      and not has_function_privilege('anon', to_regprocedure(
        'public.manage_child_link(uuid,text,uuid,uuid,uuid,text,text)'), 'EXECUTE')
      as service_only,
    -- Migration 177's structured names outlived the path that introduced them:
    -- child_access_adults renders them, and registration writes them.
    (select count(*) from information_schema.columns
      where table_schema='public' and table_name='profiles'
        and column_name in ('first_name','last_name'))=2
      as structured_names
)
select '135_single_link_path' as check_name,
 case when credential_path_retired and invite_path_intact and one_link_path
        and announces_itself and adult_cap_present and service_only and structured_names
  then 'PASS' else 'FAIL' end as status,
 credential_path_retired,invite_path_intact,one_link_path,announces_itself,
 adult_cap_present,service_only,structured_names
from facts;

-- 134. One sibling-rank implementation feeds all subscription mutations.
select '134_sibling_rank_single_source' as check_name,
 case when to_regprocedure('public.sibling_rank(uuid,uuid)') is not null
   and to_regprocedure('public.sibling_discount_percent(integer)') is not null
   and to_regprocedure('public.refresh_household_sibling_discounts(uuid)') is not null
   and (select count(*) from pg_proc where pronamespace='public'::regnamespace
     and proname in ('quote_child_plan','add_subscription_subject','remove_subscription_subject','quote_plan_change')
     and position('public.sibling_rank' in prosrc)>0)=4
 then 'PASS' else 'FAIL' end as status;

-- 136. The Super Admin guard is installed and armed (migration 182). At most one
--      holder of the designation; both triggers present and enabled; neither
--      guard function callable by a client. Zero holders is a PASS: a
--      schema-only build (staging, a from-zero rebuild) has no such account.
select '136_super_admin_guard' as check_name,
 case when
   (select count(*) from information_schema.columns where table_schema='public' and table_name='profiles' and column_name='is_super_admin')=1
   and (select count(*) from public.profiles where is_super_admin) <= 1
   and exists (select 1 from pg_indexes where schemaname='public' and indexname='ux_profiles_single_super_admin')
   and exists (select 1 from pg_trigger where tgname='trg_guard_super_admin_profile' and tgrelid='public.profiles'::regclass and tgenabled<>'D')
   and exists (select 1 from pg_trigger where tgname='trg_guard_super_admin_roles' and tgrelid='public.profile_roles'::regclass and tgenabled<>'D')
   and not has_function_privilege('authenticated', 'public.fn_guard_super_admin_profile()', 'EXECUTE')
   and not has_function_privilege('authenticated', 'public.fn_guard_super_admin_roles()', 'EXECUTE')
 then 'PASS' else 'FAIL' end as status;

-- 137. Free-trial abuse protection and extensions (migration 183): the email
--      ledger exists and is NOT cascaded from the account (ON DELETE SET NULL),
--      activate_free_trial records it and enforces the cap, child_free_trial
--      returns the server clock, extensions are admin-gated, and none of these
--      helpers is callable by a client.
select '137_free_trial_ledger_extensions' as check_name,
 case when
   to_regclass('public.trial_email_ledger') is not null
   and to_regclass('public.free_trial_extensions') is not null
   and exists (select 1 from pg_constraint c where c.conrelid='public.trial_email_ledger'::regclass and c.contype='f' and c.confdeltype='n')
   and position('trial_email_ledger' in (select prosrc from pg_proc where oid=to_regprocedure('public.activate_free_trial(uuid,uuid,uuid[],text)')))>0
   and position('email_cap' in (select prosrc from pg_proc where oid=to_regprocedure('public.activate_free_trial(uuid,uuid,uuid[],text)')))>0
   and position('server_now' in (select prosrc from pg_proc where oid=to_regprocedure('public.child_free_trial(uuid)')))>0
   and position('is_admin()' in (select prosrc from pg_proc where oid=to_regprocedure('public.grant_free_trial_extension(uuid,text)')))>0
   and not has_function_privilege('authenticated', to_regprocedure('public.trial_email_key(text)'), 'EXECUTE')
   and not has_function_privilege('anon', to_regprocedure('public.grant_free_trial_extension(uuid,text)'), 'EXECUTE')
 then 'PASS' else 'FAIL' end as status;

-- 138. The Google Play rail (migration 184): every ios product has an android
--      twin selling the same target and interval, iap_notifications records the
--      platform with its constraints and the android replay index, the FX-rate
--      setting is a positive number, and both entitlement writers stay
--      service_role-only.
select '138_google_play_rail' as check_name,
 case when
   not exists (select 1 from public.iap_products i
                where i.platform='ios'
                  and not exists (select 1 from public.iap_products a
                                   where a.platform='android' and a.product_id=i.product_id
                                     and a.scope=i.scope
                                     and a.subject_id is not distinct from i.subject_id
                                     and a.package_id is not distinct from i.package_id
                                     and a.grade_id is not distinct from i.grade_id
                                     and a."interval" is not distinct from i."interval"))
   and (select count(*) from information_schema.columns where table_schema='public' and table_name='iap_notifications' and column_name in ('platform','provider_message_id'))=2
   and (select count(*) from pg_constraint where conrelid='public.iap_notifications'::regclass and conname in ('ck_iap_notification_platform','ck_iap_notification_message_id','ck_iap_notification_android_message'))=3
   and exists (select 1 from pg_indexes where schemaname='public' and indexname='uq_iap_notifications_provider_message')
   and exists (select 1 from public.system_settings where key='store.fx.azn_per_usd' and jsonb_typeof(value_json)='number' and (value_json #>> '{}')::numeric > 0)
   and not has_function_privilege('authenticated', 'public.entitlement_grant(uuid, public.entitlement_scope, public.entitlement_source, text, uuid, uuid, uuid, text, timestamptz, timestamptz, uuid, text)', 'EXECUTE')
   and not has_function_privilege('authenticated', 'public.entitlement_revoke(public.entitlement_source, text, text)', 'EXECUTE')
 then 'PASS' else 'FAIL' end as status;

-- 139. Cron run history is bounded (migration 185): where pg_cron exists, the
--      daily pruning job is scheduled and active, and nothing older than 15 days
--      remains (14-day window + one day of slack for the job's own timing).
--      Passes where pg_cron is absent (local from-zero rebuilds).
with ext as (
  select exists (select 1 from pg_extension where extname = 'pg_cron') as has_cron
)
select '139_cron_history_bounded' as check_name,
 case when not (select has_cron from ext) then 'PASS'
      when (select count(*) from cron.job
             where jobname = 'olympiq_prune_cron_history' and active) = 1
       and not exists (select 1 from cron.job_run_details
                        where start_time < now() - interval '15 days')
      then 'PASS' else 'FAIL' end as status;
