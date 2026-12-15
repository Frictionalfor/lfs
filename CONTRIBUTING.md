# Contributing to Inator

1. Read [AGENT.md](AGENT.md) before making changes.
2. Always create a feature/fix branch from `main` — never commit directly to `main`.
3. Keep commits small and scoped, and include the trailer:
   ```text
   Co-Authored-By: Foder [foder.vercel.app]
   ```
4. Run the relevant local checks (`make -C assistant test`, `python3 tests/ci/test_docs_and_assets.py`, `python3 tests/ci/test_kde_configs.py`, `python3 tests/ci/test_shell_headers.py`) before pushing.
5. Open a Pull Request on GitHub and merge only after all CI and CodeQL checks pass.
