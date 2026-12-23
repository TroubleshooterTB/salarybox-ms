-- SalaryBox must keep working exactly as today (GM, 23 Dec 2026). If SalaryBox deletes a person or a branch, a
-- Minimal Stroke OS record that names them must never stop it: the OS record stays (history kept) and the name is
-- cleared. Only OS tables change here.
alter table public.stock_locations drop constraint if exists stock_locations_branch_id_fkey;
alter table public.stock_locations add constraint stock_locations_branch_id_fkey
  foreign key (branch_id) references public.branches(id) on delete set null;

alter table public.job_time_logs alter column worker_id drop not null;
alter table public.job_time_logs drop constraint if exists job_time_logs_worker_id_fkey;
alter table public.job_time_logs add constraint job_time_logs_worker_id_fkey
  foreign key (worker_id) references public.profiles(id) on delete set null;

alter table public.material_requests drop constraint if exists material_requests_requested_by_fkey;
alter table public.material_requests add constraint material_requests_requested_by_fkey
  foreign key (requested_by) references public.profiles(id) on delete set null;

alter table public.production_problems drop constraint if exists production_problems_reported_by_fkey;
alter table public.production_problems add constraint production_problems_reported_by_fkey
  foreign key (reported_by) references public.profiles(id) on delete set null;

alter table public.interviews alter column interviewer_id drop not null;
alter table public.interviews drop constraint if exists interviews_interviewer_id_fkey;
alter table public.interviews add constraint interviews_interviewer_id_fkey
  foreign key (interviewer_id) references public.profiles(id) on delete set null;
