# Contributing

Thanks for your interest in A11Chats! Feedback, ideas, new themes and new features are all welcome, in English or German.

## Reporting a bug

Please [open an issue](https://github.com/tp-97/a11chats/issues/new/choose) and name the app version, the network and the steps that lead to the problem. Remove chat contents, names, phone numbers, server addresses and keys from logs and screenshots first.

## Suggesting or building a feature

Ideas go into [an issue](https://github.com/tp-97/a11chats/issues/new/choose) too. Describe the situation first, then what you would like to do.

If you want to build it yourself, go ahead. For larger changes, open an issue before you start, so we can agree on the direction. Two principles to keep in mind: features run in the app, not in a service on the server that could read along, and chats never go to third parties unless the user asks for it.

## Working on the code

| Folder | Contents |
|---|---|
| [`app/`](app) | Flutter app for Android and the web, see [app/README.md](app/README.md) |
| [`config/`](config) | Proxy configuration and extensions for the Matrix server |
| [`scripts/`](scripts) | Setup, backup, updates and releases |
| [`docs/`](docs) | Server guide and images |

Turn on the check for secrets and personal data before your first commit:

```sh
git config core.hooksPath .githooks
```

Add your own search patterns (domain, name, IP addresses) to `.private-patterns`, one per line. The file stays on your machine.

Run the tests before you open a pull request:

```sh
cd app
flutter analyze
flutter test
```

GitHub runs the same checks on every pull request, along with a web build and checks for the server scripts.

If you change the server, run `scripts/test-server.py` as well. It needs Docker and starts Synapse and all bridges with empty data, separate from an existing installation. GitHub runs it too.

## Adding a theme

Themes live in [`app/lib/designs.dart`](app/lib/designs.dart). The app picks up everything else from there, including the preview in the settings.

1. Write a class that extends `Design`. It sets the name, the `ThemeData` for light, dark and black, the bubble radius and the colors of the bubbles and the chat background. `Classic` is the simplest example, `Expressive` also changes shapes and lists. `Stream` and `Float` change the layout too, through the switches in `DesignParts`.
2. Derive the colors from the accent color you are given, so that every accent works.
3. Add the class to `designs`. The key is stored in the users' settings, so it can't change later.
4. Run `flutter test test/theme_test.dart`. It checks the contrast of text and buttons with every accent color in light, dark and black.
5. Run `scripts/screenshots.sh`. It creates `docs/images/theme-<key>.webp`, which you can add to the themes in `README.md` and `README.de.md` and to your pull request.

## New versions of Synapse and the bridges

GitHub looks for new versions every day, runs the server test with them and opens an issue with the result. `scripts/upstream.py` shows them on your machine, `scripts/upstream.py apply` writes them to `docker-compose.yml`.

Code comments are in German. Texts in the app are written in English with `tr()` and translated in [`app/lib/l10n`](app/lib/l10n), one file per language.

If a change is visible in the screenshots, `scripts/screenshots.sh` renders them again with made-up chats.
