-- Security fix 3 (20 Dec 2026): payslips and photos.
--
-- RUN ON LIVE ONLY AFTER the app change (branch claude/payslip-photo-fix) is merged and deployed.
-- Before that, employees' payslip screen and every photo in the app would stop working.
-- Applied to STAGING by the migration workflow. Safe to run more than once. Needs fixes 1 and 2 first.
--
-- What changes:
--   payroll_runs   Employees can no longer read whole payroll runs (everyone's pay). The app now reads only
--                  the employee's own payslips through my_payslips(). Admin roles keep full access.
--   photos         The "selfies" and "attendance-photos" buckets become private: links no longer open for
--                  anyone on the internet. Logged-in employees can open their own photos; admin roles can open
--                  all. The app asks for short-lived links automatically.
--   uploads        Employees can upload only into their own folders (field-visit photos, voice notes, visiting
--                  cards). Punch selfies keep being uploaded by the server.
--
-- To undo the photo part: update storage.buckets set public = true where id in ('selfies', 'attendance-photos');

-- 1. payroll_runs: no more whole-run reads for employees
drop policy if exists "Payroll runs: staff read finalised" on public.payroll_runs;

-- 2. photo buckets private
update storage.buckets set public = false where id in ('selfies', 'attendance-photos');

-- 3. who can open which photo
drop policy if exists "Public Access" on storage.objects;
drop policy if exists "Photos: own or admin roles open" on storage.objects;
create policy "Photos: own or admin roles open" on storage.objects
  for select to authenticated
  using (
    bucket_id in ('selfies', 'attendance-photos')
    and (
      public.is_staff_admin(auth.uid())
      -- punch selfies: <user id>_<time>.jpg
      or (bucket_id = 'attendance-photos' and name like auth.uid()::text || '\_%')
      -- field visits: <user id>/<time>.jpg|webm ; visiting cards: cards/<user id>/<time>_front.jpg
      or (bucket_id = 'selfies' and (
            (storage.foldername(name))[1] = auth.uid()::text
         or ((storage.foldername(name))[1] = 'cards' and (storage.foldername(name))[2] = auth.uid()::text)
      ))
    )
  );

-- 4. uploads only into the employee's own folders
drop policy if exists "Auth Upload" on storage.objects;
drop policy if exists "Photos: upload to own folder" on storage.objects;
create policy "Photos: upload to own folder" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'selfies'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or ((storage.foldername(name))[1] = 'cards' and (storage.foldername(name))[2] = auth.uid()::text)
    )
  );
