# Contributing to Cat

Thank you for your interest in contributing to Cat! 🎉

Cat is a macOS Finder enhancement tool built with Swift 6.2 and SwiftUI. This guide will help you get set up and make your first contribution.

## Table of Contents

- [Code of Conduct](#code-of-conduct)
- [Getting Started](#getting-started)
  - [Development Environment](#development-environment)
  - [Building the Project](#building-the-project)
  - [Project Structure](#project-structure)
- [Development Workflow](#development-workflow)
  - [Branching Strategy](#branching-strategy)
  - [Commit Conventions](#commit-conventions)
  - [Pull Request Process](#pull-request-process)
- [Coding Guidelines](#coding-guidelines)
  - [Swift Style](#swift-style)
  - [SwiftUI Best Practices](#swiftui-best-practices)
  - [Architecture Constraints](#architecture-constraints)
- [Testing](#testing)
- [Finding Issues to Work On](#finding-issues-to-work-on)

## Code of Conduct

This project follows the [Contributor Covenant Code of Conduct](CODE_OF_CONDUCT.md). By participating, you are expected to uphold this code. Please report unacceptable behavior to the project maintainers.

## Getting Started

### Development Environment

| Tool | Version |
|------|---------|
| **macOS** | 27.0 or later |
| **Xcode** | 27 or later with the macOS 27 SDK or later |
| **Swift** | 6.2 or later |
| **Go** | 1.26 or later, to build the bundled OpenPGP engine |

### Building the Project

```bash
# Clone the repository
git clone https://github.com/iuxt/Cat.git
cd Cat

# Open in Xcode
open Cat.xcodeproj

# Or build from CLI
xcodebuild -project Cat.xcodeproj -scheme Cat -destination 'platform=macOS'
```

> **Note:** The FinderSync Extension requires code signing. When building for development, Xcode will automatically use your development team. You may need to adjust the signing settings in **Signing & Capabilities**.

### Project Structure

```
Cat/
├── Cat/                       # Host application
│   ├── App/                   # CatApp, RCRuntime, AppState, HostConnection and menu bar
│   ├── Core/
│   │   ├── Configuration/     # AppConfigData, menu defaults and settings backup
│   │   ├── FileSystem/        # File operations and protection policies
│   │   ├── Logging/           # AppLog and log export
│   │   └── Persistence/       # SwiftData container, ConfigService, Entities/ and Migrations/
│   ├── Features/              # Archive, Checksum, FinderMenu, InputMethod, PGP,
│   │                          # ResourceMonitor and Updater
│   ├── Settings/              # Window, navigation and pages grouped by feature
│   ├── UI/Components/         # Views used across features
│   ├── Assets.xcassets/       # Images and icons
│   └── Resources/             # Document templates, localized strings and licenses
├── FinderSyncExt/             # Finder menu rendering, interaction and host connection
├── Shared/                    # Compiled into both the host and Finder extension
│   ├── IPC/                   # Messages, transport and app group
│   ├── Menu/                  # Menu item payloads, action IDs and selection rules
│   ├── Icons/                 # Icon providers and caches
│   └── Localization/          # Per-target string lookup
├── CatTests/                  # Tests grouped by feature or subsystem
├── Vendor/                    # Bundled tools and resource monitor frameworks
├── scripts/                   # Build, release and integration checks
├── docs/                      # Current implementation and operations
├── specs/                     # Design proposals and contracts
└── Cat.xcodeproj
```

Xcode synchronizes source folders with their targets. Keep host-only services under `Cat/`.
When moving a Swift file used by a standalone probe, update the source lists in
[scripts/test-local-ipc.py](scripts/test-local-ipc.py) or
[scripts/test-resource-monitor.py](scripts/test-resource-monitor.py).

The [archive engine](Cat/Features/Archive/Engine/) supplies readers, writers and verification
to both [the browser](Cat/Features/Archive/Browser/) and
[the compression and extraction windows](Cat/Features/Archive/UI/).
Keep the engine independent of both interfaces.

The host uses [AppConfigData](Cat/Core/Configuration/AppConfigData.swift) for both
first-launch and reset defaults. [AppState](Cat/App/AppState.swift) publishes a
complete snapshot for each menu edit. [ConfigService](Cat/Core/Persistence/ConfigService.swift)
owns SwiftData transactions. Tests that exercise this store can use
`SharedDataManager.makeInMemoryContainer()` to load the same schema in isolation.

[SettingsNavigation](Cat/Settings/SettingsNavigation.swift) defines the sidebar
order, page groups and search terms. [SettingsView](Cat/Settings/SettingsView.swift)
maps the selected tab to its view.

## Development Workflow

### Branching Strategy

- **`main`** — Production-ready releases. Always stable.
- **`dev`** — Integration branch. All feature branches merge here first.
- **Feature branches** — `feature/your-feature-name` or `fix/your-bug-fix`

```bash
# Start new feature
git checkout dev
git pull origin dev
git checkout -b feature/my-new-feature

# Start a bug fix
git checkout -b fix/my-bug-fix
```

### Commit Conventions

We follow [Conventional Commits](https://www.conventionalcommits.org/). Please structure your commit messages as:

```
<type>(<scope>): <description>

[optional body]

[optional footer]
```

**Types:**

| Type | Usage |
|------|-------|
| `feat` | New feature |
| `fix` | Bug fix |
| `docs` | Documentation changes |
| `refactor` | Code refactoring (no feature/fix) |
| `perf` | Performance improvement |
| `test` | Adding or updating tests |
| `chore` | Build, CI, dependencies |
| `style` | Formatting, whitespace |

**Examples:**
```
feat(settings): add dark mode toggle to general settings
fix(finder): resolve menu item not appearing on first launch
docs: update README with installation guide
refactor(ipc): simplify messaging layer with async/await
```

### Pull Request Process

1. **Fork** the repository and create your branch from `dev`.
2. **Implement** your changes, following the coding guidelines below.
3. **Test** your changes thoroughly (build, run, verify in Finder).
4. **Update documentation** if your changes affect user-facing behavior.
5. **Submit a PR** targeting the `dev` branch.
6. **Fill out the PR template** — describe what changed, why, and how to test.
7. **Wait for review** — a maintainer will review your PR. CI checks must pass.

**PR titles** should also follow Conventional Commits, e.g., `feat: add AirDrop sharing support`.

## Coding Guidelines

### Swift Style

- Use **Swift 6.2** syntax — no legacy patterns.
- Prefer `let` over `var` where possible.
- Use `async/await` for concurrency. Avoid completion handlers.
- Use `@MainActor` when updating `@Published` properties from background contexts.
- Mark types and methods with appropriate access control (`private`, `internal`).
- Use `guard` for early returns, not nested `if` statements.
- Prefer value types (`struct`, `enum`) over reference types when identity isn't needed.

### SwiftUI Best Practices

- **All UI must be SwiftUI** — no AppKit UI components (e.g., no `NSViewRepresentable` wrappers for visual elements).
- **AppKit is ONLY for system integration**: `NSWorkspace`, `NSPasteboard`, file operations, etc.
- Use `@StateObject` for view-owned `ObservableObject` instances; use `@ObservedObject` for injected ones.
- Keep views small and composable. Extract reusable components.
- Use SF Symbols for icons to ensure native look and dark mode support.

### Architecture Constraints

These are **hard constraints** from the project constitution:

1. **Swift 6.2 syntax only** — no older Swift patterns.
2. **SwiftUI for all UI** — no AppKit UI components.
3. **AppKit limited to system integration** — `NSWorkspace`, `NSPasteboard`, file operations, etc.
4. **Target macOS 27.0 or later.** Keep the app and Finder extension deployment targets aligned.

**Dual-Process Communication:**
- The main app and Finder Sync extension use an [authenticated Unix domain socket](docs/ipc-security.md).
- See [LocalIPCTransport](Shared/IPC/LocalIPCTransport.swift) for transport, [Messages](Shared/IPC/Messages.swift) for payloads and [Messager](Shared/IPC/Messager.swift) for dispatch.
- Use `FinderConnection.isHostAppRunning` to disable host actions offline. Keep local copy-path actions available with a cached menu.
- Add menu commands in [ActionRegistry](Cat/Features/FinderMenu/ActionRegistry.swift) and update [the action defaults](Cat/Core/Configuration/ActionDefaults.swift). Keep IDs used by both processes in [RCAction](Shared/Menu/RCAction.swift). The registry tests check both current actions and legacy shortcuts.

## Testing

Before submitting a PR, please verify:

```bash
# Build the main app
xcodebuild -project Cat.xcodeproj -scheme Cat -destination 'platform=macOS'

# Build the extension
xcodebuild -project Cat.xcodeproj -scheme FinderSyncExt -destination 'platform=macOS'

# Run the full CatTests target
xcodebuild test -project Cat.xcodeproj -scheme Cat -destination 'platform=macOS'
```

**Manual testing checklist:**
- [ ] App launches and appears in the menu bar
- [ ] Right-click menu appears in Finder with all configured items
- [ ] Dark mode works correctly (icons adapt)
- [ ] Settings persist across app restarts
- [ ] File operations work (create, delete, copy path, etc.)
- [ ] Extension loads after system restart

## Finding Issues to Work On

- Browse [open issues](https://github.com/iuxt/Cat/issues) — look for **`good first issue`** or **`help wanted`** labels.
- If you have an idea, [open a discussion](https://github.com/iuxt/Cat/issues) first to get feedback before writing code.

---

Thank you for contributing! 🚀
