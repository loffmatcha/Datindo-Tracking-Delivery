# Supabase — Canonical Schema, Patch Order & Final State

Status: Phase 1 baseline (10 December 2026)  
Linked project: `sqfzcotvgcuyfohfepjx`

## 1. Source of truth

The live database is **not** defined by `schema.sql` alone. Its final state is
the result of applying the base schema **and** the patch files in the order
below.

| # | File | Purpose |
|---|------|---------|
| 1 | `schema.sql` | Base/reset schema only: core tables, enums, base RLS, helpers, Auth trigger, realtime publication, storage bucket baseline. |
| 2 | `patch_final.sql` | Installs `task_evidence`, ownership helpers, atomic mutation RPCs, scoped storage policies and the two pg_net FCM triggers. Supersedes the legacy status RPC from `schema.sql`. |
| 3 | `patch_p1_security.sql` | P1 hardening: `task_history` and `task_evidence` become server-only; `tasks` direct UPDATE becomes admin-only. |
| 4 | `patch_task_vehicle_info.sql` | Adds `tasks.item_name`, optional dimensions and `tasks.license_plate`; makes `drivers.license_plate` nullable; installs `create_task_atomic_v2`. |
| 5 | `patch_fix_handle_new_user.sql` | Fixes the Auth trigger (`search_path`, `public.user_role`); new users default to `DRIVER`, `ADMIN` only from trusted `app_metadata`. |

FCM remediation files are **optional repair patches**, not part of the normal
fresh-install path:

- `patch_fcm_single_path.sql` — retires duplicate Dashboard webhooks and
  ensures the vault secret exists.
- `patch_fcm.sql` — verifies the pg_net path and recreates missing triggers.
- `patch_fcm_http_post_schema.sql` — repairs the `net.http_post` schema
  reference if the live function body is wrong.

`patch_final.sql` already installs the final `net.http_post` body. Run the FCM
remediation files only when a live audit shows a missing secret, duplicate
trigger, or an outdated function body. They are idempotent but must not be run
blindly.

> Never reset the remote database. Review the SQL, confirm a verified backup,
> and obtain explicit approval before applying anything remotely.

## 2. Final task columns

`public.tasks` intentionally keeps legacy compatibility:

| Column | Type | Rule |
|---|---|---|
| `item_name` | `TEXT` | Nullable in the table for legacy rows. Required for **new** tasks by `create_task_atomic_v2`. |
| `license_plate` | `TEXT` | Task-level plate. Nullable for legacy rows; required for **new** tasks by `create_task_atomic_v2`; normalized with `upper(btrim(...))`. |
| `item_length_cm` | `NUMERIC` | Optional. |
| `item_width_cm` | `NUMERIC` | Optional. |
| `item_height_cm` | `NUMERIC` | Optional. |

Dimensions are all-or-none and must be greater than zero. The database
constraint is:

```text
tasks_item_dimensions_all_or_none
```

The Flutter form applies the same rule before calling the RPC, but the RPC and
the CHECK constraint remain the security boundary.

## 3. Driver license plate

`public.drivers.license_plate` is **legacy/deprecated and nullable**:

```sql
ALTER TABLE public.drivers
  ALTER COLUMN license_plate DROP NOT NULL;
```

Current task plates live on `public.tasks.license_plate`. The driver profile
plate is kept only so older rows continue to load.

Active registration/update dependencies:

- `supabase/functions/create-driver-account/index.ts` accepts `licensePlate`
  only for backward compatibility and stores `NULL` when it is omitted.
- `lib/features/auth/data/auth_repository.dart`
  (`registerDriverSecurely`) does not send a plate.
- `lib/features/drivers/presentation/driver_form_screen.dart` has no plate
  field.
- `lib/features/drivers/data/driver_repository.dart` (`updateDriver`) never
  writes `license_plate`.
- `lib/features/drivers/domain/driver_model.dart` maps an empty plate to
  `NULL`; `Driver.fromJson` tolerates `NULL`.

Legacy note: `functions/index.js` (the old Firebase Functions path) still
requires `licensePlate`. It is **not** the active Supabase registration path.
Do not use it for new registrations.

## 4. RPC signatures

Current task-creation RPC:

```sql
public.create_task_atomic_v2(
  p_task_type            TEXT,
  p_item_name            TEXT,
  p_vehicle_required     TEXT,
  p_item_size            TEXT,
  p_pickup_location      TEXT,
  p_destination_location TEXT,
  p_license_plate        TEXT,
  p_assigned_driver_id   UUID    DEFAULT NULL,
  p_item_length_cm       NUMERIC DEFAULT NULL,
  p_item_width_cm        NUMERIC DEFAULT NULL,
  p_item_height_cm       NUMERIC DEFAULT NULL
) RETURNS public.tasks
```

- `SECURITY DEFINER`, explicit `search_path = public, pg_temp`.
- Authenticated-only; `PUBLIC` and `anon` have no `EXECUTE`.
- Raises `AUTH_REQUIRED`, `ADMIN_ONLY`, `ITEM_NAME_REQUIRED`,
  `LICENSE_PLATE_REQUIRED`, `DIMENSIONS_INCOMPLETE`, or `DIMENSIONS_INVALID`
  before inserting.
- Inserts the task plus `TASK_CREATED` history and, when assigned, `ASSIGNED`
  history in one transaction.
- Normalizes the plate with `upper(btrim(p_license_plate))`.

Legacy task-creation RPC, intentionally kept unchanged:

```sql
public.create_task_atomic(
  p_task_type            TEXT,
  p_vehicle_required     TEXT,
  p_item_size            TEXT,
  p_pickup_location      TEXT,
  p_destination_location TEXT,
  p_assigned_driver_id   UUID DEFAULT NULL
) RETURNS public.tasks
```

Status and assignment RPCs:

```sql
public.update_task_status_atomic(
  p_task_id       UUID,
  p_new_status    public.task_status,
  p_evidence_type TEXT DEFAULT NULL,
  p_file_path     TEXT DEFAULT NULL,
  p_reason        TEXT DEFAULT NULL
) RETURNS public.tasks

public.reject_task_atomic(
  p_task_id             UUID,
  p_reason              TEXT,
  p_suggested_driver_id UUID DEFAULT NULL
) RETURNS public.tasks

public.assign_task_atomic(
  p_task_id       UUID,
  p_new_driver_id UUID
) RETURNS public.tasks
```

The old six-argument
`update_task_status_atomic(UUID, task_status, task_action, TEXT, TEXT, TEXT)
RETURNS VOID` is deliberately dropped. It must not be recreated.

All four mutation RPCs are `SECURITY DEFINER`, authenticated-only, and return
the committed `public.tasks` row.

## 5. Preserved contracts

Do not change these while working on task vehicle information:

- **Task lifecycle:** `PENDING → ACCEPTED → ON_THE_WAY → PICKED_UP →
  COMPLETED`. Rejection returns the task to `PENDING` and records history.
- **Evidence:** `PICKED_UP` requires `PICKUP`; `COMPLETED` requires `DELIVERY`.
  Evidence is recorded in `task_evidence`, unique per `(task_id,
  evidence_type)`, and the bucket is private.
- **RLS:** direct `tasks` UPDATE is admin-only; `task_history` is
  server-written only; `task_evidence` is client-read-only; storage policies
  are scoped to the task folder.
- **FCM:** exactly two triggers on `tasks`
  (`on_task_created_notify`, `on_task_changed_notify`), async via pg_net,
  secret from `vault.decrypted_secrets`, and webhook failure never rolls back
  a task mutation.
- **Auth:** `handle_new_user()` uses `public.user_role` with an explicit
  `search_path`; new users default to `DRIVER`; `ADMIN` is honored only from
  `app_metadata`.

## 6. Read-only remote verification (Phase 1)

Verified with the project's anon/publishable key; no writes were made:

- `GET /rest/v1/tasks?select=item_name&limit=0` → HTTP 200
- `GET /rest/v1/tasks?select=license_plate&limit=0` → HTTP 200
- `GET /rest/v1/tasks?select=item_length_cm,item_width_cm,item_height_cm&limit=0` → HTTP 200
- `GET /rest/v1/drivers?select=license_plate&limit=0` → HTTP 200
- `GET /rest/v1/driver_profiles?select=license_plate&limit=0` → HTTP 200
- `POST /rest/v1/rpc/create_task_atomic_v2` with the exact parameter names →
  HTTP 401 / `42501 permission denied for function`, proving the function
  exists and anon is correctly denied.
- The same authenticated-only denial was confirmed for
  `create_task_atomic`, `update_task_status_atomic`, `reject_task_atomic`, and
  `assign_task_atomic`.
- The old six-argument `update_task_status_atomic` probe returns
  `PGRST202` (function not found), proving the legacy overload is gone.

`drivers.license_plate` nullability is confirmed by the atomic
`patch_task_vehicle_info.sql` transaction: the remote `create_task_atomic_v2`
exists, so the same committed transaction applied
`ALTER COLUMN license_plate DROP NOT NULL`.

## 7. Phase 1 decision

The existing `item_name`, dimension, task-plate and v2-RPC work is already
present end-to-end. **No new DDL, column, RPC or migration is required for
that work.** Do not recreate any of it.

Any future schema change still requires:

1. a reviewed SQL plan;
2. a verified database backup;
3. explicit approval before remote execution.
