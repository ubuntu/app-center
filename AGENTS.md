# Project

Ubuntu App Center — Flutter desktop app for managing snaps and debs on Ubuntu. Ships as a snap (`snap-store`). GPL-3.0.

# Setup

Run every command in this file from the repository root. In a new clone or worktree:

```bash
fvm install                    # Flutter pinned in .fvmrc; creates the .fvm/flutter_sdk link Melos needs
dart pub global activate melos
melos bootstrap                # Install deps + link local packages
melos generate                 # Generate freezed/riverpod/mockito/json code
melos gen-l10n                 # Generate l10n from ARB files
```

# Commands

Melos runs every script with the Flutter SDK pinned in `.fvmrc`. Outside Melos, use `fvm flutter` and `fvm dart`.

```bash
melos run start                # Dev mode
melos build                    # Release build
melos generate                 # Regenerate freezed/riverpod/mockito/json code
melos gen-l10n                 # Regenerate l10n from ARB files
melos test                     # All unit tests
melos coverage                 # Tests + lcov
melos integration_test         # Integration tests (needs xvfb, polkitd)
melos analyze --fatal-infos    # Lint (CI fails on infos)
melos format:exclude           # Format non-generated Dart files in place
melos format:check             # Check formatting without changing files
melos verify                   # format:check + analyze + test, check-only
melos protoc                   # Regenerate gRPC protobuf code
melos customer:test            # Run the selected customer tests after generate and gen-l10n
melos run run-flutter-registry-test  # Reproduce the registry flow on Flutter main
```

# Monorepo Layout

- @packages/app_center — Main Flutter app
- @packages/app_center_ratings_client — Generated gRPC client for ratings.ubuntu.com
- @packagekit-session-installer — Meson-based C daemon (D-Bus PackageKit session)

Before working in the app, read @packages/app_center/AGENTS.md: it covers running single tests and the package layout.

# Generated Files

- `melos generate` → `.freezed.dart`, `.g.dart`, `.mocks.dart`. Rerun after changing models, providers, or `@GenerateNiceMocks` annotations.
- `melos gen-l10n` → `packages/app_center/lib/src/l10n/app_localizations*.g.dart`. Rerun after editing ARB files.
- `melos protoc` → `.pb*.dart` gRPC code. These are the only generated files that are committed.

Files from `melos generate` and `melos gen-l10n` are not committed (`.gitignore`) and are hidden from agents (`.agentignore`). Analysis and tests fail until both commands have run.

# L10n

Only edit @packages/app_center/lib/src/l10n/app_en.arb — translations are managed via Weblate.

# Snap Build

Build with `snapcraft` at repo root. Clean prior build state with `snapcraft clean`.
@snap/snapcraft.yaml

# CI

Runs: analyze, format, coverage, l10n freshness, integration tests. All must pass.
`flutter-customer-registry.yaml` additionally runs the customer-test selection on
Flutter main daily on the default branch, and on demand for any branch via
`workflow_dispatch`. Scheduled results are reported by `scripts/report_flutter_main.sh`: one
issue when the tests fail, and a comment on it when they pass again.

# Env Vars (for local dev without snap)

- `RATINGS_SERVICE_URL` — ratings backend host (default: `localhost`)
- `RATINGS_SERVICE_PORT` — ratings backend port (default: `8080`)
- `RATINGS_SERVICE_USE_TLS` — enable TLS (default: `false`)
- `APP_CENTER_SYSTEM_KIND` — force `classic` or `core` (Core Desktop) mode instead of detecting it from snapd (default: detected)

In the snap, these are set to `ratings.ubuntu.com:443` with TLS on. See @snap/snapcraft.yaml.

# Linting

Lint rules come from `ubuntu_lints`. Each package's `analysis_options.yaml` only includes `ubuntu_lints` and lists analyzer excludes; propose rule changes in `ubuntu_lints`.

# Contribution Checklist

Before finishing any code change, run melos verify from the repository root, after the Setup steps. The change is done only when it exits 0.

Always run it with pipefail so that a filter on the output can't hide a failure:

```bash
set -o pipefail; melos verify 2>&1 | tail -n 60
```
