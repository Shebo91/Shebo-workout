# Shebo Workout

A gym training app in English and Arabic: tailored plans, exercise videos, set logging, InBody tracking and food tracking.

- `index.html`: the app (built from the main source with `build_site.py`)
- `config.js`: Supabase project URL and public anon key (safe to publish; access is limited by the database rules)
- `supabase/setup.sql`, `supabase/grants.sql`: database tables and rules. The first account becomes the admin, who approves new users in Settings > Users.
- `supabase/functions/coach`: optional AI coach server function (off until `ai: true` in `config.js` and an `ANTHROPIC_API_KEY` secret is set)
