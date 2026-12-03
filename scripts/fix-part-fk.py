#!/usr/bin/env python3
"""Remove the part -> message foreign key that races on retry.

opencode 1.19.5 can write a `part` row before its parent `message` is committed
on another connection, so SQLite rejects it with "FOREIGN KEY constraint failed"
and the step aborts. The FK buys us nothing here (parts already carry their own
session_id and are always written after their message exists), so rebuild the
`part` table without it and re-add the delete cascade as a trigger.

Idempotent: exits immediately when the FK is already gone. Safe to run before
every launch; never fatal.
"""

from __future__ import annotations

import os
import sqlite3
import sys

COLUMNS = "id, message_id, session_id, time_created, time_updated, data"


def candidate_paths() -> list[str]:
    home = os.path.expanduser("~")
    share = os.path.join(home, ".local", "share", "opencode")
    return [
        os.path.join(share, "opencode-v1.db"),
        os.path.join(share, "opencode.db"),
    ]


def pick_db(argv: list[str]) -> str | None:
    if len(argv) > 1 and argv[1]:
        return argv[1] if os.path.exists(argv[1]) else None
    for path in candidate_paths():
        if os.path.exists(path):
            return path
    return None


def has_part_fk(db: sqlite3.Connection) -> bool:
    try:
        return bool(db.execute("pragma foreign_key_list(part)").fetchall())
    except sqlite3.DatabaseError:
        return False


def fix(db_path: str) -> None:
    db = sqlite3.connect(db_path, timeout=20)
    try:
        db.execute("pragma busy_timeout=20000")
        if not has_part_fk(db):
            return
        rows = db.execute("select count(*) from part").fetchone()[0]
        db.execute("pragma foreign_keys=off")
        db.execute("begin immediate")
        db.execute(
            """create table `part_new` (
              `id` text primary key,
              `message_id` text not null,
              `session_id` text not null,
              `time_created` integer not null,
              `time_updated` integer not null,
              `data` text not null
            )"""
        )
        db.execute(f"insert into part_new select {COLUMNS} from part")
        db.execute("drop table part")
        db.execute("alter table part_new rename to part")
        db.execute("create index `part_message_id_id_idx` on `part` (`message_id`,`id`)")
        db.execute("create index `part_session_idx` on `part` (`session_id`)")
        db.execute(
            """create trigger if not exists trg_part_message_delete
            after delete on message begin
              delete from part where message_id = old.id;
            end"""
        )
        db.execute("commit")
        after = db.execute("select count(*) from part").fetchone()[0]
        print(f"[fix-part-fk] rebuilt part without FK ({rows} -> {after} rows)")
    except Exception as exc:  # noqa: BLE001 - never block the launcher
        try:
            db.execute("rollback")
        except sqlite3.DatabaseError:
            pass
        print(f"[fix-part-fk] skipped: {exc}", file=sys.stderr)
    finally:
        db.close()


def main() -> int:
    db_path = pick_db(sys.argv)
    if not db_path:
        return 0
    fix(db_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
