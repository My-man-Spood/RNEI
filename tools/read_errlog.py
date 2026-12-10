"""Print RNEI's saved error log (RNEI_errlog) from the client's plugin storage.

Usage:  python tools/read_errlog.py
The game writes PersistentDB values to plugins/PluginData.db (SQLite); this
opens it read-only, so it's safe while the game is running.
"""
import os
import sqlite3

DB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "plugins", "PluginData.db")
con = sqlite3.connect("file:" + os.path.abspath(DB) + "?mode=ro", uri=True)
for key in ("RNEI_crumb_load", "RNEI_crumb_start", "RNEI_crumb_task", "RNEI_crumb_shutdown", "RNEI_errlog", "RNEI_probe", "RNEI_paramscan", "RNEI_debug"):
    row = con.execute("select Value from DataStore where PluginID='RNEI' and Key=?", (key,)).fetchone()
    value = row[0].rstrip(b"\x00").decode("utf-8", "replace") if row else "(none)"
    print(f"--- {key} ---\n{value or '(empty)'}\n")
