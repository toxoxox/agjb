# c:\Users\Earl\OneDrive\Documents\agjb\recon_db_server.py
# Local SQLite Recon Receiver & Query Server (Python 3 stdlib, 127.0.0.1:8765)
# Usage:
#   Start server: python recon_db_server.py
#   Query latest: python recon_db_server.py --query

import argparse
import json
import sqlite3
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
DB_PATH = BASE_DIR / "recon_db.sqlite"
LATEST_TXT = BASE_DIR / "latest_dump.txt"
HOST = "127.0.0.1"
PORT = 8765


def init_db(conn: sqlite3.Connection) -> None:
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts TEXT NOT NULL,
            place_id INTEGER,
            job_id TEXT,
            source TEXT NOT NULL,
            kind TEXT NOT NULL,
            payload TEXT NOT NULL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS remotes (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts TEXT NOT NULL,
            place_id INTEGER,
            remote_name TEXT NOT NULL,
            method TEXT NOT NULL,
            args_text TEXT,
            code TEXT
        )
        """
    )
    conn.commit()


def get_conn() -> sqlite3.Connection:
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    init_db(conn)
    return conn


class ReconHandler(BaseHTTPRequestHandler):
    def _send_json(self, status: int, body: dict) -> None:
        raw = json.dumps(body, ensure_ascii=False, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def log_message(self, format: str, *args) -> None:
        return  # quiet console; print structured lines on ingest

    def do_GET(self) -> None:
        conn = get_conn()
        try:
            if self.path == "/health":
                self._send_json(200, {"ok": True, "db": str(DB_PATH)})
                return

            if self.path == "/latest":
                row = conn.execute(
                    "SELECT id, ts, place_id, job_id, source, kind, payload FROM events ORDER BY id DESC LIMIT 1"
                ).fetchone()
                if not row:
                    self._send_json(200, {"ok": True, "latest": None})
                    return
                self._send_json(
                    200,
                    {
                        "ok": True,
                        "latest": {
                            "id": row[0],
                            "ts": row[1],
                            "place_id": row[2],
                            "job_id": row[3],
                            "source": row[4],
                            "kind": row[5],
                            "payload": row[6],
                        },
                    },
                )
                return

            if self.path == "/summary":
                counts = conn.execute(
                    "SELECT source, kind, COUNT(*) FROM events GROUP BY source, kind ORDER BY COUNT(*) DESC"
                ).fetchall()
                remotes = conn.execute(
                    "SELECT remote_name, method, COUNT(*) FROM remotes GROUP BY remote_name, method ORDER BY COUNT(*) DESC"
                ).fetchall()
                self._send_json(
                    200,
                    {
                        "ok": True,
                        "events": [{"source": r[0], "kind": r[1], "count": r[2]} for r in counts],
                        "remotes": [{"remote": r[0], "method": r[1], "count": r[2]} for r in remotes],
                    },
                )
                return

            clean_path = self.path.split("?", 1)[0].lstrip("/")
            if clean_path.endswith(".lua") and "/" not in clean_path and "\\" not in clean_path:
                target = BASE_DIR / clean_path
                if target.is_file():
                    raw = target.read_bytes()
                    self.send_response(200)
                    self.send_header("Content-Type", "text/plain; charset=utf-8")
                    self.send_header("Cache-Control", "no-store")
                    self.send_header("Content-Length", str(len(raw)))
                    self.end_headers()
                    self.wfile.write(raw)
                    return

            self._send_json(404, {"ok": False, "error": "not found"})
        finally:
            conn.close()

    def do_POST(self) -> None:
        if self.path != "/ingest":
            self._send_json(404, {"ok": False, "error": "not found"})
            return

        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8", errors="replace")
        try:
            data = json.loads(raw)
        except json.JSONDecodeError:
            data = {"source": "raw", "kind": "text", "payload": raw}

        ts = datetime.now(timezone.utc).isoformat()
        place_id = data.get("place_id")
        job_id = data.get("job_id")
        source = str(data.get("source", "unknown"))
        kind = str(data.get("kind", "dump"))
        payload = data.get("payload", "")
        if not isinstance(payload, str):
            payload = json.dumps(payload, ensure_ascii=False, indent=2)

        conn = get_conn()
        try:
            if kind == "remote_batch" and isinstance(data.get("remotes"), list):
                for item in data["remotes"]:
                    conn.execute(
                        "INSERT INTO remotes (ts, place_id, remote_name, method, args_text, code) VALUES (?, ?, ?, ?, ?, ?)",
                        (
                            ts,
                            place_id,
                            str(item.get("remote", "")),
                            str(item.get("method", "")),
                            str(item.get("args", "")),
                            str(item.get("code", "")),
                        ),
                    )
            cur = conn.execute(
                "INSERT INTO events (ts, place_id, job_id, source, kind, payload) VALUES (?, ?, ?, ?, ?, ?)",
                (ts, place_id, job_id, source, kind, payload),
            )
            conn.commit()
            row_id = cur.lastrowid
        finally:
            conn.close()

        LATEST_TXT.write_text(
            f"# Latest Ingest #{row_id} | {ts} | source={source} | kind={kind} | place_id={place_id}\n\n{payload}\n",
            encoding="utf-8",
        )
        print(f"[ingest #{row_id}] source={source} kind={kind} bytes={len(payload)}")
        self._send_json(200, {"ok": True, "id": row_id})


def print_query() -> None:
    conn = get_conn()
    try:
        ev_count = conn.execute("SELECT COUNT(*) FROM events").fetchone()[0]
        rm_count = conn.execute("SELECT COUNT(*) FROM remotes").fetchone()[0]
        print(f"DB: {DB_PATH} | events={ev_count} | remotes={rm_count}")
        rows = conn.execute(
            "SELECT id, ts, source, kind, length(payload) FROM events ORDER BY id DESC LIMIT 10"
        ).fetchall()
        for r in rows:
            print(f"  #{r[0]} [{r[1]}] {r[2]}/{r[3]} ({r[4]} chars)")
    finally:
        conn.close()


def main() -> None:
    parser = argparse.ArgumentParser(description="Local SQLite Recon Receiver")
    parser.add_argument("--query", action="store_true", help="Print DB summary and exit")
    args = parser.parse_args()

    if args.query:
        print_query()
        return

    conn = get_conn()
    conn.close()
    server = ThreadingHTTPServer((HOST, PORT), ReconHandler)
    print(f"[recon_db_server] Listening on http://{HOST}:{PORT} -> {DB_PATH}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[recon_db_server] Stopped.")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
