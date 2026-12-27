# Freelens for macOS (native)

Layout:

- `Freelens.xcodeproj`: thin app target. `FreelensApp/` and `FreelensAppTests/` are synchronized folders, so new files need no project edit.
- `Packages/FreelensKit`: targets `SidecarClient`, `KubeKit`, `DesignSystem`, `AppFeatures` and `ExtensionBridge`, each with a test target. `AppFeatures` also depends on SwiftTerm, at 1.21 or newer for its fixes of crashes on terminal output. SwiftTerm has a build plugin: Xcode asks you to trust it, and `xcodebuild` refuses to run it until you do, or unless you pass `-skipPackagePluginValidation`, which skips that check for every plugin of the build.
- `scripts/bundle-sidecar.sh`: prepares `sidecar/Freelens Sidecar.app` from the output of `pnpm build` and the Electron binary. `sidecar/` is a tracked folder that holds only a `.gitignore`. The "Copy Sidecar" build phase of the app target copies the folder to `Contents/Resources/sidecar`. Without a prepared sidecar the build still succeeds, and the app logs that it has no sidecar. Run the script, after `pnpm build`, before `xcodebuild`: the Xcode script sandbox cannot run pnpm.
- `scripts/smoke.sh`: builds the sidecar and the app, and proves the handshake, one request, the certificate pin over TLS, and that the sidecar exits when its parent is killed. It needs pnpm and Node 24 on `PATH`.

The shared scheme runs `Freelens.xctestplan`, which includes the app tests and the five FreelensKit test targets. `swift test --package-path macos/Packages/FreelensKit` also works and is a useful check for package-only changes.

Build and test:

```sh
xcodebuild -project macos/Freelens.xcodeproj -scheme Freelens build test
swift test --package-path macos/Packages/FreelensKit
```

`DesignSystem` renders its components in light, dark, increased-contrast and reduced-transparency appearances in `SnapshotTests`. Set `FREELENS_SNAPSHOT_DIR` to a directory outside the repository to get the images as PNG files:

```sh
FREELENS_SNAPSHOT_DIR="$TMPDIR/freelens-snapshots" swift test --package-path macos/Packages/FreelensKit --filter SnapshotTests
```
