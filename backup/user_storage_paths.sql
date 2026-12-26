-- Active Storage Disk-service paths (key[0..1]/key[2..3]/key) for every upload
-- attached to records in one user's projects, originals plus their tracked
-- variants. backup.sh --deep with AUTOFAUNA_SYNC_USER_EMAIL feeds this to
-- rsync --files-from, to copy only that user's uploads into dev.
--
-- Usage: psql -At -v email=<app login email> -f backup/user_storage_paths.sql
--
-- Variants must be included: track_variants is on, so the dump carries
-- active_storage_variant_records rows, and Rails serves a tracked variant
-- without regenerating it (a missing file renders as a blank image).
--
-- Every attachable model, scoped to the user's projects (projects.owner_id):
-- Plant (:custom_image, PlantGraphics), PlantPhoto, Location and Tank
-- (:picture, HasPicture). Add new attachable models here or their uploads
-- won't sync.

-- Snapshots older than the photo history migration have no plant_photos table,
-- and naming a missing table is an error even in a branch that never runs.
SELECT to_regclass('plant_photos') IS NOT NULL AS has_plant_photos \gset
\if :has_plant_photos
  \set plant_photo_rows 'SELECT id, plant_id FROM plant_photos'
\else
  \set plant_photo_rows 'SELECT NULL::bigint AS id, NULL::bigint AS plant_id WHERE false'
\endif

WITH user_projects AS (
  SELECT p.id FROM projects p JOIN users u ON u.id = p.owner_id
  WHERE u.email = :'email'
),
originals AS (
  SELECT a.blob_id FROM active_storage_attachments a
  WHERE (a.record_type = 'Plant'
         AND a.record_id IN (SELECT id FROM plants WHERE project_id IN (SELECT id FROM user_projects)))
     OR (a.record_type = 'PlantPhoto'
         AND a.record_id IN (SELECT pp.id FROM (:plant_photo_rows) pp JOIN plants p ON p.id = pp.plant_id
                             WHERE p.project_id IN (SELECT id FROM user_projects)))
     OR (a.record_type = 'Location'
         AND a.record_id IN (SELECT id FROM locations WHERE project_id IN (SELECT id FROM user_projects)))
     OR (a.record_type = 'Tank'
         AND a.record_id IN (SELECT id FROM tanks WHERE project_id IN (SELECT id FROM user_projects)))
),
variants AS (
  SELECT a.blob_id FROM active_storage_attachments a
  JOIN active_storage_variant_records v ON v.id = a.record_id
  WHERE a.record_type = 'ActiveStorage::VariantRecord'
    AND v.blob_id IN (SELECT blob_id FROM originals)
)
SELECT substr(b.key, 1, 2) || '/' || substr(b.key, 3, 2) || '/' || b.key
FROM active_storage_blobs b
WHERE b.id IN (SELECT blob_id FROM originals UNION SELECT blob_id FROM variants)
ORDER BY 1;
