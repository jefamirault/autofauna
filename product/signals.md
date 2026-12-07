# Signals

Checks the PM runs for each brief. Read-only commands only.

## Unpushed branches

- **Check:** `git for-each-ref --format='%(refname:short) %(upstream:short)' refs/heads`, then `git log <branch> --not --remotes --oneline`
- **Warn when:** any branch has commits on no remote, or no upstream, for more than 3 days
- **Where:** local only

## Undeployed main

- **Check:** `git log -1 --format=%cd origin/main` vs. the last deploy (`cap production deploy` log / revision on server: ask Jef)
- **Warn when:** main has commits newer than the last deploy for more than 7 days
- **Where:** local only (deploy revision needs Jef)

## Stale high-priority issues

- **Check:** `gh issue list --label "high priority" --json number,title,updatedAt`
- **Warn when:** untouched for 30+ days
- **Where:** anywhere

## Agent log size

- **Check:** `wc -c agent_log.md`
- **Warn when:** over 30 KB (rotate per CLAUDE.md)
- **Where:** anywhere

## Missing Spanish strings

- **Check:** compare keys in `config/locales/en.yml` and `config/locales/es.yml` (e.g. `ruby -ryaml -e '...'` flattening both)
- **Warn when:** any key in en is missing from es
- **Where:** anywhere

## Rails version

- **Check:** `grep "^    rails (" Gemfile.lock`
- **Warn when:** behind the latest minor (open: #125)
- **Where:** anywhere

## Android wrapper

- **Check:** `git -C ~/projects/autofauna-twa log -1 --format=%cd`; `git -C ~/projects/autofauna-twa ls-files | grep keystore`
- **Warn when:** last build older than 90 days; the keystore is tracked in a repo that has a remote
- **Where:** local only
