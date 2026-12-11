-- Adds the Date of Leaving column used when deactivating an employee.
-- Run this in the Supabase SQL Editor.
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS date_of_leaving DATE;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT true;

-- Refresh the API schema cache so the new column is visible immediately
NOTIFY pgrst, 'reload schema';
