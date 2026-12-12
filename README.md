# 跳格 Hopgrid

English · [简体中文](README.zh-Hans.md)

A Mac app and window switcher. Use Option + Tab to select apps, preview and switch windows, and Option + Space for local search. The library provides optional generic extension interfaces. The App Store entry links to the Pro download.

## Build

Requires macOS 14 or later and Swift 5.10 or later. Run `swift build --product HopgridFree` to compile the executable or `./scripts/build-app.sh` to create the Free disk image in `dist/`. Install `Hopgrid Free.app` alongside `Hopgrid.app`. Each edition has its own macOS permissions and settings. If both are running, assign different global shortcuts.

`Sources/HopgridCore` contains the reusable SwiftPM library. `Sources/HopgridFree` is the Free app entry point. The app requires Accessibility for global switching and Screen Recording for window previews.

`HopgridExtensions` is an optional, product-independent host interface for downstream app extensions. Core supplies generic extension models, optional strip and launcher result hooks, settings integration, and defaults that provide no extension content. Core does not implement a specific extension's data source or privileged system integration; an extension supplies those in its own target. If no available provider is registered, the app uses its built-in app/window switcher, local search without an extension strip or extension search categories.

The packaging script also accepts three optional integration variables. `HOPGRID_ENTITLEMENTS` selects an entitlements plist for signing, `HOPGRID_INFO_PLIST_ADDITIONS` merges an additional plist into the app's Info.plist before signing, and `HOPGRID_EXTRA_RESOURCES_DIR` copies the contents of a resource directory. When omitted, the corresponding step is skipped: Core requires none of them to build the Free app.

Packaged builds check [Hopgrid Releases](https://github.com/xseven77/Hopgrid/releases) for edition-specific updates. Override the destination with `HOPGRID_RELEASE_REPOSITORY=OWNER/REPO`, or set it to an empty string to disable update checks.

## License

The [MIT license](LICENSE) applies to the project's original code.
