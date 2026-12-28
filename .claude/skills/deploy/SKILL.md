---
name: deploy
description: Deploy or roll back the Go backend and run production database migrations through GitHub Actions. Use when the user says "deploy", "deploy the backend", "release", "roll back", "migrate the database" or "run migrations", or asks how deployment works or how to add an environment variable or secret.
---

# Deploy

Everything runs in GitHub Actions. You start a run, watch it and report. Only the owner can approve it, and nothing reaches the server before that.

| Task | Workflow | Job that waits for approval |
|---|---|---|
| New release | `deploy-backend.yml` with `bump` | `deploy` |
| Rollback | `deploy-backend.yml` with `tag` | `deploy` |
| Migrations | `migrate-db.yml` | `migrate` |

If a release needs a new schema, run the migration first and the deploy after it.

## How it works

- **Deploy:** test and build -> owner approves -> env file built from `backend/env/production.env` and the decrypted `backend/env/secrets/*.enc` -> sent over SSH to `/usr/local/sbin/my-agent-deploy` -> local health check -> public check on `https://agent.nhomnhacnheo.fans` (`/healthz` is 200, `/version` equals the tag) -> confirmed -> the workflow creates tag `api-vX.Y.Z`. If anything fails after shipping, it goes back to the last good release with that release's env.
- **Migrate:** test and build the migrator -> owner approves -> back up the database -> apply pending files from `backend/db/migrations` -> health check. The app keeps running. Backups are restored by hand only.
- The `deploy` and `migrate` SSH users can run only their own script. You have no SSH access and need none.

## Rules

- A run uses the **remote** `main` (or an existing tag), never local files.
- Never approve, re-run or cancel a run, and never retry a failed one on your own. Report and stop.
- Never create, push or delete `api-v*` tags. The workflow does that.
- Never use `ssh` or `scp` to the server.
- Never decrypt or print secrets, and never run `owner-secrets.sh`.

## 1. Pre-flight

```bash
gh auth status
git status --short
git fetch origin main
git rev-list --left-right --count origin/main...HEAD
go -C backend vet ./...
go -C backend test ./...
```

Tell the owner about uncommitted or unmerged work in `backend/`: it will not ship. If a check fails, stop and report.

For a rollback, check that the tag exists: `git ls-remote --tags origin 'api-v*'`. A rollback does not undo migrations; say so if migrations ran since that tag.

## 2. Start

Use `bump=patch` unless the owner named another bump, and say which one you use.

```bash
gh workflow run deploy-backend.yml --ref main -f bump=patch
gh workflow run deploy-backend.yml --ref main -f tag=api-vX.Y.Z    # rollback
gh workflow run migrate-db.yml --ref main                          # migrations
```

Find the run id. Check that `createdAt` is from just now; if not, wait a few seconds and list again.

```bash
gh run list --workflow deploy-backend.yml --event workflow_dispatch --limit 3 --json databaseId,createdAt,status,url
```

## 3. Wait for the approval gate

Run in the background. The second argument is the job from the table above.

```bash
bash .claude/skills/deploy/wait-for-approval.sh <run-id> <deploy|migrate>
```

- `WAITING`: notify the owner on GitHub, always, once per run:

  ```bash
  gh workflow run notify-owner.yml --ref main -f message="Approve deploy of api-vX.Y.Z" -f link="<run URL>"
  ```

  Then say the same in the session: the run URL, the commit SHA, and the tag (deploy) or the migration file names (migrate). They are in the run summary. Ask them to approve the `prod` deployment in GitHub, web or mobile app. Go straight to step 4; it continues by itself when they approve.
- `ENDED`: it stopped before the gate. Go to "On failure".

## 4. Watch

Run in the background. It keeps waiting until the owner approves or rejects, then follows the run to the end. If they reject it, nothing was deployed; report that.

```bash
gh run watch <run-id> --exit-status --interval 10
```

Then check from outside and report the version that is live:

```bash
curl -fsS https://agent.nhomnhacnheo.fans/version
curl -fsS https://agent.nhomnhacnheo.fans/healthz
```

For migrations, also report the `applied` lines from `gh run view <run-id> --log`.

## Notifying the owner

Use `notify-owner.yml` whenever you cannot continue without the owner: a run waiting for approval, a PR to merge, a secret to add, or a failed run that needs a decision. It comments on a GitHub issue and mentions them, so they get a GitHub notification.

- The issue is as visible as the repository, usually public: no secrets, no private details.
- Ask the same thing in the session. A comment on the issue is **not** an answer or an approval. Only the owner's words in the session and the `prod` approval in GitHub count.
- Send one message per thing you need. Do not repeat it while waiting.

## On failure

```bash
gh run view <run-id> --log-failed
```

Report the failing step, the error and the run URL. For a deploy, say whether it rolled back, and confirm with the two `curl` commands. For a migration, include the backup path; a failed file leaves no partial change, but earlier files in the same run stay applied. Do not retry.

## Adding a migration

Add the next number, for example `backend/db/migrations/00002_add_messages.sql`, starting with `-- +goose Up`.

- Forward only: never edit, rename or delete a file that is on `main`. Fix a mistake with a new file.
- Keep the deployed app working: add first; drop or rename only after no deployed code uses it.

## Adding an environment variable

- **Not secret:** add it to `backend/env/production.env` and its name to `backend/.env.example`.
- **Secret:** add the name to `backend/.env.example` and a line to `backend/env/secrets.list` (`NAME random` or `NAME ask`). Then ask the owner to run this in their own terminal, and wait:

  ```bash
  bash backend/deploy/owner-secrets.sh
  ```

  Commit the new `.enc` file. To replace a value, the owner runs `bash backend/deploy/owner-secrets.sh set NAME`.

Never ask the owner to paste a secret into the chat. Changes go through a PR and reach the server with the next deploy. The deploy refuses a release whose env file lacks a name from `.env.example`.
