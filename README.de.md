<div align="center">

<img src="docs/images/logo.svg" width="150" alt="">

# A11Chats

**Alle Chats an einem Ort, auf dem eigenen Server.**

WhatsApp, Signal, Telegram, Google Messages (SMS/RCS), Messenger, Instagram, LinkedIn und Discord<br>in einem Posteingang, für Android und Web.

[Loslegen](#loslegen) · [Themes](#themes) · [Serveranleitung](docs/server.de.md) · [Releases](https://github.com/tp-97/a11chats/releases) · [English](README.md)

<img src="docs/images/phones.webp" width="860" alt="Drei Handy-Ansichten: der Posteingang mit Chats aus allen Netzwerken, eine Person mit zusammengefasstem WhatsApp- und Signal-Chat und ein dunkler Gruppenchat mit Umfrage">

</div>

> [!NOTE]
> A11Chats ist eine Vorabversion. Alle Funktionen sind gebaut und mit Testkonten geprüft, Erfahrung mit echten Konten über längere Zeit fehlt noch.

## Funktionen

**Ein Posteingang**
- Chats aus allen Netzwerken in einer Liste, mit kombinierbaren Filtern, Labels, Archiv, Anpinnen, Stummschalten und Zurückstellen
- Mehrere Konten je Netzwerk, etwa eine private und eine berufliche Nummer. Jedes Konto behält seine eigenen Chats
- Chats derselben Person über Netzwerke hinweg zusammenfassen, mit Vorschlägen. Du wählst, über welches Netzwerk du antwortest und welches Name und Bild vorgibt
- Suche in allen Nachrichten, auch mit Tippfehlern, nach Zeitraum oder nur in Fotos, Dateien und Links. Der Suchindex liegt verschlüsselt auf dem Gerät
- Chats öffnen sich bei der ersten ungelesenen Nachricht, und beim Lesen verrutscht nichts
- Mehrere Chats auf einmal auswählen, im Browser auch Tastenkürzel und Rechtsklick
- Hinweis, wenn ein Netzwerk getrennt ist oder das Backup ausbleibt

**Alles, was ein Messenger können soll**
- Antworten samt der ganzen Antwortkette, Reaktionen mit jedem Emoji, Bearbeiten, Löschen, Medien, Sprachnachrichten, Sticker, GIFs und Umfragen, soweit das jeweilige Netzwerk es erlaubt
- Videos und GIFs direkt in der App abspielen
- Fotos und Videos direkt im Chat aufnehmen, vor dem Senden zuschneiden, bemalen, mit Text versehen und beschriften
- @-Erwähnungen in Gruppen, Benachrichtigungen auf Wunsch nur bei Erwähnung
- Entwürfe und Textbausteine
- Im Browser Dateien in den Chat ziehen, PDFs in einem neuen Tab öffnen und am Tab und App-Symbol sehen, wie viele Chats ungelesen sind
- Linkvorschauen gehen mit raus. Dein Handy lädt sie beim Schreiben direkt von der Webseite, nie über Dritte. Die Web-App holt sie über deinen eigenen Server
- Aktuellen Standort in WhatsApp, Telegram und Signal senden, empfangene Standorte auf einer Karte sehen. Die Kartenbilder lädt die App direkt von OpenStreetMap, die Web-App holt sie über deinen eigenen Server
- Geplante Nachrichten, Fotos und Dateien, die auch bei ausgeschaltetem Handy rausgehen
- Teilen aus anderen Apps, die meistgenutzten Chats stehen direkt im Teilen-Menü von Android. Auch die installierte Web-App erscheint dort, wenn der Browser das unterstützt
- Kontakte ins Telefonbuch übertragen, Anrufe in der Original-App starten
- Bei Anrufen in WhatsApp, Signal, Telegram, Messenger und Discord benachrichtigen und sie danach im Chat zeigen. Angenommen wird in der Original-App, und nur sie klingelt: Unter Android bleibt A11Chats dabei lautlos, außer du wählst einen Ton. Wie viel zu sehen ist, hängt vom Netzwerk ab: WhatsApp meldet zum Beispiel nicht, ob ein Anruf verpasst wurde
- [Themes](#themes) mit anpassbaren Farben, Sprechblasen und Hintergründen, Oberfläche auf Englisch und Deutsch

**Privat von Grund auf**
- Läuft auf eigener Hardware, mit verschlüsseltem Speicher und verschlüsselter Sicherung jede Nacht
- Benachrichtigungen ohne Google. Push über Google ist freiwillig und schickt nur ein leeres Wecksignal
- Sprachnachrichten als Text samt Kurzfassung ohne Füllwörter, Übersetzungen, Zusammenfassungen und Antwortvorschläge über Groq, nur mit eigenem Schlüssel und nur auf Wunsch

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/desktop-dark.webp">
  <img src="docs/images/desktop.webp" alt="Die Web-App am Computer: links die Chatliste, rechts der geöffnete Gruppenchat">
</picture>

## Themes

<table>
  <tr><th width="50%">Standard</th><th width="50%">Material 3 Expressive</th></tr>
  <tr>
    <td><img src="docs/images/theme-classic.webp" width="400" alt="Das Theme Standard mit grüner Akzentfarbe: helle Chatliste auf Weiß und dunkler Chat mit grünen Sprechblasen"></td>
    <td><img src="docs/images/theme-expressive.webp" width="400" alt="Das Theme Material 3 Expressive in Pflaume: helle Chatliste in abgerundeten Gruppen auf getönter Seite und dunkler Chat mit sehr runden Sprechblasen"></td>
  </tr>
  <tr><td align="center" valign="top">Ruhige, neutrale Flächen und ein kräftiger Akzent.<br>Der Standard, hier in Grün</td><td align="center" valign="top">Getönte Flächen, kräftige Farben und große, runde Formen.<br>Hier in Pflaume</td></tr>
  <tr><th>Stream</th><th>Float</th></tr>
  <tr>
    <td><img src="docs/images/theme-stream.webp" width="400" alt="Das Theme Stream in Aprikose: kompakte Chatliste mit eckigen Bildern und feinen Linien und ein dunkler Chat ohne Sprechblasen, Bild und Name stehen links"></td>
    <td><img src="docs/images/theme-float.webp" width="400" alt="Das Theme Float in Lagune: Chatliste aus weißen Karten über einer schwebenden Navigation und ein dunkler Chat zwischen schwebender Kopfzeile und schwebendem Eingabefeld"></td>
  </tr>
  <tr><td align="center" valign="top">Keine Sprechblasen, nur Text, eckige Bilder und feine Linien.<br>Zeigt am meisten auf einmal, hier in Aprikose</td><td align="center" valign="top">Kopfzeile, Eingabefeld und Navigation schweben über dem Inhalt.<br>Jeder Chat ist eine Karte, hier in Lagune</td></tr>
</table>

Jedes Theme gibt es in Hell, Dunkel und Schwarz. Akzentfarbe, die Farben von Sprechblasen, Textfeld, Senden-Knopf und Leisten, die Form der Sprechblasen (in Stream gibt es keine), den Chat-Hintergrund und die Textgröße wählst du selbst. Du nimmst eine Standardfarbe, mischst eine eigene oder legst ein eigenes Bild in den Hintergrund. Es liegt verschlüsselt auf deinem Server. Die Auswahl gilt auf allen deinen Geräten. Am Handy kann ein Menü oben rechts die Leiste unten ersetzen.

Lust auf ein anderes Aussehen? Ein Theme ist eine einzelne Klasse, und [neue sind willkommen](CONTRIBUTING.md#adding-a-theme).

## Aufbau

```mermaid
flowchart LR
  N["WhatsApp<br>Signal<br>Telegram<br>Google Messages<br>Messenger<br>Instagram<br>LinkedIn<br>Discord"] <--> B
  subgraph S["Eigener Server"]
    B["mautrix-Bridges"] <--> M["Matrix-Server<br>(Synapse)"]
  end
  M <-->|HTTPS| A["A11Chats<br>(Android, Web)"]
```

Ein Matrix-Server und die [mautrix-Bridges](https://docs.mau.fi/bridges/) laufen in Docker auf eigener Hardware. Die App spricht nur mit diesem Server. Suche und KI laufen in der App, auf dem Server gibt es keinen Dienst, der mitliest.

Alle Daten liegen in einem verschlüsselten Speicher (LUKS2). Nachrichten sind zusätzlich zwischen App und Bridge verschlüsselt. Kontaktnamen, Gruppennamen, Zeitpunkte und Reaktionen deckt diese zweite Schicht nicht ab. [Was die Verschlüsselung nicht abdeckt](docs/server.de.md#verschlüsselung)

## Loslegen

Voraussetzung ist ein Linux-Rechner mit Docker und eine HTTPS-Adresse, die über einen Tunnel oder Reverse Proxy darauf zeigt.

**1. Server einrichten.** `a11chats-…-server.tar.gz` aus dem [neuesten Release](https://github.com/tp-97/a11chats/releases/latest) herunterladen, dann:

```sh
mkdir a11chats
tar -xzf a11chats-*-server.tar.gz -C a11chats
cd a11chats
./install.sh
```

Das Skript fragt nach Adresse, Benutzername und Passwort, richtet die Verschlüsselung ein und startet alles. Den angezeigten Notfall-Code gut aufheben.

**2. App installieren.** Die APK liegt im selben Release. Die meisten Handys brauchen die Datei mit der Endung `arm64-v8a.apk`. Die Web-App ist unter der Adresse des Servers erreichbar.

**3. Netzwerke verbinden.** Mit Serveradresse, Benutzername und Passwort anmelden und in der App „Netzwerke“ öffnen. Telegram und Discord schaltest du bei Bedarf [vorher auf dem Server ein](docs/server.de.md#telegram-und-discord). Discord ist noch experimentell.

Voraussetzungen, alter Verlauf, Push, Backup und Updates stehen in der [Serveranleitung](docs/server.de.md).

## Mitentwickeln

Feedback und Beiträge sind sehr willkommen, auf Deutsch oder Englisch:

- **Feedback und Ideen:** [Issue öffnen](https://github.com/tp-97/a11chats/issues/new/choose) und schreiben, was gut läuft, was nicht und was fehlt. Am meisten helfen gerade Erfahrungen aus dem Alltag mit echten Konten
- **Themes:** ein eigenes Aussehen bauen und teilen, siehe [Adding a theme](CONTRIBUTING.md#adding-a-theme)
- **Funktionen, Fehlerbehebungen und Übersetzungen:** Pull Requests sind willkommen. Bei größeren Änderungen bitte vorher ein Issue öffnen

Der Einstieg steht in [CONTRIBUTING.md](CONTRIBUTING.md) (Englisch). Wie die App gebaut wird, steht in [app/README.md](app/README.md).

## Hinweis

A11Chats ist ein unabhängiges Projekt und steht in keiner Verbindung zu den genannten Anbietern. Die Bridges nutzen teils inoffizielle Schnittstellen; Anbieter können Konten einschränken oder sperren.

## Lizenz

[AGPL-3.0](LICENSE). Die Netzwerk-Logos stammen aus [Simple Icons](https://simpleicons.org) (CC0), die Marken gehören ihren Inhabern. Alle Personen und Nachrichten in den Bildern sind erfunden.
