# my-agent

## Deploying

Deploys, rollbacks, migrations and production environment variables go through the `deploy` skill (`.claude/skills/deploy/`). Runs stop at a GitHub approval (`prod` environment) that only the owner can give.

When you need the owner to approve, merge or decide something, notify them on GitHub, then ask in the session too. No secrets or private details in the message:

```bash
gh workflow run notify-owner.yml --ref main -f message="<what you need>" -f link="<PR or run URL>"
```

## What the pipeline needs from the code

- `backend/cmd/server` builds with `CGO_ENABLED=0`, has `var version` in `main`, and listens on `LISTEN_ADDR`.
- `GET /healthz` returns 200 only when the app works. `GET /version` returns `version`.
- The database is SQLite at `DB_PATH`. Schema changes are only made by files in `backend/db/migrations`, never by the server.

## Never

- Merge pull requests, or approve, re-run or cancel a deploy or migration run.
- Create, push or delete `api-v*` tags.
- `ssh` or `scp` to the server, unless the owner explicitly asks for that specific action in this session.
- Decrypt or print secrets, read an age or SSH private key, or run `backend/deploy/owner-secrets.sh`.
- Ask the owner to paste a secret into the chat.

## Git and pull requests

- Never work on `main`. Start a branch from the latest `origin/main`, named `feat/<topic>` or `claude/<topic>`, and push it with `git push -u origin <branch>`.
- Write commit messages as `type(scope): summary`, for example `feat(web): add song search`. Types: `feat`, `fix`, `docs`, `refactor`, `test`, `chore`. The scope is optional.
- Open PRs with `gh pr create` and read them with `gh pr view`. Claude cloud sessions block GraphQL, so there use `gh api repos/<owner>/<repo>/pulls`.
- Merging and approving pull requests are the owner's alone. Never push to `main`, force push, or turn on auto-merge.
- Run git and `gh` commands one per call, not chained, so the permission rules can match them.

When you are blocked on the owner, for example a PR to merge or a decision, notify them:

```bash
gh workflow run notify-owner.yml --ref main -f message="<what you need>" -f link="<PR or session URL>"
```

The message is as visible as the repository, so put no secrets or private details in it. Then ask the same question in the session. Only an answer in the session counts: a comment on the issue is not approval.
