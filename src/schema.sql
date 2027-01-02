CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
-- Older profiles stored their optional agent in search.provider.
INSERT OR IGNORE INTO settings(key,value)
  SELECT 'search.agent',value FROM settings WHERE key='search.provider' AND value!='duckduckgo';
DELETE FROM settings WHERE key='search.provider';
CREATE TABLE IF NOT EXISTS windows (
  id TEXT PRIMARY KEY, position INTEGER NOT NULL, selected_tab_id TEXT, frame TEXT,
  popup INTEGER NOT NULL DEFAULT 0 CHECK(popup IN (0,1))
);
-- A tab opened from another (a link, a script's window.open) keeps that tab as
-- its source; trails nest it under the source, and collapsed folds the trail.
-- color names the tint the user gave the tab; its trail shows it too.
CREATE TABLE IF NOT EXISTS tabs (
  id TEXT PRIMARY KEY, window_id TEXT NOT NULL REFERENCES windows(id) ON DELETE CASCADE,
  position INTEGER NOT NULL, kind TEXT NOT NULL, url TEXT, title TEXT NOT NULL,
  source_tab_id TEXT REFERENCES tabs(id) ON DELETE SET NULL,
  collapsed INTEGER NOT NULL DEFAULT 0 CHECK(collapsed IN (0,1)),
  color TEXT
);
CREATE INDEX IF NOT EXISTS tabs_by_url ON tabs(url);
CREATE INDEX IF NOT EXISTS tabs_by_window ON tabs(window_id, position);
CREATE TABLE IF NOT EXISTS tab_focus (
  tab_id TEXT PRIMARY KEY REFERENCES tabs(id) ON DELETE CASCADE,
  window_id TEXT NOT NULL REFERENCES windows(id) ON DELETE CASCADE,
  sequence INTEGER NOT NULL, last_active_at REAL NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS closed_tabs (
  sequence INTEGER PRIMARY KEY, kind TEXT NOT NULL, url TEXT, title TEXT NOT NULL,
  closed_at REAL NOT NULL DEFAULT 0, color TEXT
);
CREATE TABLE IF NOT EXISTS closed_windows (
  sequence INTEGER PRIMARY KEY, frame TEXT, selected_tab_id TEXT,
  closed_at REAL NOT NULL, popup INTEGER NOT NULL DEFAULT 0 CHECK(popup IN (0,1))
);
CREATE TABLE IF NOT EXISTS closed_window_tabs (
  window_sequence INTEGER NOT NULL REFERENCES closed_windows(sequence) ON DELETE CASCADE,
  id TEXT NOT NULL, position INTEGER NOT NULL, kind TEXT NOT NULL, url TEXT,
  title TEXT NOT NULL, source_tab_id TEXT,
  collapsed INTEGER NOT NULL DEFAULT 0 CHECK(collapsed IN (0,1)), color TEXT,
  PRIMARY KEY(window_sequence,id)
);
CREATE TABLE IF NOT EXISTS permission_sites (origin TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS permission_overrides (
  origin TEXT NOT NULL REFERENCES permission_sites(origin) ON DELETE CASCADE,
  kind TEXT NOT NULL, decision TEXT NOT NULL, PRIMARY KEY(origin, kind)
);
CREATE TABLE IF NOT EXISTS downloads (
  id TEXT PRIMARY KEY, source TEXT, destination TEXT, name TEXT NOT NULL,
  status TEXT NOT NULL, started_at REAL NOT NULL, received_bytes INTEGER NOT NULL DEFAULT 0,
  total_bytes INTEGER NOT NULL DEFAULT 0, fraction REAL NOT NULL DEFAULT 0,
  error TEXT, resume_data BLOB
);
CREATE TABLE IF NOT EXISTS visits (
  id INTEGER PRIMARY KEY AUTOINCREMENT, url TEXT NOT NULL, title TEXT NOT NULL, visited_at REAL NOT NULL,
  tab_id TEXT, source_visit_id INTEGER REFERENCES visits(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS visits_by_date ON visits(visited_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS visits_palette_latest ON visits(url, visited_at DESC, id DESC);
CREATE TABLE IF NOT EXISTS visit_links (
  visit_id INTEGER NOT NULL REFERENCES visits(id) ON DELETE CASCADE,
  url TEXT NOT NULL, PRIMARY KEY(visit_id, url)
);
-- A link optionally belongs to a group; groups are top level and hold links.
-- Deleting a group deletes its links. A URL is bookmarked at most once.
CREATE TABLE IF NOT EXISTS bookmarks (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  type TEXT NOT NULL CHECK(type IN ('link','group')),
  parent_id INTEGER REFERENCES bookmarks(id) ON DELETE CASCADE,
  title TEXT NOT NULL, url TEXT, created_at REAL NOT NULL,
  CHECK((type='link')=(url IS NOT NULL)),
  CHECK(type='link' OR parent_id IS NULL)
);
CREATE UNIQUE INDEX IF NOT EXISTS bookmarks_by_url ON bookmarks(url);
CREATE INDEX IF NOT EXISTS bookmarks_by_parent ON bookmarks(parent_id);
CREATE TABLE IF NOT EXISTS commands (
  id TEXT PRIMARY KEY, title TEXT NOT NULL, shortcut TEXT NOT NULL, symbol TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS filters (name TEXT PRIMARY KEY, source TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS site_zoom (origin TEXT PRIMARY KEY, level REAL NOT NULL CHECK(level BETWEEN 0.5 AND 3));
CREATE TABLE IF NOT EXISTS link_preferences (
  scope TEXT PRIMARY KEY, bundle_id TEXT NOT NULL, app_name TEXT NOT NULL,
  decision TEXT NOT NULL CHECK(decision IN ('open', 'browser')), sample_url TEXT NOT NULL
);
-- Sites allowed to open a URL scheme in an app without asking. A NULL bundle
-- follows the system's default app for the scheme.
CREATE TABLE IF NOT EXISTS app_link_sites (
  origin TEXT NOT NULL, scheme TEXT NOT NULL, bundle_id TEXT,
  PRIMARY KEY(origin, scheme)
);


-- Historical identities survive deletion of the live tab row.
CREATE TABLE IF NOT EXISTS tab_history (
  id TEXT PRIMARY KEY, opened_at REAL, closed_at REAL
);
INSERT OR IGNORE INTO tab_history(id) SELECT id FROM tabs;
CREATE TRIGGER IF NOT EXISTS tab_history_open AFTER INSERT ON tabs BEGIN
  INSERT INTO tab_history(id,opened_at) VALUES (NEW.id,unixepoch('subsec'))
    ON CONFLICT(id) DO UPDATE SET closed_at=NULL;
END;
CREATE TRIGGER IF NOT EXISTS tab_history_close AFTER DELETE ON tabs BEGIN
  UPDATE tab_history SET closed_at=unixepoch('subsec') WHERE id=OLD.id;
END;
CREATE TABLE IF NOT EXISTS pending_visit_sources (
  tab_id TEXT PRIMARY KEY REFERENCES tabs(id) ON DELETE CASCADE,
  source_visit_id INTEGER REFERENCES visits(id) ON DELETE SET NULL
);
CREATE TABLE IF NOT EXISTS visit_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL,
  visit_id INTEGER NOT NULL REFERENCES visits(id) ON DELETE CASCADE,
  timestamp REAL NOT NULL,
  monotonic_at REAL NOT NULL,
  type TEXT NOT NULL CHECK(type IN ('focus','blur')),
  reason TEXT CHECK(reason IN ('tab_switch','window_switch','app_background','idle','navigation','close','quit','sleep','session_inactive')),
  CHECK((type='focus' AND reason IS NULL) OR (type='blur' AND reason IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS visit_events_by_visit ON visit_events(visit_id,session_id,id);
