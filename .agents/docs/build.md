# Builds and release

`Bario.app` is assembled by the Makefile rather than Xcode: SwiftPM builds the executable, and `make app` puts it beside a copy of `Resources/Info.plist`, signs it, and leaves it in `dist/`. The bundle exists so Screen Recording attaches to a stable identity rather than to whichever terminal launched the binary, and because only a bundle gets the Location prompt the `wifi` module needs for an SSID. The bundle is `Bario.app` and the executable inside it stays `bario`, which is what scripts call.

- **One binary, two jobs.** Opened from Finder, with `open` or at login, it gets no arguments and launchd for a parent, and runs the bar; an empty command line from a shell prints help. Every verb works from the binary inside the bundle. One bar runs per user, held by a lock.
- `LSUIElement` means no Dock icon and no app menu: the menu bar item is the whole interface, and the way to quit.
- **The version is the git tag.** Nothing in the tree carries a number: `make app` stamps `git describe` and the commit count into the bundle's copy of the plist, and `bario --version` reads them back, or says `dev` outside a bundle.
- **Signing** uses the self-signed `bario` certificate when the login keychain has it, so permission grants survive rebuilds and swaps between a release and a local build; ad hoc, the fallback, loses them every time. CI signs with the same certificate, so a new certificate makes every user grant again; its p12 is backed up outside the repo. Signing with an identity turns on the hardened runtime, under which TCC refuses Core Audio's microphone check, harmlessly since bario records nothing.
- `make install` copies the bundle to `/Applications`, because a grant records the bundle's path as well as its identity.
- The icon is an Icon Composer document, `Resources/bario.icon`, which only Xcode's `actool` compiles: a Command Line Tools build gets a bundle without an icon, and says so.

## Release

`.github/workflows/release.yml` has two channels, and both build, test, sign and verify before publishing. It notarizes only when Apple credentials are set, which a self-signed certificate can't use, so releases aren't notarized. A push to `main` replaces the `tip` prerelease, whose asset name is fixed so its URL is a permalink. A `vMAJOR.MINOR.PATCH` tag on `main` publishes that version once and bumps the Homebrew cask in the tap; a tag with a suffix is a prerelease and stays out of the cask. The archive is made with `ditto`, which keeps the bundle's symlinks, attributes and signature.
