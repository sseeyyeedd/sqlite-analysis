PRAGMA cache_size = -8192;
BEGIN;

UPDATE logs
SET status_code = 200
WHERE status_code BETWEEN 50 AND 450
  AND status_code <> 200;

SELECT changes() AS updated_rows;

ROLLBACK;
