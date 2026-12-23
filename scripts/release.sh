#!/bin/bash
# Compila l'app su questo Mac e la pubblica come release su GitHub.
#   make release V=0.2.0
# origin è OneDev, che copia main su GitHub: la release si crea quando il commit è arrivato lì.
# Se si interrompe, si può rilanciare con la stessa versione.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="sammosna/spaceport"
INSTALL="curl -fsSL https://raw.githubusercontent.com/$REPO/main/scripts/install-app.sh | bash"
V="${1:-}"
V="${V#v}"
TAG="v$V"
ZIP="build/Spaceport.zip"

fail() { echo "❌ $1" >&2; exit 1; }

[[ "$V" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Indica la versione, per esempio: make release V=0.2.0"
command -v gh >/dev/null || fail "Manca GitHub CLI: brew install gh, poi gh auth login"
gh auth status --hostname github.com >/dev/null 2>&1 || fail "Accedi a GitHub: gh auth login"
[[ "$(git branch --show-current)" == main ]] || fail "Passa al branch main"
[[ -z "$(git status --porcelain)" ]] || fail "Ci sono modifiche non salvate: fai prima un commit"
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then fail "La release $TAG esiste già"; fi
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && [[ "$(git rev-parse "$TAG^{commit}")" != "$(git rev-parse HEAD)" ]]; then
  fail "Il tag $TAG esiste già su un altro commit"
fi

VERSION="$V" ./scripts/build.sh --universal
codesign --verify --strict build/Spaceport.app || fail "La firma dell'app non è valida"
rm -f "$ZIP"
ditto -c -k --keepParent build/Spaceport.app "$ZIP"

if [[ "$(cat VERSION)" != "$V" ]]; then
  echo "$V" > VERSION
  git commit -q -m "🔖 release: $TAG" -- VERSION
fi
SHA="$(git rev-parse HEAD)"
PREVIOUS="$(git describe --tags --abbrev=0 --match 'v*' "$SHA^" 2>/dev/null || true)"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git tag "$TAG"

echo "→ Invio a OneDev"
git push -q origin main "$TAG"

echo "→ Aspetto che OneDev aggiorni GitHub (massimo 5 minuti)"
for attempt in $(seq 1 60); do
  if gh api "repos/$REPO/commits/$SHA" --silent 2>/dev/null; then break; fi
  [[ "$attempt" == 60 ]] && fail "Il commit non è arrivato su GitHub: controlla il job «Sync to GitHub» in OneDev, poi rilancia lo stesso comando"
  sleep "${POLL:-5}"
done

{
  echo "Per installare o aggiornare, incolla nel terminale:"
  echo
  echo '```sh'
  echo "$INSTALL"
  echo '```'
  if [[ -n "$PREVIOUS" ]]; then
    echo
    echo "## Modifiche"
    echo
    git log --format='- %s' "$PREVIOUS..$SHA" -- . ':!VERSION'
  fi
} | gh release create "$TAG" "$ZIP" --repo "$REPO" --target "$SHA" --title "Spaceport $V" --notes-file -

echo "✅ Pubblicata: https://github.com/$REPO/releases/tag/$TAG"
