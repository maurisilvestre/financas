# Como contribuir

Obrigado pelo interesse. Issues e pull requests são bem-vindos, em português.

## Antes de tudo: nada de dados reais

Este app lida com dados financeiros. Em issues, pull requests, testes, prints e logs, **nunca** inclua:

- descrições de transações, valores, nomes de pessoas ou de estabelecimentos tirados do seu extrato;
- ids de item ou de conta da Pluggy, números de cartão ou de conta, CPF;
- o conteúdo do `.env`, chaves ou backups.

Nos testes, use dados inventados ("LOJA EXEMPLO", "Fulano de Tal", valores redondos). Para mostrar um problema, descreva o formato ("a descrição vem como `PAGTO X - DOCTO: <número>`") em vez de colar o dado.

## Ambiente

```bash
# Postgres descartável para os testes (nunca rode os testes contra o banco do compose)
docker run --rm -d --name fin-test -e POSTGRES_HOST_AUTH_METHOD=trust -p 127.0.0.1:55432:5432 postgres:18-alpine

cd sync && npm ci
npm run typecheck
TEST_PG_URL=postgres://postgres@127.0.0.1:55432/postgres npm test

cd ../web && npm ci
npm test
npm run dev      # http://127.0.0.1:5173, com a API do compose em 127.0.0.1:8737
```

Node 24 roda o TypeScript direto (type stripping), sem build no backend.

## Convenções

As regras completas para agentes de código estão em [AGENTS.md](AGENTS.md) (Codex) e [CLAUDE.md](CLAUDE.md) (Claude Code). As principais:

- **Dependências mínimas e com versão fixa.** Pergunte numa issue antes de adicionar uma.
- **Migrations:** SQL puro em `db/migrations/NNNN_nome.sql`. Migration aplicada nunca é editada (o runner recusa checksum diferente): mudança é sempre um arquivo novo.
- **Leitura pelas views**, não pelas tabelas. Consulta nova da API ou do MCP é uma função nova em `sync/src/queries.ts`.
- **Dinheiro** é `numeric` no banco e texto no código, nunca float.
- **O sync nunca escreve na camada do usuário** (categorias, regras, metas, planos).
- **Lógica pura com teste:** previsão, a pagar e as funções do front têm testes sem banco; o resto, testes de integração.
- **Textos para o usuário** em português do Brasil.

## Pull requests

- Um assunto por PR, com testes do que mudou.
- `npm run typecheck` e os testes dos dois pacotes passando.
- Se mudar algo visível, descreva o antes e o depois (prints só com dados inventados).
- Mudanças nas defesas de segurança (Host, Origin, CSP, papéis do banco, o que vai para a IA) precisam de justificativa e de teste.

## Lançar uma versão (quem mantém o projeto)

As versões seguem [SemVer](https://semver.org/lang/pt-BR/) (`v0.1.0`, `v0.2.0`...) e saem como GitHub Release, com notas geradas dos PRs mergeados na `main` desde a última tag. Nada é lançado sozinho a cada merge: você decide quando.

**Pelo GitHub (o caminho normal):** faça o merge dos PRs, abra **Actions > Release > Run workflow** e preencha:

- **Versão:** vazia usa a sugerida pelo script; ou escreva `v0.2.0`.
- **Simulação:** marcada por padrão. Só mostra as notas no log, sem criar nada. Rode assim primeiro, confira, e rode de novo com a simulação desmarcada para criar a tag e a release.

O workflow (`.github/workflows/release.yml`) roda `scripts/release.sh --yes` sobre a `main`, com o `GITHUB_TOKEN` e `contents: write`.

**Pela máquina local** (qualquer uma com `git` e `gh` logado):

```bash
./scripts/release.sh --dry-run   # só mostra as notas e a versão sugerida; não cria nada
./scripts/release.sh             # sugere a versão, mostra as notas, pede confirmação e cria tag + release
./scripts/release.sh v0.2.0      # com a versão escolhida
./scripts/release.sh --yes       # sem perguntas (é o que o workflow usa)
```

O script usa o commit de `publico/main` (`origin/main` no workflow), não dá push na `main` e não faz deploy: a tag nasce no GitHub, junto com a release.

- **Versão sugerida:** a primeira é `v0.1.0`. Depois, sobe o "minor" se houver migration nova ou novidade, senão o "patch". Antes da 1.0, mudança incompatível também sobe o "minor".
- **Agrupamento das notas:** pela label do PR (`novidade`, `correção`, `desempenho`, `documentação`; `sem-notas` ou `outros` vai para "Outros") ou, sem label, pelo prefixo do título (`Desempenho: ...`, `Docs: ...`, `Correção: ...`, `Novo: ...`). O que não casar vai para "Outros". Commits direto na `main` entram pelo assunto.
- **Atualização:** o corpo da release traz os comandos para atualizar e lista as migrations novas (arquivos novos em `db/migrations` desde a última tag), com o aviso de backup.
- Escreva títulos de PR que façam sentido para quem usa o app, sem dados reais: eles viram o texto da release.
