# Making a tester build

Psst has no paid Apple developer account, so a tester build is ad-hoc signed
("Sign to Run Locally") and not notarized. macOS will refuse to open it the
first time; testers allow it once in System Settings.

## Build (on the Mac, fish shell, in the psst folder)

```fish
xcodegen
```

```fish
xcodebuild -project Psst.xcodeproj -scheme Psst -configuration Release -derivedDataPath build build
```

```fish
ditto -c -k --keepParent build/Build/Products/Release/Psst.app Psst.zip
```

Attach `Psst.zip` to a GitHub release (Releases > Draft a new release).

## What testers do

1. Unzip and drag Psst to Applications.
2. Open it. macOS says it can't check it for malicious software. Click Done.
3. System Settings > Privacy & Security, scroll down: "Psst was blocked…" >
   **Open Anyway**, then confirm.
4. Psst starts, puts a bell in the menu bar and shows its panel. A release
   build turns on Launch at Login once (macOS shows a background-items notice).

Testers' data lives in `~/Library/Application Support/Psst/`.
