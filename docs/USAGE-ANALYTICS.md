# Usage analytics (Deep Analytics)

This doc is for anyone maintaining the Goreto app or admin panel. It covers where the usage data comes from, how it is stored, and what the admin page shows.

## What is collected

App builds from 1.0.5+10 include `lib/services/usage_tracker.dart`, which sends a heartbeat to `api/v1/usage.php`:

- **Every 60 seconds** while the app is in the foreground, plus once more when it goes to the background (`final: 1`).
- **What a heartbeat contains:** a session id, platform, app version, the seconds spent on each screen since the last heartbeat, and how many times each screen was opened.
- **When a new session starts:** when the app comes back after more than 30 minutes in the background.
- **How screens are named:**
  - pushed pages use their widget type, for example `ChatScreen`
  - the home tabs report as `Home: Home feed`, `Home: Reels`, `Home: Matches`, `Home: Chats` and `Home: Profile`
  - dialogs and bottom sheets don't count as screens
- **Not collected:** message, post or comment content. Only time and screen names are sent.
- **If the app is offline:** the heartbeat stays on the phone and is retried. The backlog is capped at 15 minutes, and the server applies the same cap to each heartbeat.

## Storage

All timestamps are UTC. `day` and `hour` are Nepal time (Asia/Kathmandu).

```sql
CREATE TABLE IF NOT EXISTS app_sessions (
  user_id INT NOT NULL, session_id VARCHAR(40) NOT NULL,
  platform VARCHAR(12) NOT NULL DEFAULT '', app_version VARCHAR(20) NOT NULL DEFAULT '',
  started_at DATETIME NOT NULL, last_seen_at DATETIME NOT NULL,
  ended_at DATETIME NULL,            -- set when the app went to background
  active_sec INT NOT NULL DEFAULT 0, screen_views INT NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, session_id), KEY idx_as_started (started_at), KEY idx_as_last (last_seen_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS app_screen_daily (
  day DATE NOT NULL, user_id INT NOT NULL, screen VARCHAR(64) NOT NULL,
  seconds INT NOT NULL DEFAULT 0, views INT NOT NULL DEFAULT 0,
  PRIMARY KEY (day, user_id, screen), KEY idx_asd_user (user_id, day)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS app_active_hourly (
  day DATE NOT NULL, hour TINYINT NOT NULL, user_id INT NOT NULL, seconds INT NOT NULL DEFAULT 0,
  PRIMARY KEY (day, hour, user_id), KEY idx_aah_user (user_id, day)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
```

These tables were created on production on 2026-11-28.

## Admin page

The page is `admin/usage_analytics.php` (sidebar: Overview → Deep Analytics). It offers ranges of 7, 14, 30 and 90 days.

**How the numbers are counted**

- **Active users:** a user counts as active on a day if they did any of these:
  - sent a heartbeat
  - did anything recorded in the action tables (posts, likes, comments, messages, calls, gifts, follows, proposals, profile views, post views or story views)
  - used the API that day (`user_auth_tokens.last_used_at`)

  Because the action tables go back in time, the active-user numbers are exact even for dates before tracking started.
- **Time in app, sessions, screens, busiest hours and devices:** these come only from heartbeats, so they cover builds with the tracker.
- **Online now:** a session with a heartbeat in the last 150 seconds that has not been marked ended.

**What the page shows**

- **Overview:**
  - Summary tiles: online now, DAU / WAU / MAU and stickiness, time in app, average per user, sessions and signups.
  - Charts: active users per day, time per day, average time per user, time per screen, an hour × weekday heatmap, and the trend for each action.
  - Retention: whether new users came back after 1, 7 and 30 days.
  - Devices and app versions, and the most active users.
- **One user (`?user=ID`):**
  - Time per day, hour-of-day pattern and screens.
  - Counts of what they did and what was done to them.
  - A timeline of their latest 80 actions (never message text) and their latest 30 sessions.

**How the charts are drawn:** they are inline SVG, because the admin Content Security Policy only allows scripts from the site itself. Hovering a point or bar shows its value through the SVG `<title>`.
