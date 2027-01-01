-- ============================================================================
-- Master plat nomor kendaraan
--   * Admin manages plates (create / edit / activate-deactivate). Plates are
--     deactivated instead of deleted so old tasks keep a valid reference.
--   * All authenticated users can read plates (task forms show the dropdown).
--   * Existing task plates are seeded into the master once.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.vehicle_plates (
  id           UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  plate_number TEXT NOT NULL UNIQUE,
  vehicle_type TEXT,
  is_active    BOOLEAN NOT NULL DEFAULT TRUE,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.vehicle_plates ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Vehicle plates: read authenticated" ON public.vehicle_plates;
CREATE POLICY "Vehicle plates: read authenticated"
  ON public.vehicle_plates FOR SELECT
  USING (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Vehicle plates: admin write" ON public.vehicle_plates;
CREATE POLICY "Vehicle plates: admin write"
  ON public.vehicle_plates FOR ALL
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- Seed from plates already used by existing tasks (uppercase, deduplicated).
INSERT INTO public.vehicle_plates (plate_number)
SELECT DISTINCT upper(btrim(license_plate))
FROM public.tasks
WHERE license_plate IS NOT NULL AND btrim(license_plate) <> ''
ON CONFLICT (plate_number) DO NOTHING;

-- ============================================================================
-- Koordinat alamat tugas (dipilih lewat peta)
-- ============================================================================
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS pickup_lat DOUBLE PRECISION;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS pickup_lng DOUBLE PRECISION;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS destination_lat DOUBLE PRECISION;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS destination_lng DOUBLE PRECISION;

NOTIFY pgrst, 'reload schema';
