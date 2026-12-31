# Mojo Pulse

**The Mac monitor you don't have to watch.**

**[mojopulse.io](https://mojopulse.io)** · [Download](https://github.com/NativeMojo/mojo-pulse/releases/latest) · [What it shows](https://mojopulse.io/#more) · [Questions](https://mojopulse.io/#questions)

![Latest release](https://img.shields.io/github/v/release/NativeMojo/mojo-pulse?label=release&color=1e63b8)
![Downloads](https://img.shields.io/github/downloads/NativeMojo/mojo-pulse/total?color=1e63b8)
![Platform](https://img.shields.io/badge/macOS-15%2B%20·%20Universal-1e63b8)
![Notarized](https://img.shields.io/badge/signed-Notarized%20by%20Apple-2e9e5a)
![License](https://img.shields.io/github/license/NativeMojo/mojo-pulse?color=555)

<p align="center">
  <img src="site/assets/m/menu-aiodd.webp" alt="The Mojo Pulse menu with one thing to do: Claude is sending a lot of data to a new address" width="360" />
</p>

Pulse is one quiet dot in your menu bar. It checks your Mac, your network and your AI tools all day, and only speaks up when something needs you.

- **Green:** nothing needs you. This is most days. You can make it white or black, like your other icons.
- **Yellow:** something is worth a look when you have a minute.
- **Red:** look now. Pulse tells you what is wrong and what to do.
- **A ring around it:** your web pages go through a VPN.

It is free and open source. No account, no ads, no tracking.

## See what your AI is really doing

<p align="center">
  <img src="site/assets/m/ai.webp" alt="The AI activity page: Claude, ChatGPT and Gemini, the programs they started and the companies they send data to" width="820" />
</p>

- Every AI tool at work on this Mac, the programs it starts and the servers it talks to, live. Pulse knows Claude, ChatGPT, Codex, Gemini, Grok, Cursor, Windsurf, Copilot, OpenCode, Perplexity, Ollama and LM Studio.
- An alert when an AI sends a lot of data to a new address, or when an AI tool goes somewhere new.
- How much CPU and memory AI is using, and how much of your Claude, ChatGPT, Gemini or Grok plan is left.
- What each AI may do, and which one can control your screen.

Pulse never stores or sends your chats.

## See where your data goes

<p align="center">
  <img src="site/assets/m/live.webp" alt="Network activity: apps on the left, companies on the right, and data flowing between them" width="820" />
</p>

- Which app talks to which company, live, on a globe, and for any hour of the past 30 days.
- A page for every app: what it sent, when and where to.
- A network test that checks your Wi‑Fi, router, provider and Mac in about 30 seconds, names the slow part and tells you what to try.

## And the rest of your Mac

- **Security:** disk encryption, firewall, malware protection and more, checked again and again. Alerts for fake apps, new startup items, open ports and unsafe Wi‑Fi.
- **App Check:** who made each of your apps, what its code can do and what an update changed. Warns when another maker signs an app you have. Or drop in a download before you open it.
- **Add-ons:** the code packages, editor extensions, AI tools and skills on your Mac. Warns when one is on the list of known bad ones, and goes with you through the fix: stop it, remove it, change your keys. Asks you when an AI tool suddenly goes to another address.
- **Processes:** which apps use the most CPU and memory, now or an hour ago, and the company behind each.
- **Battery, Disk, Thermal, Performance:** including a warning when your charger can't keep up.
- **Devices, Bluetooth, Lookup:** who is on your Wi‑Fi, what is near you, and who is behind a website or an address.
- **History:** everything Pulse told you, and when.

More about each of them on [mojopulse.io](https://mojopulse.io/#more). The pictures show the real app with made-up data.

## Install

**[Download the latest release](https://github.com/NativeMojo/mojo-pulse/releases/latest)**, open it and drag `MojoPulse.app` into Applications. Or use Homebrew:

```sh
brew install --cask nativemojo/tap/mojo-pulse
```

Pulse updates itself. With Homebrew you can also run `brew upgrade --cask mojo-pulse`.

Every release is signed by Native Mojo LLC and notarized by Apple. (Up to 1.22.1 the signer was 311 Labs, LLC.) To check it yourself:

```sh
spctl -a -vv /Applications/MojoPulse.app   # accepted, source=Notarized Developer ID
```

Pulse needs macOS 15 or later and runs on Apple silicon and Intel.

## Privacy

What Pulse sees stays on your Mac. It checks for updates, measures your connection with a few small pings and asks our lookup service for your public address. Looking up other addresses and sharing alert counts are off until you turn them on. [Everything it sends, and to whom](https://mojopulse.io/privacy/).

macOS asks before Pulse may read the name of your Wi‑Fi (Location), your AirPods battery (Bluetooth) or the names of devices around you (Local Network). Say no and everything else still works.

## Build from source

You need Xcode or its command line tools.

```sh
swift build                                  # a debug build
swift test                                   # the tests
make app SIGN_IDENTITY=-                     # MojoPulse.app, signed for this Mac only
make install SIGN_IDENTITY=-                 # the same, copied to /Applications
```

Without `SIGN_IDENTITY=-`, `make` signs with Native Mojo's certificate. The version is `MARKETING_VERSION` in the `Makefile`, and the build number counts up by itself in `.build-number`, which is not in git. Place lookups need a key that is not in this repository, so they stay off in your own build.

| Folder | What is in it |
| --- | --- |
| `Sources/MojoPulse` | the app: measuring, alerts, menu |
| `Sources/MojoPulse/Window` | the Pulse window and its pages |
| `Sources/MojoPulse/AI`, `Net`, `Overview` | AI activity, network activity, network overview and test |
| `Sources/AIModel` | finds AI tools and what they are doing, without any interface |
| `site` | mojopulse.io |

Found something wrong? [Tell us](https://github.com/NativeMojo/mojo-pulse/issues).

## License

Mojo Pulse is a product of **NativeMojo LLC**, licensed under the [Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for attribution.

© 2026 NativeMojo LLC. "Mojo Pulse" and "NativeMojo" are trademarks of NativeMojo LLC.
