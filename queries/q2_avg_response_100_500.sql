PRAGMA cache_size = -8192;
SELECT AVG(response_time) FROM logs WHERE response_time BETWEEN 100 AND 500;
