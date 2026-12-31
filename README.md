# Vet Clinic

A small veterinary clinic app for managing **owners**, their **pets**, the clinic's **vets** and **appointments**, with a schedule that updates live. Source code is here: Source code is here: https://github.com/JSteigner/vet-clinic.

Built with **Elixir/Phoenix + Absinthe (GraphQL)** on the back end and **React + Apollo Client** on the front end. The app is deliberately small; the goal is a polished, well-tested example rather than a sprawling one.

**Live demo: https://vetclinic.fly.dev** (demo data, reset every day, so feel free to change things; the first visit after a quiet spell takes a few seconds while the server starts).

![The daily schedule: six visits in the clinic's time zone, each with its status and next actions](docs/screenshots/schedule.png)

## Features

- **Today's schedule.** Shows the clinic's appointments for the day, in the clinic's own time zone.
- **Live updates.** A GraphQL subscription pushes new bookings and status changes (checked in, completed, cancelled) to every open browser.
- **Booking.** Book, reschedule or reassign an appointment for a pet with a vet. Times in the past and unknown pets or vets are rejected with clear, per-field errors.
- **Visit history.** A pet's appointments filtered by status, e.g. completed visits for history or scheduled ones for what's coming up.
- **Patients and vets.** Owners and their pets, and the vets who see them, with a vet's schedule for any day.
- **Search.** One box in the header finds owners (by name, email or phone number, punctuation optional), pets (by name or species) and vets (by name or email) as you type, with a full results page.
- **Safe deletes.** Deleting an owner or pet archives it instead of erasing it, and cancels their open appointments while keeping completed visits. A vet can't be deleted while they still have appointments.
- **Archive and restore.** Archived owners and pets can still be found ("archived pets", or "Include archived") and opened read-only. Restoring an owner brings back the pets archived with them; cancelled visits stay cancelled.

## Tech stack

| Layer | Tech |
|---|---|
| API | Elixir 1.20, OTP 29, Phoenix 1.8 (the GraphQL API, and the built React app in production) |
| GraphQL | Absinthe 1.14, Absinthe.Phoenix (subscriptions over Phoenix Channels), Dataloader |
| Database | PostgreSQL 18 via Ecto |
| Frontend | React 19, TypeScript 7 (strict), Vite 8, Apollo Client 4, React Router 7, Tailwind CSS 4, GraphQL Codegen |
| Back-end quality | ExUnit with Faker, ExCoveralls (95% minimum), Credo (strict, `@spec` on every public function), Dialyzer, `mix format`, compile with warnings as errors, `mix xref` (no compile-time dependency chains), `mix hex.audit` |
| Front-end quality | Vitest + Testing Library (95% minimum on lines, statements, functions and branches), Playwright end-to-end tests, oxlint, Prettier, `npm audit` via audit-ci (allowlist with expiry dates) |
| Hosting | Fly.io (Docker image of the Phoenix release, Fly Managed Postgres), deployed by GitHub Actions |

## Status

- [x] Postgres setup: local install or Docker Compose
- [x] Phoenix API scaffold with Absinthe dependencies
- [x] Owner, Pet, Vet and Appointment schemas with per-schema contexts behind the `Clinic` API
- [x] Every appointment is booked with a vet
- [x] Full CRUD, with soft delete for owners and pets
- [x] Configurable clinic time zone (`CLINIC_TIME_ZONE`)
- [x] Seed data
- [x] GraphQL schema: queries, mutations, `appointmentChanged` subscription
- [x] ExUnit tests for the domain layer (schemas, contexts, Clinic API)
- [x] ExUnit tests for the GraphQL API over HTTP and the subscription socket
- [x] React + Apollo frontend: live schedule, booking, appointment, owner, pet and vet pages
- [x] Component tests (Vitest) and end-to-end tests (Playwright)
- [x] Search, with archived owners and pets and restoring them
- [x] Deployment to Fly.io, deployed by GitHub Actions after CI passes on `main`

## GraphQL API

| Endpoint | What |
|---|---|
| `POST /api/graphql` | Queries and mutations |
| `ws://localhost:4000/socket` | Subscriptions (Absinthe over Phoenix Channels) |
| `/api/graphiql` | GraphiQL explorer with the full schema and docs (dev only) |

```graphql
type Query {
  owners: [Owner!]!                       # active owners, by name
  owner(id: ID!, includeArchived: Boolean = false): Owner
  petOwner(petId: ID!): Owner
  pet(id: ID!, includeArchived: Boolean = false): Pet
  ownerPets(ownerId: ID!): [Pet!]!
  vets: [Vet!]!
  vet(id: ID!): Vet
  appointments(date: Date): [Appointment!]!          # clinic schedule; defaults to today in the clinic's time zone
  appointment(id: ID!): Appointment
  vetAppointments(vetId: ID!, date: Date, status: AppointmentStatus): [Appointment!]!
  petAppointments(petId: ID!, status: AppointmentStatus, includeArchived: Boolean = false): [Appointment!]!
  ownerAppointments(ownerId: ID!, status: AppointmentStatus, includeArchived: Boolean = false): [Appointment!]!  # all of the owner's pets
  search(                                 # owners, pets and vets matching term, grouped
    term: String
    archived: Boolean = false             # archived owners and pets only
    includeArchived: Boolean = false      # archived ones alongside active ones
    types: [SearchType!]                  # OWNER, PET, VET; all by default
    limit: Int = 5                        # per group, 1 to 50
  ): SearchResults!                       # { owners pets vets }
}

type Mutation {
  createOwner(input: CreateOwnerInput!): Owner
  updateOwner(id: ID!, input: UpdateOwnerInput!): Owner
  deleteOwner(id: ID!): Owner             # archives the owner and their pets
  restoreOwner(id: ID!): Owner            # and the pets archived with them
  createPet(input: CreatePetInput!): Pet
  updatePet(id: ID!, input: UpdatePetInput!): Pet
  deletePet(id: ID!): Pet                 # archives the pet
  restorePet(id: ID!): Pet                # fails while its owner is archived
  createVet(input: CreateVetInput!): Vet
  updateVet(id: ID!, input: UpdateVetInput!): Vet
  deleteVet(id: ID!): Vet                 # fails while the vet has appointments
  createAppointment(input: CreateAppointmentInput!): Appointment
  updateAppointment(id: ID!, input: UpdateAppointmentInput!): Appointment
  updateAppointmentStatus(id: ID!, status: AppointmentStatus!): Appointment
  deleteAppointment(id: ID!): Appointment
}

type Subscription {
  appointmentChanged: Appointment!        # fires on booking, rescheduling and status changes
}
```

Nested fields such as `owners { pets { appointments { vet { name } } } }` are batched with Dataloader, so they don't cost a query per row.

**Errors.** An unknown or malformed ID returns a `"pet not found"` style error. Invalid input returns one error per field, named the way the API names it:

```json
{
  "data": { "createAppointment": null },
  "errors": [
    {
      "message": "startsAt must be in the future",
      "extensions": { "field": "startsAt" },
      "path": ["createAppointment"]
    }
  ]
}
```

## Frontend

| Route | Page |
|---|---|
| `/` | Daily schedule, kept live: check in, complete or cancel visits. The day is in the URL (`?date=`). |
| `/appointments/new` | Booking: owner, then their pet, vet, time and reason. The header's Book appointment button, on every page, fills in the owner, pet, vet or day of the page it's on. |
| `/appointments/:id` | One visit: status, reschedule or change vet while scheduled, delete |
| `/owners`, `/owners/:id` | Owners and their pets: add, edit, archive; all their pets' visits, upcoming by default; archived owners read-only, with Restore |
| `/pets/:id` | A pet's details and visit history, filtered by status; archived pets read-only, with Restore |
| `/vets`, `/vets/:id` | Vets, a vet's schedule for any day, and all their visits, upcoming by default |
| `/search` | All search results, up to 50 per group (`?q=`, `&archived=1` to include archived) |

A few decisions worth calling out:

- **Live updates over Absinthe's channel protocol.** Absinthe runs subscriptions over Phoenix Channels, not `graphql-ws`, and the community Apollo link for it targets Apollo Client 3. So [`absintheLink.ts`](frontend/src/apollo/absintheLink.ts) is a small custom Apollo link on top of the `phoenix` socket, with tests, including unsubscribing when a component unmounts before the server has replied. When `appointmentChanged` fires, the schedule refetches the day it shows. After a lost connection, the link subscribes again and the data on screen is reloaded, so nothing missed stays missing.
- **Typed end to end.** `schema.graphql` is exported from the backend and committed, and GraphQL Codegen generates TypeScript types for every query, mutation and fragment from it. Components declare their data as colocated fragments. Renaming a field in the API breaks `tsc`, not the running app, and `npm run check` fails if the generated types are stale.
- **The clinic's time zone, not the browser's.** The API exposes `clinicTimeZone`, and the UI shows and enters times in it, so "today" means the same day on the schedule and in the API wherever the browser is.
- **Search that waits for you.** The header search is an accessible combobox (arrow keys, Enter, Escape) that queries only after typing pauses for half a second. Keywords narrow it: "archived" for archived records, "owners", "pets" or "vets" for one group, so "archived pets" lists archived pets.
- **Cache-first, with clear rules.** Every object is normalized by `id`, so a status change updates every view of that visit. New owners, pets and vets go straight into the cached lists, while lists the server filters (a day's schedule, a pet's history) are refetched.

## Getting started

### Prerequisites

- Elixir 1.20 / OTP 29 and Node 26 (versions pinned in `.tool-versions` for asdf)
- PostgreSQL 18 on port 5432, with a `postgres` / `postgres` superuser. Use either:
  - **A local install**, such as [Postgres.app](https://postgresapp.com) or `brew install postgresql@18`, or
  - **Docker**: `docker compose up -d` starts one for you.

### Run it

```bash
# Only if you're using Docker for Postgres
docker compose up -d

# Install deps, create and migrate the database, load seed data
cd backend
mix setup

# Start the API on http://localhost:4000
mix phx.server
```

In a second terminal:

```bash
# Start the frontend on http://localhost:5173
cd frontend
npm install
npm run dev
```

Open http://localhost:5173 for the app. To see live updates, open the schedule in two windows and check in a visit in one. The API also has a GraphiQL explorer at http://localhost:4000/api/graphiql; try `{ appointments { startsAt reason pet { name } vet { name } } }`.

The seed data puts a busy day of visits on the day you run `mix setup`.

To run it the way production does, with Phoenix alone serving the app, use one command instead of the two servers above. It builds the frontend into `backend/priv/static` and starts Phoenix; open http://localhost:4000. There's no hot reload this way: restart it after frontend changes.

```bash
cd backend
mix phx.server.built
```

### Configuration

| Env var | Default | Purpose |
|---|---|---|
| `CLINIC_TIME_ZONE` | `America/Chicago` | The clinic's local zone. "Today" and day-based queries use this zone's midnight to midnight; times are stored in UTC. |
| `DB_HOST` | `localhost` | Postgres host (dev and test) |
| `DB_PORT` | `5432` | Postgres port. Docker Compose uses it too, so `DB_PORT=5433` moves both if 5432 is taken. |
| `DB_USER` / `DB_PASSWORD` | `postgres` / `postgres` | Postgres credentials (dev and test) |

Browser origins allowed to call the API (CORS) are set with `config :vet_clinic, :cors_origins` in `config/dev.exs`, which allows the Vite dev server at `http://localhost:5173`.

### Checks

```bash
cd backend
mix precommit         # hex.audit, then everything in precommit.code
mix precommit.code    # compile with warnings as errors, xref, unused-lock check, format, credo --strict, dialyzer, tests + 95% coverage; no audit, works offline
mix coveralls.html    # browsable coverage report in cover/excoveralls.html
```

```bash
cd frontend
npm run check         # npm audit, then everything in check:code
npm run check:code    # codegen check, tsc, oxlint, prettier, Vitest + 95% coverage; no audit, works offline
npm run e2e           # Playwright against its own Phoenix (test env) and Vite servers
```

The end-to-end tests run against the test database, never the dev one. Each test runs inside its own database transaction ([Phoenix.Ecto.SQL.Sandbox](https://hexdocs.pm/phoenix_ecto/Phoenix.Ecto.SQL.Sandbox.html)) that's rolled back when it finishes, so they leave no data behind and can run in parallel, even while the dev servers are up.

After changing the GraphQL API, run `npm run schema` then `npm run codegen` in `frontend/` to update the types.

## Deployment

The app runs on [Fly.io](https://fly.io) as one Phoenix release that serves both the API and the built React app.

- **Image.** The [`Dockerfile`](Dockerfile) builds the frontend with Node, builds the Elixir release with the frontend copied into `priv/static`, and copies only the release into a slim Debian image.
- **Machine.** One `shared-cpu-1x` machine in `iad` ([`fly.toml`](fly.toml)). It stops when idle and starts on the next request, so the first visit after a quiet spell is a few seconds slower.
- **Database.** Fly Managed Postgres, with the app's own database and user. Its connection string is the `DATABASE_URL` secret.
- **Migrations.** Every deploy runs `bin/migrate` before starting the new version, and retries while a paused database wakes up.
- **Demo data.** With `DEMO_MODE` on, the app erases the clinic's data and loads the demo data again once a day: when it starts, or on the first request after midnight in the clinic's time zone if it's running. That keeps the schedule full and clears whatever visitors changed. After a quiet night, the first visitor's pages open right away and say they're loading until the new data is ready. **Remove `DEMO_MODE` from `fly.toml` before using the app with real data.**
- **Automatic deploys.** [`fly-deploy.yml`](.github/workflows/fly-deploy.yml) runs `flyctl deploy` after the CI workflow passes on a push to `main`, using a deploy token for this app only (the `FLY_API_TOKEN` repository secret).

| Secret or env var | Where it's set | Purpose |
|---|---|---|
| `DATABASE_URL` | `fly mpg attach` | Postgres connection string |
| `SECRET_KEY_BASE` | `fly secrets set` | Signs cookies and tokens |
| `PHX_HOST`, `PORT`, `POOL_SIZE`, `ECTO_IPV6`, `CLINIC_TIME_ZONE`, `DEMO_MODE` | `[env]` in `fly.toml` | Public host, port, database pool size, Fly's IPv6 network, the clinic's zone, the daily demo reset |

Setting up a new app, once:

```bash
fly apps create <app>
fly mpg databases create <cluster-id> --name <db>
fly mpg users create <cluster-id> --username <user> --role schema_admin
fly mpg attach <cluster-id> -a <app> --database <db> --username <user>
cd backend && fly secrets set SECRET_KEY_BASE="$(mix phx.gen.secret)" -a <app> --stage && cd ..
fly deploy --ha=false
fly ssh console -a <app> -C '/app/bin/vet_clinic eval "IO.inspect(VetClinic.Release.seed_demo())"'
fly tokens create deploy -a <app> -x 8760h | gh secret set FLY_API_TOKEN
```

The demo seed command is only needed without `DEMO_MODE`, which loads the data by itself. It only runs on an empty database; with data already there it returns `{:error, :not_empty}` and changes nothing. Update `app` and `PHX_HOST` in `fly.toml` to match `<app>`.

## Project structure

```
vet-clinic/
├── docker-compose.yml        # Optional Postgres 18 on port 5432
├── backend/                  # Phoenix + Absinthe API
│   ├── lib/vet_clinic/       # Business logic: Clinic API, per-schema contexts
│   ├── lib/vet_clinic_web/   # Web layer: endpoint, router, socket
│   │   ├── schema.ex         # The GraphQL schema: types, queries, mutations, subscription
│   │   ├── schema/           # Its error middleware
│   │   └── resolvers/        # Thin resolvers that call the Clinic API
│   ├── priv/repo/            # Migrations and seeds
│   └── test/                 # Domain tests, plus GraphQL tests over HTTP and the socket
├── frontend/                 # React + Apollo
│   ├── schema.graphql        # API schema, exported from the backend for codegen
│   ├── src/apollo/           # Apollo client and the Absinthe subscription link
│   ├── src/features/         # Pages by area, each with its queries.ts and tests
│   ├── src/components/       # Shared UI: layout, forms, status badge, confirm button
│   ├── src/gql/              # Generated types (not edited by hand)
│   └── e2e/                  # Playwright specs
└── docs/screenshots/
```

## Built with Claude Code

This project was built with [Claude Code](https://claude.com/claude-code), Anthropic's AI coding agent, as a hands-on use of my Claude Code certification. I set the requirements, the architecture and the code style, and reviewed every change. Claude Code did the scaffolding and implementation under that direction.

Some of what that looked like:

- **Project rules in [`CLAUDE.md`](CLAUDE.md).** It holds the Elixir and React conventions, architecture boundaries (no Ecto in the web layer, thin resolvers, Apollo cache rules) and the `mix precommit` and `npm run check` gates every change has to pass. The Elixir style rules a linter can check are enforced by Credo instead of only written down.
- **Plan first.** The plan was written and approved in plan mode before any code was generated.
- **Manual approval.** Every file edit and command was reviewed and approved individually.
- **Attributed commits.** Commits written with Claude carry a `Co-Authored-By` trailer.
