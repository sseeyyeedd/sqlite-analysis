PRAGMA cache_size = -8192;
SELECT COUNT(*) FROM logs WHERE payload LIKE '%abc%';
