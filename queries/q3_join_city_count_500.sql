PRAGMA cache_size = -8192;
SELECT users.city, COUNT(*)
FROM logs
JOIN users ON logs.user_id = users.user_id
WHERE logs.status_code = 500
GROUP BY users.city;
