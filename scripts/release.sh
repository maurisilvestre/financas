#!/usr/bin/env bash
# Lança uma versão: cria a tag e a GitHub Release (via gh) com as notas geradas
# a partir do que entrou na main desde a última tag.
#
#   ./scripts/release.sh                 sugere a próxima versão, mostra as notas e pede confirmação
#   ./scripts/release.sh v0.2.0          usa a versão informada
#   ./scripts/release.sh --dry-run       só mostra as notas; não cria nada
#   ./scripts/release.sh --yes           sem perguntas (usado pelo workflow do GitHub Actions)
#
# Precisa de: git, gh (logado: `gh auth login`). Não faz push da main: a release
# aponta para o commit de publico/main e o GitHub cria a tag lá.
set -euo pipefail

REMOTE="${RELEASE_REMOTE:-publico}"
BASE="${RELEASE_BASE:-main}"
DRY=0
SIM=0
VERSAO=""
for a in "$@"; do
  case "$a" in
    --dry-run|-n) DRY=1 ;;
    --yes|-y) SIM=1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    v[0-9]*.[0-9]*.[0-9]*) VERSAO="$a" ;;
    *) echo "Argumento desconhecido: $a (a versão é no formato v1.2.3)" >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."
command -v gh >/dev/null || { echo "Falta o gh (https://cli.github.com)." >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "O gh não está logado: rode 'gh auth login'." >&2; exit 1; }

REPO="$(gh repo view "$(git remote get-url "$REMOTE")" --json nameWithOwner --jq .nameWithOwner)"
git fetch --quiet --tags "$REMOTE" "$BASE"
ALVO="$(git rev-parse "$REMOTE/$BASE")"

# Última tag de versão alcançável a partir do alvo.
ULTIMA="$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' "$ALVO" 2>/dev/null || true)"

# Sugestão: primeira versão v0.1.0; depois sobe o "minor" se houver migration
# nova ou novidade, senão o "patch" (antes da 1.0, mudança grande também é minor).
if [ -n "$ULTIMA" ]; then
  RANGE="$ULTIMA..$ALVO"
  if [ -z "$(git rev-list "$RANGE" | head -1)" ]; then
    echo "Nada novo em $REMOTE/$BASE desde $ULTIMA." >&2; exit 1
  fi
else
  RANGE="$ALVO"
fi

MIGRATIONS=""
if [ -n "$ULTIMA" ]; then
  MIGRATIONS="$(git diff --name-only --diff-filter=A "$ULTIMA" "$ALVO" -- db/migrations | sed 's|.*/||' | sort)"
fi

# --- Itens: um por PR mergeado (primeiro pai) ou commit direto na main. ---
# Cada linha: categoria<TAB>texto. Categoria por label do PR; sem label, pelo
# prefixo do título ("Desempenho: ...", "Docs: ...", "Correção: ...").
categoria() { # $1 = título, $2 = labels separados por vírgula
  local t l
  t="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  l="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
  case ",$l," in
    *,novidade,*|*,feature,*|*,enhancement,*) echo novidades; return ;;
    *,correção,*|*,correcao,*|*,bug,*) echo correcoes; return ;;
    *,desempenho,*|*,performance,*) echo desempenho; return ;;
    *,documentação,*|*,documentacao,*|*,documentation,*) echo docs; return ;;
    *,outros,*|*,sem-notas,*) echo outros; return ;;
  esac
  case "$t" in
    novo*|nova*|adiciona*|feat*) echo novidades ;;
    corre[cç]*|corrige*|fix*|bug*) echo correcoes ;;
    desempenho*|performance*) echo desempenho ;;
    docs*|documenta*) echo docs ;;
    *) echo outros ;;
  esac
}

ITENS="$(mktemp)"; trap 'rm -f "$ITENS"' EXIT
while IFS='|' read -r sha subj; do
  pr="$(printf '%s' "$subj" | sed -n 's/^Merge pull request #\([0-9][0-9]*\) .*/\1/p')"
  [ -z "$pr" ] && pr="$(printf '%s' "$subj" | sed -n 's/.*(#\([0-9][0-9]*\))$/\1/p')"
  if [ -n "$pr" ]; then
    info="$(gh pr view "$pr" --repo "$REPO" --json title,labels --jq '[.title, ([.labels[].name]|join(","))]|@tsv')"
    titulo="${info%%$'\t'*}"; labels="${info#*$'\t'}"
    [ "$labels" = "$info" ] && labels=""
    cat="$(categoria "$titulo" "$labels")"
    printf '%s\t- %s (#%s)\n' "$cat" "$titulo" "$pr" >> "$ITENS"
  else
    # Commit direto na main (sem PR).
    case "$subj" in "Merge "*) continue ;; esac
    printf '%s\t- %s (%s)\n' "$(categoria "$subj" "")" "$subj" "$(printf '%s' "$sha" | cut -c1-7)" >> "$ITENS"
  fi
done < <([ -n "$ULTIMA" ] && git log --first-parent --format='%H|%s' "$RANGE" || true)

# Sugere a versão.
if [ -z "$VERSAO" ]; then
  if [ -z "$ULTIMA" ]; then
    SUG="v0.1.0"
  else
    IFS=. read -r MA MI PA <<< "${ULTIMA#v}"
    if [ -n "$MIGRATIONS" ] || grep -q '^novidades' "$ITENS"; then SUG="v$MA.$((MI + 1)).0"; else SUG="v$MA.$MI.$((PA + 1))"; fi
  fi
  if [ "$DRY" = 1 ] || [ "$SIM" = 1 ] || [ ! -t 0 ]; then VERSAO="$SUG"; else
    read -r -p "Versão [$SUG]: " VERSAO; VERSAO="${VERSAO:-$SUG}"
    case "$VERSAO" in v[0-9]*.[0-9]*.[0-9]*) ;; *) echo "Formato inválido (use v1.2.3)." >&2; exit 2 ;; esac
  fi
fi
if git rev-parse -q --verify "refs/tags/$VERSAO" >/dev/null; then echo "A tag $VERSAO já existe." >&2; exit 1; fi

# --- Corpo da release (português). ---
secao() { # $1 = categoria, $2 = título
  if grep -q "^$1	" "$ITENS"; then printf '### %s\n\n' "$2"; grep "^$1	" "$ITENS" | cut -f2-; printf '\n'; fi
}
CORPO="$(
  if [ -z "$ULTIMA" ]; then
    printf 'Primeira versão publicada do app: contas e cartões pelo Open Finance (Meu Pluggy), app web, servidor MCP, previsão (\"posso comprar?\"), a planilha do mês e backup. Veja o README para instalar.\n\n'
  fi
  secao novidades "Novidades"
  secao correcoes "Correções"
  secao desempenho "Desempenho"
  secao docs "Documentação"
  secao outros "Outros"
  printf '## Como atualizar\n\n'
  if [ -n "$MIGRATIONS" ]; then
    printf '> **Esta versão traz migrações de banco** (rodam sozinhas ao subir, mas faça o backup antes):\n'
    printf '%s\n' "$MIGRATIONS" | sed 's/^/> - `/; s/$/`/'
    printf '\n'
  elif [ -n "$ULTIMA" ]; then
    printf 'Esta versão não traz migrações de banco.\n\n'
  fi
  printf '```bash\n'
  printf 'docker compose exec backup backup.sh now   # backup antes de atualizar\n'
  printf 'git fetch --tags && git checkout %s\n' "$VERSAO"
  printf 'docker compose up -d --build               # ou, num servidor: ./deploy.sh usuario@servidor\n'
  printf '```\n\n'
  printf 'Detalhes, e o que fazer se a migração falhar, em [docs/operacao.md](https://github.com/%s/blob/%s/docs/operacao.md#atualizar-para-uma-versão-nova).\n' "$REPO" "$VERSAO"
  if [ -n "$ULTIMA" ]; then
    printf '\n**Todas as mudanças:** https://github.com/%s/compare/%s...%s\n' "$REPO" "$ULTIMA" "$VERSAO"
  fi
)"

echo "Repositório: $REPO"
echo "Última versão: ${ULTIMA:-(nenhuma)}   Nova: $VERSAO   Commit: ${ALVO:0:7} ($REMOTE/$BASE)"
echo "------------------------------ notas ------------------------------"
printf '%s\n' "$CORPO"
echo "-------------------------------------------------------------------"

if [ "$DRY" = 1 ]; then echo "(simulação: nada foi criado)"; exit 0; fi

if [ -t 0 ] && [ "$SIM" = 0 ]; then
  read -r -p "Criar a tag $VERSAO e a release no GitHub? [s/N] " r
  case "$r" in s|S|sim) ;; *) echo "Cancelado."; exit 1 ;; esac
fi
gh release create "$VERSAO" --repo "$REPO" --target "$ALVO" --title "$VERSAO" --notes "$CORPO"
