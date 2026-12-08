# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Swift CLI tool (`mcs`) that configures Claude Code with MCP servers, plugins, skills, hooks, and settings. Pure pack management engine with zero bundled content — all features come from external tech packs. Distributed via Homebrew.

## Commands

```bash
# Development
swift build                      # Build the CLI
swift test                       # Run tests
swift build -c release --arch arm64 --arch x86_64  # Universal binary

# CLI usage (after install)
mcs sync [path]                  # Sync project: multi-select packs, compose artifacts (default command)
mcs sync --pack ios              # Non-interactive: add/update specific packs (repeatable), keeping other configured packs
mcs sync --pack ios --prune      # Make the named packs the exact set — removes the rest after confirmation
mcs sync --pack ios --prune --yes  # Prune without the removal-confirmation prompt (CI)
mcs sync --all                   # Apply all registered packs without prompts
mcs sync --dry-run               # Preview what would change
mcs sync --global                # Sync global scope (MCP servers, brew, plugins to ~/.claude/)
mcs bootstrap                    # Apply ./mcs.yaml — install declared packs (additive; keeps other configured packs)
mcs bootstrap --prune            # Also remove packs configured here but absent from mcs.yaml
mcs bootstrap --dry-run          # Preview what would change
mcs bootstrap --prune --yes      # Prune without the removal-confirmation prompt (CI)
mcs bootstrap --trust-all        # Approve pack trust prompts automatically (no TTY needed)
mcs bootstrap --file <path>      # Apply an mcs.yaml from elsewhere (file or folder) to the cwd project
mcs update                       # Fetch latest pack versions and re-apply across every configured scope
mcs update --global              # Refresh only the global scope
mcs update --project             # Refresh only the current project's scope
mcs update --all-projects        # Refresh global + every project tracked in ~/.mcs/projects.yaml (asks confirmation)
mcs update --dry-run             # Preview what would change
mcs update --trust-all           # Trust changed executable content without prompting (no TTY needed)
mcs doctor                       # Diagnose installation health
mcs doctor --fix                 # Diagnose, then run fixes and re-sync scopes with repairable failures (one confirmation)
mcs doctor --pack ios            # Only check a specific pack
mcs doctor --global              # Check globally-configured packs only
mcs pack add <source>            # Add a tech pack (git URL, GitHub shorthand, or local path)
mcs pack add user/repo           # GitHub shorthand → https://github.com/user/repo.git
mcs pack add /path/to/pack       # Add a local pack (read in-place, no clone)
mcs pack add <url> --ref <tag>   # Add at a specific tag or branch (git only)
mcs pack add <url> --preview     # Preview pack contents without installing
mcs pack remove <name>           # Remove an external tech pack
mcs pack remove <name> --force   # Remove without confirmation
mcs pack list                    # List registered external packs
mcs pack update [name]           # Refresh pack registry only (low-level fetch; use 'mcs update' for fetch + apply)
mcs pack update --trust-all      # Trust changed executable content without prompting (no TTY needed)
mcs pack validate [source]       # Validate a tech pack (path, identifier, or current directory)
mcs cleanup                      # Find and delete backup files
mcs cleanup --force              # Delete backups without confirmation
mcs cleanup --all-projects       # Also scan every project tracked in ~/.mcs/projects.yaml
mcs export <dir>                 # Export current config as a tech pack
mcs export <dir> --global        # Export global scope (~/.claude/)
mcs export <dir> --identifier id # Set pack identifier (prompted if omitted)
mcs export <dir> --non-interactive  # Include everything without prompts
mcs export <dir> --dry-run       # Preview what would be exported
mcs check-updates                # Check for pack and CLI updates
mcs check-updates --hook         # Run as SessionStart hook (24-hour cooldown, respects config)
mcs check-updates --json         # Machine-readable JSON output
mcs check-updates --snooze       # Silence the SessionStart update notice until tomorrow (local time)
mcs config list                  # Show all settings with current values
mcs config get <key>             # Get a specific setting value
mcs config set <key> <value>     # Set a configuration value (true/false)
```

## Architecture

### Swift Package Structure
- **Package.swift** — swift-tools-version: 6.0, macOS 13+, deps: swift-argument-parser, Yams
- **Sources/mcs/** — main executable target
- **Tests/MCSTests/** — test target

### Entry Point
- `CLI.swift` — `@main` struct, `MCSVersion.current`, subcommand registration (`SyncCommand` is the default subcommand)

### Core (`Sources/mcs/Core/`)
- `Constants.swift` — centralized string constants (file names, CLI paths, JSON keys, external packs, plugins)
- `Environment.swift` — paths, arch detection, brew path, claude-home cwd detection (`isInsideClaudeHome(_:)`)
- `CLIOutput.swift` — ANSI colors, logging, prompts, multi-select, doctor summary
- `ShellRunner.swift` — Process execution wrapper
- `Settings.swift` — Codable model for `settings.json` and `settings.local.json`, deep-merge
- `Backup.swift` — timestamped backups for mixed-ownership files (CLAUDE.local.md), backup discovery and deletion
- `GitignoreManager.swift` — global gitignore management, core entry list
- `ClaudeIntegration.swift` — `claude mcp add/remove` (with scope support), `claude plugin install/uninstall/list` (scope + working directory, like MCP) and `marketplace add/list`
- `ClaudePrerequisite.swift` — Claude Code CLI availability check with optional Homebrew auto-install
- `Homebrew.swift` — brew detection, package install/uninstall, and `provides(_:)` — the one availability predicate shared by `ComponentExecutor` and `BrewPackageCheck` (PATH under `bareName(of:)`, falling back to `brew list`)
- `FileHasher.swift` — SHA-256 file and directory hashing via CryptoKit (used by `PackTrustManager` and `ComponentExecutor`)
- `FileLock.swift` — POSIX `flock()` process lock and `LockedCommand` protocol for mutually exclusive CLI commands; only contention (`EWOULDBLOCK`) exits `lockContentionExitCode` (75) with a `mcs: lock held:` stderr line so scheduled callers can retry
- `PathContainment.swift` — centralized path-boundary checks and relative-path utilities (symlink-safe containment, traversal prevention)
- `PluginRef.swift` — parsed `name@repo` plugin references; resolves the `name@<marketplace-name>` id Claude Code keys plugins by (`@org/repo` needs a `marketplace list` lookup), plus the `plugin list` / `marketplace list` JSON models
- `ProjectDetector.swift` — walk-up project root detection (`.git/` or `CLAUDE.local.md`)
- `SettingsHasher.swift` — deterministic SHA-256 hashing of per-pack settings key-value pairs for drift detection
- `ProjectState.swift` — per-project `.claude/.mcs-project` JSON state (configured packs, per-pack `PackArtifactRecord` with ownership tracking, version)
- `ProjectIndex.swift` — cross-project index (`~/.mcs/projects.yaml`) mapping project paths to pack IDs for reference counting
- `MCSError.swift` — error types for the CLI
- `MCSConfig.swift` — user preferences (`~/.mcs/config.yaml`): `update-check`. Load is pure (never writes); the one-shot migration from the deprecated `update-check-packs` / `update-check-cli` pair to the unified `update-check` key is persisted by callers via `persistMigrationIfNeeded` on write-safe paths only (skipped on dry-run and SessionStart-hook reads).
- `UpdateChecker.swift` — pack freshness checks (`git ls-remote`), CLI version checks (`git ls-remote --tags`), cooldown management

### TechPack System (`Sources/mcs/TechPack/`)
- `TechPack.swift` — protocol for tech packs (components, templates, hooks, doctor checks, project configuration)
- `Component.swift` — ComponentDefinition with install actions, ComponentType enum, MCPServerConfig (with scope), CopyFileType (with project-scoped directories)
- `PromptDefinition.swift` — PromptDefinition, PromptType, PromptOption (prompt types used by TechPack protocol)
- `HookInterpreter.swift` — hook interpreter resolution (explicit → extension inference → bash), token validation, and the parsing counterpart used to recognize mcs-managed hook commands
- `TechPackRegistry.swift` — registry of available packs (external only), filtering by installed state

### External Pack System (`Sources/mcs/ExternalPack/`)
- `ExternalPackManifest.swift` — YAML `techpack.yaml` schema (Codable models for components, templates, hooks, doctor checks, configure scripts). Supports **shorthand syntax** (`brew:`, `mcp:`, `plugin:`, `hook:`, `command:`, `skill:`, `agent:`, `settingsFile:`, `gitignore:`, `shell:`) that infers `type` + `installAction` from a single key. `shellInteractive: true` alongside `shell:` allocates a PTY for commands needing terminal access (e.g. `sudo`)
- `ExternalPackAdapter.swift` — bridges `ExternalPackManifest` to the `TechPack` protocol
- `ExternalPackLoader.swift` — discovers and loads packs from `~/.mcs/packs/` (git) or absolute paths (local)
- `PackFetcher.swift` — Git clone for pack repositories, `fetchTarget` (fetch without moving the checkout; the commit is peeled, so an annotated tag compares equal) and `reset`. Every fetch asks for `PackFetcher.fetchTarget(ref)` (the ref, or the remote's `HEAD`) into the private ref `PackFetcher.fetchedRef` (`refs/mcs/fetch`) — clone via `init` + `fetch --depth 1` + `checkout` — so tags, branches, full commit SHAs and no ref share one path and nothing depends on a local `origin/HEAD`. The unlocked update-check hook fetches into its own `refs/mcs/update-check`, never the shared `FETCH_HEAD`. A failed clone removes its partial checkout
- `PackSourceResolver.swift` — resolves user input into git URL or local path (URL schemes, filesystem, GitHub shorthand)
- `PackRegistryFile.swift` — YAML registry of installed external packs (`~/.mcs/registry.yaml`)
- `PackTrustManager.swift` — pack trust verification; a pack-hosted plugin is one `.pluginDirectory` item hashed by `PluginTreeHasher` over the files git tracks there (untracked runtime files ignored, escaping symlinks and missing tracked files refused)
- `PluginTreeHasher.swift` — trust hash of a pack-hosted plugin: the files git tracks under its source (`git ls-files` run with `LC_ALL=C`), symlinks hashed by target and refused when they leave the plugin, gitlinks by commit, a missing tracked file refused
- `PackMarketplace.swift` — resolves a `name@pack` plugin's directory from the manifest (`pluginSource`, else the pack root; its `.claude-plugin/plugin.json` must name the plugin; the pack's own marketplace.json is never read) and maintains the generated `mcs-<pack-id>` marketplace in `~/.mcs/marketplaces/<pack-id>/`, holding a copy of each pack-hosted plugin (never a symlink: Claude Code refuses plugin paths that resolve outside the marketplace), refreshed when the source fingerprint changes
- `PromptExecutor.swift` — executes pack prompts (interactive value resolution during sync)
- `ScriptRunner.swift` — sandboxed script execution for pack scripts
- `ExternalDoctorCheck.swift` — factory for converting YAML doctor check definitions to `DoctorCheck` instances
- `PackHeuristics.swift` — heuristic validation checks for `mcs pack validate` (empty pack, root source copy, missing files, unreferenced files, MCP dependency gaps, python module paths, third-party brew taps, `scope` declared on doctor check types that ignore it, deprecated `dependencies` / `isRequired` keys, project-only features in a pack that allows global scope)

### Doctor (`Sources/mcs/Doctor/`)
- `DoctorRunner.swift` — 5-layer check orchestration with project-aware pack resolution. Tags each check with the scope a re-sync would repair it in, by origin: component-derived and artifact-record checks (except `HookInterpreterCheck`) can be repaired by sync; pack-authored and standalone checks cannot. `--fix` runs checks' own fixes and re-syncs each affected scope through `ScopeReapplier` (the scope's configured set re-read after own fixes, never a subset), then re-runs the re-synced checks
- `CoreDoctorChecks.swift` — check structs (BrewPackageCheck, MCPServerCheck, PluginCheck, GitignoreCheck, CommandFileCheck, FileExistsCheck, FileContentCheck, HookSettingsCheck, SettingsKeysCheck, SettingsDriftCheck, PackGitignoreCheck, ProjectIndexCheck)
- `DerivedDoctorChecks.swift` — `deriveDoctorCheck()` extension on ComponentDefinition
- `ProjectDoctorChecks.swift` — project-scoped checks (CLAUDE.local.md freshness, state file)
- `PackScopeCheck.swift` — warns about a pack configured in a scope its `scopes:` excludes (installed before it declared them); no fix, the remedy is to deselect or remove it
- `ScopeDuplicationCheck.swift` — flags a pack configured in both the project and global scope, reporting only artifacts that genuinely exist twice; `--fix` removes the project copy via `Configurator.unconfigurePack`, gated on prompt-answer parity and the recorded hash of every file it would delete
- `SectionValidator.swift` — validation of CLAUDE.local.md section markers

### Commands (`Sources/mcs/Commands/`)
- `SyncCommand.swift` — primary command (`mcs sync`), handles both project-scoped and global-scoped sync with `--pack`, `--all`, `--dry-run`, `--global`, `--prune`, `--yes` flags. `--pack` is additive (resolved through `ConfiguratorSupport.additivePackSet`, shared with bootstrap); `--prune` makes the named packs the exact set. `guardClaudeHomeCwd()` at the top of `perform()` rejects/redirects runs from `~/.claude` or `$HOME` to prevent silent corruption of the global scope
- `BootstrapCommand.swift` — `mcs bootstrap` reads `./mcs.yaml` and routes each declared pack to project or global scope (entry `scope` → file `scope` → project), preflights both scopes through `Configurator.preflight`, then converges global before the project and records global pack ownership. Additive by default (declared packs are installed / updated; extras are preserved and reported via a post-sync footer); `--prune` opts into authoritative mode with one removal confirmation across scopes. Installs missing packs via `PackAdder`, updates refs via `PackUpdater`, and hands `mcs.yaml` `values:` to `Configurator.configure(seededValues:)`, which merges them into `ProjectState.resolvedValues` only after removals so pruning a removed pack cannot drop seeds meant for a pack being added.
- `DoctorCommand.swift` — health checks with optional --fix and --pack filter
- `CleanupCommand.swift` — backup file management with --force flag
- `PackCommand.swift` — `mcs pack add/remove/list/update/validate` subcommands; uses `PackSourceResolver` for 3-tier input detection (URL schemes → filesystem paths → GitHub shorthand)
- `ValidatePackCommand.swift` — `mcs pack validate` read-only subcommand; structural validation via `ExternalPackLoader.validate(at:)` + heuristic checks via `PackHeuristics`
- `ExportCommand.swift` — export wizard: reads live configuration and generates a reusable tech pack directory; supports `--global`, `--identifier`, `--non-interactive`, `--dry-run`
- `CheckUpdatesCommand.swift` — lightweight update checker for packs (`git ls-remote`) and CLI version (`git ls-remote --tags`); respects config keys and 24-hour cooldown
- `TrustOptions.swift` — shared `--trust-all` option group (`bootstrap`, `update`, `pack update`): maps the flag to `PackTrustManager.TrustPolicy` and prints the off-TTY hint after a declined trust prompt
- `ConfigCommand.swift` — `mcs config list/get/set` for managing user preferences; `set` immediately syncs the SessionStart hook in `~/.claude/settings.json`

### Export (`Sources/mcs/Export/`)
- `ConfigurationDiscovery.swift` — reads live config sources (settings, MCP servers, hooks, skills, CLAUDE.md, gitignore), produces `DiscoveredConfiguration` model
- `ManifestBuilder.swift` — converts selected artifacts into YAML using custom renderer (ordered metadata, section comments, proper quoting)
- `PackWriter.swift` — writes output directory with symlink resolution for copied files

### Sync (`Sources/mcs/Sync/`)
- `Configurator.swift` — unified multi-pack convergence engine parameterized by `SyncStrategy` (artifact tracking, settings composition, CLAUDE file writing, gitignore). `unconfigurePack()` handles removal for both `mcs sync` (deselection) and `mcs pack remove` (federated across all affected scopes)
- `ConfiguratorSupport.swift` — shared utilities for `Configurator` and `SyncStrategy` implementations (executor factory, gitignore setup, dry-run summary, settings composition helpers)
- `SyncScope.swift` — pure data struct capturing path-level differences between project and global scopes
- `PackScopeError.swift` — thrown by `Configurator` before any change when a pack would be added to a scope its `scopes:` excludes
- `SyncStrategy.swift` — protocol isolating scope-specific behavior (artifact installation, settings/CLAUDE composition, file artifact base); `removeFileArtifact` is a shared default that logs each actual deletion
- `ProjectSyncStrategy.swift` — project-scope strategy (settings.local.json, CLAUDE.local.md, repo name resolution)
- `GlobalSyncStrategy.swift` — global-scope strategy (settings.json preservation, brew ownership, plugins and MCP servers at "user" scope)
- `ComponentExecutor.swift` — dispatches install actions (brew, MCP servers, plugins, gitignore, project-scoped file copy)
- `CrossPackPromptResolver.swift` — deduplicates shared prompt keys across multiple packs (groups by key, executes once for shared `input`/`select` prompts)
- `DestinationCollisionResolver.swift` — auto-namespaces `copyPackFile` destinations when multiple packs target the same `(destination, fileType)` pair
- `PluginRefresher.swift` — `mcs update`'s plugin step: updates recorded plugins per scope to their marketplace's current version and reports version changes
- `ScopeReapplier.swift` — converges one scope onto its already-configured pack set (whole-scope skip when any configured pack cannot be produced); shared by `mcs update` and `mcs doctor --fix`
- `PackUpdater.swift` — shared fetch → validate → trust cycle for updating a single git pack (used by `UpdatePack` and `UpdateCommand`)
- `ResourceRefCounter.swift` — two-tier reference counting (global artifacts + project index manifests) for safe removal of brew packages and gitignore entries; decoded state is cached per instance so one removal pass reads each state file once
- `SyncDeltaSummary.swift` — computes add/remove/keep deltas between previous and selected pack sets and renders the review-changes summary shown before destructive sync operations

### Templates (`Sources/mcs/Templates/`)
- `TemplateEngine.swift` — `__PLACEHOLDER__` substitution
- `TemplateComposer.swift` — section markers for composed files (`<!-- mcs:begin/end -->`), section parsing, user content preservation

## Code Style

SwiftFormat and SwiftLint enforce consistent code style. CI downloads a **pinned** release of each
(`SWIFTLINT_VERSION` / `SWIFTFORMAT_VERSION` in `pr-checks.yml`) and asserts the binary reports it,
so a lint verdict depends on the repo alone — new rules arrive when someone bumps the pin. Keep the
local install on those versions or CI will disagree with you; a local install may also come from a
different manager (Mint, for instance) and sit earlier on `PATH`, so `brew install` can appear to
succeed while the old binary keeps answering.
If the formatter fails with `error: Unknown rule '<name>'` on every file, that is a stale local
install rather than a broken config — check `which -a swiftformat` and the version of each copy.

```bash
# Format modified files (run before committing)
swiftformat <file-or-directory>

# Lint — check without modifying (CI runs these with --strict)
swiftformat --lint .
swiftlint

# Auto-fix lint issues
swiftlint --fix
```

- **SwiftFormat runs first**, then SwiftLint — SwiftFormat owns formatting rules, SwiftLint owns semantic rules
- Config files: `.swiftformat` and `.swiftlint.yml` at project root
- CI runs both in strict mode (warnings become errors) with GitHub Actions inline annotations
- SwiftLint excludes `Tests/` — only Sources and Package.swift are linted
- **Never use `try?` to silently discard errors** — use `do/catch` and surface the error (via `output.warn()`, logging, or propagation). `try?` hides root causes and makes debugging impossible. The only acceptable use is when the absence of a result is the *entire* semantic meaning (e.g., `FileManager.fileExists` alternative)
- **Comments carry the non-obvious "why", not a narration of the code** — don't restate the line below, don't describe what the code used to do. If the code already says it, delete the comment; if the rationale needs more than a line or two, it belongs in the issue or a memory. State a given rationale once, at the site that owns it, rather than repeating it at every call site

## Testing

- Test files mirror source: `FooTests.swift` tests `Foo.swift`
- Run a single test class: `swift test --filter MCSTests.FooTests`
- Tests construct all state inline; no external fixtures or shared setup
- **Important**: `swift test` output does not display in Claude Code's terminal. Redirect to a file and read it: `swift test > .test-output/results.txt 2>&1` then read `.test-output/results.txt`
- **Integration tests are mandatory for new features** that touch components, settings composition, hook entries, or doctor checks — add cases to `LifecycleIntegrationTests.swift` (sync → doctor lifecycle) or `DoctorRunnerIntegrationTests.swift` (doctor-specific flows)
- Integration tests use `LifecycleTestBed` for sandbox setup — see existing tests for the pattern

## Git

- **Prefer linear history** — rebase a feature branch onto `main` to resolve conflicts or catch up, rather than merging `main` into it. `git push --force-with-lease` afterwards is expected and fine
- **Never rewrite shared history** — never force-push `main`, or a branch someone else may be building on. `--force-with-lease` on your own feature branch is fine; a bare `--force` is not
- **Amend only what has not been pushed under its final hash** — otherwise add a new commit, so the change history stays trackable. Correcting a botched conflict resolution mid-rebase is amending in this sense and is fine; rewriting a reviewed commit is not
- **Always run `swiftformat` and `swiftlint` on changed files before committing** — CI will reject PRs that fail lint. Run `swiftformat <changed-files>` then `swiftlint` to catch issues locally

## Key Design Decisions

- **Pure engine, zero bundled content**: `mcs` ships no templates, hooks, settings, or skills — all features come from external packs users add via `mcs pack add`
- **`mcs sync` is the primary command**: per-project multi-select of registered packs, fully idempotent convergence (add/remove/update), per-project artifact placement. `--global` flag handles global-scope install. `--pack` follows bootstrap's additive-by-default model: named packs are added/updated and every other configured pack is kept (a configured pack missing from the registry aborts the run); `--prune` opts into the authoritative set with a removal confirmation, `--yes` skips it
- **`mcs bootstrap` routes per pack, additive-by-default, opt-in-authoritative**: reads `./mcs.yaml` or `--file <path>` (relative local sources resolve against the file's folder); the project is always the cwd. It drives the current project's pack set plus any packs routed to global — there is no `--global` flag. Routing: entry `scope` → file `scope` → project — a pack's `scopes:` is capability and never moves it, so the file alone shows what touches `~/.claude`; a mismatch with `scopes:` fails before either scope changes, and bootstrap stays strict even for a pack that narrowed `scopes:` after install (where `mcs update` keeps re-applying and doctor warns). Global writes are not gated: trust approves a pack's content, not its placement, so already-trusted unchanged content is never re-prompted when a file places it globally — placement comes from the committed `mcs.yaml` (the plan shows a separate Global block). Global state records pack owners (`ProjectState.packOwners`; no entry = the user's own; bootstrap claims with the file identity `BootstrapCommand.fileIdentity`, i.e. normalized remote + repo-relative path, else the canonical path). `--prune` touches global only for a file-level `global` file and then only releases that file's claims, removing a pack when no owner is left; every non-dry-run bootstrap releases the file's claim on global packs it no longer lists (a claims-only pass when nothing routes global), and a non-global file hands a pack it solely owned to the user (`ProjectState.releaseClaim(heir:)`), since it can never remove it; a renamed/moved config repo is a new owner, so the old claims linger and need manual cleanup. `mcs sync --global` deselection still removes outright and warns when a file owns the pack. A file-level `scope` needs `schemaVersion: 2` so older mcs refuses it; a file-level global file treats cwd as not a project. A pack routed to global that the project configures errors, or moves under `--prune`; one routed to project but installed globally is skipped with a warning. Like `mcs sync`, its non-dry-run tail refreshes the shared user-level update-check hook in `~/.claude/settings.json` — that hook is a per-user preference, not per-project. Default is additive — declared packs are installed / updated, and packs already configured but absent from the file are preserved (a footer reports them so divergence stays visible). `--prune` makes `mcs.yaml` the exact desired set — extras get unconfigured through the same `Configurator.configure(confirmRemovals:)` gate `mcs sync --pack` uses, with `--yes` to skip the confirmation, and `--prune` also bypasses the project's unloadable-scope guard (and global's, for a file-level `global` file) so a broken configured pack can be pruned rather than blocking the run; a broken global pack the file doesn't own still blocks, with `mcs sync --global` as the remedy. Composes existing primitives (`PackAdder`, `PackUpdater`) rather than reimplementing them. The additive default matches the pattern that Homebrew Bundle, Kubernetes, and npm settled on for declarative-file + external-state workflows: safe default, explicit opt-in for destructive action.
- **Non-interactive prompt resolution**: when stdin is not a TTY, every prompt resolves as seeded/stored value → declared default (a `select` default must be an option; a `fileDetect` default must be a match, or with zero matches any non-empty value; otherwise an explicit `""` counts) → failure. `CrossPackPromptResolver.planValues` builds the key set and reuse partition that both sync (`resolveAllValues`) and the preflight (`resolveNonInteractively`) start from, and the preflight replays sync's stages in order — reused priors (per `Configurator.priorReuse`), shared prompts, then each pack for the keys still open, since a pack skips keys an earlier pack produced — so the two cannot disagree. `Configurator.configure` runs it against the post-removal priors before any removal or install and throws `PromptResolutionError` (every `pack: key`, never values, with a scope-specific remedy), otherwise merges its answers so no prompt reader runs. `--dry-run` only warns; `mcs update` skips a failing scope, finishes the rest, then exits non-zero. Two older prompts still read stdin off-TTY (tracked in #417)
- **Packs declare supported scopes**: `scopes:` in `techpack.yaml` (`project` / `global`; absent = both). `Configurator.configure` / `dryRun` throw `PackScopeError` before any change when a pack would be *added* to a scope it excludes — keyed on additions only, so `mcs update` and `doctor --fix` re-apply a pack that predates its declaration instead of failing or dropping it (`PackScopeCheck` warns). `--all` skips such packs, the picker lists them as unavailable, `--pack` fails (checked before the global-block filter so the error names the scope conflict). `mcs pack validate` errors on bad values (`validateScopes`, publish-only); at runtime unknown values are ignored with a warning and a list with no valid value supports **no** scope (fail closed). Doctor emits `PackScopeCheck` from each scope's own state, not the deduplicated check scopes, and `ScopeDuplicationCheck` refuses to drop the project copy of a pack that no longer supports global. `CollisionResolvedTechPack` must forward every `TechPack` member, or wrapped packs (every pack with a hook) silently get the protocol default
- **Packs install whole**: a selected pack installs every component it declares, in declaration order (project sync still installs brew packages first). There is no per-component selection — `mcs.yaml` could not express one, so the same file would install different sets on different machines. `dependencies` / `isRequired` in a manifest are decoded only into `deprecatedKeys` for a `mcs pack validate` warning. Exclusions left in state by the removed `--customize` are announced by sync and dry-run, then installed and cleared (emptied, not removed — older releases require the key) by the first real sync; until a global sync clears them, `ScopeDuplicationCheck` refuses to remove a project copy
- **Per-project artifacts**: skills, hooks, commands, and `settings.local.json` go to `<project>/.claude/`; only brew packages are global
- **Plugins install per scope, and the Claude CLI owns `enabledPlugins`**: project sync runs `claude plugin install <name>@<marketplace> -s local` from the project directory, global sync `-s user`; mcs never writes `enabledPlugins` (Claude Code ignores anything but the `name@marketplace` key) and project composition preserves what the CLI wrote to `settings.local.json`. A plugin is recorded only on the pack whose install put it there, carried over only while that pack still declares it, and uninstalled from its own scope unless another pack in that scope claims it — which then takes over the record. `PluginCheck` reads `claude plugin list --json`. Versions follow the marketplace, never the pack: `mcs update` runs `PluginRefresher` (marketplace update + `plugin update -s <scope>` for recorded plugins only), and a marketplace mcs itself registered gets `autoUpdate: true` in `~/.claude/settings.json` once, never overriding an existing value. A pack-hosted plugin (`name@pack`, rewritten on load to `name@mcs-<pack-id>`, its directory from `pluginSource` or the pack root) is pinned instead: copied from the checkout into mcs's own marketplace and loaded in place, covered by trust as one directory item, never auto-updated or refreshed; `PluginCheck` requires `readFromFolder` to be that copy and fails any plugin whose listing reports load `errors`; `PackUpdater` removes a pack's plugin copies only while an update moves its checkout to a new commit, and any update that doesn't end trusted resets that checkout to the registry's commit (a failed reset with copied plugins leaves them removed and fails as `.restoreFailed`); and `mcs pack remove` unregisters the marketplace before removing the registry entry and checkout, failing if it can't
- **MCP scope defaults to `local`**: per-user, per-project isolation via `claude mcp add -s local` (stored in `~/.claude.json` keyed by project path)
- **Convergent sync**: `ProjectState` records per-pack `PackArtifactRecord` (MCP servers, files, template sections, hook commands, settings keys, settings hash, per-key settings value hashes, brew packages, plugins, gitignore entries, file hashes); re-running converges to desired state by diffing previous vs. selected packs. A settings value the user edited after mcs wrote it (scalars and objects only; arrays are skipped until per-entry ownership lands) is kept and released when its pack is removed or stops declaring it, and restored with a key-only warning on re-sync. `mcs pack remove` discovers all scopes via `ProjectIndex` and runs the same `unconfigurePack()` convergence for each
- **External pack protocol**: `TechPack` protocol with `ExternalPackAdapter` bridging YAML manifests (`techpack.yaml`) to the same install/doctor/sync flows
- **Section markers**: composed files use `<!-- mcs:begin/end -->` HTML comments to separate tool-managed content from user content
- **Settings composition**: each pack's hook entries compose into `<project>/.claude/settings.local.json` as individual `HookGroup` entries
- **Hook interpreters**: a registered hook command is `<interpreter> <path>`, composed only in `ComponentDefinition.hookCommand(pathPrefix:)`. The project path is anchored as `"$CLAUDE_PROJECT_DIR"/.claude/hooks/` because hooks run in the session's current directory; the legacy relative `.claude/hooks/` is still recognised (doctor warns, sync rewrites it). `HookInterpreter.resolve` picks the interpreter — explicit `hookInterpreter` → file extension (`.js`→node, `.py`→python3, TypeScript infers nothing) → `bash`. Global-scope cleanup matches its own entries by the **path token**, never an interpreter prefix, so a non-bash hook is stripped on unconfigure instead of orphaning its settings entry
- **Backup for mixed-ownership files**: timestamped backup before modifying files with user content (CLAUDE.local.md); tool-managed files are not backed up since they can be regenerated
- **Component-derived doctor checks**: `ComponentDefinition` is the single source of truth — `deriveDoctorCheck()` auto-generates verification from `installAction`, supplementary checks handle extras
- **Project awareness**: doctor detects project root (walk-up for `.git/`), resolves packs from `.claude/.mcs-project` before falling back to section marker inference, then to global manifest
- **Local packs**: `mcs pack add /path` registers a pack read in-place — no git clone, no `mcs pack update`, no directory deletion on remove. Uses `isLocal: Bool?` on `PackEntry` (backward-compatible) and `commitSHA: "local"` sentinel. Trust verification is skipped since scripts change during development
- **GitHub shorthand**: `mcs pack add user/repo` expands to `https://github.com/user/repo.git`. Filesystem paths are checked before shorthand regex to prevent ambiguity with relative paths like `org/pack`
- **Cross-project reference counting**: `ProjectIndex` (`~/.mcs/projects.yaml`) tracks which projects use which packs; `ResourceRefCounter` checks all scopes before removing shared brew packages or gitignore entries. Conservative by default — if state is unreadable, assume resource is still needed. MCP servers and plugins install per scope (`-s local` in a project) and skip cross-scope ref counting. Gitignore entries need it because `GitignoreManager` resolves one file for the whole machine, so a pack in two scopes holds two claims on one line; `GitignoreManager.coreEntries` are owned by no pack and are protected from removal outright
- **Conditional copyPackFile namespacing**: `copyPackFile` destinations are installed flat by default — except `fileType: hook`, which `DestinationCollisionResolver` phase 0 namespaces unconditionally (whenever a filesystem context is present) so a pack can never overwrite a user's hand-written hook at a flat path. When two+ packs define the same `(destination, fileType)`, the resolver auto-namespaces: subdirectory prefix (`<pack-id>/`) for hooks/commands/agents/generic, or directory name suffix (`-<pack-id>`) for skills (which require flat one-level directories). First pack keeps the clean name; subsequent packs get namespaced. Skill renames emit a warning
