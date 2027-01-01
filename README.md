<div align="center">

<img src="docs/images/logo.svg" width="150" alt="">

# A11Chats

**All your chats in one place, on your own server.**

WhatsApp, Signal, Telegram, Google Messages (SMS/RCS), Messenger, Instagram, LinkedIn and Discord<br>in one inbox, for Android and the web.

[Get started](#get-started) · [Themes](#themes) · [Server guide](docs/server.md) · [Releases](https://github.com/tp-97/a11chats/releases) · [Deutsch](README.de.md)

<img src="docs/images/phones.webp" width="860" alt="Three phone screens: the inbox with chats from all networks, a person whose WhatsApp and Signal chats are merged, and a dark group chat with a poll">

</div>

> [!NOTE]
> A11Chats is a preview. All features are built and tested with test accounts, but long-term experience with real accounts is still missing.

## Features

**One inbox**
- Chats from all networks in one list, with filters you can combine, labels, archive, pin, mute and snooze
- Connect several accounts per network, such as a private and a work number. Each account keeps its own chats
- Merge chats with the same person across networks, with suggestions. You choose which network to reply on and which one provides the name and picture
- Search all messages, even with typos, by date or only in photos, files and links. The search index is stored encrypted on your device
- Chats open at the first unread message, and nothing moves while you read
- Select several chats at once, and use keyboard shortcuts and right-click on the web
- A warning if a network is disconnected or the backup is overdue

**Everything you expect from a messenger**
- Replies with the whole chain behind them, reactions with any emoji, editing, deleting, media, voice messages, stickers, GIFs and polls, as far as each network allows
- Play videos and GIFs right in the app
- Take photos and videos right in the chat, then crop, draw, add text and a caption before sending
- @mentions in groups, with notifications only for mentions if you like
- Drafts and text snippets
- On the web, drag files into a chat, open PDFs in a new tab and see the number of unread chats on the tab and app icon
- Link previews are sent along. Your phone loads them directly from the website while you write, never through a third party. The web app gets them through your own server
- Send your current location in WhatsApp, Telegram and Signal, and see received locations on a map. The app loads the map images directly from OpenStreetMap, the web app gets them through your own server
- Scheduled messages, photos and files that go out even if your phone is off
- Share from other apps, with your most used chats right in the Android share menu. The web app appears there too once it is installed, if the browser supports it
- Copy contacts to your address book and start calls in the original app
- Get notified about calls in WhatsApp, Signal, Telegram, Messenger and Discord, and find them in the chat afterwards. You answer in the original app, which also does the ringing: on Android, A11Chats stays silent unless you pick a sound. How much is shown depends on the network: WhatsApp, for example, doesn't report whether a call was missed
- [Themes](#themes) with customizable colors, bubbles and backgrounds. The app is available in English and German

**Private by design**
- Runs on your own hardware, with encrypted storage and nightly encrypted backups
- Notifications without Google. Push via Google is optional and only sends an empty wake-up signal
- Transcripts with a short version without filler words, translations, summaries and reply suggestions via Groq, only with your own key and only when you ask for it

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/desktop-dark.webp">
  <img src="docs/images/desktop.webp" alt="The web app on a computer: chat list on the left, the open group chat on the right">
</picture>

## Themes

<table>
  <tr><th width="50%">Standard</th><th width="50%">Material 3 Expressive</th></tr>
  <tr>
    <td><img src="docs/images/theme-classic.webp" width="400" alt="The Standard theme with a green accent color: a light chat list on white and a dark chat with green bubbles"></td>
    <td><img src="docs/images/theme-expressive.webp" width="400" alt="The Material 3 Expressive theme in plum: a light chat list in rounded groups on a tinted page and a dark chat with very round bubbles"></td>
  </tr>
  <tr><td align="center" valign="top">Calm, neutral surfaces with a strong accent color.<br>The default, shown here in green</td><td align="center" valign="top">Tinted surfaces, vivid colors and large, round shapes.<br>Shown here in plum</td></tr>
  <tr><th>Stream</th><th>Float</th></tr>
  <tr>
    <td><img src="docs/images/theme-stream.webp" width="400" alt="The Stream theme in apricot: a compact chat list with square pictures and thin lines, and a dark chat without bubbles, with picture and name on the left"></td>
    <td><img src="docs/images/theme-float.webp" width="400" alt="The Float theme in lagoon: a chat list of white cards above a floating navigation bar, and a dark chat between a floating header and input field"></td>
  </tr>
  <tr><td align="center" valign="top">No bubbles, just text, square pictures and thin lines.<br>Shows the most at once, here in apricot</td><td align="center" valign="top">Header, input field and navigation float above the content.<br>Every chat is a card, here in lagoon</td></tr>
</table>

Each theme comes in light, dark and black. You choose the accent color, the colors of bubbles, text field, send button and bars, the bubble shape (Stream has no bubbles), the chat background and the text size. Pick a standard color or mix your own, or use one of your pictures as the background. It is stored encrypted on your server. Your choice applies on all your devices. On a phone, a menu at the top right can replace the bar at the bottom.

Want a different look? A theme is a single class, and [new ones are welcome](CONTRIBUTING.md#adding-a-theme).

## How it works

```mermaid
flowchart LR
  N["WhatsApp<br>Signal<br>Telegram<br>Google Messages<br>Messenger<br>Instagram<br>LinkedIn<br>Discord"] <--> B
  subgraph S["Your server"]
    B["mautrix bridges"] <--> M["Matrix server<br>(Synapse)"]
  end
  M <-->|HTTPS| A["A11Chats<br>(Android, web)"]
```

A Matrix server and the [mautrix bridges](https://docs.mau.fi/bridges/) run in Docker on your own machine. The app only talks to this server. Search and AI run in the app, so there is no service on the server that reads along.

All data is stored in an encrypted volume (LUKS2). Messages are also encrypted between the app and the bridges. Contact names, group names, times and reactions are not covered by that second layer. [What the encryption doesn't cover](docs/server.md#encryption)

## Get started

You need a Linux machine with Docker and an HTTPS address that points to it, through a tunnel or a reverse proxy.

**1. Set up the server.** Download `a11chats-…-server.tar.gz` from the [latest release](https://github.com/tp-97/a11chats/releases/latest), then:

```sh
mkdir a11chats
tar -xzf a11chats-*-server.tar.gz -C a11chats
cd a11chats
./install.sh
```

The script asks for an address, a username and a password, sets up encryption and starts everything. Keep the recovery code it shows you in a safe place.

**2. Install the app.** Get the APK from the same release. Most phones need the file ending in `arm64-v8a.apk`. The web app is available at your server's address.

**3. Connect your networks.** Sign in with the server address, username and password, then open “Networks” in the app. If you want Telegram or Discord, [turn them on on the server](docs/server.md#telegram-and-discord) first. Discord is still experimental.

The [server guide](docs/server.md) covers requirements, message history, push, backups and updates.

## Contributing

Feedback and contributions are very welcome, in English or German:

- **Feedback and ideas:** [open an issue](https://github.com/tp-97/a11chats/issues/new/choose) and say what works, what doesn't and what you're missing. Reports from everyday use with real accounts help most right now
- **Themes:** build your own look and share it, see [Adding a theme](CONTRIBUTING.md#adding-a-theme)
- **Features, fixes and translations:** pull requests are welcome. For larger changes, open an issue first

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to get started. Building the app is described in [app/README.md](app/README.md) (in German).

## Please note

A11Chats is an independent project and not affiliated with any of the providers named here. Some bridges use unofficial interfaces, and providers may restrict or suspend accounts that use them.

## License

[AGPL-3.0](LICENSE). The network logos come from [Simple Icons](https://simpleicons.org) (CC0), the trademarks belong to their owners. All people and messages in the screenshots are made up.
