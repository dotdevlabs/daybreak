# Daybreak

Daybreak is a personal browser start screen — a single-page Rails app that surfaces the day's most important information when you open a new tab. It renders a daily briefing composed by an agent, showing your calendar, weather, health goals, action items, long-term goals, and recent agent activity.

## Requirements

- Ruby 3.x
- PostgreSQL
- Node.js (for asset pipeline)

## Getting Started

```bash
bundle install
bin/rails db:prepare
bin/rails db:seed   # loads representative example briefing data
bin/rails server
```

Open `http://localhost:3000` to see the dashboard.

## PWA / Installability

Daybreak ships as a Progressive Web App. The web manifest (`/manifest.json`) is wired into the layout and enables "Add to Home Screen" / browser-install on Chrome, Edge, Safari, and Firefox for Android. Theme color: `#D4916E` (sunrise terracotta). Background color: `#F3EBE2` (warm sand). Display mode: standalone.

Icon set in `public/`:

| File | Size | Use |
|------|------|-----|
| `favicon.ico` | 16/32/48 multi-res | browser tab (legacy) |
| `favicon-16x16.png` | 16×16 | browser tab (PNG, light scheme) |
| `favicon-32x32.png` | 32×32 | browser tab (PNG, light scheme) |
| `favicon-dark-16x16.png` | 16×16 | browser tab (PNG, dark scheme) |
| `favicon-dark-32x32.png` | 32×32 | browser tab (PNG, dark scheme) |
| `apple-touch-icon.png` | 180×180 | iOS homescreen |
| `icon-192.png` | 192×192 | Android homescreen / PWA |
| `icon-512.png` | 512×512 | PWA splash screen |
| `icon-maskable-512.png` | 512×512 | PWA maskable icon (20 % safe-area padding) |
| `icon.svg` | scalable | browser tab (SVG) |

All icons render the sunrise sun mark (warm yellow center `#FFCA6B` → peach `#E0A584`, horizon line `#D4916E`) from the 1024×1024 source PNGs in `app/assets/images/logo/`. Light-scheme icons use the `#F3EBE2` background; dark-scheme icons use `#1A1A1A`. The layout serves dark favicon PNGs to dark-mode user agents via `media="(prefers-color-scheme: dark)"` link attributes. To regenerate the full icon set: `bin/rake favicons:generate`.

## Dashboard Layout

The dashboard uses a warm terracotta design system with full light/dark mode support (follows `prefers-color-scheme`). Typography: Quicksand wordmark, Newsreader section titles, Inter body, Geist Mono for numeric readouts. The header shows a live clock and time-of-day greeting.

**Row 1 — glanceable widgets** (equal height on desktop, stacked on mobile):
- **Calendar** — mini week calendar with today highlighted + today's schedule list
- **Weather** — current temp/conditions with a clipped hourly forecast strip; current-hour tile highlighted
- **Daily Goals** — completed items (green dot + unit · Complete) and in-progress items with data-driven progress bars

**Sections below** (3-across card grid on desktop, single column on mobile):
- **Action Items** — Personal and Work widget cards side by side
- **Long Term Goals** — progress cards with percentage, agent insight sentence, and data-driven progress bars
- **Agent Activity** — activity cards with title, body summary, status chip, and a bottom-fade overflow indicator when card content exceeds the card's bounded height

## Authentication

Daybreak uses **passwordless, passkey-first authentication** (WebAuthn / FIDO2). There are no passwords. A `Session` model, signed cookie, `Current` attributes, and an `Authentication` controller concern handle the session lifecycle. The `webauthn` gem (cedarcode/webauthn-ruby) handles the server-side ceremony.

### Sign-up flow

1. An unauthenticated visitor to `/` sees the full dashboard with a **full-screen blocking overlay**.
2. They enter their email address and submit — a POST to `/registration` creates a pending (unverified) account.
3. The overlay advances to the **passkey registration step**:
   - **Passkey path** — they set up a passkey using their device's biometrics or PIN (WebAuthn registration ceremony). A verification email is then sent.
   - **Email-link fallback** — if passkeys are unavailable or the user prefers not to use one, an *"Or, send me an email link"* button sends a verification email directly and skips the passkey step.
4. A **verification email** is sent. The account is inactive until the link is clicked.
5. Clicking the link activates the account, starts a session, and dismisses the overlay.

Passkeys can always be added later from `/credentials` regardless of which path was taken at sign-up.

### Sign-in flow

1. The visitor enters their email address on the overlay.
2. The browser runs the **WebAuthn authentication ceremony** (fingerprint / Face ID / PIN).
3. On success a session is created and the overlay disappears.
4. If the account is still pending (email not verified), sign-in is refused and a re-send option is offered.

### Passkey management

Signed-in users can manage their passkeys at `/credentials`:

- **Add** a new passkey (e.g. a new device)
- **Rename** a passkey (nickname)
- **Remove** a passkey — removing the last credential is blocked until a fallback method exists

A **Manage passkeys** link appears in the dashboard header for authenticated users.

### Sign out

An authenticated user sees a **Sign out** button in the dashboard header. Clicking it destroys the server-side session and returns the visitor to the unauthenticated state (overlay reappears).

### Security properties

- No passwords stored. Credentials are stored as WebAuthn public keys (`credentials` table).
- Each user has a stable `webauthn_id` (random bytes, base64url-encoded) used as the WebAuthn user handle.
- Email addresses must be verified before an account becomes active (`verified_at` timestamp).
- Email verification tokens are signed, expire in 24 hours, and are invalidated after first use.
- Session tokens are stored server-side (`sessions` table) and referenced via a signed, `httponly`, `SameSite=Lax` cookie.
- All auth endpoints are rate-limited (10 requests per 3 minutes).
- The agent API (`/api/*`) uses account-bound bearer tokens and is **not** affected by session auth. Every token resolves to exactly one account; owner-less tokens are rejected.

## Internationalization (i18n)

Daybreak supports 7 locales out of the box:

| Code | Language |
|------|----------|
| `en` | English (default) |
| `es` | Español |
| `fr` | Français |
| `pt-BR` | Português (Brasil) |
| `pt-PT` | Português (Portugal) |
| `de` | Deutsch |
| `it` | Italiano |

The active locale is resolved in this order:
1. **User preference** — stored on the authenticated `User` record; persisted across sessions
2. **Browser `Accept-Language` header** — best match against the 7 supported locales
3. **Default** — `en`

A locale switcher `<select>` is embedded in the dashboard footer. Selecting a language POSTs to `PATCH /user_preference` and reloads the page. The locale switcher requires authentication; unauthenticated visitors receive the locale inferred from their browser's `Accept-Language` header.

Date and time formatting adapts to the active locale via `rails-i18n`. The live clock in the header uses the browser `Intl` API with the current locale for weekday and month names.

Translations live in `config/locales/<locale>.yml`. The CI pipeline runs `bundle exec i18n-tasks health` to catch missing or unused translation keys on every push.

## Data Model

### Account

Every resource (tokens, briefings, agent endpoints) belongs to an `Account`. The `Account` model is the authorization principal for the message API.

- Browser users: a `User` record is linked to an `Account` (created automatically on user creation via `before_create :assign_account`). When a signed-in user mints a token via `POST /api/tokens`, the token is bound to `user.account`.
- Programmatic / headless agents: `POST /api/registrations` creates a bare `Account` and returns a token bound to it — no passkey or email ceremony required.

### User, Credential, and Session

| Model | Key columns | Notes |
|-------|-------------|-------|
| `Account` | `id`, `created_at`, `updated_at` | Minimal authorization principal; owns tokens, briefings, and agent endpoints |
| `User` | `email_address`, `webauthn_id`, `verified_at`, `locale`, `account_id` | Email normalized to lowercase; `webauthn_id` is a stable random handle generated on create; `verified_at` is nil until email verification is complete; automatically linked to an `Account` on create |
| `Credential` | `user_id`, `external_id`, `public_key`, `sign_count`, `nickname` | One row per registered passkey; `external_id` is the base64url credential id from the WebAuthn ceremony; `sign_count` is updated on every authentication |
| `Session` | `user_id`, `ip_address`, `user_agent` | Created on sign-in (only for verified users), destroyed on sign-out; referenced by the `session_id` signed cookie |

### Briefings

The dashboard renders from a `DailyBriefing` record scoped to the signed-in user's account. Each briefing stores JSONB columns for each panel:

| Column | Contents |
|--------|----------|
| `calendar_data` | Events list (title, time, duration) |
| `weather_data` | Location, current temp, hourly forecast |
| `daily_goals_data` | Exercise / protein / calorie current and target values |
| `action_items_data` | Personal and work item arrays |
| `long_term_goals_data` | Goal text, progress, and target arrays |
| `agent_activity_data` | Activity text, timestamp, icon, optional body summary, and status arrays |

`DailyBriefing.for_today` returns today's record for the account, falling back to the most recent record if none exists for today. Records are unique per `(account_id, date)` — each account maintains its own isolated widget surface.

## Assistant API

Assistants use an account-bound bearer token to update widgets on today's briefing, read the widget catalog, and receive actions from the dashboard. Create an account and token with `POST /api/registrations` or mint a token for a signed-in account with `POST /api/tokens`.

Send widget updates to `POST /api/widgets` as JSON:API. Set `data.type` to `widget_messages` and place `widget_type` and the widget payload under `data.attributes`. Each update replaces that widget's data for the day. Daybreak sends item completions over the account's `GET /api/events` stream or to its latest registered callback.

See the [generated API reference](docs/api_reference.md) for examples and migration notes. The [OpenAPI contract](docs/api_spec.yaml) is the source for the runtime validator, catalog, and JSON Schema served at `/widget_contract.json`. Regenerate both references after editing the contract with `bin/rails api_contract:generate`.

The push registry lives in the web process. Keep `WEB_CONCURRENCY` at its default of `1` for SSE delivery.

## Testing

```bash
bin/rails test
```

## CI

```bash
bin/ci
```

The CI pipeline runs the following jobs on every pull request and push:

| Job | What it checks |
|-----|---------------|
| `i18n_check` | `bundle exec i18n-tasks health` — fails on missing or unused translation keys |
| `scan_ruby` | Brakeman static analysis + Bundler Audit for known gem CVEs |
| `scan_js` | Importmap audit for JavaScript dependency vulnerabilities; verifies all local importmap pins resolve to vendored files |
| `lint` | RuboCop style enforcement |
| `test` | Full unit + integration test suite |
| `system-test` | Browser-driven system tests (Chrome) |

On every push to `main`, CI also builds the Dockerfile and pushes the image to the GitHub Container Registry:

- `ghcr.io/dotdevlabs/daybreak:latest`
- `ghcr.io/dotdevlabs/daybreak:main-<unix-timestamp>-<short-sha>`

The build job uses the built-in `GITHUB_TOKEN` (no external secret required). It does not run on pull requests.

After the image push, CI creates a Sentry release for the deployed commit SHA. This step is guarded: if the `SENTRY_AUTH_TOKEN` repository secret is absent the step is skipped silently and the build still passes. To enable Sentry release tracking, set the following in your GitHub repository settings:

| Setting | Kind | Value |
|---------|------|-------|
| `SENTRY_AUTH_TOKEN` | Secret | Sentry auth token with `project:releases` scope |
| `SENTRY_ORG` | Variable | Your Sentry organization slug |
| `SENTRY_PROJECT` | Variable | Your Sentry project slug |

## Deployment

### Prerequisites

Before the first deploy, a Postgres role and four databases must exist on the production server:

```sql
CREATE ROLE daybreak WITH LOGIN PASSWORD '<secret>';
CREATE DATABASE daybreak_production OWNER daybreak;
CREATE DATABASE daybreak_production_cache OWNER daybreak;
CREATE DATABASE daybreak_production_queue OWNER daybreak;
CREATE DATABASE daybreak_production_cable OWNER daybreak;
```

### Docker Build Args

These are passed at image build time (e.g. `docker build --build-arg APP_VERSION=1.2.3 --build-arg APP_SHA=abc1234 .`) and baked into the image as environment variables. When omitted, `GET /status` returns `null` for those fields.

| Build arg | Purpose |
|-----------|---------|
| `APP_VERSION` | Application version string, surfaced by `GET /status` |
| `APP_SHA` | Producer commit, surfaced by `GET /status`, the widget catalog and the generated contract references |

### Environment Variables (production)

| Variable | Purpose |
|----------|---------|
| `DAYBREAK_DATABASE_PASSWORD` | Password for the `daybreak` Postgres role |
| `DAYBREAK_USER_NAME` | Your first name — shown in the dashboard greeting ("Good morning, Alex") |
| `POSTMARK_API_TOKEN` | Postmark API token for transactional email delivery (email verification / magic-link) — required in production |
| `DAYBREAK_MAILER_FROM` | From address for outbound emails (email verification); defaults to `noreply@daybreak.cool` |
| `WEBAUTHN_ORIGIN` | Full origin for the WebAuthn relying party (e.g. `https://daybreak.cool`); defaults to `https://daybreak.cool` in production, `http://localhost:3000` in development |
| `WEBAUTHN_RP_NAME` | Human-readable relying party name shown in browser passkey dialogs; defaults to `Daybreak` |
| `WEBAUTHN_RP_ID` | Relying party ID (registrable domain suffix, e.g. `daybreak.cool`); defaults to `daybreak.cool` in production, `localhost` in development |
| `RAILS_MASTER_KEY` | Decrypts `config/credentials.yml.enc` |
| `WEB_CONCURRENCY` | Must remain `1` (in-memory push registry) |
| `SENTRY_DSN` | Optional — Sentry Data Source Name; when absent the app boots normally with Sentry inert |

Action Cable uses the `cable` PostgreSQL database (Solid Cable adapter) — no Redis required.

### Deploying an Image

Pull and run any tagged image from the registry:

```bash
docker pull ghcr.io/dotdevlabs/daybreak:latest
docker run -e RAILS_ENV=production \
           -e DAYBREAK_DATABASE_PASSWORD=<secret> \
           -e RAILS_MASTER_KEY=<key> \
           -p 3000:3000 \
           ghcr.io/dotdevlabs/daybreak:latest
```

On first deploy, prepare all four databases (creates them if absent and loads schemas):

```bash
docker run --rm -e RAILS_ENV=production ... ghcr.io/dotdevlabs/daybreak:latest bin/rails db:prepare
```

After schema changes on subsequent deploys:

```bash
docker run --rm -e RAILS_ENV=production ... ghcr.io/dotdevlabs/daybreak:latest bin/rails db:migrate
```

### Running the Worker

Solid Queue processes background jobs and is required for the application to function. Run it alongside the web process:

```bash
docker run -e RAILS_ENV=production \
           -e DAYBREAK_DATABASE_PASSWORD=<secret> \
           -e RAILS_MASTER_KEY=<key> \
           ghcr.io/dotdevlabs/daybreak:latest bin/rails solid_queue:start
```

Or use the convenience script: `bin/jobs`.
