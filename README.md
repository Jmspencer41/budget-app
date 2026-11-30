# Budget+

An open source, self hosted budgeting app for households. Run it on your own server, keep your financial data at home, and share budgets with the people you live with.

**Current release:** [v1.0.0-beta.2](https://github.com/Jmspencer41/budget-app/releases/tag/v1.0.0-beta.2) (beta)

If you want to help develop the project, see [DEVELOPMENT.md](DEVELOPMENT.md).

> **Name note:** the final name is still being decided. You may see "Budget Buddy" in the app itself.

## Features

* Shared budgets with roles: owner, editor, or viewer
* Categories as either a recurring spending limit (daily to yearly) or a savings goal, with past periods you can look back at
* Log expenses or contributions against a category, with where they were from (stores are remembered per budget, ignoring case, spaces, and punctuation)
* Paychecks on a schedule (weekly, every two weeks, twice a month, monthly) or side income you log by hand
* "This month" overview: income so far, spending, and what is left
* Sign in with a token; an admin account creates everyone else's account
* One container serves both the web app and the API, with Postgres alongside it

## Contents

1. [Requirements](#requirements)
2. [Install](#install)
3. [Configure](#configure)
4. [Start it and create the admin account](#start-it-and-create-the-admin-account)
5. [Add the people in your household](#add-the-people-in-your-household)
6. [Put it on the internet (reverse proxy)](#put-it-on-the-internet-reverse-proxy)
7. [Update](#update)
8. [Back up and restore](#back-up-and-restore)
9. [Admin tasks](#admin-tasks)
10. [Troubleshooting](#troubleshooting)
11. [Security checklist](#security-checklist)
12. [Known limitations](#known-limitations)

---

## Requirements

* A Linux server (any distro) with **Docker Engine** and the **Docker Compose plugin**
* About 1 GB of free RAM (and a few GB of disk if you build from source)
* `curl` or `git`, and `openssl` (all are on almost every Linux install)
* For access from outside your home: a domain name and a reverse proxy (this guide uses Nginx Proxy Manager and Cloudflare)

Check Docker is ready and starts on boot:

```bash
docker compose version               # prints the Compose version
sudo systemctl enable --now docker   # start Docker now and on every boot
```

---

## Install

### Option 1: Prebuilt image (recommended)

The app is published as a Docker image on GitHub Container Registry: `ghcr.io/jmspencer41/budget-app`. You only need a compose file and a `.env` file. Nothing is built on your server.

```bash
mkdir budget-app && cd budget-app
curl -L -o docker-compose.yml \
  https://github.com/Jmspencer41/budget-app/releases/download/v1.0.0-beta.2/docker-compose.release.yml
```

This downloads the release's compose file and saves it as `docker-compose.yml`. Next, create `.env` as shown in [Configure](#configure), then [start it](#start-it-and-create-the-admin-account). With the prebuilt image, leave `--build` off the commands:

```bash
docker compose pull      # download the images
docker compose up -d     # start both containers
```

Every release is listed on the [releases page](https://github.com/Jmspencer41/budget-app/releases).

### Option 2: Build from source

```bash
git clone https://github.com/Jmspencer41/budget-app.git
cd budget-app
git checkout v1.0.0-beta.2          # optional: build this release instead of the latest code
```

The first build takes several minutes because it compiles both the Flutter web app and the Java API. Later builds are quick. When building from source, use `docker compose up -d --build`.

---

## Configure

All settings live in a `.env` file next to `docker-compose.yml`. Create it with fresh random secrets:

```bash
cat > .env <<EOF
DB_USER=budgetapp
DB_PASSWORD=$(openssl rand -base64 24)
TZ=America/New_York
JWT_SECRET=$(openssl rand -base64 48)
EOF
chmod 600 .env                     # only your user can read it
docker compose config > /dev/null && echo OK   # prints OK if .env is complete
```

Change `TZ` to your own time zone. If you cloned the repo, you can also copy `.env.example` and fill it in by hand.

| Variable | What it does | Example |
| --- | --- | --- |
| `DB_USER` | Postgres username, also used by the app | `budgetapp` |
| `DB_PASSWORD` | Postgres password | output of `openssl rand -base64 24` |
| `TZ` | Time zone for the app. Decides what "today" is for budget periods | `America/New_York` |
| `JWT_SECRET` | Signs sign in tokens. **Required**, at least 32 characters. Changing it signs everyone out | output of `openssl rand -base64 48` |

Things to know:

* **Never commit `.env`.** It is in `.gitignore`.
* **Every line on its own line.** If you add a line with `echo ... >> .env`, make sure the file already ends with a newline, or the new line gets glued onto the last one.
* **Postgres only reads `DB_PASSWORD` the first time it creates the database.** Changing it later locks the app out of the database. Pick it once, before the first start.
* **If `JWT_SECRET` is missing,** `docker compose` refuses to start and prints `Set JWT_SECRET in .env`.

---

## Start it and create the admin account

```bash
docker compose up -d               # prebuilt image (Option 1)
# or
docker compose up -d --build       # build from source (Option 2)

docker compose logs -f api         # wait for "Started BudgetApplication", then press Ctrl+C
docker compose ps                  # both containers should be "Up", the database "(healthy)"
```

Open `http://<server IP>:8080` in a browser on your home network (find the IP with `hostname -I`).

On a fresh install the app shows **Set up your server**. The account you create here is the **admin**:

* You use it like any other account (budgets, expenses, income).
* It is the only account that can create accounts for other people.
* There is no public signup, so nobody else can create an account.

Use a strong password. This account controls who can get in.

> **Do this before the app is reachable from the internet.** Until the admin account exists, anyone who opens the page could create it.

---

## Add the people in your household

1. Sign in as the admin.
2. On the **Overview** tab, tap the **gear icon** next to "Sign out" to open **Settings**.
3. Under **Add an account**, enter their name, email, and a starting password, then tap **Add account**.
4. Give them the email and password. They sign in at the same address.
5. To share a budget, open it on the **Budgets** tab and add them under **People** by email, as an **Editor** (can add and delete) or a **Viewer** (read only).

People cannot change their own password in the app yet; see [Admin tasks](#admin-tasks).

---

## Put it on the internet (reverse proxy)

The app listens on plain HTTP on port 8080. To reach it from outside your home, put it behind a reverse proxy that adds HTTPS. **Do not forward port 8080 on your router.** Only the proxy should be public.

This guide uses **Nginx Proxy Manager (NPM)** with **Cloudflare** in front. Other proxies (Caddy, Traefik) work the same way: forward one hostname to port 8080 with HTTPS.

### 1. DNS (Cloudflare)

1. Add an `A` record for your subdomain (for example `budget.example.com`) pointing at your home's public IP, with the proxy (orange cloud) **on**.
2. Under **SSL/TLS**, set the encryption mode to **Full (strict)** once NPM has a certificate (step 2).

### 2. Proxy host (Nginx Proxy Manager)

Under **Hosts → Proxy Hosts → Add Proxy Host**:

| Field | Value |
| --- | --- |
| Domain Names | `budget.example.com` |
| Scheme | `http` |
| Forward Hostname / IP | the server's LAN IP, or `budget-api` if NPM is on the same Docker network |
| Forward Port | `8080` |
| Block Common Exploits | on |
| Websockets Support | not needed |

On the **SSL** tab: request a Let's Encrypt certificate (use the DNS challenge with a Cloudflare API token if port 80 is not open), and turn on **Force SSL** and **HTTP/2 Support**.

The web app talks to whatever address it was loaded from, so nothing in the app needs to change for the new domain.

### 3. Rate limit sign in (recommended)

Sign in and first run setup are open to the internet, so limit how fast one visitor can try passwords.

**With Cloudflare:** under **Security**, add a **rate limiting rule**:

* Matches when the URI path equals `/api/users/login` **or** `/api/users/setup`, and the method is `POST`
* Counts requests per IP
* Blocks above about 10 requests per minute (or the closest your plan allows)

**Without Cloudflare (NPM only):** create `/data/nginx/custom/http_top.conf` in the NPM data folder:

```nginx
limit_req_zone $binary_remote_addr zone=budget_login:10m rate=10r/m;
```

Then in the proxy host's **Advanced** tab:

```nginx
location ~ ^/api/users/(login|setup)$ {
    limit_req zone=budget_login burst=5 nodelay;
    limit_req_status 429;
    include conf.d/include/proxy.conf;
}
```

Restart NPM after adding the file.

### 4. Test it

* `https://budget.example.com` loads and shows **Sign in**, not **Set up your server**.
* Signing in works from a phone on mobile data, not only from your Wi-Fi.
* `http://budget.example.com` redirects to `https://`.

---

## Update

Back up first (see [Back up and restore](#back-up-and-restore)). Database changes run automatically when the new version starts, and they cannot be undone by going back to an older image.

### Prebuilt image (Option 1)

1. Check the [releases page](https://github.com/Jmspencer41/budget-app/releases) for the new version and its notes.
2. In `docker-compose.yml`, change the version on the `image:` line, for example `ghcr.io/jmspencer41/budget-app:1.0.0-beta.2`. Or download the new release's compose file over the old one (your `.env` is not touched).
3. Pull and restart:

```bash
cd budget-app
docker compose pull                # download the new image
docker compose up -d               # restart with it; data in the db_data volume is kept
docker compose logs -f api         # wait for "Started BudgetApplication"
docker image prune                 # optional: delete the old image
```

### Built from source (Option 2)

```bash
cd budget-app
git pull                           # get the latest code (or git checkout <new tag>)
docker compose up -d --build       # rebuild and restart; data in the db_data volume is kept
docker compose logs -f api         # wait for "Started BudgetApplication"
```

If a build fails, the old version keeps running, so check the build output.

After an update, a browser may keep showing the old web app. Hard refresh (Ctrl+Shift+R), or clear the site's data in the browser settings.

---

## Back up and restore

Your data is in the `db_data` Docker volume. Back it up regularly:

```bash
docker exec budget-db pg_dump -U budgetapp -d budgetapp > budget-backup-$(date +%F).sql
```

Use your `DB_USER` in place of `budgetapp` if you changed it. Keep backups somewhere other than the server. Backup files are ignored by git.

Restore into a fresh install (stop the app first so it is not writing):

```bash
docker compose stop api
cat budget-backup-YYYY-MM-DD.sql | docker exec -i budget-db psql -U budgetapp -d budgetapp
docker compose start api
```

Back up `.env` too (somewhere safe, since it holds your secrets). Without the same `DB_PASSWORD` the app cannot open the restored volume, and without the same `JWT_SECRET` everyone has to sign in again.

---

## Admin tasks

These run on the server, in the `budget-app` folder.

**Reset a forgotten password:**

```bash
read -rs -p "New password: " NEWPASS; echo                       # type it; it is hidden and not saved in history
HASH=$(printf '%s' "$NEWPASS" | docker run --rm -i httpd:2.4-alpine htpasswd -niBC 10 "" | tr -d ':\n')
unset NEWPASS
docker exec budget-db psql -U budgetapp -d budgetapp -c \
  "UPDATE users SET password_hash = '$HASH' WHERE email = 'person@example.com';"
```

Use the person's email in lowercase. `UPDATE 1` means it worked; `UPDATE 0` means no account has that email.

**Sign everyone out** (for example after a lost phone): replace `JWT_SECRET` in `.env` with a new value from `openssl rand -base64 48`, then run `docker compose up -d`.

**See accounts and who is admin:**

```bash
docker exec budget-db psql -U budgetapp -d budgetapp -c "SELECT email, is_admin, created_at FROM users ORDER BY created_at;"
```

**Make another account an admin:**

```bash
docker exec budget-db psql -U budgetapp -d budgetapp -c "UPDATE users SET is_admin = true WHERE email = 'person@example.com';"
```

**Stop or remove:**

```bash
docker compose down        # stop, keep data
docker compose down -v     # stop and DELETE all data, including every account
```

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| `Set JWT_SECRET in .env` | `.env` has no `JWT_SECRET`, or it is glued onto another line. Check with `grep -n JWT .env`. |
| `docker compose pull` says `unauthorized` or `denied` | Check the image name is all lowercase (`ghcr.io/jmspencer41/budget-app`) and the version tag exists on the [releases page](https://github.com/Jmspencer41/budget-app/releases). |
| `docker compose ps` shows `budget-api` restarting | Read the reason with `docker compose logs --tail=60 api`. |
| The page does not load right after starting | The app takes a few seconds to start. Wait for `Started BudgetApplication` in the log. |
| Other devices cannot load the page | Use the server's LAN IP, not `localhost`. Check the server's firewall allows port 8080 from your network. |
| The app looks old after an update | Hard refresh (Ctrl+Shift+R) or clear the site's data in the browser. |
| "Sign in again. The saved session is no longer valid." | Your token expired (after 7 days) or `JWT_SECRET` changed. Sign in again. |
| The app shows **Set up your server** on an install you already set up | The database is empty, for example after `docker compose down -v`. Restore a backup, or set it up again. |
| The API cannot log in to Postgres after changing `DB_PASSWORD` | Postgres kept the old password. Put the old one back in `.env`, or wipe and restore from a backup. |
| Containers do not come back after a reboot | Run `sudo systemctl enable docker`. Both containers restart on their own once Docker starts. |

---

## Security checklist

* `.env` has fresh random values for `DB_PASSWORD` and `JWT_SECRET`, made on this server, and is readable only by you (`chmod 600 .env`).
* The admin account was created **before** the app was reachable from the internet, and has a strong password.
* Port 8080 is **not** forwarded on your router; only the reverse proxy is public.
* HTTPS is forced at the proxy.
* Sign in and setup are rate limited.
* Postgres is not published to the host (the default compose files keep it on the internal Docker network).
* Back up the database and `.env` regularly.

---

## Known limitations

This is a beta. Expect rough edges, and back up before every update.

* No password change or reset in the app yet; the admin resets passwords from the server.
* Only the admin can add accounts, and accounts cannot be removed from the app yet.
* Sign in lasts 7 days, and a single session cannot be signed out remotely (changing `JWT_SECRET` signs out everyone).
* Categories cannot be edited after they are created, and most items can only be created or deleted, not edited.
* Scheduled paychecks are calculated from the schedule; every paycheck is assumed to be the same amount.
* Every delete button shows for every role; viewers get an error message when they press one.
* Android and iOS builds are not published yet.

---

## Contributing

See [DEVELOPMENT.md](DEVELOPMENT.md) for how to build, run, and test the project, and [CONTEXT.md](CONTEXT.md) for how the code fits together.

### Releasing a new version (maintainers)

1. Update `<version>` in `pom.xml` and the `image:` tag in `docker-compose.release.yml`.
2. Merge to `main`, then tag and push: `git tag -a v1.0.0-beta.2 -m "Beta 2" && git push origin v1.0.0-beta.2`.
3. The **Release image** workflow runs the tests and publishes `ghcr.io/jmspencer41/budget-app:<version>`.
4. Create a GitHub Release from the tag and attach `docker-compose.release.yml` and `.env.example`.

## License

[AGPL-3.0](LICENSE)