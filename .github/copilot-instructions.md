# DSH-EDU Copilot & Agent Instructions

Follow [AGENTS.md](../AGENTS.md) (symlinked by `CLAUDE.md`) and [.agents/skills/pr/SKILL.md](../.agents/skills/pr/SKILL.md) for all DSH-EDU development.

## Mandatory Atomic PR-First Delivery Policy

1. **Every PR MUST be atomic (single responsibility, small reviewable diff, independently compiling & CI-green).** Never bundle unrelated fixes, features, assets, or multi-module refactors into one mega-PR. Target `main` directly when independent; when dependent on an unmerged atomic PR, stack via `--base <parent-branch>` with a `feat/**` branch prefix so push CI runs on every layer.
2. After completing and verifying any DSH-EDU change, commit explicit paths on an isolated feature/fix branch (or `git worktree`), push the branch to `origin`, and open a Pull Request directly targeting `main` or its stacked parent branch (pass `-R PolyPilot-Lab/dsh-edu` or `-R PolyPilot-Lab/dsh-edu-dev` with `gh`).
3. **Never push directly to `main`, and never merge or enable auto-merge on any PR.** Merge decisions are made separately by the maintainer.
4. Never stage or alter uncommitted changes owned by concurrent threads (`git add .` / `git add -A` are forbidden).
