-- ============================================================================
-- Hapus akun login driver sambil mempertahankan riwayat tugas.
--
-- Sebelumnya menghapus users.id (cascade ke drivers) gagal ketika driver
-- punya tugas/riwayat (FK tanpa ON DELETE). Patch ini:
--   * menambah snapshot nama driver di tasks dan task_history,
--   * mengubah FK terkait menjadi ON DELETE SET NULL,
--   * membuat task_history.actor_id nullable.
-- Setelah patch ini, Edge Function delete-driver-account dapat menghapus
-- auth.users + users + drivers tanpa menghilangkan riwayat.
-- ============================================================================

ALTER TABLE public.tasks
  ADD COLUMN IF NOT EXISTS assigned_driver_name TEXT,
  ADD COLUMN IF NOT EXISTS suggested_driver_name TEXT;

ALTER TABLE public.task_history
  ADD COLUMN IF NOT EXISTS actor_name TEXT,
  ADD COLUMN IF NOT EXISTS related_driver_name TEXT;

ALTER TABLE public.task_history ALTER COLUMN actor_id DROP NOT NULL;

-- tasks.assigned_driver_id -> drivers.id ON DELETE SET NULL
ALTER TABLE public.tasks DROP CONSTRAINT IF EXISTS tasks_assigned_driver_id_fkey;
ALTER TABLE public.tasks
  ADD CONSTRAINT tasks_assigned_driver_id_fkey
  FOREIGN KEY (assigned_driver_id) REFERENCES public.drivers(id) ON DELETE SET NULL;

-- tasks.suggested_driver_id -> drivers.id ON DELETE SET NULL
ALTER TABLE public.tasks DROP CONSTRAINT IF EXISTS tasks_suggested_driver_id_fkey;
ALTER TABLE public.tasks
  ADD CONSTRAINT tasks_suggested_driver_id_fkey
  FOREIGN KEY (suggested_driver_id) REFERENCES public.drivers(id) ON DELETE SET NULL;

-- task_history.actor_id -> users.id ON DELETE SET NULL
ALTER TABLE public.task_history DROP CONSTRAINT IF EXISTS task_history_actor_id_fkey;
ALTER TABLE public.task_history
  ADD CONSTRAINT task_history_actor_id_fkey
  FOREIGN KEY (actor_id) REFERENCES public.users(id) ON DELETE SET NULL;

-- task_history.related_driver_id -> drivers.id ON DELETE SET NULL
ALTER TABLE public.task_history DROP CONSTRAINT IF EXISTS task_history_related_driver_id_fkey;
ALTER TABLE public.task_history
  ADD CONSTRAINT task_history_related_driver_id_fkey
  FOREIGN KEY (related_driver_id) REFERENCES public.drivers(id) ON DELETE SET NULL;

NOTIFY pgrst, 'reload schema';
