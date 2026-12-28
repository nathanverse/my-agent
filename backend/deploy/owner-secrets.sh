#!/usr/bin/env bash
# Run by the OWNER, in their own terminal. Never by an agent.
#
#   bash backend/deploy/owner-secrets.sh            create everything that is missing
#   bash backend/deploy/owner-secrets.sh set NAME   replace one app secret
#
# Creates, only where missing:
#   GitHub `prod` environment secrets: DEPLOY_SSH_KEY, MIGRATE_SSH_KEY, SOPS_AGE_KEY
#   public halves:                     backend/deploy/keys/*.pub, .sops.yaml
#   app secrets in env/secrets.list:   backend/env/secrets/NAME.enc
#
# Private halves go to GitHub over stdin; the temporary folder that held them is
# deleted when the script ends, also on failure. No secret value is printed.
# Works with the bash 3.2 that ships with macOS.
set -euo pipefail
umask 077

die() { echo "owner-secrets: $*" >&2; exit 1; }

[ -z "${CLAUDECODE:-}" ] || die "refusing to run inside an agent session; use your own terminal"
[ -t 0 ] && [ -t 1 ] || die "needs an interactive terminal"
for c in gh sops age-keygen ssh-keygen openssl; do
  command -v "$c" >/dev/null || die "$c is not installed"
done

cd "$(git rev-parse --show-toplevel)"
LIST=backend/env/secrets.list
SECRETS=backend/env/secrets
KEYS=backend/deploy/keys
OWNER_KEY=${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}
NAME_RE='^[A-Z][A-Z0-9_]*$'

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

kind_of() { awk -v n="$1" '$1 == n { print $2 }' "$LIST"; }

# $1 = NAME, $2 = random|ask
write_secret() {
  local name=$1 kind=$2 value out
  [[ "$name" =~ $NAME_RE ]] || die "invalid name in $LIST: $name"
  out=$SECRETS/$name.enc
  case "$kind" in
    random) value=$(openssl rand -hex 32) ;;
    ask)
      read -rsp "Value for $name (hidden): " value
      echo
      [ -n "$value" ] || die "$name is empty"
      # systemd and dotenv would read these differently from what you typed
      case "$value" in
        *[[:space:]]* | *\"* | *\'* | *\\*) die "$name contains whitespace, a quote or a backslash" ;;
      esac
      ;;
    *) die "$name: second column of $LIST must be random or ask" ;;
  esac
  mkdir -p "$SECRETS"
  # printf is a shell builtin, so the value never appears in the process list
  printf '%s=%s\n' "$name" "$value" \
    | sops encrypt --input-type dotenv --output-type dotenv --filename-override "$out" /dev/stdin >"$tmp/enc" \
    || die "could not encrypt $name"
  cp "$tmp/enc" "$out"
  chmod 644 "$out"
  echo "wrote $out"
}

if [ "${1:-}" = set ]; then
  [ $# -eq 2 ] || die "usage: owner-secrets.sh set NAME"
  kind=$(kind_of "$2")
  [ -n "$kind" ] || die "$2 is not in $LIST"
  write_secret "$2" "$kind"
  echo "It reaches the server with the next deploy, after it is merged."
  exit 0
fi
[ $# -eq 0 ] || die "usage: owner-secrets.sh [set NAME]"

REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
reviewers=$(gh api "repos/$REPO/environments/prod" \
  --jq '[.protection_rules[] | select(.type == "required_reviewers")] | length') \
  || die "$REPO has no prod environment yet"
[ "$reviewers" -gt 0 ] || die "prod on $REPO has no required reviewer; anything could deploy. Fix that first"

echo "Repository: $REPO, environment: prod"
echo "App secrets in $LIST:"
grep -Ev '^[[:space:]]*(#|$)' "$LIST" | sed 's/^/  /' || echo "  (none yet)"
read -rp "Continue? [y/N] " answer
[ "$answer" = y ] || die "stopped"

existing=$(gh secret list --env prod --repo "$REPO" --json name --jq '.[].name')
has() { printf '%s\n' "$existing" | grep -qx "$1"; }
store() { gh secret set "$1" --env prod --repo "$REPO" <"$2"; }

mkdir -p "$KEYS"
ssh_key() { # $1 = deploy|migrate, $2 = GitHub secret name
  if has "$2"; then
    echo "$2 exists, kept"
    return
  fi
  ssh-keygen -q -t ed25519 -N '' -C "$1-ci" -f "$tmp/$1"
  cp "$tmp/$1.pub" "$KEYS/$1.pub"
  chmod 644 "$KEYS/$1.pub"
  store "$2" "$tmp/$1"
}
ssh_key deploy DEPLOY_SSH_KEY
ssh_key migrate MIGRATE_SSH_KEY

if has SOPS_AGE_KEY; then
  echo "SOPS_AGE_KEY exists, kept"
  [ -f .sops.yaml ] || die ".sops.yaml is missing; restore it from git"
else
  if ls "$SECRETS"/*.enc >/dev/null 2>&1; then
    die "SOPS_AGE_KEY is gone but $SECRETS has files encrypted to it; move them away and run again"
  fi
  if [ ! -f "$OWNER_KEY" ]; then
    mkdir -p "$(dirname "$OWNER_KEY")"
    age-keygen -o "$OWNER_KEY" 2>/dev/null
    echo "Created your own age key at $OWNER_KEY. BACK IT UP."
  fi
  owner_pub=$(age-keygen -y "$OWNER_KEY" | head -n1)
  # age refuses to mix post-quantum and classic recipients in one file
  case "$owner_pub" in
    age1pq1*) age-keygen -o "$tmp/ci" 2>/dev/null ;;
    *) age-keygen -pq=false -o "$tmp/ci" 2>/dev/null ;;
  esac
  ci_pub=$(age-keygen -y "$tmp/ci")
  cat >.sops.yaml <<YAML
# Who can read backend/env/secrets/*.enc. Public keys only: first the owner, then
# the CI deploy job (private key in the GitHub environment secret SOPS_AGE_KEY).
creation_rules:
  - path_regex: backend/env/secrets/.*\.enc$
    age: "$owner_pub,$ci_pub"
YAML
  chmod 644 .sops.yaml
  grep '^AGE-SECRET-KEY-' "$tmp/ci" >"$tmp/ci.key"
  store SOPS_AGE_KEY "$tmp/ci.key"
fi

# The list is read on descriptor 3, so the hidden prompt can still read the keyboard.
while read -r name kind <&3 || [ -n "$name" ]; do
  case "$name" in '' | \#*) continue ;; esac
  if [ -f "$SECRETS/$name.enc" ]; then
    echo "$name exists, kept"
    continue
  fi
  write_secret "$name" "$kind"
done 3<"$LIST"

echo
echo 'Done. Tell the agent: "secrets are ready". It commits the public keys and the encrypted files.'
