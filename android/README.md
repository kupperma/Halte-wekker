<div align="center">

<img src="../ios/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="112" alt="Haltewekker icon">

# Haltewekker

**Plans your bus and train trip, follows it live, and wakes you before your stop.**

[![Android](https://img.shields.io/badge/Android-get%20the%20APK-3DDC84?style=for-the-badge&logo=android&logoColor=white)](#-android)
[![iPhone](https://img.shields.io/badge/iPhone-get%20the%20IPA-000000?style=for-the-badge&logo=apple&logoColor=white)](#-iphone)

Netherlands 🇳🇱 · Belgium 🇧🇪 · No ads · No Google services

</div>

---

## 🤖 Android

> Android 8.0 or newer. Works on every Android phone, also without Google Play Services.

### Install with Obtainium

[Obtainium](https://github.com/ImranR98/Obtainium) installs the app from GitHub and keeps it up to date by itself.

1. Install **Obtainium** from its [GitHub page](https://github.com/ImranR98/Obtainium/releases) or F-Droid.
2. In Obtainium tap **➕ Add app** and paste:
   ```
   https://github.com/kupperma/Halte-wekker
   ```
3. Turn on **Include prereleases**. Pick `Haltewekker.apk` when it asks which file to use.
4. Tap **Add**, then **Install**. Allow *install unknown apps* for Obtainium when Android asks.

✅ Done. New versions show up in Obtainium, and you install them with one tap.

<details>
<summary>Install without Obtainium</summary>

Download `Haltewekker.apk` from the [latest-android release](https://github.com/kupperma/Halte-wekker/releases/tag/latest-android), open it and allow *install unknown apps*. You get no automatic updates this way.
</details>

---

## 🍎 iPhone

> The iPhone app isn't in the App Store. You put it on your phone yourself with **Sideloadly**, on a Windows PC or a Mac.

### Install with Sideloadly

1. On your computer, download and install **[Sideloadly](https://sideloadly.io)**. On Windows, also install iTunes and iCloud from Apple's website, not the Microsoft Store.
2. Download **`Haltewekker.ipa`** from the [latest-ios release](https://github.com/kupperma/Halte-wekker/releases/tag/latest-ios).
3. Connect your iPhone with a cable, unlock it and tap **Trust**.
4. Open Sideloadly, drag the `.ipa` into it, type your **Apple ID** email and press **Start**. Sign in with your Apple ID password when it asks.
5. On the iPhone:
   - **Settings › General › VPN & Device Management** → tap your Apple ID → **Trust**.
   - **Settings › Privacy & Security › Developer Mode** → on. The phone restarts.

✅ Done. Open Haltewekker from your home screen.

> ⏳ **Every 7 days** a free Apple ID needs the app signed again. Repeat steps 3–4 with the newest `.ipa`. This also updates the app, and your settings stay.

---

## 🚀 First start

The setup asks for your **home** and your **school or work**. That can be an address, a place or a stop. Then it asks for a few permissions:

| | Permission | Why |
|:-:|---|---|
| 📍 | **Location: Always** | Follows your ride with the screen off, and notices when you get on |
| 🔔 | **Notifications** | Your wake-up alarm, platform changes and "leave now" |
| ⏰ | **Alarms** *(Android)* | Rings on time, also in battery saver |
| 🚶 | **Motion / activity** | Tells walking from riding, so the ride starts sooner |
| 📅 | Calendar *(optional)* | Plans around your lessons |
| 🎵 | Music *(optional)* | Shows friends what you're listening to |

> 🔋 **Android tip:** set Haltewekker's battery use to **Unrestricted** (Settings › Apps › Haltewekker › Battery). Samsung, Xiaomi and OnePlus phones otherwise stop the ride in the background.

---

## ✨ What it does

| | |
|:-:|---|
| 🗺️ | **Plans and follows your trip.** Buses, trams and trains in the Netherlands and Belgium, with live times and real bus GPS. |
| ⏰ | **Wakes you before your stop.** It vibrates on the lock screen first. It never gets loud by itself unless you turn that on. |
| 🚆 | **Knows when you get on.** It sees which bus or train moves with you and starts the ride by itself. |
| 🔀 | **Watches your changes.** It tells you about platform changes and missed connections, and gives you the next option. |
| 📍 | **Shows the stops around you.** Each stop shows the fastest and the surest way to where you're going. |
| 🏃 | **Tells you when to leave.** One quiet ping when it's time to walk out the door, based on live delays. |
| 📱 | **Widgets.** Next departures for one stop, two stops or near you, plus your next leave time. |
| 👋 | **Friends and live links.** Share your ride with a link anyone can open, and get messages on the way. |

---

## 🔒 Privacy

- 🚫 **No ads, no trackers, no Google services.**
- 📝 **Ride logs** are only sent when you turn on log sharing. They help fix bugs.
- 🔐 **Live links** go through the app's own relay and are encrypted with a key that is only in the link.
- 🚌 **Bus times** for a bus with no live time come through the app's own relay, asked for only the lines you watch: it learns which lines, never your trip, your stop or where you are.
- 📍 **Your location** is sent to the trip planners only to find your stops and trains, without your name. Other people only see it when you share a ride.

<div align="center">
<sub>Made for daily commuting · Questions or a bug? Open an issue on GitHub.</sub>
</div>
