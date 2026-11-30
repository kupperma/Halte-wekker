# Haltewekker for Android

Haltewekker is a travel app that wakes you before your stop. It plans your trip by bus and train, follows your ride live, and rings before you have to get off. This folder holds the Android app (Kotlin + Jetpack Compose). The iPhone app lives in `ios/`. Both apps share one relay server in `relay/`.

- Package: `nl.haltewekker.android`
- Android 8.0 (API 26) or newer, built for API 35
- No Google Play Services: works on any Android phone, also de-Googled ones

## Install

The app is not in the Play Store. You install the APK from GitHub Releases.

### With Obtainium (recommended, gets updates by itself)

1. Install [Obtainium](https://github.com/ImranR98/Obtainium) (from its GitHub page or F-Droid).
2. In Obtainium tap **Add app** and paste:
   `https://github.com/kupperma/Halte-wekker`
3. Turn on **Include prereleases**. Set the APK filter to `Haltewekker.apk`, or pick it when asked.
4. Tap **Add**, then **Install**. Allow "install unknown apps" for Obtainium when Android asks.

Obtainium checks for new versions and installs them for you.

### By hand

1. Open the [latest-android release](https://github.com/kupperma/Halte-wekker/releases/tag/latest-android).
2. Download `Haltewekker.apk` and open it.
3. Allow "install unknown apps" for your browser or file app when Android asks.

Every version also has its own release, tagged `android-v<version>` (for example `android-v0.10.19`).

> Updates are signed with the same release key, so they install over the old version. A build marked **(test build)** is signed with a debug key: you have to uninstall the old app before you can install it.

## First start

The setup asks for your home and your school or work (an address, a place or a stop), then for these permissions:

| Permission | Why |
|---|---|
| Location, **Allow all the time** | Follows your ride with the screen off and notices when you get on a bus or train |
| Notifications | The wake-up alarm, platform changes, "leave now" |
| Alarms & reminders | Rings on time, also in battery saver |
| Physical activity | Tells walking from riding, so detection is faster |
| Calendar (optional) | Plans around your lessons |
| Notification access (optional) | Shows what music you play in Friends and on live links |
| Camera (optional) | Scanning a friend's QR code |

Also turn **battery optimisation off** for Haltewekker (Settings › Apps › Haltewekker › Battery › Unrestricted). Some phones (Samsung, Xiaomi, OnePlus) otherwise stop the ride in the background.

## What it does

- **Plans and follows trips**: buses, trams and trains in the Netherlands and Belgium. Live times come from Transitous, NS and iRail. Bus GPS comes from OVapi.
- **Rings before your stop**: vibration first, on the lock screen. It never gets loud by itself unless you turn that on.
- **Notices when you get on**: by speed and by which bus or train moves with you, so the ride starts on its own.
- **Changes and platforms**: warns when a platform changes or when you'll miss a change, and gives the next option.
- **Nearby**: the stops around you, with the fastest and surest way to your goal.
- **Widgets**: "Next departures" (one stop, two stops or near you) and "Next leave".
- **Friends and live links**: share your ride with a link anyone can open, and get messages on the way.

## Build it yourself

You need JDK 17 and the Android SDK (API 35).

```bash
cd android
./gradlew testReleaseUnitTest   # unit tests
./gradlew assembleDebug         # debug APK, installs as nl.haltewekker.android.debug
```

The debug build has its own package name, so it installs next to the release app.

Release builds are made by GitHub Actions (`.github/workflows/android.yml`) on every push to `main` that touches `android/`:

1. Runs the unit tests.
2. Builds `assembleRelease` and signs it with the release key from the repo secrets (`ANDROID_KEYSTORE_B64` and its passwords). The log says "Signing with the release key."
3. Publishes `android-v<version>` and moves `latest-android` to it.

Before you push, bump `versionName` and `versionCode` in `app/build.gradle.kts`.

## Code layout

`app/src/main/java/nl/haltewekker/`

| Folder | What's in it |
|---|---|
| `core/` | Pure rules with no Android code (country, timing, ranking). Unit-tested |
| `data/` | Network: Transitous, NS, iRail, OVapi, the relay |
| `ride/` | The ride service, alarm and platform watch |
| `match/`, `motion/` | Which vehicle you're on; speed and activity |
| `travel/`, `map/` | Planning screens, nearby view, maps |
| `school/` | School times, "be there at", leave-now |
| `friends/`, `live/` | Friends, live links, messages, music |
| `widget/` | Home-screen widgets |
| `logs/` | Opt-in ride logs (see `docs/logs-export.md`) |
| `ui/`, `profile/`, `auto/`, `work/` | Theme, settings, background jobs |

Many rules have shared test vectors in `docs/*-vectors.json`. The iPhone and Android tests both check against them, so the two apps behave the same. Known gaps with the iPhone app are listed in `docs/android-todo.md`.

## Privacy

- Ride logs are only uploaded when you turn on log sharing.
- Live links and friend data go through the relay and are encrypted with a key in the link.
- No ads, no trackers, no Google services.
