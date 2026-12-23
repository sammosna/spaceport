#!/bin/sh
# sync.sh <url-destinazione> <branch>  (credenziali: MIRROR_USER, MIRROR_TOKEN)
set -eu
url=$1
branch=$2
auth=$(printf '%s:%s' "$MIRROR_USER" "$MIRROR_TOKEN" | base64 | tr -d '\n')
# Il primo header vuoto azzera quello impostato dalla CI per il server di origine.
remote_git() {
  git -c http.extraHeader= -c "http.extraHeader=Authorization: Basic $auth" "$@"
}

src=$(git rev-parse HEAD)
refs=$(remote_git ls-remote "$url" "refs/heads/$branch")
dst=$(printf '%s' "$refs" | cut -f1)

if [ "$src" = "$dst" ]; then
  echo "$branch già allineato: niente da fare"
  exit 0
fi

if [ -n "$dst" ]; then
  remote_git fetch --quiet "$url" "refs/heads/$branch"
  if git merge-base --is-ancestor "$src" "$dst"; then
    echo "La destinazione è più avanti: niente da inviare"
    exit 0
  fi
  if ! git merge-base --is-ancestor "$dst" "$src"; then
    echo "ERRORE: $branch è divergente, va unito a mano" >&2
    exit 1
  fi
fi

remote_git push "$url" "$src:refs/heads/$branch"
