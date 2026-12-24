---
name: deploy-node-app
description: Deploy a Vite/React SPA plus NestJS (or other Node) API on this host to /var/www/<app>, served by nginx at <app>.igks-lab.my.id, API on the next free port (starting after 3002) under PM2. Includes discovery commands, nginx/ecosystem/deploy.sh templates, env rules, and a verification checklist.
license: MIT
compatibility: Host with nginx sites in /etc/nginx/sites-available, PM2 as user igks, Node 22, apps under /home/igks/apps, web roots under /var/www.
invocation: Say "deploy <app>" or "create the deployment plan for <app>". Do discovery fresh; ports and services can change.
---

# Deploy Node App (this host)

Canonical deployment pattern for apps on this machine. Prefer these conventions
over inventing new ones, but always re-run the discovery step: ports, PM2, and
nginx change over time.

## 0. Workflow

1. Discovery (§1) — confirm ports, PM2, deps, domain.
2. Write/adjust the deploy plan (plan-first) with the values found.
3. Add `deploy/deploy.sh`, `deploy/ecosystem.config.cjs`, `deploy/nginx/<domain>.conf`.
4. Add SPA `.env.production` (`VITE_API_BASE_URL=/api`) and API env template.
5. Implement, then verify (§7).

## 1. Discovery (run every time)

```bash
# Domains + which backend port each app uses
grep -RniE "server_name|proxy_pass|root " /etc/nginx/sites-enabled 2>/dev/null

# Ports currently listening (find the next free one)
ss -tlnp | grep LISTEN

# PM2 (login shell has it; non-interactive may not)
bash -lc 'command -v pm2; pm2 list'

# Web roots and deploy script precedents
ls -la /var/www
find ~/apps /var/www -maxdepth 3 \( -iname 'deploy*.sh' -o -iname 'ecosystem*.js' -o -iname '*.service' \) 2>/dev/null

# Package manager actually available
bash -lc 'command -v pnpm npm node; node -v'
```

Known baseline (verify, don't trust blindly): APIs `cms=3000`, `tas=3001`,
`clipper=3002` → next is **3003**, then 3004, etc. Domain pattern
`<app>.igks-lab.my.id`. PM2 v7 as user `igks`, binary
`/home/igks/.npm-global/bin/pm2`, God daemon at `~/.pm2`. Node 22. Existing Node
apps run from `~/apps/<app>`; SPAs are copied to `/var/www/<app>`. `pnpm` may be
absent even when `pnpm-lock.yaml` exists — use `npm` for target installs.

## 2. Conventions

| Item | Convention |
|------|-----------|
| Domain | `<app>.igks-lab.my.id` |
| API port | max existing `proxy_pass 127.0.0.1:<port>` + 1 |
| Target | `/var/www/<app>/{web,api,logs}` |
| SPA | Vite build copied to `web/` |
| API | NestJS `dist/main.js` under PM2, cwd `api/` |
| SPA→API | same origin `/api` → nginx proxy to API port |
| Process | PM2 app `<app>-api`, fork, 1 instance |
| Secrets | only at target `api/.env` (never committed) |
| nginx | `:80` (TLS terminated upstream); config in `sites-available` + symlink |

## 3. nginx template (`deploy/nginx/<domain>.conf`)

```nginx
server {
    listen 80;
    server_name <domain>;

    client_max_body_size 10M;
    root /var/www/<app>/web;
    index index.html;

    location /api/ {
        proxy_pass http://127.0.0.1:<port>/;   # trailing slash strips /api
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    location / {
        try_files $uri $uri/ /index.html;
    }

    location ~* \.(js|css|woff2?|png|jpg|svg|ico)$ {
        expires 30d;
        add_header Cache-Control "public, immutable";
        try_files $uri =404;
    }
}
```

Install: copy to `/etc/nginx/sites-available/<domain>.conf`, symlink into
`sites-enabled`, `sudo nginx -t && sudo nginx -s reload`. Remove/replace a stale
symlink for the same domain.

## 4. PM2 ecosystem template (`deploy/ecosystem.config.cjs`)

```js
module.exports = {
  apps: [{
    name: '<app>-api',
    script: 'dist/main.js',
    cwd: '/var/www/<app>/api',
    node_args: '--env-file=.env',
    instances: 1,
    exec_mode: 'fork',
    env: { NODE_ENV: 'production', PORT: <port> },
    autorestart: true,
    watch: false,
    max_restarts: 10,
    out_file: '/var/www/<app>/logs/out.log',
    error_file: '/var/www/<app>/logs/err.log',
  }],
};
```

Start/reload: `bash -lc "pm2 startOrReload deploy/ecosystem.config.cjs --only <app>-api && pm2 save"`.

## 5. SPA production API base

The SPA must call same-origin `/api` in production. Add repo-root
`.env.production`:

```
VITE_API_BASE_URL=/api
```

(Vite loads `.env.production` for `vite build`, overriding a dev `.env` that may
point at `http://localhost:3003`.) If the app has no proxy fallback, also make
sure client code defaults to `/api` in production.

## 6. deploy.sh template (`deploy/deploy.sh`)

Idempotent. Run as `igks`; sudo only for nginx paths.

```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="<app>"; PORT=<port>; DOMAIN="<domain>"
TARGET="/var/www/$APP"; PM2="/home/igks/.npm-global/bin/pm2"

cd "$ROOT"
npm ci
(cd apps/api && npm install)          # build deps (nest cli)
VITE_API_BASE_URL=/api npm run build  # SPA -> dist/
(cd apps/api && npm run build)        # API -> apps/api/dist/main.js

sudo mkdir -p "$TARGET"/{web,api,logs}
sudo chown -R igks:igks "$TARGET"

sudo rsync -a --delete dist/ "$TARGET/web/"
sudo rsync -a --delete --exclude node_modules --exclude .env apps/api/dist/ "$TARGET/api/dist/"
sudo install -m 644 apps/api/package.json "$TARGET/api/package.json"

# env: create once, never overwrite
if [ ! -f "$TARGET/api/.env" ]; then
  sudo install -m 600 deploy/.env.production.example "$TARGET/api/.env"
  echo "Created $TARGET/api/.env — fill DB/JWT secrets before first run."
fi

sudo chown -R igks:igks "$TARGET"
(cd "$TARGET/api" && npm install --omit=dev --no-audit --no-fund)

# migrations (no-op if DB restore already has the migrations table)
(cd "$TARGET/api" && node --env-file=.env ./node_modules/typeorm/cli.js \
  migration:run -d dist/database/data-source.js)

bash -lc "$PM2 startOrReload '$ROOT/deploy/ecosystem.config.cjs' --only $APP-api && $PM2 save"

sudo install -m 644 "deploy/nginx/$DOMAIN.conf" "/etc/nginx/sites-available/$DOMAIN.conf"
sudo ln -sf "/etc/nginx/sites-available/$DOMAIN.conf" "/etc/nginx/sites-enabled/$DOMAIN.conf"
sudo nginx -t && sudo nginx -s reload

curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null && echo "API ok"
echo "Deployed https://$DOMAIN"
```

## 7. Verification checklist

- [ ] `ss -tlnp | grep :<port>` shows the API listening.
- [ ] `https://<domain>/` serves SPA; assets 200.
- [ ] `https://<domain>/api/health` → `{"status":"ok"}`.
- [ ] Login works and **reload keeps the session** (refresh cookie over HTTPS).
- [ ] `pm2 list` shows `<app>-api` online; logs in `/var/www/<app>/logs`.
- [ ] Protected endpoints do not leak sensitive fields.

## 8. Environment / caveats

- **`.env` at target only.** Never commit secrets. Provide
  `deploy/.env.production.example` with `NODE_ENV=production`, `PORT=<port>`,
  `DB_*`, `JWT_*`, `CORS_ORIGINS=https://<domain>`, `TRUST_PROXY=loopback`.
- **Read `src/config/env.validation.ts` before templating env.** Nest apps here
  validate at boot and can require fields that are optional in dev — e.g. prod
  needs explicit `CORS_ORIGINS` (no `*`), `JWT_ISSUER`, `JWT_AUDIENCE`, and JWT
  secrets ≥32 bytes that differ. The deploy script should preflight required
  keys and stop before PM2 if any are missing or still placeholders.
- **Secure cookies:** `NODE_ENV=production` sets `Secure`. If nginx is reached
  only over plain HTTP, the refresh cookie is dropped and sessions fail. Verify
  reload; otherwise terminate TLS upstream (usual here) or add certbot.
- **Proxy prefix:** keep the trailing slash in `proxy_pass ...:<port>/` so `/api`
  is stripped (`/api/auth` → `/auth`).
- **Package manager:** target install uses `npm`; `pnpm` may be absent. Build in
  the repo where dev deps exist.
- **PM2 PATH:** use `/home/igks/.npm-global/bin/pm2` or a login shell.
- **Port collisions:** pick the next free port after confirming with `ss`.
- **Rollback:** restore DB backup, redeploy the previous git revision,
  `pm2 reload <app>-api`, revert the nginx symlink if needed.
- **Don't run `systemctl` from the agent** (permission-denied here); use
  `nginx -s reload` in scripts and leave service management to the owner.
