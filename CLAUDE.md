# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Cat is a macOS desktop application that extends Finder's context menu with custom functionality. It's a menu bar application that adds various right-click actions to macOS Finder, built with Swift 6.2+ and SwiftUI.

**Key Technologies:**
- Swift 6.2+ (required)
- SwiftUI (all UI components)
- AppKit (system integration only, no UI)
- SwiftData (persistence)
- FinderSync framework (Finder extension)
- Authenticated UNIX-domain stream (inter-process communication)
- Xcode 27+ (required for development)

## Architecture

Cat follows a dual-process architecture:

### 1. Main Application (`Cat/`)
- SwiftUI-based menu bar application
- Manages global settings and state via `AppState.swift`
- Provides settings interface (Settings window)
- Handles file operations triggered from context menu
- Entry point: [CatApp.swift](Cat/App/CatApp.swift)

### 2. FinderSync Extension (`FinderSyncExt/`)
- Runs as a separate process, injected into Finder
- Injects custom context menu items into Finder
- Communicates with main app via `Messager` class
- Entry point: [FinderSyncExt.swift](FinderSyncExt/FinderSyncExt.swift)

### 3. Communication Layer
The main app and extension communicate over a UNIX-domain stream (`LocalIPCTransport`):
- **Extension → App**: `Cat.ExtensionToMain` (click events, heartbeat, requestConfig)
- **App → Extension**: `Cat.MainToExtension` (menu config, running, quit, actionAck)
- Peers are authenticated by kernel audit token and installed code-signing requirement; versioned JSON frames reject stale/replayed messages. No communication key or Keychain access is used. See `docs/ipc-security.md`.
- Implementation: [Messager.swift](Shared/IPC/Messager.swift)

### 4. State Management
- **AppState**: `@MainActor ObservableObject` that publishes a single [AppConfigData](Cat/Core/Configuration/AppConfigData.swift) snapshot and reads menu preferences from `AppPreferences`.
- **[ConfigService](Cat/Core/Persistence/ConfigService.swift)** owns SwiftData reads, incremental writes and rollback. First launch and reset both use `AppConfigData.defaults`.
- **[SettingsManagementService](Cat/Core/Configuration/SettingsManagementService.swift)** validates backups and coordinates restore and reset. [SettingsBackupIO](Cat/Core/Configuration/SettingsBackupIO.swift) reads and writes backup files and templates.
- [RCRuntime](Cat/App/RCRuntime.swift) is the application dependency container owned by AppDelegate. It creates the menu connection, action service and presenters after SwiftData bootstrap.
- **File access**: the main app and archive tools are non-sandboxed. `PermissionService` uses direct file access; filesystem/TCC errors are reported by the operation. Only Finder Sync retains the system-required sandbox. Legacy `BookmarkEntity` records remain for database compatibility.
- Data categories: Apps (external apps), Actions (context menu actions), NewFiles (file templates), CommonDirs (quick access folders), BookmarkEntity (authorized folder credentials)
- Persistence: the host owns the SwiftData store in `~/Library/Application Support/Cat/` and sends menu snapshots to Finder.
- Location: [AppState.swift](Cat/App/AppState.swift) / [Cat/Core/Configuration/](Cat/Core/Configuration/)

### 5. Data Models
- The host owns the [SwiftData container](Cat/Core/Persistence/ModelContainer.swift), [entities](Cat/Core/Persistence/Entities/) and [migrations](Cat/Core/Persistence/Migrations/).
- [Configuration](Cat/Core/Configuration/) contains `OpenWithApp`, `NewFile`, `CommonDir`, action defaults, preference keys and backup services. `RCRuntime` refreshes input methods and resource monitors after a successful settings import or reset.
- [RCAction](Shared/Menu/RCAction.swift) defines the action identifiers and categories used by both processes. [MenuItems](Shared/Menu/MenuItems.swift) contains the serialized menu records. The [host mapping](Cat/Features/FinderMenu/MenuItemMapping.swift) converts application and action settings to those records.

## Build and Development Commands

### Building
```bash
# Build the project
xcodebuild -project Cat.xcodeproj -scheme Cat -destination 'platform=macOS'

# Build for release
xcodebuild -project Cat.xcodeproj -scheme Cat -configuration Release
```

### Running
- Open `Cat.xcodeproj` in Xcode 27+
- Select the Cat scheme
- Press Cmd+R to build and run
- The FinderSync extension will be automatically registered

### Testing
```bash
# Run the full CatTests target
xcodebuild test -project Cat.xcodeproj -scheme Cat -destination 'platform=macOS'
```

### Linting
```bash
# Run SwiftLint (if configured)
swiftlint
```

## Key Development Patterns

### Adding New Context Menu Actions

1. Define the action in [ActionDefaults.swift](Cat/Core/Configuration/ActionDefaults.swift). Add new defaults to `RCAction.additions` in menu order so both fresh installations and upgrades receive them. Keep the default index consistent with `RCAction.all`.
2. Put any identifiers or categories Finder needs in [RCAction.swift](Shared/Menu/RCAction.swift).
3. Register the command in [ActionRegistry.swift](Cat/Features/FinderMenu/ActionRegistry.swift). Keep existing action IDs stable for saved configurations and IPC.
4. Extension receives action via menu callback and sends `.click` message to main app (via `Messager`)

### Adding New File Templates

1. Add a `NewFile.BuiltIn` case and its file definition in [NewFile.swift](Cat/Core/Configuration/NewFile.swift). Its declaration order determines the initial and reset order. Keep IDs stable.
2. Add a valid blank document as `Cat/Resources/template.<extension>` (ordinary bundle resource, not an asset-catalog data set)
3. Resolve built-in templates in `FileCreationPolicy`; `FileActionWorker.create` copies the custom template when present, otherwise the built-in blank document

### Inter-Process Communication

When adding new message types:
1. Define the message enum case and payload in [Messages.swift](Shared/IPC/Messages.swift).
2. Register handlers in [HostConnection](Cat/App/HostConnection.swift) or [FinderConnection](FinderSyncExt/FinderConnection.swift) before calling `Messager.start()`.
3. If the extension needs to detect whether the main app received a message, add a matching ack message

### File Access and Distribution

- The main application (Debug/Release) and archive helpers run without App Sandbox.
- Finder Sync retains its system-required sandbox and forwards file actions to the host.
- Do not reintroduce folder-grant prompts or security-scoped bookmarks in the host.
- Keep ordinary macOS privacy permissions, protected-directory checks, delete confirmation and authenticated IPC.
- Preserve existing database paths. `LegacySandboxMigration` imports container preferences/history once; legacy grant entities stay in the schema.
- This configuration targets independent distribution, not Mac App Store submission.

### Logging
- Use `@AppLog` property wrapper for structured logging
- Logs use `os.log` framework
- Category parameter should describe the subsystem
- Example: `@AppLog(category: "AppState") private var logger`

### Localization
- Default language is **English** (also the fallback)
- **Simplified Chinese** (`zh-Hans`) is the primary localization target
- **Japanese** (`ja`), **Spanish** (`es`) and **French** (`fr`) are also supported, activated when the system language matches
- All string keys in code use English, localized via `Localizable.xcstrings` (xcstrings format)
- Language detection is fully automatic via `Bundle.main.localizedString` — no manual language picker
- To add a new language: add entries to `Localizable.xcstrings` and register in Xcode project
- There are **two** catalogs — `Cat/` (app) and `FinderSyncExt/` (extension). Each target resolves against its own via `Bundle.main`, so a key the extension renders must exist in the extension's catalog too
- `scripts/check-localization.py` verifies the catalogs; run it before a release
- Edit the catalogs with exact-string text edits. Re-serializing the JSON rewrites the whole file and does not round-trip byte-for-byte

### Data Persistence
- SwiftData models use `@Model` macro
- [Configuration storage](docs/configuration-storage.md) keeps typed preferences, `InputMethodRuleEntity` rules and `RuntimeState` in the same SQLite file as the menu entities.
- Shared model container: `SharedDataManager.sharedModelContainer`
- Only the host opens the database. The extension caches the latest menu snapshot.

## Directory Structure

See the [project tree and target boundaries](CONTRIBUTING.md#project-structure). The top-level `Shared/` sources compile into both processes. Keep host-only models in `Cat/Core/Configuration/` and common host views in `Cat/UI/Components/`. [SettingsNavigation](Cat/Settings/SettingsNavigation.swift) defines sidebar groups and search. The archive engine is independent of the browser and compression UI.

## Common Issues

### Extension Not Loading
- Ensure extension is enabled in System Settings → Privacy & Security → Extensions
- Check that `FIFinderSyncController.default().directoryURLs` is set
- Verify heartbeat messages are being sent/received

### File Access Fails
- The host uses direct file access; report the actual filesystem or macOS privacy error.
- Keep protected-directory checks and permanent-delete confirmation.
- Do not restore the removed bookmark allowlist or folder-permission prompts.

### SwiftUI Views Not Updating
- Ensure `@MainActor` annotation when updating `@Published` properties
- Use `@StateObject` instead of `@ObservedObject` for view-owned objects
- Use the runtime-owned `AppState` and `InputMethodService` injected by `SettingsWindow`. Call state methods to edit menus. The state handles persistence and notifies the host connection.

## Documentation References

- **Feature Specifications**: [specs/](specs/)
- **Git Branch Strategy**: [specs/contracts/git-branch-strategy.md](specs/contracts/git-branch-strategy.md)
