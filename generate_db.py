import sqlite3
import random
import string
import time
import os

DB_NAME = "test.db"

NUM_USERS = 100_000
NUM_LOGS = 1_000_000
BATCH_SIZE = 10_000

random.seed(42)

def random_url():
    paths = [
        "/login",
        "/api/order",
        "/api/payment",
        "/search",
        "/profile",
        "/logout",
        "/dashboard",
        "/api/security/event"
    ]
    return random.choice(paths) + "?q=" + ''.join(random.choices(string.ascii_lowercase, k=8))

def random_payload(size=128):
    return ''.join(random.choices(string.ascii_letters + string.digits, k=size))

if os.path.exists(DB_NAME):
    os.remove(DB_NAME)

conn = sqlite3.connect(DB_NAME)
cur = conn.cursor()

cur.execute("PRAGMA journal_mode = OFF")
cur.execute("PRAGMA synchronous = OFF")
cur.execute("PRAGMA temp_store = MEMORY")

cur.execute("""
CREATE TABLE users (
    user_id INTEGER PRIMARY KEY,
    city INTEGER,
    age INTEGER
)
""")

cur.execute("""
CREATE TABLE logs (
    id INTEGER PRIMARY KEY,
    user_id INTEGER,
    status_code INTEGER,
    response_time INTEGER,
    url TEXT,
    payload TEXT
)
""")

print("[+] Inserting users...")

users = []
for user_id in range(1, NUM_USERS + 1):
    city = random.randint(1, 50)
    age = random.randint(18, 70)
    users.append((user_id, city, age))

cur.executemany("INSERT INTO users VALUES (?, ?, ?)", users)
conn.commit()

print("[+] Inserting logs...")

status_codes = [200, 200, 200, 200, 200, 301, 302, 400, 403, 404, 500, 503]

start = time.time()
batch = []

for i in range(1, NUM_LOGS + 1):
    row = (
        i,
        random.randint(1, NUM_USERS),
        random.choice(status_codes),
        random.randint(10, 3000),
        random_url(),
        random_payload(128)
    )
    batch.append(row)

    if len(batch) >= BATCH_SIZE:
        cur.executemany("INSERT INTO logs VALUES (?, ?, ?, ?, ?, ?)", batch)
        conn.commit()
        batch.clear()
        print(f"Inserted {i} logs")

if batch:
    cur.executemany("INSERT INTO logs VALUES (?, ?, ?, ?, ?, ?)", batch)
    conn.commit()

print("[+] Running ANALYZE...")
cur.execute("ANALYZE")
conn.commit()

conn.close()

print(f"[+] Database generated in {time.time() - start:.2f} seconds")
print(f"[+] Output database: {DB_NAME}")
