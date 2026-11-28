# Project Context

This document explains how the whole project works: what each piece does, how the pieces talk to each other, how data moves from a button tap in the app to a row in Postgres, and what is still missing or broken. It is written so a new contributor (or an AI assistant) can read it once and understand the codebase without opening every file.

Last reviewed against the code: November 24, 2026 (full review of every Java file, migration, test, the Docker files, and the main Flutter files). See [section 17](#17-change-log) for what changed.

**The launch fix list is in [section 15.1](#151-launch-fix-list-in-order).** Work it top to bottom before the app goes on the server.

---

## Table of contents

1. [What this project is](#1-what-this-project-is)
2. [Repository layout](#2-repository-layout)
3. [How the pieces fit together](#3-how-the-pieces-fit-together)
4. [Running the project](#4-running-the-project)
5. [Backend (Spring Boot)](#5-backend-spring-boot)
6. [Database (Postgres and Flyway)](#6-database-postgres-and-flyway)
7. [Backend features, one by one](#7-backend-features-one-by-one)
8. [API reference](#8-api-reference)
9. [Derived values, category periods, and income](#9-derived-values-category-periods-and-income)
10. [Frontend (Flutter)](#10-frontend-flutter)
11. [How the frontend maps to the backend](#11-how-the-frontend-maps-to-the-backend)
12. [Docker build and deployment](#12-docker-build-and-deployment)
13. [Project conventions and rules](#13-project-conventions-and-rules)
14. [Known issues and gaps](#14-known-issues-and-gaps)
15. [Roadmap](#15-roadmap)
16. [Handy commands](#16-handy-commands)
17. [Change log](#17-change-log)

---

## 1. What this project is

An open source, self hosted budgeting app. The main idea is **shared budgets**: a household can keep one budget that several people work on, each with a role (`OWNER`, `EDITOR`, or `VIEWER`), while each person still logs their own spending and income under it.

- **Owner**: manages the budget itself (rename, delete) and its people (add, remove). Also does everything an editor can.
- **Editor**: adds and removes categories, expenses, income sources, and income entries.
- **Viewer**: reads only.

Inside a budget:

- **Categories** are either a **recurring spending limit** (for example, $400 a month for groceries) or a **savings goal** (for example, $2,000 for a vacation). Recurring categories reset on their own schedule (daily through yearly), and every past period can be looked back at.
- **Transactions** are purchases logged against a category by a specific user. They count against a limit or toward a goal.
- **Income sources** are things like a paycheck or a side job. Each one belongs to one user and sends money to one budget. A scheduled paycheck has a frequency and an **anchor date** (one real payday), and every payday is calculated from it, so the app can show how much has actually come in this month so far, not a monthly average.
- **Income entries** are individual payments logged by hand for irregular income (a side hustle).

It is **API first**. The backend is a Spring Boot REST API that returns JSON and requires a sign in token. The client is a Flutter app that can build for web, Android, iOS, Linux, macOS, and Windows from one codebase. No client ever talks to the database directly.

It ships as **Docker Compose**: one container for the app (the API plus the compiled Flutter web app) and one container for Postgres. The target is a working release by the end of the semester, published on GitHub and a container registry (GHCR or Docker Hub). The first deployment will run at `budget.spencerplus.com` behind Nginx Proxy Manager and Cloudflare.

The final app name is undecided. The docs say "Budget+"; the Flutter client, the web title, and the Android label say "Budget Buddy".

License: **AGPL-3.0**.

---

## 2. Repository layout

```
budget-app/
├── pom.xml                      Maven build for the backend (like package.json for Java)
├── Dockerfile                   3-stage build: Flutter web → Maven jar → JRE runtime
├── docker-compose.yml           Runs Postgres (budget-db) and the app (budget-api)
├── .env.example                 Template for DB_USER, DB_PASSWORD, and TZ (copy to .env)
├── .env                         Real values. Gitignored. Never commit.
├── start-server.sh              Linux helper: pulls main, builds, starts, waits for the API
├── start.ps1                    Windows helper: same idea, then launches Flutter
├── linuxInstructions.md         Step by step home lab setup on Linux
├── windowsInstructions.md       Step by step setup on Windows with Docker Desktop
├── CONTEXT.md                   This file
├── DEVELOPMENT.md               Contributor setup
├── scripts/
│   └── seed_test_data.sql       Test data for manual testing (section 16)
├── README.md                    End user install guide (out of date, see 14.4)
├── LICENSE                      AGPL-3.0
├── docs/
│   ├── overview.md              Original design overview
│   └── sql_table_diagram.drawio Database diagram (open with draw.io)
├── target/                      Maven build output. Generated. Do not edit or commit.
└── src/
    ├── test/java/com/spencerplus/budget/
    │   ├── budgetmembers/BudgetMemberServiceTest.java   Mockito tests for adding members
    │   ├── category/CategoryPeriodTest.java             Period date math
    │   ├── incomesource/IncomeSourcePayDatesTest.java   Pay date math
    │   └── user/UserServiceTest.java                    Mockito tests for signup
    ├── main/
    │   ├── java/com/spencerplus/budget/
    │   │   ├── BudgetApplication.java     Spring Boot entry point (main method)
    │   │   ├── config/                    SecurityConfig, JwtService, JwtAuthFilter, AccessService, ApiExceptionHandler
    │   │   ├── user/                      Accounts, signup, login, token response
    │   │   ├── budget/                    Budgets, rename, totals, income summary
    │   │   ├── budgetmembers/             Who is on which budget, with what role
    │   │   ├── category/                  Spending limits, savings goals, periods and history
    │   │   ├── transaction/               Purchases logged against categories
    │   │   ├── incomesource/              Paychecks and side jobs
    │   │   └── incomeentry/               Individual payments received
    │   └── resources/
    │       ├── application.yml            Port, database, JPA, Flyway, JWT secret
    │       ├── db/migration/V1..V8        Flyway SQL files that build the schema
    │       └── static/                    (Only exists during the Docker build) the Flutter web app
    └── frontend_app/                      The Flutter client (see section 10)
        ├── pubspec.yaml
        ├── lib/                           ALL the app's Dart code lives here
        │   └── screens/                   account, overview, budgets, category history, income
        ├── test/                          widget_test, pay_dates_test, account_session_test
        ├── web/                           index.html, manifest, favicon, icons, logo source images
        ├── android/ ios/ linux/ macos/ windows/   Native shells per platform (mostly generated)
        └── analysis_options.yaml          Lint rules
```

---

## 3. How the pieces fit together

```
┌────────────────────────────────────────────────────────────────┐
│ Flutter app (web, Android, desktop)                            │
│                                                                │
│   screens/*.dart  ──calls──►  Ledger (ledger.dart)             │
│                               │  holds all app state            │
│                               │  saves a copy to the device     │
│                               ▼                                 │
│                          BudgetApi (api.dart)                   │
│                               │  only when API_BASE is set      │
│                               │  sends Authorization: Bearer    │
└───────────────────────────────┼────────────────────────────────┘
                                │ HTTP + JSON
                                ▼
┌────────────────────────────────────────────────────────────────┐
│ budget-api container (Spring Boot, port 8080)                  │
│                                                                │
│   Security filter chain: CORS, JwtAuthFilter, /api/** needs     │
│   a valid token (except signup and login)                       │
│        ▼                                                       │
│   Controller   receives the request, validates the body         │
│        ▼                                                       │
│   Service      AccessService role check, then business logic    │
│        ▼                                                       │
│   Repository   Spring Data JPA, generates SQL                    │
│        ▼                                                       │
│   Entity       Java object that maps to one table row           │
└───────────────────────────────┼────────────────────────────────┘
                                │ JDBC
                                ▼
┌────────────────────────────────────────────────────────────────┐
│ budget-db container (Postgres 16, port 5432)                   │
│   data lives in the db_data Docker volume                       │
│   schema created by Flyway migrations on API startup            │
└────────────────────────────────────────────────────────────────┘
```

In the Docker build, the compiled Flutter web app is copied into the jar's `static/` folder, so **one container serves both the web UI and the API** at `http://localhost:8080`. Spring Boot automatically serves anything in `static/` at the root path. Those static files are outside `/api/**`, so they load without a token.

### A request, start to finish

Here is what happens when a signed in user adds a $42.50 grocery expense with the API enabled:

1. The user fills in the expense dialog (`dialogs.dart`) and taps **Add**. The dialog returns an `Expense` object.
2. `CategoryScreen` calls `ledger.addExpense(budgetId, categoryId, expense)`.
3. `Ledger` sees that `API_BASE` is set, so it calls `_api.addExpense(...)` inside `_remoteAction`.
4. `BudgetApi` converts dollars to cents (`42.50` → `4250`), formats the date as `YYYY-MM-DD`, and sends `POST /api/transactions` with a JSON body and `Authorization: Bearer <token>`.
5. `JwtAuthFilter` checks the token's signature and expiry and puts the user's ID in the security context. A missing or bad token makes the request **401** (`{"message":"Sign in required"}`). CORS headers are added.
6. `TransactionController.createTransaction` receives the body as a `CreateTransactionRequest` record. `@Valid` checks it. A failure returns **400**.
7. `TransactionService.createTransaction` calls `accessService.requireCategoryEditor(categoryId)`: **404** if the category does not exist, **403** if the signed in user is not an owner or editor of its budget. Then it builds a `Transaction` with the **signed in user's ID** (the `userId` in the body is ignored) and saves it.
8. Hibernate generates a UUID and runs `INSERT INTO transactions ...`.
9. The controller converts the entity to a `TransactionResponse` record and Spring turns it into JSON.
10. Back in the app, `_remoteAction` calls `_refreshFromApi()`, which reloads every budget, member, category (with its current period and that period's transactions), income source, and income entry, replaces the in memory lists, saves a copy to the device, and tells the UI to redraw.

Deletes follow the same path: the **×** or trash icon calls a `Ledger` remove method, which sends `DELETE /api/<entity>/{id}` through `_remoteAction`, then reloads everything.

---

## 4. Running the project

### With Docker (the normal way)

```bash
cp .env.example .env        # then edit DB_USER, DB_PASSWORD, and TZ
docker compose up -d --build
```

- `http://localhost:8080` serves the web app and the API.
- Postgres listens on `localhost:5432`, database `budgetapp` (this port is removed in the launch fix list).
- `TZ` in `.env` sets the API container's time zone (for example `America/New_York`). It decides what "today" is for category periods. See 12.2.
- **`JWT_SECRET` is not passed into the container yet**, so every install currently signs tokens with the public dev secret. Fix #1 in section 15.1.
- `start-server.sh` (Linux) and `start.ps1` (Windows) wrap this: they pull `main`, create `.env` if missing, build, start, wait until port 8080 answers, and print the applied migrations.

After a rebuild, browsers cache the old favicon and Flutter's service worker caches assets. If the UI looks stale, open DevTools → Application → Clear site data, then hard refresh (Ctrl+Shift+R). This also clears a stale cached account after a database wipe.

### Backend on the host (for debugging in Eclipse)

```bash
docker compose up -d db                  # only the database
export DB_USER=... DB_PASSWORD=...       # must match .env; Maven does not read .env
mvn spring-boot:run                      # or run BudgetApplication from Eclipse
```

`application.yml` points at `jdbc:postgresql://localhost:5432/budgetapp` and falls back to `budgetapp` / `localdev` if the env vars are missing. In Docker, `SPRING_DATASOURCE_URL` overrides the host to `db`. Run on the host, the API uses the host machine's time zone.

### Flutter client on its own

The Flutter SDK is needed for this. It is not installed on Josh's machine; the Docker build compiles the web app.

```bash
cd src/frontend_app
flutter pub get
flutter run -d chrome --dart-define=API_BASE=http://localhost:8080   # web
flutter run -d linux  --dart-define=API_BASE=http://localhost:8080   # Linux desktop
flutter run -d emulator-5554 --dart-define=API_BASE=http://10.0.2.2:8080  # Android emulator
```

- On the Android emulator, `10.0.2.2` is the emulator's alias for the host machine.
- Leaving out `--dart-define=API_BASE=...` runs the app in **local only mode** (see 10.3).
- iOS and macOS builds need a Mac with Xcode.

Since Flutter is not installed locally, Dart compile errors show up in the `flutter build web` step of `docker compose up -d --build`.

### Running the tests

- **Java (JUnit):** in Eclipse, right click a test class → **Run As → JUnit Test**. With Maven, `mvn test` runs them all, or `mvn test -Dtest=BudgetMemberServiceTest` runs one class. None need a database. The Docker build skips tests (`-DskipTests`). The pom's `maven-surefire-plugin` passes `-XX:+EnableDynamicAgentLoading -Xshare:off` to hide Mockito's Java 21 warnings.
- **Dart:** run inside the Flutter image (the folder is mounted read only and copied, so nothing is written back):

```bash
docker run --rm -v "$PWD/src/frontend_app":/src:ro,z ghcr.io/cirruslabs/flutter:stable \
  sh -c "cp -r /src /app && cd /app && flutter pub get && flutter test"
```

The `z` on the volume is for SELinux on Fedora.

---

## 5. Backend (Spring Boot)

### 5.1 Stack

| Piece | Version / detail |
| --- | --- |
| Java | 21 |
| Spring Boot | 3.3.4 (`spring-boot-starter-parent`) |
| Build tool | Maven |
| Web | `spring-boot-starter-web` (embedded Tomcat, Jackson) |
| Database access | `spring-boot-starter-data-jpa` (Hibernate) |
| Database driver | `org.postgresql:postgresql` |
| Migrations | `flyway-core` + `flyway-database-postgresql` |
| Security | `spring-boot-starter-security` (BCrypt, stateless JWT filter, CORS) |
| Validation | `spring-boot-starter-validation` (`@NotNull`, `@NotBlank`, `@Positive`, `@Min`, `@Size`) |
| JWT | `jjwt-api`, `jjwt-impl`, `jjwt-jackson` 0.12.6. Used by `JwtService`. |
| Testing | `spring-boot-starter-test` (JUnit 5, Mockito), `spring-security-test`, Testcontainers 1.20.1 (in the pom, not used yet). Four test classes, none start Spring or need a database (5.8). |
| Packaging | `spring-boot-maven-plugin` builds one fat jar: `budget-app-0.0.1-SNAPSHOT.jar` |

No Lombok. Getters and setters are written by hand.

### 5.2 Configuration (`application.yml`)

```yaml
spring:
  datasource:
    url: jdbc:postgresql://localhost:5432/budgetapp
    username: ${DB_USER:budgetapp}
    password: ${DB_PASSWORD:localdev}
  jpa:
    hibernate:
      ddl-auto: validate                # Hibernate never changes the schema, it only checks it
  flyway:
    enabled: true                       # run migrations on startup
server:
  port: 8080
  error:
    include-message: always             # put ResponseStatusException messages in error bodies
budget:
  jwt-secret: ${JWT_SECRET:budget-buddy-dev-secret-change-me}
```

`ddl-auto: validate` means that on startup Hibernate compares every `@Entity` against the real tables, and **the app refuses to start** if they do not match. All schema changes go through Flyway.

**The JWT secret default is public** (it is in this repo), and `docker-compose.yml` does not pass `JWT_SECRET`, so today every Docker install uses it. Anyone who knows it can make a valid token for any user ID. Fix #1 in 15.1 removes the default so the app will not start without a real secret. `Keys.hmacShaKeyFor` also refuses a secret shorter than 32 bytes, which crashes startup with a `WeakKeyException`.

### 5.3 Startup sequence

1. `BudgetApplication.main` calls `SpringApplication.run`.
2. Spring connects to Postgres.
3. **Flyway** runs any migrations that have not run yet, in version order, and checks that ones already run have not been edited (checksum). An edited migration stops startup.
4. **Hibernate** validates the entities against the schema.
5. Spring creates every service, controller, repository, and filter and wires them through their constructors. `JwtService` reads the secret here.
6. Tomcat starts listening on port 8080.

### 5.4 Package layout and the five-part pattern

Package root: `com.spencerplus.budget`. Every feature lives in its own subpackage:

| File | Job |
| --- | --- |
| `V#__create_x_table.sql` | Flyway migration that creates the table |
| `X.java` | `@Entity`. One object = one row. Private fields, hand-written getters and setters. |
| `XRepository.java` | Interface extending `JpaRepository<X, UUID>`. Spring generates SQL from method names. |
| `XService.java` | `@Service`. Access check, then business logic. The only layer that touches repositories. |
| `XController.java` | `@RestController`. Maps URLs to service calls. Never touches a repository. |
| `CreateXRequest.java` | `record` for the incoming JSON body, with validation annotations. |
| `XResponse.java` | `record` for the outgoing JSON, with a static `fromEntity(...)` method. |

**Entities are never returned directly.** This keeps internal fields (most importantly `User.passwordHash`) out of responses.

**Layering rule:** Controller → Service → Repository. A Service may use another feature's repository or service. `AccessService` (in `config`) is a service that reads `BudgetMemberRepository`, `CategoryRepository`, and `IncomeSourceRepository` to look up roles.

**Delete pattern:** the controller has `@DeleteMapping("/{id}")` returning `void` (empty 200). The service looks the row up (404 if missing), checks access (403), then deletes. Child rows are removed by the database cascade (V8). Some services check existence before access and some after; making that consistent is fix #10 in 15.1.

**Computed values in responses:** the service computes them and passes them into `fromEntity`. `IncomeSourceService.toResponse(source, asOf)` builds the whole income response.

### 5.5 How entities relate in Java

Entities store foreign keys as **plain `UUID` fields** (`budgetId`, `userId`, `categoryId`), not JPA relationships. Services look up related rows themselves, and cascading deletes are handled **in the database** (V8).

IDs: `@Id @GeneratedValue private UUID id;`. Hibernate generates the UUID before the insert. The SQL `DEFAULT gen_random_uuid()` only applies to rows inserted by hand in `psql`.

Timestamps: `createdAt = LocalDateTime.now()` in Java (container time zone from `TZ`). The SQL `DEFAULT now()` only applies to manual inserts.

Enums are stored as strings (`@Enumerated(EnumType.STRING)`).

Budgeting dates (`transaction_date`, `anchor_date`, `received_date`) are `LocalDate`, with no time or time zone.

### 5.6 Security and authentication

Files in `config/`:

- **`SecurityConfig`**
  - `PasswordEncoder` bean: `BCryptPasswordEncoder` (default strength 10).
  - `SecurityFilterChain`: CSRF disabled (tokens are sent in a header, not a cookie), CORS enabled, **stateless** sessions, anonymous authentication disabled.
  - Rules: `POST /api/users` and `POST /api/users/login` are open; every other `/api/**` route needs a valid token; everything else (the web app's static files) is open.
  - A missing or bad token returns **401** with `{"message":"Sign in required"}` from the authentication entry point.
  - `JwtAuthFilter` is added before `UsernamePasswordAuthenticationFilter`. A `FilterRegistrationBean` with `setEnabled(false)` stops Spring Boot from also registering it as a plain servlet filter (which would run it twice).
  - `CorsConfigurationSource`: any origin (`setAllowedOriginPatterns("*")`), methods `GET, POST, PUT, PATCH, DELETE, OPTIONS`, any header. Safe enough with bearer tokens (no cookies to steal), but can be tightened later.
- **`JwtService`**: `issue(userId)` makes an HS256 token with the user ID as the subject, issued now, **expiring in 7 days**. `parse(token)` checks the signature and expiry and returns the user ID. There is no refresh token and no way to revoke a token; signing out only forgets it on the device.
- **`JwtAuthFilter`**: reads `Authorization: Bearer <token>`. A valid token puts the user's `UUID` in the security context as the principal. An invalid or expired token clears the context and the request continues unauthenticated, so the rules above turn it into a 401.
- **`AccessService`**: every service calls one of these before doing anything.

| Method | Passes when | Otherwise |
| --- | --- | --- |
| `currentUserId()` | there is a signed in user | 401 |
| `requireSelf(userId)` | `userId` is the signed in user | 403 "You can only access your own account" |
| `requireMember(budgetId)` | the signed in user has any membership row on the budget | 403 "You are not a member of this budget" (also for a budget that does not exist) |
| `requireEditor(budgetId)` | member with role `OWNER` or `EDITOR` | 403 "Viewers cannot change this budget" |
| `requireOwner(budgetId)` | member with role `OWNER` | 403 "Only the owner can do that" |
| `requireCategoryMember/Editor(categoryId)` | looks up the category (404 if missing), then member/editor of its budget | 404 or 403 |
| `requireIncomeMember/Editor(incomeSourceId)` | looks up the source (404 if missing), then member/editor of its budget | 404 or 403 |

Who can do what:

| Action | Viewer | Editor | Owner |
| --- | --- | --- | --- |
| Read a budget and everything in it | yes | yes | yes |
| Add or delete categories, expenses, income sources, income entries; edit income sources | no | yes | yes |
| Rename or delete the budget | no | no | yes |
| Add or remove members | no | no | yes |

Editors can change or delete **anyone's** expenses and income on the budget, not only their own.

### 5.7 Validation and errors

- Request records use Jakarta validation. `@Size` matches the column sizes (100 for names and titles, 255 for email, merchant, and description; password max 100). A bad body returns **400**.
- An unknown enum value, badly formatted UUID, or bad date fails JSON parsing and returns **400**.
- `ApiExceptionHandler` (`@RestControllerAdvice`):
  - `MethodArgumentNotValidException` → **400** `{"message": "<first field error>"}`.
  - `DataIntegrityViolationException` → **409** `{"message": "That conflicts with data already saved"}`. This also catches CHECK constraint failures, which are really bad input.
- Services throw `ResponseStatusException`:
  - **400**: recurring category without `frequency` and `anchorDate`, or a goal with either; `periods` outside 1 to 60; history for a goal; `from` after `to`; income schedule rules (7.6); adding a member with role `OWNER`.
  - **401**: no token or a bad token; wrong password on login.
  - **403**: any `AccessService` check (5.6).
  - **404**: a row that does not exist. Note: **login with an unknown email returns 404 "User not found"** while a wrong password returns 401, which tells an attacker which emails have accounts. Fix #6 in 15.1.
  - **409**: deleting the `OWNER` membership; a duplicate member; a duplicate signup email.
- `ResponseStatusException` bodies are Spring's default shape (`timestamp, status, error, message, path`); `ApiExceptionHandler` bodies only have `message`. The client reads `message` from either.

### 5.8 Tests

| Class | Tests | What |
| --- | --- | --- |
| `IncomeSourcePayDatesTest` | 8 | Pay date math, received, expected, next payday. Service built with `null` dependencies. |
| `CategoryPeriodTest` | 3 | Jan 31 monthly anchor, weekly boundaries, a date before the anchor. |
| `BudgetMemberServiceTest` | 6 | Every branch of `createBudgetMember`, with Mockito mocks. **`AccessService` is a mock that always passes**, so `missingBudgetIsNotFound` tests a 404 that cannot happen anymore (the owner check runs first and returns 403), and no test covers the 403 path. Fix #9. |
| `UserServiceTest` | 3 | Duplicate email (no hashing, no save), race on save, new user hashed. |

### 5.9 JSON format

- Field names are the Java record component names in camelCase.
- `UUID` → string. `LocalDate` → `"2026-10-27"`. `LocalDateTime` → `"2026-10-27T23:24:29.508124"` (no time zone). Enums → their name.
- Money → whole number of cents (`4250` = $42.50).
- Missing optional values → `null`.
- Endpoints that return a single `long` (totals, remaining) return a bare number.
- Deletes return an empty body with status 200.
- Query parameter dates (`from`, `to`, `asOf`) use `yyyy-MM-dd`.

---

## 6. Database (Postgres and Flyway)

### 6.1 Migrations

Located in `src/main/resources/db/migration/`. **Never edit a migration that has already run.** Add a new file instead. **The next one is `V9__...sql`.** File name format: `V<number>__<description>.sql` (two underscores).

| File | What it does |
| --- | --- |
| `V1__create_users_table.sql` | `users` |
| `V2__create_budget_table.sql` | `budgets` (owner is a user) |
| `V3__create_budget_members_table.sql` | `budget_members` (unique per budget and user) |
| `V4__create_income_sources_table.sql` | `income_sources`, with `anchor_date`, `second_pay_day`, and three CHECK constraints |
| `V5__create_income_entries_table.sql` | `income_entries` |
| `V6__create_categories_table.sql` | `categories`, with `anchor_date` and its CHECK constraint |
| `V7__create_transactions_table.sql` | `transactions` |
| `V8__cascade_deletes.sql` | Replaces five foreign keys with `ON DELETE CASCADE` versions |

Income tables (V4, V5) come before categories (V6) because of the Budget and Category redesign partway through the project.

**Pre-release exceptions, made on purpose:** V6 was edited on November 3, 2026 (category `anchor_date`) and V4 on November 4, 2026 (income `anchor_date`, `second_pay_day`, CHECK constraints). Both times every database was wiped with `docker compose down -v`.

**Once the app is on the server with real data, V1 to V8 are frozen for good.** Every later change, starting with V9 (fix #5: lowercase email index and foreign key indexes), goes in a new file.

### 6.2 Tables

All primary keys are `UUID`. All tables have `created_at TIMESTAMP NOT NULL DEFAULT now()`.

**`users`**

| Column | Type | Notes |
| --- | --- | --- |
| `id` | UUID | PK |
| `first_name` | VARCHAR(100) | NOT NULL |
| `last_name` | VARCHAR(100) | NOT NULL |
| `email` | VARCHAR(255) | NOT NULL, UNIQUE. **Case sensitive today** (fix #5). |
| `password_hash` | VARCHAR(255) | NOT NULL, BCrypt hash |
| `birthday` | DATE | optional |

**`budgets`**

| Column | Type | Notes |
| --- | --- | --- |
| `id` | UUID | PK |
| `title` | VARCHAR(100) | NOT NULL |
| `owner_id` | UUID | NOT NULL, FK → `users.id` (no cascade) |

**`budget_members`**

| Column | Type | Notes |
| --- | --- | --- |
| `id` | UUID | PK |
| `budget_id` | UUID | NOT NULL, FK → `budgets.id` **ON DELETE CASCADE** |
| `user_id` | UUID | NOT NULL, FK → `users.id` |
| `role` | VARCHAR(20) | `OWNER`, `EDITOR`, `VIEWER` |
| | | `UNIQUE (budget_id, user_id)` |

**`categories`**

| Column | Type | Notes |
| --- | --- | --- |
| `id` | UUID | PK |
| `budget_id` | UUID | NOT NULL, FK → `budgets.id` **ON DELETE CASCADE** |
| `name` | VARCHAR(100) | NOT NULL |
| `category_type` | VARCHAR(20) | `RECURRING` or `GOAL` |
| `frequency` | VARCHAR(20) | nullable. `DAILY, WEEKLY, BIWEEKLY, MONTHLY, QUARTERLY, SEMIANNUALLY, YEARLY`. Required for recurring, null for goals (enforced by the service). |
| `amount_cents` | BIGINT | NOT NULL. Limit per period (recurring) or target (goal). |
| `anchor_date` | DATE | nullable. First day of the first period. Null for goals. |
| | | `CHECK ((category_type = 'RECURRING' AND anchor_date IS NOT NULL) OR (category_type = 'GOAL' AND anchor_date IS NULL))` |

**`transactions`**

| Column | Type | Notes |
| --- | --- | --- |
| `id` | UUID | PK |
| `category_id` | UUID | NOT NULL, FK → `categories.id` **ON DELETE CASCADE** |
| `user_id` | UUID | NOT NULL, FK → `users.id` (who logged it) |
| `merchant` | VARCHAR(255) | optional |
| `description` | VARCHAR(255) | optional |
| `amount_cents` | BIGINT | NOT NULL |
| `transaction_date` | DATE | NOT NULL. Decides which period it counts toward. |

**`income_sources`**

| Column | Type | Notes |
| --- | --- | --- |
| `id` | UUID | PK |
| `user_id` | UUID | NOT NULL, FK → `users.id` (who earns it) |
| `budget_id` | UUID | NOT NULL, FK → `budgets.id` **ON DELETE CASCADE** |
| `name` | VARCHAR(100) | NOT NULL |
| `amount_cents` | BIGINT | NOT NULL. Amount of each paycheck (0 for irregular). |
| `frequency` | VARCHAR(20) | NOT NULL. `WEEKLY, BIWEEKLY, SEMIMONTHLY, MONTHLY, IRREGULAR` |
| `auto_generate` | BOOLEAN | NOT NULL, default false. Means "scheduled paycheck" to the client. Nothing runs on a schedule. |
| `anchor_date` | DATE | nullable. One real payday. Required except for `IRREGULAR`, which must be null. |
| `second_pay_day` | INTEGER | nullable. Second day of the month (1 to 31) for `SEMIMONTHLY` only. |
| | | `chk_income_sources_frequency`, `chk_income_sources_anchor_date`, `chk_income_sources_second_pay_day` (the last includes an explicit `IS NOT NULL`, because `NULL BETWEEN 1 AND 31` is NULL and a CHECK passes on NULL) |

**`income_entries`**

| Column | Type | Notes |
| --- | --- | --- |
| `id` | UUID | PK |
| `income_source_id` | UUID | NOT NULL, FK → `income_sources.id` **ON DELETE CASCADE** |
| `amount_cents` | BIGINT | NOT NULL |
| `received_date` | DATE | NOT NULL |

Flyway also creates `flyway_schema_history`.

**Indexes:** only the primary keys and the two UNIQUE constraints. Postgres does **not** index foreign keys on its own. Fix #5 adds them in V9.

### 6.3 Relationships and cascades

```
users ─┬─< budgets (owner_id)
       ├─< budget_members >─┐
       ├─< transactions     │
       └─< income_sources   │
                            │
budgets ─┬─< budget_members ┘        (CASCADE)
         ├─< categories ─< transactions          (CASCADE, CASCADE)
         └─< income_sources ─< income_entries    (CASCADE, CASCADE)
```

Deleting a budget removes its members, categories, their transactions, its income sources, and their entries in one statement.

Foreign keys pointing at `users` have **no cascade**, and there is no endpoint to delete a user. **Open design question, decided after launch:** what happens to budgets a deleted user owns (delete them, hand ownership to another member, or block the delete until ownership is transferred), and to the transactions and income they logged on budgets other people still use (keep them under a "former member" placeholder, or delete them). Shared budgets are what make this hard: deleting the user's rows could change another household member's history.

### 6.4 Design decisions

- **Money is `BIGINT` cents**, never floating point.
- **Derived values are never stored.** Budget totals, category remaining, every period, and every month's income are calculated on request.
- **One anchor date per category** defines all its periods. The client turns friendly choices ("1st of the month", "weeks start Friday") into that one date.
- **Categories cannot be edited.** History computed from current settings stays accurate.
- **One income source has exactly one destination budget.** A split paycheck is two sources.
- **Scheduled income is calculated, not logged**; **irregular income is logged.**
- **The anchor is a fixed payday, not a "next" payday**, so it never goes stale.
- **Creating a budget also creates the owner's `OWNER` membership**, in one transaction. That membership cannot be deleted on its own (409), and `POST /api/budgetmembers` rejects role `OWNER` (400).
- **Duplicates are checked in Java and guaranteed by the database** (members and signup emails). A race past the Java check hits the UNIQUE constraint and becomes the same 409.
- **The server decides who did it.** Expenses and income sources are saved with the signed in user's ID from the token, never an ID from the request body.

---

## 7. Backend features, one by one

### 7.1 `user`

- **Entity** `User`: `id, firstName, lastName, email, passwordHash, birthday, createdAt`.
- **Repository** `UserRepository`: `findByEmail(String)` (exact match, case sensitive).
- **Service** `UserService`:
  - `createUser(...)`: 409 if `findByEmail` finds the email (checked before hashing, since BCrypt is slow on purpose). Hashes, then `saveAndFlush`; a `DataIntegrityViolationException` (race) becomes the same 409. Emails are stored as typed, with no trimming or lowercasing.
  - `findByEmail(email)`: 404 if missing.
  - `login(email, rawPassword)`: `findByEmail` (so an unknown email is **404**), then `passwordEncoder.matches` (wrong password is **401** "Invalid email or password").
- **Controller** `UserController` at `/api/users`:
  - `POST /api/users` (open) with `CreateUserRequest(firstName, lastName, email, password, birthday?)`. Returns `AuthResponse`. **Anyone who can reach the server can sign up** (fix #7).
  - `POST /api/users/login` (open) with `LoginRequest(email, password)`. Returns `AuthResponse`.
  - `GET /api/users/by-email?email=` (token required). Returns `UserLookupResponse(id, firstName, lastName)`. Any signed in user can look up any email. The app uses it to turn an email into a user ID when adding a member.
- **`AuthResponse`**: `token, id, firstName, lastName, email, birthday, createdAt`.
- `UserResponse` still exists but no endpoint returns it now.
- No update, password change, password reset, or delete for users.

### 7.2 `budget`

- **Entity** `Budget`: `id, title, ownerId, createdAt`.
- **Repository** `BudgetRepository`: `findByOwnerId` (unused).
- **Service** `BudgetService`:
  - `createBudget(title, ownerId)`: `requireSelf(ownerId)`, then `@Transactional` save of the budget and the `OWNER` membership.
  - `listForUser(userId)`: `requireSelf(userId)`, then every budget the user is a member of.
  - `deleteBudget(id)`: 404 if missing, then `requireOwner`, then delete (cascade).
  - `updateBudget(id, title)`: 404 if missing, then `requireOwner`, then rename.
  - `getTotal(id)`: `requireMember`; sum of **recurring** category limits (goals skipped).
  - `getRemainingBalance(id)`: `requireMember`; sum of each **recurring** category's current period remainder.
  - `getIncome(id, asOf)`: `requireMember` (so a missing budget is 403, not 404), then received and expected for every source.
- **Controller** `BudgetController` at `/api/budgets`: `POST`, `GET ?userId=`, `PUT /{id}` with `UpdateBudgetRequest(title)`, `DELETE /{id}`, `GET /{id}/total`, `GET /{id}/remaining`, `GET /{id}/income?asOf=`.
- **Responses**: `BudgetResponse(id, title, ownerId, createdAt)`, `BudgetIncomeResponse(budgetId, asOf, receivedThisMonthCents, expectedThisMonthCents)`.

`ownerId` and `userId` in these requests must equal the signed in user, which makes them redundant (fix #8 takes them from the token instead).

### 7.3 `budgetmembers`

- **Entity** `BudgetMember`: `id, budgetId, userId, role, createdAt`. Nested enum `Role { OWNER, EDITOR, VIEWER }`.
- **Repository**: `findByUserId`, `findByBudgetId`, `findByBudgetIdAndUserId`.
- **Service** `BudgetMemberService`:
  - `createBudgetMember(budgetId, userId, role)`, in this order: `requireOwner(budgetId)` (403, also for a budget that does not exist); role `OWNER` → 400; budget missing → 404 (cannot be reached anymore, see 5.8); user missing → 404; already a member → 409; `saveAndFlush`, with a constraint race → 409.
  - `deleteBudgetMember(memberId)`: 404 if missing, `requireOwner`, 409 for the `OWNER` row, then delete. The ID is the **membership row's ID**.
  - `listForBudget(budgetId)`: `requireMember`, then each member with a display name. Returns `BudgetMemberView`.
- **Records**: `BudgetMemberView(id, budgetId, userId, name, role)` (own file now), `BudgetMemberResponse(id, budgetId, userId, role)` (POST response).
- **Controller** at `/api/budgetmembers`: `POST`, `GET /budget/{budgetId}`, `DELETE /{id}`.

There is no way to change a member's role, transfer ownership, or leave a budget.

### 7.4 `category`

- **Entity** `Category`: `id, budgetId, name, categoryType, frequency, amountCents, createdAt, anchorDate`. Nested enums `CategoryType { RECURRING, GOAL }` and `Frequency { DAILY, WEEKLY, BIWEEKLY, MONTHLY, QUARTERLY, SEMIANNUALLY, YEARLY }`.
- **Records**: `CreateCategoryRequest(budgetId, name, categoryType, frequency?, amountCents @Positive, anchorDate?)`, `CategoryResponse(... , anchorDate, periodStart, periodEnd)`, `CategoryPeriod(start, end)` (internal), `CategoryPeriodResponse(periodStart, periodEnd, limitCents, spentCents, remainingCents)`.
- **Service** `CategoryService`:
  - `createCategory`: `requireEditor(budgetId)`, then the recurring/goal rules (400), then save.
  - `deleteCategory`: `requireCategoryEditor` (404/403), then delete (cascade).
  - `getCategory`: `requireCategoryMember` (404/403). Used by remaining and history.
  - `getRemainingAmount`: goals subtract every transaction; recurring subtract the current period's.
  - `getCurrentPeriod(category)`: period containing the **server's** today, or null for goals.
  - `getHistory(id, periods)`: newest first, back to the anchor or `periods` rows. 400 for goals or `periods` outside 1 to 60.
  - `getPeriodContaining(frequency, anchor, date)`: public pure date math (tested).
  - `getCategoriesForBudget`: `requireMember`.
- **Controller** at `/api/categories`: `POST`, `GET /budget/{budgetId}`, `GET /{id}/remaining`, `GET /{id}/history?periods=` (default 6), `DELETE /{id}`.

### 7.5 `transaction`

- **Entity** `Transaction`: `id, categoryId, userId, merchant, description, amountCents, transactionDate, createdAt`.
- **Repository**: `findByCategoryId`, `findByUserId` (unused), `findByCategoryIdAndTransactionDateBetween`, `...GreaterThanEqual`, `...LessThanEqual`.
- **Service** `TransactionService`:
  - `createTransaction`: `requireCategoryEditor`, then saves with `userId = currentUserId()`. **The `userId` in the request is required by validation but ignored** (fix #8).
  - `deleteTransaction`: 404 if missing, then `requireCategoryEditor`.
  - `getTransactionForCategory(categoryId, from?, to?)`: `requireCategoryMember`; branches on which bounds are given (no `LocalDate.MIN`/`MAX`, which Postgres cannot store); `from` after `to` → 400.
- **Controller** at `/api/transactions`: `POST`, `GET /category/{categoryId}?from=&to=`, `DELETE /{id}`.

No check that `transactionDate` is not in the future.

### 7.6 `incomesource`

- **Entity** `IncomeSource`: `id, userId, budgetId, name, amountCents, frequency, autoGenerate, anchorDate, secondPayDay, createdAt`. Nested enum `Frequency { WEEKLY, BIWEEKLY, SEMIMONTHLY, MONTHLY, IRREGULAR }`.
- **Records**: `CreateIncomeSourceRequest(userId, budgetId, name, amountCents @Min(0), frequency, autoGenerate, anchorDate?, secondPayDay?)`, `UpdateIncomeSourceRequest(name, amountCents, frequency, anchorDate?, secondPayDay?)`, `IncomeSourceResponse(..., receivedThisMonthCents, expectedThisMonthCents, nextPayDate, createdAt)`.
- **Service** `IncomeSourceService`:
  - `createIncomeSource`: `requireEditor(budgetId)`, `validateSchedule`, saves with `userId = currentUserId()`. **The request's `userId` is ignored** (fix #8).
  - `updateIncomeSource`: `requireIncomeEditor` (404/403), `validateSchedule`, save. Cannot change the person, budget, or `autoGenerate`.
  - `deleteIncomeSource`: `requireIncomeEditor`, delete (cascade).
  - `listForBudget`: `requireMember`.
  - `toResponse(source, asOf)`, `getReceivedCents`, `getExpectedCents`, `getNextPayDate`, `getPayDates`, and helpers `addEveryNDays`, `addMonthly`, `addSemimonthly` (section 9.4).
  - `validateSchedule` (400s): `IRREGULAR` has no anchor and no second day; every other frequency needs an anchor; `SEMIMONTHLY` needs a second day 1 to 31 that differs from the anchor's day; no other frequency may have a second day.
- **Controller** at `/api/incomesources`: `GET /budget/{budgetId}?asOf=` (defaults to the server's today), `POST`, `PUT /{id}`, `DELETE /{id}`. POST and PUT answer with the server's today.

### 7.7 `incomeentry`

- **Entity** `IncomeEntry`: `id, incomeSourceId, amountCents, receivedDate, createdAt`.
- **Repository**: `findByIncomeSourceId`, `findByIncomeSourceIdAndReceivedDateBetween`.
- **Service** `IncomeEntryService`: `createIncomeEntry` (`requireIncomeEditor`), `deleteIncomeEntry` (404, then `requireIncomeEditor`), `listForSource` (`requireIncomeMember`), `getTotalCentsBetween` (no access check; only called from `IncomeSourceService` after its own check).
- **Controller** at `/api/incomeentries`: `POST`, `GET /source/{incomeSourceId}` (plain for loop), `DELETE /{id}`.

An entry can be logged against a **scheduled paycheck**, not only irregular income. It is saved, but paycheck totals come from the schedule, so the entry is never counted anywhere. The app only shows the Log button for side hustles, so this can only happen through curl. Stretch fix: reject it with a 400.

---

## 8. API reference

Base URL: `http://localhost:8080`. All bodies are JSON. **Every route except signup and login needs `Authorization: Bearer <token>`.** The "Who" column is the minimum role on the budget involved.

| Method | Path | Body / params | Who | Returns |
| --- | --- | --- | --- | --- |
| POST | `/api/users` | `firstName, lastName, email, password, birthday?` | anyone | `AuthResponse`, 409 duplicate email |
| POST | `/api/users/login` | `email, password` | anyone | `AuthResponse`, 404 unknown email, 401 wrong password |
| GET | `/api/users/by-email?email=` | | any signed in user | `{id, firstName, lastName}` or 404 |
| POST | `/api/budgets` | `title, ownerId` (must be you) | signed in | `BudgetResponse` |
| GET | `/api/budgets?userId=` | must be you | signed in | `BudgetResponse[]` |
| PUT | `/api/budgets/{id}` | `title` | owner | `BudgetResponse` |
| DELETE | `/api/budgets/{id}` | | owner | empty 200, 404 |
| GET | `/api/budgets/{id}/total` | | viewer | cents (recurring limits only) |
| GET | `/api/budgets/{id}/remaining` | | viewer | cents (recurring only) |
| GET | `/api/budgets/{id}/income?asOf=` | `asOf` optional | viewer | `BudgetIncomeResponse` |
| POST | `/api/budgetmembers` | `budgetId, userId, role` (`EDITOR`/`VIEWER`) | owner | `BudgetMemberResponse`, 400, 404, 409 |
| GET | `/api/budgetmembers/budget/{budgetId}` | | viewer | `[{id, budgetId, userId, name, role}]` |
| DELETE | `/api/budgetmembers/{id}` | membership ID | owner | empty 200, 404, 409 (owner) |
| POST | `/api/categories` | `budgetId, name, categoryType, frequency?, amountCents, anchorDate?` | editor | `CategoryResponse`, 400 |
| GET | `/api/categories/budget/{budgetId}` | | viewer | `CategoryResponse[]` with current period |
| GET | `/api/categories/{id}/remaining` | | viewer | cents |
| GET | `/api/categories/{id}/history?periods=` | 1 to 60, default 6 | viewer | `CategoryPeriodResponse[]` newest first |
| DELETE | `/api/categories/{id}` | | editor | empty 200, 404 |
| POST | `/api/transactions` | `categoryId, userId (ignored), merchant?, description?, amountCents, transactionDate` | editor | `TransactionResponse` |
| GET | `/api/transactions/category/{categoryId}?from=&to=` | both optional | viewer | `TransactionResponse[]`, 400 if from > to |
| DELETE | `/api/transactions/{id}` | | editor | empty 200, 404 |
| POST | `/api/incomesources` | `userId (ignored), budgetId, name, amountCents, frequency, autoGenerate, anchorDate?, secondPayDay?` | editor | `IncomeSourceResponse`, 400 |
| GET | `/api/incomesources/budget/{budgetId}?asOf=` | `asOf` optional | viewer | `IncomeSourceResponse[]` |
| PUT | `/api/incomesources/{id}` | `name, amountCents, frequency, anchorDate?, secondPayDay?` | editor | `IncomeSourceResponse`, 400, 404 |
| DELETE | `/api/incomesources/{id}` | | editor | empty 200, 404 |
| POST | `/api/incomeentries` | `incomeSourceId, amountCents, receivedDate` | editor | `IncomeEntryResponse` |
| GET | `/api/incomeentries/source/{incomeSourceId}` | | viewer | `IncomeEntryResponse[]` |
| DELETE | `/api/incomeentries/{id}` | | editor | empty 200, 404 |

Any route can also return 401 (no token or bad token) and 403 (not allowed).

**Not implemented:** updates for transactions, members, and income entries (categories stay fixed on purpose); anything for changing roles, transferring ownership, leaving a budget, changing or resetting a password, or deleting a user.

### JSON examples

A recurring category from `GET /api/categories/budget/{budgetId}`:

```json
{
  "id": "4915fdae-...",
  "budgetId": "4532940b-...",
  "name": "Dining Out",
  "categoryType": "RECURRING",
  "frequency": "WEEKLY",
  "amountCents": 7500,
  "createdAt": "2026-11-03T22:20:11.120391",
  "anchorDate": "2026-09-04",
  "periodStart": "2026-10-30",
  "periodEnd": "2026-11-05"
}
```

A goal has `null` for `frequency`, `anchorDate`, `periodStart`, and `periodEnd`.

One history row: `{ "periodStart": "2026-08-01", "periodEnd": "2026-08-31", "limitCents": 100000, "spentCents": 117120, "remainingCents": -17120 }`

A biweekly paycheck from `GET /api/incomesources/budget/{budgetId}?asOf=2026-11-04`:

```json
{
  "id": "138c5d4c-...",
  "userId": "e74bf673-...",
  "budgetId": "fd7b50c8-...",
  "name": "Paycheck",
  "amountCents": 200000,
  "frequency": "BIWEEKLY",
  "autoGenerate": true,
  "anchorDate": "2026-10-24",
  "secondPayDay": null,
  "receivedThisMonthCents": 0,
  "expectedThisMonthCents": 400000,
  "nextPayDate": "2026-11-07",
  "createdAt": "2026-11-04T20:43:22.581626"
}
```

`AuthResponse` from signup or login:

```json
{ "token": "eyJhbGciOiJIUzI1NiJ9...", "id": "e74bf673-...", "firstName": "Ada", "lastName": "Lovelace", "email": "ada@example.com", "birthday": null, "createdAt": "2026-11-22T18:02:11.4" }
```

### Example walkthrough with curl

Signup and login print a token. Save it in a shell variable and send it on every other call. Store IDs the same way instead of pasting placeholders (pasting `REAL_..._ID` literally is a common slip).

```bash
# 1. Create a user and keep the token and id
RESP=$(curl -s -X POST http://localhost:8080/api/users \
  -H "Content-Type: application/json" \
  -d '{"firstName":"Ada","lastName":"Lovelace","email":"ada@example.com","password":"secret123"}')
TOKEN=$(echo "$RESP" | python3 -c "import sys,json;print(json.load(sys.stdin)['token'])")
ME=$(echo "$RESP" | python3 -c "import sys,json;print(json.load(sys.stdin)['id'])")
AUTH="Authorization: Bearer $TOKEN"

# Later, log in again instead of signing up
TOKEN=$(curl -s -X POST http://localhost:8080/api/users/login -H "Content-Type: application/json" \
  -d '{"email":"ada@example.com","password":"secret123"}' | python3 -c "import sys,json;print(json.load(sys.stdin)['token'])")

# 2. Create a budget (also creates the OWNER membership)
BUDGET=$(curl -s -X POST http://localhost:8080/api/budgets -H "$AUTH" -H "Content-Type: application/json" \
  -d "{\"title\":\"Household\",\"ownerId\":\"$ME\"}" | python3 -c "import sys,json;print(json.load(sys.stdin)['id'])")

# 3. A $400/month grocery limit that resets on the 1st
CAT=$(curl -s -X POST http://localhost:8080/api/categories -H "$AUTH" -H "Content-Type: application/json" \
  -d "{\"budgetId\":\"$BUDGET\",\"name\":\"Groceries\",\"categoryType\":\"RECURRING\",\"frequency\":\"MONTHLY\",\"amountCents\":40000,\"anchorDate\":\"2026-11-01\"}" \
  | python3 -c "import sys,json;print(json.load(sys.stdin)['id'])")

# 4. Log a $42.50 purchase (userId is still required by validation but the server uses the token)
curl -s -X POST http://localhost:8080/api/transactions -H "$AUTH" -H "Content-Type: application/json" \
  -d "{\"categoryId\":\"$CAT\",\"userId\":\"$ME\",\"merchant\":\"Kroger\",\"amountCents\":4250,\"transactionDate\":\"2026-11-03\"}"; echo

# 5. Remaining this period, and the last 6 periods
curl -s -H "$AUTH" http://localhost:8080/api/categories/$CAT/remaining; echo
curl -s -H "$AUTH" "http://localhost:8080/api/categories/$CAT/history?periods=6"; echo

# 6. A $2,000 paycheck every 2 weeks, with Oct 24 as a real payday
curl -s -X POST http://localhost:8080/api/incomesources -H "$AUTH" -H "Content-Type: application/json" \
  -d "{\"userId\":\"$ME\",\"budgetId\":\"$BUDGET\",\"name\":\"Paycheck\",\"amountCents\":200000,\"frequency\":\"BIWEEKLY\",\"autoGenerate\":true,\"anchorDate\":\"2026-10-24\"}"; echo

# 7. Income as of a given day
curl -s -H "$AUTH" "http://localhost:8080/api/budgets/$BUDGET/income?asOf=2026-11-07"; echo

# 8. No token → 401
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8080/api/budgets?userId=$ME

# 9. Delete the budget (cascades to everything under it)
curl -i -X DELETE -H "$AUTH" http://localhost:8080/api/budgets/$BUDGET
```

Responses that return one object end without a newline; `; echo` adds one.

---

## 9. Derived values, category periods, and income

Everything here is calculated on request in the service layer, using plain for loops. Nothing is stored.

### 9.1 How periods work

Period `0` starts on the anchor. Period `n` starts at `anchor + n × step` and ends the day before period `n + 1`. Both ends are inclusive.

| Frequency | Start of period `n` |
| --- | --- |
| DAILY | `anchor.plusDays(n)` |
| WEEKLY | `anchor.plusWeeks(n)` |
| BIWEEKLY | `anchor.plusWeeks(2n)` |
| MONTHLY | `anchor.plusMonths(n)` |
| QUARTERLY | `anchor.plusMonths(3n)` |
| SEMIANNUALLY | `anchor.plusMonths(6n)` |
| YEARLY | `anchor.plusYears(n)` |

`getPeriodIndex` estimates `n` with `ChronoUnit`, then corrects it with two small loops.

- **Always measured from the anchor, never chained.** A Jan 31 anchor gives Feb 28 (or 29), Mar 31, Apr 30.
- **A date before the anchor** is treated as period 0.
- **"Today" is `LocalDate.now()`** in the API container (`TZ`). Without `TZ` the container is UTC and flips to the next day at 7 PM Eastern.

### 9.2 The calculations

```
category remaining (recurring) = amountCents − sum(transactions in the current period)
category remaining (goal)      = amountCents − sum(all transactions)
history row                    = limit, spent in that period, limit − spent
budget total                   = sum(amountCents of RECURRING categories)          (goals skipped)
budget remaining               = sum(current period remaining of RECURRING categories)
```

### 9.3 Limitations

- Budget level totals still add periods of different lengths (a weekly limit plus a monthly one). The client does not call these endpoints.
- History runs one query per period (up to 60), and uses the category's current `amountCents` for every past period. Correct only because categories cannot be edited.
- Category periods use the server's today; income uses the client's `asOf`. Near midnight for someone in another time zone, the two can disagree.

### 9.4 Income paydays and month totals

All in `IncomeSourceService`.

| Frequency | Paydays |
| --- | --- |
| WEEKLY | `anchor.plusDays(7n)` |
| BIWEEKLY | `anchor.plusDays(14n)` |
| MONTHLY | `anchor.plusMonths(n)` (Jan 31 → Feb 28 → Mar 31) |
| SEMIMONTHLY | The anchor's day and `secondPayDay` each month, earlier first; days past the month's end use the last day; the same date twice counts once |
| IRREGULAR | none |

Nothing is paid before the anchor. Weekly and biweekly find the first index with rounded up division.

```
received this month = amountCents × paydays from the 1st through asOf
expected this month = amountCents × paydays in all of asOf's month
next pay date       = first payday after asOf (the anchor if it is in the future; null for irregular)

irregular: received = entries from the 1st through asOf; expected = entries in the whole month
```

The payday itself counts as received. A biweekly $2,000 paycheck expects $4,000 in most months and $6,000 in months with three paydays.

Example, $2,000 biweekly anchored Oct 24, 2026:

| asOf | Received | Expected | Next |
| --- | --- | --- | --- |
| Nov 6 | 0 | 400000 | Nov 7 |
| Nov 7 | 200000 | 400000 | Nov 21 |
| Nov 21 | 400000 | 400000 | Dec 5 |
| Jan 31, 2027 | 600000 | 600000 | Feb 13 |

The client sends its own date as `asOf`. The same math exists in Dart (`payDatesBetween` in `models.dart`) for local only mode and offline use, tested against the same cases.

---

## 10. Frontend (Flutter)

### 10.1 What Flutter is, briefly

Flutter is Google's UI toolkit. You write the app once in **Dart**, and it compiles for each platform. Everything on screen is a **widget**. A `StatefulWidget` has a `State` that calls `setState` to redraw. A `FutureBuilder` shows one thing while a request loads and another when it finishes.

Dart notes for Java developers: a leading underscore makes something **private to its file**. `is!` means "is not an instance of". `...[a, b]` spreads a list, and `if (x) widget` inside a list adds the widget only when `x` is true.

### 10.2 Folder roles

- **`lib/`**: all of the app's real code.
- **`pubspec.yaml`**: package `frontend_app`, version `1.0.0+1`, Dart SDK `^3.11.5`, dependencies `http`, `shared_preferences`, `cupertino_icons`; dev `flutter_test`, `flutter_lints`.
- **`test/`**: `widget_test.dart` (2 widget tests, local only mode), `pay_dates_test.dart` (7 tests), `account_session_test.dart` (a remote account is saved with its token and without its password).
- **`web/`**: `index.html` and `manifest.json` (title and name Budget Buddy, theme color `#070B14`), the Spencer+ favicon and icons, and the logo source images.
- **`android/`, `ios/`, `linux/`, `macos/`, `windows/`**: native shells. `GeneratedPluginRegistrant`, `ephemeral/`, `flutter_export_environment.sh`, `Generated.xcconfig`, and `android/local.properties` are generated and should be gitignored.

### 10.3 Two modes: local only and remote

```dart
const apiBaseUrl = String.fromEnvironment('API_BASE', defaultValue: '');
```

- **Local only mode** (`API_BASE` empty): no network. Everything is saved on the device with `shared_preferences`, including the account's password in plain text (it is only a device lock). No category periods (the server computes them), so categories show all time totals; income works through the Dart payday math. Kept for a future simple single user mobile app.
- **Remote mode**: adds and deletes go to the API with the saved token, then everything is reloaded. A copy of the last data is cached on the device. The server's income numbers are not saved in that copy.

The mode is baked into each build. **The Docker web build uses `http://localhost:8080`**, so the web app only works in a browser on the server itself (fix #2).

### 10.4 `lib/` file by file

**`main.dart`**: `BudgetApp` creates one `Ledger` and calls `load()`. `HomeShell` shows a spinner until loaded, `AccountScreen` when not signed in, otherwise three tabs (Overview, Budgets, Income) in an `IndexedStack`. **When `ledger.error` is set, a red banner shows above the tabs.**

**`ledger.dart`**: `Ledger extends ChangeNotifier`, the app's state.

State: `budgets`, `incomes`, `account`, `signedIn`, `loaded`, `error`, and a private `BudgetApi _api` (which holds the current token).

| Method | Local only mode | Remote mode |
| --- | --- | --- |
| `load()` | Reads the saved JSON (`budget_buddy_ledger_v2`, falls back to `_v1`) | Same. If signed in with a saved token, sets it on `_api` and calls `_refreshFromApi()`. A **401** signs out, removes the token, and shows "Sign in again. The saved session is no longer valid." Any other failure keeps the cached data and shows "Could not reach the budget API." |
| `createAccount` | Saves locally | `POST /api/users`; saves the account **with the token and without the password** |
| `signIn` | Compares to the device's saved account | `POST /api/users/login`; same saving as above. Returns `true` right away; failures show in `error` |
| `signOut` | `signedIn = false` | Also clears the token. **The account (email) and the cached budgets and income stay on the device** (fix #13) |
| `addBudget` | Inserts locally | `POST /api/budgets`, then `addMember` for each extra person that has an email |
| `deleteBudget`, `addCategory`, `removeCategory`, `addExpense`, `removeExpense`, `addIncome`, `logSideHustle`, `removePayment`, `removeIncome` | Local change | The matching API call |
| `addMember` | Adds locally (unique name) | Looks up the email, then `POST /api/budgetmembers`. Email required. |
| `removeMember` | Removes locally (never the owner) | `DELETE /api/budgetmembers/{member.id}` |
| `updatePaycheck` | Edits locally | Edits the object first, then `PUT /api/incomesources/{id}` |
| `loadHistory`, `loadExpenses` | Empty list | `GET` history or filtered transactions; not stored |
| `expectedIncomeDuring`, `receivedIncomeDuring`, `receivedIncomeFor`, `expectedIncomeFor`, `spentDuring` | Sums | Sums |

Private helpers:

- `_remoteAction(action)`: runs the API call in the background; on success `_refreshFromApi()` and `_touch()`; on failure puts the message in `error`. **A 401 here (token expired while the app is open) only shows an error; it does not sign out** (fix #12).
- `_refreshFromApi()`: `loadBudgets(account.id)` and `loadIncome(budgets)`, replacing both lists.
- `_touch()`: notifies listeners and saves a snapshot to `shared_preferences`, chained so saves stay in order.
- `_withoutSecret(account, keepToken)`: copy of the account with the password blanked (and the token too when `keepToken` is false).

**`api.dart`**: `BudgetApi`, the HTTP client.

- Every request sends `Content-Type: application/json` and, when a token is set, `Authorization: Bearer <token>`.
- `createUser` and `login` return an `Account` built from `AuthResponse`, including `token`. `createUser` turns a 409 into "An account with X already exists."
- `addMember` looks up the user by email (`by-email`; 404 becomes "No account found for X. They need to sign up first.") and turns a 409 into "That person is already on this budget."
- `addCategory` sends `null` frequency and anchor for goals. `addExpense` sends `userId` (ignored by the server) and the label as both `merchant` and `description`. `addIncome` and `updateIncome` share `_incomeSchedule`.
- Deletes: `deleteBudget`, `deleteCategory`, `deleteExpense`, `deleteMember`, `deleteIncome`, `deletePayment`.
- `loadBudgets(userId)`: budgets, then per budget its members and categories. **`_categories` loads only each category's current period transactions** (`from = periodStart`, `to = periodEnd`; all transactions for goals). See fix #3.
- `loadIncome(budgets)`: per budget the sources with `?asOf=<device date>`, then per source its entries.
- One request per budget, category, and income source, one after another.
- `_check` turns status 400+ into `ApiException("<server message> (<status>)")`, or `"API <method> <path> failed (<status>)"` with no message. Callers detect statuses by searching the text for `(401)`, `(404)`, or `(409)`.
- Conversions: `_cents`, `_dollars`, `_date`, `_apiFrequency`, `_payFrequency`, `_categoryFrequency`, `_role`.

**`models.dart`**: data classes with `toJson`/`fromJson`.

| Class | Fields | Computed |
| --- | --- | --- |
| `Account` | `id?, firstName, lastName, email, password, token?` | `displayName`. `toJson` leaves out an empty password. |
| `Budget` | `id, name, members, categories` | `totalLimit`, `totalSpent` (recurring, current period), `spentDuring(month)` (recurring, calendar month, **from whatever expenses were loaded**) |
| `Member` | `name, role, id?, userId?, email?` | |
| `BudgetCategory` | `id, name, kind, frequency, anchorDate?, periodStart?, periodEnd?, target, expenses` | `hasPeriod`, `periodExpenses`, `current`, `remaining`, `isOver`, `fraction`, `periodLabel` |
| `Expense` | `id, label, amount, date` | |
| `PeriodSummary` | `start, end, limit, spent` | `remaining`, `isOver`, `fraction` |
| `IncomeSource` | `id, budgetId, name, kind, frequency?, paycheckAmount, anchorDate?, secondPayDay?, payments`, server values `receivedThisMonth?, expectedThisMonth?, nextPayDate?` | `totalLogged`, `receivedDuring`, `expectedDuring`, `upcomingPayDate` |
| `IncomePayment` | `id, amount, date` | |

Enums: `BudgetRole`, `CategoryKind`, `CategoryFrequency` (7 values), `IncomeKind { paycheck, sideHustle }`, `PayFrequency { weekly, biweekly, semimonthly, monthly }`.

`payDatesBetween(...)` is the Dart copy of `getPayDates`. It clamps month ends by hand and builds dates from year, month, and day (not `Duration`) so daylight saving cannot shift a day.

Money in the client is a `double` of dollars; the API layer converts to and from cents.

**`screens/account_screen.dart`**:

- Shows **Sign in** when an account is saved on the device, otherwise **Create account** (password at least 4 characters).
- In remote mode with **no** saved account, a link switches between sign in and create account. **With a saved account (for example after signing out), there is no way to get to Create account** (fix #14).
- A 409 "already exists" message switches it to sign in.
- Shows errors in red.

**`screens/overview_screen.dart`**: "This month": Income so far (with expected under it), Spent (recurring categories, calendar month, via `spentDuring`), Left, Over the limit (current periods), Spending (this month's expenses), Income rows. Includes every budget the user belongs to, view only ones too. Uses `GlassCard`. **Spent and the Spending list currently miss expenses outside each category's current period** (fix #3).

**`screens/budgets_screen.dart`**:

- `BudgetsScreen`: one `GlassCard` per budget with member chips and `spent / limit`.
- `BudgetDetailScreen`: totals, "$X this month" (same issue as Overview), income so far and expected, categories, people, income. The delete button and every × show for **all roles**; a viewer pressing one gets a 403 in the banner. Category × has no confirmation.
- `CategoryScreen`: this period's spending and expenses, plus **Past periods** (requests 4 from `/history`, drops the current one).

**`screens/category_history_screen.dart`**: `CategoryHistoryScreen` (12 periods at a time, up to 60), `PeriodRow`, and read only `PeriodDetailScreen`.

**`screens/income_screen.dart`**: `IncomeScreen` (glass cards), `IncomeRow` ("Budget · Every 2 weeks · next Nov 7" and "$0.00 so far · $4,000.00 this month"; tap a paycheck to edit, a side hustle to open it; Log button for side hustles only), `SideHustleScreen`.

**`dialogs.dart`**: `showCreateBudgetDialog`, `showAddMemberDialog`, `showCategoryDialog` (frequency specific start options turned into one anchor date; date pickers allow today or earlier), `showExpenseDialog` (dates 2000 to 2100), `showIncomeDialog` (payday picker up to a year ahead; second payday for twice a month; blocks the same day twice), `showLogIncomeDialog`.

**`format.dart`**: `money`, `dateShort`, `monthYear`, `sameMonth`, `parseMoney`, `periodRange`.

**`theme.dart`**: dark "space" theme, `AppColors`, `spendColor`, `ledgerNumber`, and widgets `SpaceBackground`, `SectionHeader`, `Hairline`, `RoleBadge`, `RowAction`, `FillBar`, `EmptyNote`, `GlassCard` (tinted translucent card, no blur on purpose).

### 10.5 How the UI redraws

A screen calls a `Ledger` method; in remote mode the API call runs in the background and `_refreshFromApi()` replaces the lists; `_touch()` notifies; every listening screen calls `setState`. Detail screens re-find their object by ID, because the refresh replaced every object, and pop themselves only when it is gone. History screens fetch once when opened.

### 10.6 Accounts on the device

- **Remote mode** saves the account with its **token**, not the password. Signing out clears the token but keeps the email and the cached budget data. On the web, all of this is the browser's local storage for the site, which any script on the page could read.
- **Local only mode** saves the password in plain text.
- After a database wipe, clear the browser's site data, or a launch with the old token gets a 401 and signs out.

### 10.7 Android, iOS, and desktop specifics

- Application id `com.spencerplus.budget`, label "Budget Buddy", Spencer+ launcher icon. The Kotlin package folder is still `com.example.frontend_app`.
- The main manifest has the `INTERNET` permission and `usesCleartextTraffic="true"` (plain `http://` to every address, for a home server).
- iOS and macOS launcher icons are still Flutter's defaults and need a Mac to build.

### 10.8 Running Flutter without Android Studio

Flutter, the Android command line tools, and the emulator all work from the terminal; VSCodium with the Dart and Flutter extensions is an open source editor option. When replacing a whole Dart file from the terminal, `cat > file <<'EOF' ... EOF` keeps the shell away from `$` in Dart strings. Close the file in Eclipse first so it does not write its old copy back.

---

## 11. How the frontend maps to the backend

| Client concept | Server concept | Conversion |
| --- | --- | --- |
| `Account` | `AuthResponse` / `User` | token saved, password not (remote) |
| `Budget.name` | `Budget.title` | |
| `Member` | `BudgetMemberView` | role lowercase ↔ uppercase; `Member.id` = membership row ID |
| `BudgetCategory` | `Category` | `kind` ↔ `categoryType`; `target` dollars ↔ `amountCents` |
| `CategoryFrequency` | `Category.Frequency` | same names; goals send `null` |
| `BudgetCategory.anchorDate`, `periodStart`, `periodEnd` | same names | `"yyyy-MM-dd"`; periods are read only |
| `BudgetCategory.expenses` | transactions **in the current period only** | `GET /api/transactions/category/{id}?from=&to=` |
| `PeriodSummary` | `CategoryPeriodResponse` | cents ↔ dollars |
| `Expense` | `Transaction` | label sent as both `merchant` and `description` |
| `IncomeSource` (paycheck) | `IncomeSource`, `autoGenerate: true` | frequency, anchor, second day |
| `IncomeSource` (side hustle) | `IncomeSource`, `autoGenerate: false`, `IRREGULAR`, `0`, `null` anchor | |
| `IncomeSource.receivedThisMonth`, `expectedThisMonth`, `nextPayDate` | `IncomeSourceResponse` | read only, for the device's date |
| `IncomePayment` | `IncomeEntry` | `date` ↔ `receivedDate` |

The client does not call `/total`, `/remaining`, or `/income` on budgets, or `/remaining` on categories; it calculates its own.

---

## 12. Docker build and deployment

### 12.1 `Dockerfile` (three stages)

```dockerfile
FROM ghcr.io/cirruslabs/flutter:stable AS web
WORKDIR /web
COPY src/frontend_app/ .
RUN flutter pub get && flutter build web --release --dart-define=API_BASE=http://localhost:8080

FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /app
COPY pom.xml .
COPY src ./src
COPY --from=web /web/build/web ./src/main/resources/static
RUN mvn -q -DskipTests package

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=build /app/target/budget-app-0.0.1-SNAPSHOT.jar app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "app.jar"]
```

Nobody needs Flutter, Java, or Maven installed; Docker is enough. If a build fails, Docker keeps the **previous** image running, so check the build output.

Known: the `API_BASE` value (fix #2); the `flutter:stable` tag is not pinned, so builds can change on their own; the runtime image runs as root.

### 12.2 `docker-compose.yml`

- **`db`**: `postgres:16`, container `budget-db`, `POSTGRES_DB=budgetapp`, user and password from `.env`, **port `5432:5432` published** (fix #4), volume `db_data`, `pg_isready` healthcheck every 5 seconds up to 10 retries.
- **`api`**: built from the `Dockerfile`, container `budget-api`, waits for `db` to be healthy, gets `DB_USER`, `DB_PASSWORD`, `TZ`, and `SPRING_DATASOURCE_URL=jdbc:postgresql://db:5432/budgetapp`. Port `8080:8080`. **`JWT_SECRET` is not passed** (fix #1).
- **Neither service has a `restart:` policy**, so nothing comes back after a reboot (fix #4).

`.env` is required. `TZ` has no fallback; an empty value runs the container in UTC. YAML rejects tab characters; `docker compose config` checks the file.

### 12.3 Target production setup

```
Internet → Cloudflare (DNS, HTTPS, protection) → Nginx Proxy Manager (homelab) → budget-api:8080 → budget-db
```

at `budget.spencerplus.com`. Requirements before DNS points at it: everything in 15.1, HTTPS forced (tokens travel in a header), and a rate limit on `/api/users` and `/api/users/login` at NPM or Cloudflare (fix #15).

Planned after launch: a GitHub Actions workflow that publishes the image on `v*` tags, and a release compose file that uses `image:` instead of `build:`.

---

## 13. Project conventions and rules

- **Layering:** Controller → Service → Repository. Controllers never touch repositories.
- **No Lombok.** Hand-written getters and setters.
- **Plain for loops** instead of Streams (Java and new Dart code).
- **Never return entities.** Always a `Response` record.
- **Money as `long` cents.** UUID primary keys. Enums stored as strings.
- **Derived values are calculated, never stored.**
- **Every service method checks access first** through `AccessService`. Expected problems are `ResponseStatusException` (400, 403, 404, 409), never a plain `RuntimeException`.
- **The signed in user comes from the token**, never from a request field.
- **Never edit a Flyway migration that has already run.** Next is **V9**. After launch, V1 to V8 are frozen permanently.
- **Schedules are anchored**: one stored date, every occurrence calculated from it.
- **"Today" comes from the client** when it matters (`asOf`).
- **Categories are not editable** by design.
- **Secrets and settings come from env vars** (`DB_USER`, `DB_PASSWORD`, `TZ`, `JWT_SECRET`). `.env` is gitignored; `.env.example` is committed.
- **Minimal dependencies and tooling.** End users should only need `docker compose up`.
- **Keep UI code simple.**
- **Open source, privacy first, self hosted.**
- Josh writes the backend code himself and prefers review that points out bugs over rewrites. For Dart, whole file replacements are preferred over piecemeal edits. Big features go in phases on a feature branch, each tested before the next. Instructions should say exactly which file and line to change.

---

## 14. Known issues and gaps

Numbers in brackets point to the launch fix list (15.1). Items without a number are stretch goals for after launch (15.3).

### 14.1 Security

- **[#1] `JWT_SECRET` is never passed to the container**, and `application.yml` falls back to a public default, so anyone can make a valid token for any user ID.
- **[#6] Login tells attackers which emails exist**: unknown email is a fast 404, wrong password is a slow 401.
- **[#7] Anyone who can reach the server can sign up.**
- **[#15] No rate limit** on signup or login (password guessing, and BCrypt makes them an easy way to load the CPU).
- **[#11] No account recovery.** No password change or reset; a forgotten password needs a manual fix in `psql`.
- Any signed in user can look up any email with `by-email` (stretch).
- Tokens last 7 days and cannot be revoked (stretch).
- CORS allows any origin (stretch).

### 14.2 Backend

- **[#5] Emails are case sensitive.** `Ada@example.com` and `ada@example.com` can be two accounts, login needs the exact capitalization, and adding a member fails if it does not match.
- **[#5] No indexes on foreign keys** (`budget_members.user_id`, `categories.budget_id`, `transactions(category_id, transaction_date)`, `income_sources.budget_id`, `income_entries(income_source_id, received_date)`).
- **[#10] 404 and 403 come in different orders.** `deleteBudget`, `updateBudget`, `deleteTransaction`, `deleteIncomeEntry`, and `deleteBudgetMember` look the row up (404) before checking access; `getIncome` and `createBudgetMember` check access first (403 even for a missing budget). Checking access first everywhere leaks less.
- **[#8] Request fields the server ignores or only compares:** `CreateTransactionRequest.userId`, `CreateIncomeSourceRequest.userId`, `CreateBudgetRequest.ownerId`, and `GET /api/budgets?userId=`.
- **[#9] `BudgetMemberServiceTest`** tests a 404 that can no longer happen and has no 403 test.
- Deleting a user: no endpoint, and no decision on shared budgets (6.3). Decided after launch.
- Validation is loose: no server side password minimum, no `@Email`, no upper limit on amounts, any year allowed in dates (stretch).
- Income entries can be logged against scheduled paychecks and are never counted (7.7; stretch).
- Editors can change or delete anyone's expenses and income (stretch decision).
- `ApiExceptionHandler` turns CHECK constraint failures into 409 instead of 400 (stretch).
- No way to change a member's role, transfer ownership, or leave a budget; no invite or accept step (stretch).
- No update for transactions, members, or income entries (stretch).
- Every paycheck is assumed to be the same amount; `autoGenerate` is just a flag (stretch).
- POST and PUT for income sources answer with the server's today (the client reloads with `asOf`, so it does not show).

### 14.3 Frontend

- **[#2] `API_BASE` is baked in as `http://localhost:8080`.** A visitor's browser would call their own machine, and behind Cloudflare's HTTPS the browser blocks it as mixed content anyway. The web build should use the page's own address. An empty value cannot be used for that because empty means local only mode.
- **[#3] Overview "Spent", the Overview "Spending" list, and the budget detail "$X this month" are wrong** since categories started loading only their current period. `Budget.spentDuring(month)` adds up whatever was loaded, so a weekly category only counts this week, and a monthly category anchored on the 15th only counts from the 15th.
- **[#12] A 401 while the app is open** (token expired) only shows an error banner on every action instead of signing out. 401 is found by searching error text for `401`.
- **[#13] Signing out leaves the budget and income data in the browser's storage**, readable by the next person at that computer, and briefly shown if the next sign in's refresh fails.
- **[#14] A second person cannot sign up in a browser that already has an account saved**; the Create account link only shows when no account is saved.
- Every delete and × shows for every role; viewers get 403 banners (stretch).
- Category × deletes the category and all its transactions with no confirmation (stretch).
- Past period expenses cannot be deleted in the UI; `PeriodDetailScreen` is read only (stretch).
- A future dated expense does not show until its period arrives (stretch).
- The income dialog edits the paycheck before the server answers (stretch).
- The Overview counts view only budgets, and Spent counts future dated expenses in the month while Income stops at today (stretch decision).
- Many sequential requests on every load (stretch).
- Local only mode has no category periods.
- `BudgetCategory.periodLabel` duplicates `periodRange` (stretch).
- `usesCleartextTraffic` allows plain HTTP to every address (stretch); Kotlin package still `com.example.frontend_app`.

### 14.4 Deployment and repo

- **[#1] `JWT_SECRET` missing from compose and `.env.example`.**
- **[#4] Port 5432 published; no `restart:` policy.**
- **[#2] Web build `API_BASE`.**
- `README.md` is out of date (says there is no authentication, its compose example has no `JWT_SECRET`) (stretch, but quick).
- `scripts/seed_test_data.sql` and this file contain real personal email addresses and a test password in a public repo (stretch, but quick).
- `target/`, `android/local.properties`, `ephemeral/` folders, and `Generated.xcconfig` look committed; check `.gitignore` (stretch).
- `flutter:stable` is not pinned; the runtime image runs as root (stretch).
- No published image or release compose file yet (stretch).
- `TZ` has no fallback in compose (stretch; `.env.example` already sets it).

---

## 15. Roadmap

### 15.1 Launch fix list, in order

Work top to bottom. Each step lists why it sits where it does. Test each one before starting the next.

**Phase A: close the big holes and make the app reachable** (config and one Dart file; small, and everything after depends on them)

1. **Real JWT secret.** Add `JWT_SECRET: ${JWT_SECRET}` to the `api` environment in `docker-compose.yml`; add `JWT_SECRET=` with a note (at least 32 characters, `openssl rand -base64 48`) to `.env.example`; remove the default from `application.yml` so the app refuses to start without one. First because it is the worst hole and the smallest change.
2. **Web app uses its own address.** In `api.dart`, a web build should talk to the page's own origin instead of a baked in `localhost:8080`, while empty still means local only mode for other builds; update the Dockerfile's `--dart-define` to match. Second because every later test should happen from a phone or another PC on the LAN, the way real users will.
3. **Fix the Overview / "this month" spending regression** (`api.dart` `_categories` and `models.dart` `Budget.spentDuring`). Early because it is a visible wrong number on the main screen.
4. **Compose hardening.** Remove `5432:5432` from `db`; add `restart: unless-stopped` to both services. Same file as step 1.

**Phase B: database, before any real data exists** (V9 can only be written cleanly while the database is still disposable)

5. **V9 migration plus lowercase emails.** One new file, `V9__email_lower_and_fk_indexes.sql`: a unique index on `lower(email)` and indexes on `budget_members(user_id)`, `categories(budget_id)`, `transactions(category_id, transaction_date)`, `income_sources(budget_id)`, `income_entries(income_source_id, received_date)`. In `UserService`, trim and lowercase the email in `createUser`, `login`, and `findByEmail`. A dev database that already has two emails differing only in capitalization will fail V9; wipe it or fix the row first.

**Phase C: backend auth hardening** (`UserService` was just opened in step 5, so its other changes come next)

6. **Login gives the same 401 for an unknown email and a wrong password** (`UserService.login`). Optional: still run a BCrypt check on a dummy hash for unknown emails, so the two take the same time.
7. **Signup switch.** An env setting (for example `ALLOW_SIGNUP`, default `true` for self hosters) checked in `createUser`; 403 with a clear message when off. Add it to compose and `.env.example`. You create your accounts, then turn it off on the server.
8. **Take the user from the token.** Remove `userId` from `CreateTransactionRequest` and `CreateIncomeSourceRequest`, `ownerId` from `CreateBudgetRequest`, and the `userId` query parameter from `GET /api/budgets`; services use `accessService.currentUserId()`. Update `api.dart` in the same change so client and server stay in step.
9. **Fix `BudgetMemberServiceTest`.** Replace `missingBudgetIsNotFound` with a test that a non-owner gets 403 (make the mock throw). After step 8 so the test matches the final shape of the service.
10. **Access check first, everywhere.** In `deleteBudget`, `updateBudget`, `deleteTransaction`, `deleteIncomeEntry`, and `deleteBudgetMember`, check access before reporting 404 (for rows whose budget is only known after the lookup, return 404 for both "missing" and "not yours"). Last in this phase because it is consistency, not a hole.
11. **Account recovery, minimum version.** Document an admin password reset in section 16 (generate a BCrypt hash, `UPDATE users SET password_hash = ...`). A real change or reset password feature is a stretch goal.

**Phase D: client session handling** (needs the backend settled first)

12. **Handle a 401 anywhere.** Give `ApiException` a status code field (instead of searching text for `(401)`), and when `_remoteAction` gets a 401, sign out the same way `load()` does.
13. **Signing out clears cached data.** In remote mode, `signOut` empties `budgets` and `incomes` before saving.
14. **Create account is always reachable.** In `account_screen.dart`, show the switch link in remote mode even when an account is saved. Also handle the 403 from step 7 with a friendly "Signups are turned off on this server."

**Phase E: go live**

15. **Proxy and DNS.** Nginx Proxy Manager host for `budget.spencerplus.com` → `budget-api:8080`, force HTTPS, rate limit the two `/api/users` routes (NPM custom config or a Cloudflare rule). Then a full test against a fresh database through the real address: signup, signup turned off, login with mixed case email, every role, token expiry behavior, a second device. Point DNS at it last.

### 15.2 Later: deleting a user

Not part of launch. Open questions are in 6.3: budgets the user owns (delete, hand to another member, or block until transferred) and their transactions and income on budgets other people still use. Needs a migration (V10 or later) whichever way it goes.

### 15.3 Stretch goals (after launch)

Quick cleanup first:

- Update `README.md` for authentication, `JWT_SECRET`, and the reverse proxy setup.
- Replace the real email addresses and test password in `scripts/seed_test_data.sql` and this file with `@example.com` placeholders.
- Check `.gitignore` for `target/`, `android/local.properties`, `ephemeral/`, `Generated.xcconfig`.

Backend:

- Limit `by-email` lookups (for example only people you already share a budget with, or an invite flow).
- Server side validation: password minimum (8+), `@Email`, upper limit on amounts, sensible date ranges.
- Reject income entries on scheduled paychecks with a 400.
- Decide whether editors may change other people's expenses and income.
- Map CHECK constraint failures to 400.
- Change a member's role, transfer ownership, leave a budget; invite and accept.
- Update endpoints for transactions, members, and income entries.
- Change password and reset password.
- Shorter tokens with refresh, or a way to revoke them; tighten CORS.
- A scheduler that writes an income entry on each payday, if per paycheck edits (bonus, overtime) are needed.
- Tests with Testcontainers for services, controllers, cascades, and access rules.

Frontend:

- Hide actions the user's role cannot do.
- Confirm before deleting a category.
- Delete expenses from `PeriodDetailScreen`.
- Decide what the Overview counts (view only budgets, future dated expenses).
- Budget level history: a date stepper on the budget screen; needs an optional `asOf` on `GET /api/categories/budget/{id}`.
- Fewer sequential requests on load.
- Flutter tests for remote mode and the category dialog.
- Shorten `periodLabel` to use `periodRange`.

Release and platforms:

- GitHub Actions image publishing on `v*` tags and a release compose file with `image:`.
- Pin the Flutter image version; run the runtime image as a non-root user; `TZ` fallback in compose.
- Android: limit cleartext traffic, rename the Kotlin package; iOS needs a Mac.
- Choose the final app name and update the web title, manifest, and labels.

Bigger ideas:

- Charts and analytics (history data from `/history` is a natural source).
- Uploading receipts and documents.
- A separate investment or retirement account table with a stored balance.

---

## 16. Handy commands

```bash
# Docker
docker compose up -d --build          # rebuild and start everything
docker compose up -d                  # apply .env or compose changes without rebuilding
docker compose up -d db               # only Postgres (for running the API from Eclipse)
docker compose ps                     # container status
docker compose logs -f api            # follow the API log
docker compose config                 # check docker-compose.yml and print the final values
docker compose down                   # stop, keep data
docker compose down -v                # stop and WIPE all data
docker exec budget-api date           # the API container's clock and time zone

# Postgres shell (use your DB_USER from .env)
docker exec -it budget-db psql -U budgetapp -d budgetapp
#   \dt                list tables
#   \d categories      describe a table
#   \di                list indexes
#   select version, description, success from flyway_schema_history order by installed_rank;
#   q                  leave the pager
#   \q                 exit psql

# Get a token into a variable (every /api call except signup and login needs it)
TOKEN=$(curl -s -X POST http://localhost:8080/api/users/login -H "Content-Type: application/json" \
  -d '{"email":"you@example.com","password":"yourpassword"}' | python3 -c "import sys,json;print(json.load(sys.stdin)['token'])")
AUTH="Authorization: Bearer $TOKEN"

# Look up an ID into a shell variable, then use it
CAT=$(docker exec budget-db psql -U budgetapp -d budgetapp -tAc "SELECT id FROM categories WHERE name='Groceries & Supplies'")
curl -s -H "$AUTH" "http://localhost:8080/api/categories/$CAT/history?periods=6"; echo
curl -s -H "$AUTH" "http://localhost:8080/api/transactions/category/$CAT?from=2026-08-01&to=2026-08-31"; echo

# Status code only (checking 400, 401, 403, 404)
curl -s -o /dev/null -w "%{http_code}\n" -H "$AUTH" http://localhost:8080/api/budgets/$BUDGET/total

# Load the test data (3 budgets, 11 categories, 31 transactions, 11 income sources, 7 entries).
# Both test accounts must exist first; create the second through the API so its password works:
curl -s -X POST http://localhost:8080/api/users -H "Content-Type: application/json" \
  -d '{"firstName":"Abigail","lastName":"Spencer","email":"abigailspencer@gmail.com","password":"password123"}'; echo
docker exec -i budget-db psql -U budgetapp -d budgetapp < scripts/seed_test_data.sql
# Safe to rerun: it deletes its own budgets (fixed IDs 11111111-0000-0000-0000-00000000000X) first.
# (The real addresses here are a stretch cleanup item, 15.3.)

# Every table at once
for t in users budgets budget_members categories transactions income_sources income_entries; do
  echo "===== $t ====="; docker exec budget-db psql -U budgetapp -d budgetapp -c "SELECT * FROM $t;"
done

# Emails that differ only in capitalization (V9's lower(email) index will fail if any exist)
docker exec budget-db psql -U budgetapp -d budgetapp -c "SELECT lower(email), count(*) FROM users GROUP BY lower(email) HAVING count(*) > 1;"

# Budgets whose owner has no OWNER membership row (from before createBudget added it)
docker exec budget-db psql -U budgetapp -d budgetapp -c "SELECT b.id, b.title FROM budgets b WHERE NOT EXISTS (SELECT 1 FROM budget_members m WHERE m.budget_id = b.id AND m.user_id = b.owner_id);"

# Race test for duplicate members (expect one 200 and four 409s)
for i in 1 2 3 4 5; do
  curl -s -o /dev/null -w "%{http_code}\n" -X POST http://localhost:8080/api/budgetmembers \
    -H "$AUTH" -H "Content-Type: application/json" \
    -d "{\"budgetId\":\"$BUDGET\",\"userId\":\"$NEWUSER\",\"role\":\"EDITOR\"}" &
done; wait

# Tests
mvn test                                      # every JUnit test
mvn test -Dtest=BudgetMemberServiceTest       # one class
docker run --rm -v "$PWD/src/frontend_app":/src:ro,z ghcr.io/cirruslabs/flutter:stable \
  sh -c "cp -r /src /app && cd /app && flutter pub get && flutter test"

# Generate secrets
openssl rand -base64 48                       # JWT_SECRET
openssl rand -base64 24                       # DB_PASSWORD

# Git: feature branches
git branch --show-current
git switch -c name
git push -u origin name
git log --oneline -5

# Backend on the host
export DB_USER=budgetapp DB_PASSWORD=yourpassword
mvn spring-boot:run
mvn -DskipTests package

# Find tab characters (YAML rejects them)
grep -nP '\t' docker-compose.yml

# Regenerate web icons from the logo (from src/frontend_app/web, needs ImageMagick)
magick logo_clean.png -resize 32x32 -background none -gravity center -extent 32x32 favicon.png
for s in 192 512; do
  magick logo_clean.png -resize ${s}x${s} -background none -gravity center -extent ${s}x${s} icons/Icon-$s.png
  magick logo_clean.png -resize $((s*8/10))x$((s*8/10)) -background white -gravity center -extent ${s}x${s} icons/Icon-maskable-$s.png
done
```

---

## 17. Change log

**November 24, 2026: full review, docs brought up to date, launch fix list**

No code changed. Every Java file, migration, test, Docker file, and the main Flutter files were reviewed against this document.

- Rewrote the sections that still described the old open API (3, 5.6, 5.7, 7, 8, 10.4, 10.6, 12) to match the token and role checks that shipped November 22.
- Added the access rules table (5.6), the test table (5.8), and the "Who" column to the API reference (8). The curl walkthrough and handy commands now use a token.
- Found and listed: the public JWT secret default and compose not passing `JWT_SECRET`; the Overview spending regression from loading only current period transactions; login revealing which emails exist; open signup; no rate limit; no account recovery; inconsistent 403/404 order; ignored request fields; a member test that cannot fail the way it claims; 401 during a session not signing out; sign out leaving data in the browser; no way to create a second account in the same browser; case sensitive emails; missing foreign key indexes.
- Replaced the roadmap with the ordered launch fix list (15.1), the user deletion question (15.2), and stretch goals (15.3).

**November 22, 2026: sign-in token and the open issue list**

The API now requires a bearer token except for signup and login. The Flutter app stores that token instead of the password, asks for it again on a fresh device, and shows API errors on the home screen.

- Backend: `JwtService`, `JwtAuthFilter`, and `AccessService`. Signup and login return `AuthResponse`. `GET /api/users/by-email` returns `UserLookupResponse`. `PUT /api/budgets/{id}` renames a budget. `@Size` on the request records. `ApiExceptionHandler` maps validation to 400 and constraint failures to 409. Budget totals skip `GOAL` categories. `BudgetMemberView` is its own file. The last Stream (`IncomeEntryController`) is gone.
- Client: remote sessions persist `token` and omit the password. Launch stays signed in only when the token still works (401 signs out). The account screen can switch to sign in when no account is saved. Creating a budget also adds the extra people who have an email. Category loads request the current period. Income and overview rows use `GlassCard`. Web title and manifest say Budget Buddy. Android application id is `com.spencerplus.budget`, with internet permission and cleartext HTTP for a home server.
- Tests: `CategoryPeriodTest` (3) and `account_session_test.dart`. Curl against a fresh database: missing token 401, duplicate email 409, over-long name 400, goal excluded from the total, non-member 403, member added by the owner can read the budget.

**November 5, 2026: budget member and signup checks**

- Adding a member: 400 for role `OWNER`, 404 for a missing budget or user, 409 for a duplicate (including a race, via `saveAndFlush` and `DataIntegrityViolationException`). `server.error.include-message: always`. `BudgetMemberServiceTest` (6). Client turns the 409 into a friendly message.
- Signup: 409 for a duplicate email, checked before hashing, race covered. `UserServiceTest` (3). Client shows "An account with X already exists."
- Tested with curl, including five simultaneous identical member requests (one 200, four 409s).

**November 4, 2026: income paydays (branch `income-pay-dates`)**

- Edited V4 (pre-release, every database wiped): `anchor_date` replaces `next_pay_date`, `second_pay_day` added, three CHECK constraints, `DAILY` removed from income.
- Backend: anchored pay date math for weekly, biweekly, twice a month, and monthly; received so far, expected this month, next payday; `asOf` on the income list; `GET /api/budgets/{id}/income`; `PUT /api/incomesources/{id}`; `IncomeSourcePayDatesTest` (8).
- Client: payday picker and second payday in the income dialog; rows show "so far · this month · next"; the same math in Dart with `pay_dates_test.dart` (7); `monthlyEquivalent` removed.
- `scripts/seed_test_data.sql`.

**November 3, 2026: category periods and history**

- Edited V6 (pre-release, every database wiped): `anchor_date` and its CHECK constraint.
- Backend: period math for all seven frequencies, remaining scoped to the current period, `GET /api/categories/{id}/history`, `from`/`to` on transactions, `periodStart`/`periodEnd` in category responses, `TZ` in compose.
- Client: `CategoryFrequency`, period aware category cards and page, Past periods, `CategoryHistoryScreen`, `PeriodDetailScreen`, category dialog start options.

**November 1, 2026**

- Delete endpoints for categories, transactions, members, income sources, and income entries; budget delete returns 404 for a missing ID; removing the owner returns 409.
- Client deletes wired to the API; detail screens find their object by ID after a refresh.
- `GlassCard`; Spencer+ favicon and web icons.
