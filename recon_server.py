# c:\Users\Earl\OneDrive\Documents\agjb\recon_server.py
# Local Recon Ingest Server + SQLite DB + Auto Markdown Exporter (Python 3 stdlib, Windows x64)
# Usage:
#   python recon_server.py
#   Listens on http://127.0.0.1:8765/ingest (POST JSON) and /health (GET)
#   Stores merged game recon in recon.db and exports games/<PlaceId>_<GameName>.md

import datetime
import hashlib
import json
import re
import sqlite3
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HOST = "127.0.0.1"
PORT = 8765
BASE_DIR = Path(__file__).resolve().parent
DB_PATH = BASE_DIR / "recon.db"
GAMES_DIR = BASE_DIR / "games"
GAMES_DIR.mkdir(parents=True, exist_ok=True)


def utc_now() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")


def slugify(name: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9]+", "_", (name or "UnknownGame").strip()).strip("_")
    return (cleaned[:48] or "UnknownGame")


def init_db() -> sqlite3.Connection:
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS games (
            place_id INTEGER PRIMARY KEY,
            game_id INTEGER,
            name TEXT,
            first_seen TEXT,
            last_seen TEXT,
            executor TEXT
        );

        CREATE TABLE IF NOT EXISTS snapshots (
            place_id INTEGER PRIMARY KEY,
            remotes_json TEXT,
            entities_json TEXT,
            interactables_json TEXT,
            attributes_json TEXT,
            scripts_json TEXT,
            updated_at TEXT
        );

        CREATE TABLE IF NOT EXISTS captured_calls (
            place_id INTEGER,
            sig_hash TEXT,
            direction TEXT,
            method TEXT,
            remote_path TEXT,
            caller TEXT,
            args_lua TEXT,
            replay_code TEXT,
            hit_count INTEGER DEFAULT 1,
            first_seen TEXT,
            last_seen TEXT,
            PRIMARY KEY (place_id, sig_hash)
        );

        CREATE TABLE IF NOT EXISTS raw_dumps (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts TEXT NOT NULL,
            place_id INTEGER,
            job_id TEXT,
            source TEXT,
            kind TEXT,
            payload TEXT NOT NULL
        );
        """
    )
    conn.commit()
    return conn


DB = init_db()


def merge_list_unique(old_list, new_list):
    seen = set()
    out = []
    for item in (old_list or []) + (new_list or []):
        key = json.dumps(item, sort_keys=True, ensure_ascii=False)
        if key not in seen:
            seen.add(key)
            out.append(item)
    return out


def ingest_payload(payload: dict) -> dict:
    now = utc_now()
    place_id = int(payload.get("placeId") or payload.get("place_id") or 0)
    game_id = int(payload.get("gameId") or payload.get("game_id") or 0)
    game_name = str(payload.get("gameName") or payload.get("name") or f"Place_{place_id}")
    executor = str(payload.get("executor") or payload.get("source") or "Unknown")

    cur = DB.cursor()
    raw_text = payload.get("payload")
    if isinstance(raw_text, str) and raw_text.strip():
        cur.execute(
            """
            INSERT INTO raw_dumps (ts, place_id, job_id, source, kind, payload)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            (
                now,
                place_id,
                str(payload.get("job_id") or payload.get("jobId") or ""),
                str(payload.get("source") or "universal_recon"),
                str(payload.get("kind") or "raw"),
                raw_text,
            ),
        )
        DB.commit()
        out_file = GAMES_DIR / f"{place_id}_raw_recon.txt"
        (BASE_DIR / "latest_dump.txt").write_text(raw_text, encoding="utf-8")
        out_file.write_text(raw_text, encoding="utf-8")
        return {
            "ok": True,
            "placeId": place_id,
            "gameName": game_name,
            "newUniqueCalls": 0,
            "exported": str(out_file),
            "saved_raw": True,
            "chars": len(raw_text),
        }
    cur.execute(
        """
        INSERT INTO games (place_id, game_id, name, first_seen, last_seen, executor)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(place_id) DO UPDATE SET
            game_id = excluded.game_id,
            name = excluded.name,
            last_seen = excluded.last_seen,
            executor = excluded.executor
        """,
        (place_id, game_id, game_name, now, now, executor),
    )

    row = cur.execute(
        "SELECT remotes_json, entities_json, interactables_json, attributes_json, scripts_json FROM snapshots WHERE place_id = ?",
        (place_id,),
    ).fetchone()

    old_remotes = json.loads(row[0]) if row and row[0] else []
    old_entities = json.loads(row[1]) if row and row[1] else []
    old_interactables = json.loads(row[2]) if row and row[2] else {}
    old_attributes = json.loads(row[3]) if row and row[3] else {}
    old_scripts = json.loads(row[4]) if row and row[4] else []

    merged_remotes = merge_list_unique(old_remotes, payload.get("remotes") or [])
    merged_entities = merge_list_unique(old_entities, payload.get("entities") or [])

    new_inter = payload.get("interactables") or {}
    merged_interactables = {
        "prompts": merge_list_unique(old_interactables.get("prompts"), new_inter.get("prompts")),
        "clicks": merge_list_unique(old_interactables.get("clicks"), new_inter.get("clicks")),
        "touches": merge_list_unique(old_interactables.get("touches"), new_inter.get("touches")),
    }

    merged_attributes = dict(old_attributes)
    for k, v in (payload.get("attributes") or {}).items():
        merged_attributes[k] = v

    merged_scripts = merge_list_unique(old_scripts, payload.get("scripts") or [])

    cur.execute(
        """
        INSERT INTO snapshots (place_id, remotes_json, entities_json, interactables_json, attributes_json, scripts_json, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(place_id) DO UPDATE SET
            remotes_json = excluded.remotes_json,
            entities_json = excluded.entities_json,
            interactables_json = excluded.interactables_json,
            attributes_json = excluded.attributes_json,
            scripts_json = excluded.scripts_json,
            updated_at = excluded.updated_at
        """,
        (
            place_id,
            json.dumps(merged_remotes, ensure_ascii=False),
            json.dumps(merged_entities, ensure_ascii=False),
            json.dumps(merged_interactables, ensure_ascii=False),
            json.dumps(merged_attributes, ensure_ascii=False),
            json.dumps(merged_scripts, ensure_ascii=False),
            now,
        ),
    )

    new_calls = 0
    for call in payload.get("calls") or []:
        direction = str(call.get("direction") or "OUT")
        method = str(call.get("method") or "FireServer")
        remote_path = str(call.get("remote") or "")
        caller = str(call.get("caller") or "unknown")
        args_lua = str(call.get("args") or "")
        replay_code = str(call.get("replay") or "")
        count = int(call.get("count") or 1)

        sig_raw = f"{direction}|{method}|{remote_path}|{args_lua}"
        sig_hash = hashlib.sha1(sig_raw.encode("utf-8", errors="ignore")).hexdigest()

        existing = cur.execute(
            "SELECT hit_count FROM captured_calls WHERE place_id = ? AND sig_hash = ?",
            (place_id, sig_hash),
        ).fetchone()
        if existing:
            cur.execute(
                """
                UPDATE captured_calls
                SET hit_count = hit_count + ?, last_seen = ?, caller = ?
                WHERE place_id = ? AND sig_hash = ?
                """,
                (count, now, caller, place_id, sig_hash),
            )
        else:
            new_calls += 1
            cur.execute(
                """
                INSERT INTO captured_calls
                (place_id, sig_hash, direction, method, remote_path, caller, args_lua, replay_code, hit_count, first_seen, last_seen)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (place_id, sig_hash, direction, method, remote_path, caller, args_lua, replay_code, count, now, now),
            )

    DB.commit()
    md_path = export_game_markdown(place_id, game_name)
    return {
        "ok": True,
        "placeId": place_id,
        "gameName": game_name,
        "newUniqueCalls": new_calls,
        "exported": str(md_path),
    }


def export_game_markdown(place_id: int, game_name: str) -> Path:
    cur = DB.cursor()
    game_row = cur.execute(
        "SELECT place_id, game_id, name, first_seen, last_seen, executor FROM games WHERE place_id = ?",
        (place_id,),
    ).fetchone()
    snap_row = cur.execute(
        "SELECT remotes_json, entities_json, interactables_json, attributes_json, scripts_json, updated_at FROM snapshots WHERE place_id = ?",
        (place_id,),
    ).fetchone()
    call_rows = cur.execute(
        """
        SELECT direction, method, remote_path, caller, args_lua, replay_code, hit_count, last_seen
        FROM captured_calls
        WHERE place_id = ?
        ORDER BY direction DESC, hit_count DESC, remote_path ASC
        """,
        (place_id,),
    ).fetchall()

    remotes = json.loads(snap_row[0]) if snap_row and snap_row[0] else []
    entities = json.loads(snap_row[1]) if snap_row and snap_row[1] else []
    interactables = json.loads(snap_row[2]) if snap_row and snap_row[2] else {}
    attributes = json.loads(snap_row[3]) if snap_row and snap_row[3] else {}
    scripts = json.loads(snap_row[4]) if snap_row and snap_row[4] else []

    lines = [
        f"# {game_row[2]} (`PlaceId: {place_id}`)",
        "",
        f"- **GameId:** `{game_row[1]}`",
        f"- **Executor:** `{game_row[5]}`",
        f"- **First Seen:** `{game_row[3]}`",
        f"- **Last Updated:** `{game_row[4]}`",
        "",
        "## 1. Remotes Discovered",
        "",
    ]

    if remotes:
        for r in remotes:
            lines.append(f"- `[{r.get('class', 'Remote')}]` `{r.get('path', '')}`")
    else:
        lines.append("- None recorded yet.")

    lines += ["", "## 2. Workspace Entity Folders", ""]
    if entities:
        for e in entities:
            lines.append(
                f"- `{e.get('folder', '')}` — count: `{e.get('count', 0)}`, sample: `{e.get('sample', '')}`"
            )
    else:
        lines.append("- None recorded yet.")

    lines += ["", "## 3. Interactables (Prompts / Clicks / Touches)", ""]
    for label, key in [("ProximityPrompts", "prompts"), ("ClickDetectors", "clicks"), ("TouchTransmitters", "touches")]:
        items = interactables.get(key) or []
        lines.append(f"### {label} ({len(items)})")
        if items:
            for it in items[:40]:
                lines.append(f"- `{it}`")
            if len(items) > 40:
                lines.append(f"- ... ({len(items) - 40} more)")
        else:
            lines.append("- None")
        lines.append("")

    if attributes:
        lines += ["## 4. LocalPlayer / Character Attributes", "", "```json", json.dumps(attributes, indent=2), "```", ""]

    lines += ["## 5. Captured Remote Traffic (Deduplicated)", ""]
    if call_rows:
        for direction, method, remote_path, caller, args_lua, replay_code, hit_count, last_seen in call_rows:
            lines.append(f"### `[{direction}]` `{method}` — `{remote_path}` (x{hit_count})")
            lines.append(f"- **Caller:** `{caller}` | **Last Seen:** `{last_seen}`")
            if replay_code:
                lines += ["```lua", replay_code, "```"]
            elif args_lua:
                lines += ["```lua", args_lua, "```"]
            lines.append("")
    else:
        lines.append("- No remote calls captured yet.")

    if scripts:
        lines += ["## 6. Caller Script Constants / Snapshots", ""]
        for sc in scripts:
            lines.append(f"### `{sc.get('path', 'unknown')}`")
            if sc.get("constants"):
                lines += ["```json", json.dumps(sc["constants"][:80], indent=2), "```"]
            lines.append("")

    filename = f"{place_id}_{slugify(game_name)}.md"
    out_path = GAMES_DIR / filename
    out_path.write_text("\n".join(lines), encoding="utf-8")
    return out_path


class ReconHandler(BaseHTTPRequestHandler):
    def _send_json(self, code: int, body: dict):
        raw = json.dumps(body, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        if self.path == "/health":
            self._send_json(200, {"ok": True, "db": str(DB_PATH), "gamesDir": str(GAMES_DIR)})
            return
        if self.path == "/scripts":
            files = sorted(p.name for p in BASE_DIR.glob("*.lua"))
            self._send_json(200, {"ok": True, "scripts": files})
            return
        if self.path.startswith("/script/"):
            name = self.path[len("/script/"):].split("?", 1)[0].strip()
            if not name.endswith(".lua") or "/" in name or "\\" in name or ".." in name:
                self._send_json(400, {"ok": False, "error": "invalid script name"})
                return
            target = (BASE_DIR / name).resolve()
            if target.parent != BASE_DIR or not target.is_file():
                self._send_json(404, {"ok": False, "error": "script not found"})
                return
            raw = target.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(raw)
            print(f"[SERVE] {name} ({len(raw)} bytes)")
            return
        self._send_json(404, {"ok": False, "error": "not found"})

    def do_POST(self):
        if self.path != "/ingest":
            self._send_json(404, {"ok": False, "error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length") or 0)
            raw = self.rfile.read(length)
            payload = json.loads(raw.decode("utf-8", errors="replace"))
            result = ingest_payload(payload)
            print(
                f"[RECON] PlaceId={result['placeId']} ({result['gameName']}) "
                f"+{result['newUniqueCalls']} new calls -> {Path(result['exported']).name}"
            )
            self._send_json(200, result)
        except Exception as exc:
            print(f"[RECON ERROR] {exc}")
            self._send_json(500, {"ok": False, "error": str(exc)})

    def log_message(self, format, *args):
        # Suppress noisy default HTTP access logs
        return


if __name__ == "__main__":
    server = ThreadingHTTPServer((HOST, PORT), ReconHandler)
    print(f"[RECON SERVER] Listening on http://{HOST}:{PORT}/ingest")
    print(f"[RECON SERVER] SQLite DB: {DB_PATH}")
    print(f"[RECON SERVER] Exports:   {GAMES_DIR}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[RECON SERVER] Stopped.")
