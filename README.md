Runs a simulator build and takes screenshots.

## TV apps

Two workflows run the two TV apps (a seller app and a buyer app) with no TV and no person:

- `TV launch check (tvOS)`: an Apple TV 4K simulator on a macOS runner.
- `TV launch check (Android TV)`: an Android TV emulator, 1920 x 1080, API 34, on a Linux runner with KVM.

Each job downloads one build (its address is a repository secret), installs and launches it, signs it in and walks
its screens with the remote, taking a screenshot at each step. The screenshots are the artifact (kept one day).
Input `apps` picks the apps (`["seller"]`, `["buyer"]`, default both); `signin: false` stops at the first screen.

How it works (`tv/run.sh`):

- **The sign-in code** is read from the QR code in a screenshot (`tv/readcode.mjs`), not from the letters: a QR
  code decodes exactly. The fallback is the screen's text (`uiautomator dump` on Android, the XCUITest tree on tvOS).
- **The approval** is what a person does (`tv/approve.mjs`): the runner's own Chrome signs the review account in on
  the website with its password, opens the address the TV shows and presses Approve. The account and the password
  are repository secrets; the script prints page paths and button names only, and the code is masked in the log.
- **The remote** on Android TV is `adb shell input keyevent`. tvOS has no such command: `tv/remote` is a UI test
  that serves key presses (XCUIRemote) to the script through files in `/private/tmp/tvremote`.
- **The walk** is a text file per app in `tv/tours`: one key per line, and a name where a screenshot is wanted.

Secrets: `TV_SELLER_APK_URL`, `TV_BUYER_APK_URL`, `TV_SELLER_TVOS_URL`, `TV_BUYER_TVOS_URL` (the builds) and the
review accounts the phone checks already use.
