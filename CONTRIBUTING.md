# Contributing to WorldTerrain

Search existing issues before opening a bug report or proposing a feature. Discuss a larger change in an issue first. Send reproducible fixes and documentation corrections through a pull request. Use private vulnerability reporting for security issues. [Issues](https://github.com/Davlain-Projects/WorldTerrain/issues) · [Security policy](SECURITY.md)

Fork the repository, clone your fork, and create a branch from `main`. Changes to the addon belong in `WorldTerrain/`, data builders in `tools/`, and regression tests in `tests/`. The README describes how to generate addon data from a local client. Use synthetic data for test fixtures. Keep game client files, generated game assets, and SavedVariables in local storage. Preserve attribution and contribute only material you have permission to share. [Build instructions](README.md) · [Licensing](LICENSE.md) · [Code of conduct](CODE_OF_CONDUCT.md)

## Verification

Use Python 3.13 and Lua 5.1 for the same checks run on GitHub. Place the Lua interpreter on your path as `lua` for the Python-to-Lua fixture tests. Run from the repository root.

```sh
python -m pip install numpy==2.5.5 Pillow==13.0.0 fast-simplification==0.2.0
python -m unittest discover -s tests -p 'test_*.py'
for test in atlas guides npc_models pins questie scene_lod snet viewer zone_data; do
  lua "tests/test_${test}.lua"
done
```

To enable the native mesh tests on Linux, run `bash tools/build_meshoptimizer.sh` before the Python suite. The workflow builds this library on Linux. Windows verification covers the portable tests.

Record verification from GitHub's Linux and Windows checks. Include the client build and steps for any in-game verification. Report simulator runs, local data builds, and in-game checks separately.

## Pull requests

Write the title, description, and verification notes in English. Describe what changed, link relevant issues, and list pending checks.

When the repository is connected to Codex for pull request reviews, confirm that its review covers the latest commit. Address or discuss its findings in the review threads. Post `@codex review` if a current review is missing.

A maintainer records approval in the verification run by choosing **Review deployments**, selecting **maintainer-approval**, and choosing **Approve and deploy**. This job records approval without deploying any code. Resolve review conversations before a maintainer squash merges to `main`.
