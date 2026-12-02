# Desktop application update lifecycle

The desktop application currently checks the latest GitHub release, selects a DMG, downloads it, and opens it for manual installation. This leaves update discovery, release-note review, artifact verification, installation, restart, and recovery outside the application. The update flow also needs to keep the current app usable while an update is prepared.

## Decision

Skill Flow will implement a Stable-only update lifecycle with explicit installation confirmation.

- The app performs an automatic update check once at launch when the 24-hour cooldown has elapsed. A manual check bypasses the cooldown.
- The quick check uses the GitHub Releases API. When a newer release is found, the app fetches all formal release notes after the current version from the release list, newest first.
- A release-note fetch failure does not cancel artifact preparation. The update detail view reports that notes are unavailable and offers the GitHub release page before confirmation.
- The app only discovers release metadata and release history during an update check. The user explicitly starts downloading after reviewing the available release. The in-app artifact is a ZIP. DMG assets remain available for external installation after an explicit download action.
- The lifecycle uses these states.

  `idle` → `checking` → `available` → `downloading` → `downloaded` → `verifying` → `readyToInstall` → `installing` → `restarting` → `failed`

  `available` means a newer release was found. `downloaded` means the artifact is present. `readyToInstall` means verification passed and the app is waiting for confirmation.
- Verification checks the expected version, architecture, Bundle ID, SHA-256 value from the release checksum asset, and macOS code signature. The verifier has an interface that can support detached signatures or Sigstore verification later.
- The update is downloaded into temporary storage and fully validated before the existing app is replaced. Replacement uses a staged directory and an atomic transition so a partial extraction cannot become the active app.
- Automatic replacement is allowed only when the running app is located at `/Applications/Skill Flow.app` or another writable installed-app location. A source checkout, development build, or non-writable path can download and verify the update but offers the release page instead of replacement.
- Restart and installation require explicit user confirmation. The app exits, replaces the app, and relaunches the new version. An active import, configuration save, or other protected operation disables immediate restart until it finishes.
- The previous app remains available as a backup until the new version starts successfully. A failed start restores the previous app through rollback. Download and verification failures leave the current version usable and offer retry plus the release page.
- The target version, asset URL, temporary artifact, and verification state are persisted. Relaunching during preparation resumes or restarts the pending work instead of silently returning to `idle`.
- Home and the menu bar show a small update indicator for available, ready, and failed states. They open the shared update detail panel. Settings contains the full status, progress, notes, verification result, retry, release-page, and restart actions.
- The first phase uses GitHub Releases and release assets only. It does not add telemetry, account identification, update-behavior reporting, or a third-party update service.

## Rejected alternatives

- DMG-only in-app updates were rejected because they require the user to complete installation outside the app.
- Showing only the latest release notes was rejected because users need the release history since their current version.
- Silent replacement or restart was rejected because the user must control when the app exits and when protected operations are interrupted.
- Stable, Daily, and Beta channels were deferred. The first phase has one Stable channel.
- Detached signatures and Sigstore verification were deferred until the release pipeline publishes the required metadata. The first phase still verifies the checksum and macOS app identity and code signature.
- A third-party update service was rejected to keep update traffic and trust decisions within GitHub Releases.

## Consequences

The release pipeline must continue publishing checksums and add a predictable ZIP asset for each supported architecture. The desktop app needs persistent update state, progress reporting, a staged replacement helper, relaunch handling, backup cleanup, and rollback recovery. The feature gains clearer user control and stronger artifact checks while adding failure-path and restart testing requirements.

## Verification scope

Tests and end-to-end checks must cover release selection, release-note aggregation, manual-check cooldown bypass, download progress, checksum and code-signature verification, architecture and Bundle ID boundaries, temporary staging, atomic replacement, rollback, persistence across relaunch, protected-operation blocking, and the Home, menu-bar, Settings, and detail-panel entry points.
