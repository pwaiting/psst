# Contributing to Psst

Thanks for helping. Psst is built for people with ADHD, so lived experience
and bug reports from real use are as valuable as code.

Please read [PRINCIPLES.md](PRINCIPLES.md) first. Changes are judged against
it, especially "Never lose a captured thought".

## Setup

You need macOS 14+, full Xcode, and XcodeGen:

```sh
brew install xcodegen
```

```sh
xcodegen
```

```sh
open Psst.xcodeproj
```

`Psst.xcodeproj` is generated and gitignored. Edit `project.yml`, never the
project file, and re-run `xcodegen` after pulling changes to it.

## Code layout

- `Packages/PsstCore` holds the model, persistence, and scheduling logic. It
  must not import SwiftUI, AppKit, or UserNotifications, so it can be shared
  with a future iPhone app. Anything time-dependent takes an injected clock so
  it can be tested.
- `Psst/` holds everything macOS-specific.

When in doubt, put logic in `PsstCore` and keep the app layer thin.

## Tests

```sh
cd Packages/PsstCore
swift test
```

Changes to `PsstCore` need tests. Anything touching persistence needs a test
showing no data is lost on failure.

## Pull requests

- Keep them small and focused: one change per PR.
- Write commit messages that say what changed and why.
- Describe how you tested the change.
- Version 1 has a fixed scope (see the README). Open an issue to discuss new
  features before building them.
