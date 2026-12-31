import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' show Logs;
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'chats/bookmarks_page.dart';
import 'chats/chat_page.dart';
import 'chats/dialogs.dart';
import 'chats/info_page.dart' show problemUrl;
import 'core/account.dart';
import 'core/contacts.dart';
import 'core/device.dart';
import 'core/i18n.dart';
import 'core/networks.dart';
import 'core/store.dart';
import 'core/updates.dart';
import 'core/web_version.dart';
import 'merge_page.dart';
import 'parts.dart';
import 'permissions_page.dart';
import 'planned_page.dart';
import 'server_update_page.dart';
import 'snippets_page.dart';
import 'theme.dart';
import 'update_page.dart';

/// Übersicht der Einstellungen, jede Zeile führt auf eine eigene Seite.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.account, required this.theme, this.menu});
  final AccountService account;
  final ThemeSettings theme;

  /// Steht oben rechts, wenn es unten keine Leiste gibt.
  final Widget? menu;

  Future<void> _signOut(BuildContext context) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('Sign out?')),
              content: Text(tr('Your chats stay on your server. You need your username and password to sign in again.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Sign out'))),
              ],
            ));
    if (yes == true) await account.logout();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final session = account.api.session;
    final user = session.userId.split(':').first.substring(1);
    void go(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    Widget row(IconData i, String title, String sub, VoidCallback tap) =>
        ListTile(leading: Icon(i), title: Text(title), subtitle: Text(sub), onTap: tap);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Settings')), actions: [?menu]),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom), children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Row(spacing: 16, children: [
                  Emblem(
                      size: 56,
                      color: t.colorScheme.primaryContainer,
                      onColor: t.colorScheme.onPrimaryContainer,
                      child: Text(user.isEmpty ? '#' : user[0].toUpperCase(),
                          style: t.textTheme.headlineSmall?.copyWith(color: t.colorScheme.onPrimaryContainer))),
                  Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(user, style: t.textTheme.headlineSmallEmphasized ?? t.textTheme.titleLarge),
                    Text(session.server.host, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  ])),
                ])),
            ...section(context, [
              row(Icons.palette_outlined, tr('Appearance'), tr('Theme, colors, background, text size'), () => go(_Appearance(theme))),
              row(Icons.language, tr('Language'), languages[language]!.$1, () => go(_LanguagePage(theme))),
              if (Device.android)
                row(Icons.verified_user_outlined, tr('Permissions'), tr('Notifications, background, contacts, microphone, camera'),
                    () => go(const PermissionsPage())),
              row(Icons.notifications_outlined, tr('Notifications'),
                  kIsWeb ? tr('While A11Chats is open in the browser') : tr('Even when the app is closed'),
                  () => go(_Notifications(account))),
              if (Device.android)
                row(Icons.contacts_outlined, tr('Contacts'), tr('Copy to the address book or remove'), () => go(_ContactsPage(account))),
              row(Icons.auto_awesome_outlined, tr('AI and stickers'), tr('Voice messages as text, summaries, GIF search'),
                  () => go(_Keys(account))),
            ], divider: const Divider(height: 1)),
            ...section(context, [
              row(Icons.bookmark_outline, tr('Bookmarks'), tr('Messages you bookmarked'), () => go(BookmarksPage(
                  account: account,
                  onOpen: (e) => go(ChatPage(rooms: [e.room], account: account, theme: theme, focus: e))))),
              row(Icons.schedule_send_outlined, tr('Scheduled messages'), tr('Edit, move or delete'),
                  () => go(PlannedPage(account: account))),
              row(Icons.merge, tr('Merge chats'), tr('Merged chats and suggestions'),
                  () => go(MergePage(account: account, theme: theme))),
              row(Icons.short_text, tr('Text snippets'), tr('Texts you write often'), () => go(SnippetsPage(account: account))),
              row(Icons.bolt_outlined, tr('Automatic rules'), tr('Label, archive or mute by themselves'), () => go(_Rules(account))),
              if (kIsWeb)
                row(Icons.keyboard_outlined, tr('Keyboard shortcuts'), tr('Switch chats, search, archive'), () => showShortcuts(context)),
            ], divider: const Divider(height: 24)),
            ...section(context, [
              ListenableBuilder(
                  listenable: account.backup,
                  builder: (context, _) {
                    final b = account.backup;
                    // Ein älterer Server meldet noch nichts.
                    if (b.offered != true) return const SizedBox.shrink();
                    return ListTile(
                        leading: Icon(Icons.save_outlined, color: b.problem ? t.colorScheme.error : null),
                        title: Text(tr('Backup')),
                        subtitle: Text(b.summary, style: b.problem ? TextStyle(color: t.colorScheme.error) : null),
                        onTap: () => showText(context, tr('Backup'), '${b.summary}\n\n${b.advice}'));
                  }),
              if (Device.android)
                ListenableBuilder(
                    listenable: Updates.instance,
                    builder: (_, _) => row(Icons.system_update_outlined, tr('App update'),
                        switch (Updates.instance.available) {
                          final r? => tr('Version {0} is available', [r.version]),
                          _ => tr('Version {0}', [Updates.instance.installed ?? '…']),
                        },
                        () => go(const UpdatePage()))),
              if (kIsWeb)
                ListenableBuilder(
                    listenable: WebVersion.instance,
                    builder: (context, _) {
                      final v = WebVersion.instance;
                      return row(
                          Icons.system_update_outlined,
                          tr('App update'),
                          v.available == null
                              ? tr('Version {0}', [v.running ?? '…'])
                              : tr('Version {0} is available. Tap to reload.', [v.available!]), () async {
                        if (v.available == null) {
                          final ok = await v.check();
                          if (!context.mounted || v.available != null) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(ok
                                  ? tr('A11Chats is up to date')
                                  : tr('Couldn\'t check for updates. Please try again later.'))));
                        } else {
                          reloadWeb(context, sending: account.outbox.busy);
                        }
                      });
                    }),
              ServerUpdateRow(account.serverUpdate),
              row(Icons.flag_outlined, tr('Report a problem'), tr('On GitHub, visible to everyone. Don\'t include private data.'),
                  () => launchUrl(Uri.parse(problemUrl), mode: LaunchMode.externalApplication)),
              row(Icons.logout, tr('Sign out'), tr('Only on this device'), () => _signOut(context)),
            ], divider: const Divider(height: 24)),
          ]),
        ),
      ),
    );
  }
}

/// Unterseite mit Titel, begrenzter Breite und Fortschrittsanzeige.
class _Sub extends StatelessWidget {
  const _Sub({required this.title, this.busy = false, required this.children});
  final String title;
  final bool busy;
  final List<Widget> children;

  /// Hinweise stehen frei zwischen den Gruppen.
  List<Widget> _grouped(BuildContext context) {
    final out = <Widget>[];
    var rows = <Widget>[];
    for (final c in children) {
      if (c is! _Hint) {
        rows.add(c);
        continue;
      }
      out.addAll([...section(context, rows), c]);
      rows = [];
    }
    return out..addAll(section(context, rows));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(title),
            bottom: busy
                ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3))
                : null),
        body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(padding: const EdgeInsets.only(bottom: 32), children: _grouped(context)))),
      );
}

/// Gemeinsames für Seiten, die etwas auf dem Server oder Gerät ändern.
mixin _Work<T extends StatefulWidget> on State<T> {
  bool busy = false;

  void say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
    } catch (e, s) {
      Logs().e('Setting failed', e, s);
      say(e is ApiException ? e.message : tr('That didn\'t work. Please try again.'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Text(text, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)));
  }
}

class _LanguagePage extends StatelessWidget {
  const _LanguagePage(this.theme);
  final ThemeSettings theme;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: theme,
      builder: (context, _) => _Sub(title: tr('Language'), children: [
            for (final MapEntry(key: code, value: l) in languages.entries)
              ListTile(
                  title: Text(l.$1),
                  trailing: language == code ? const Icon(Icons.check) : null,
                  onTap: () => theme.update(language: code)),
          ]));
}

class _Notifications extends StatefulWidget {
  const _Notifications(this.account);
  final AccountService account;
  @override
  State<_Notifications> createState() => _NotificationsState();
}

class _NotificationsState extends State<_Notifications> with _Work {
  @override
  Widget build(BuildContext context) => _Sub(title: tr('Notifications'), busy: busy, children: [
        ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: Text(tr('Turn on notifications')),
            onTap: () => run(() async {
                  final ok = await Device.instance.askNotifications();
                  if (!ok) {
                    return say(tr('Notifications are blocked for A11Chats. Please allow them in your device settings.'));
                  }
                  final push = widget.account.connection?.ready ?? false;
                  if (!push && !await Device.instance.batteryExempt()) await Device.instance.askBatteryExempt();
                  say(tr('Notifications are on.'));
                })),
        if (widget.account.connection case final c?)
          ListenableBuilder(
              listenable: c,
              builder: (context, _) => c.offered != true
                  ? const SizedBox.shrink()
                  : SwitchListTile(
                      secondary: const Icon(Icons.bolt_outlined),
                      title: Text(tr('Push via Google')),
                      subtitle: Text(c.wanted && c.problem
                          ? tr('The test signal didn\'t arrive. A11Chats stays connected by itself.')
                          : tr('Saves battery. Google only gets an empty wake-up signal, without text, sender or chat.')),
                      value: c.wanted,
                      onChanged: busy ? null : (on) => run(() => c.setWanted(on)))),
        if (Device.android)
          ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: Text(tr('System notification settings')),
              subtitle: Text(tr('Sound, vibration, lock screen')),
              onTap: () => Device.instance.openSettings(notifications: true)),
        _Hint(tr('You can mute, snooze or hide the text of a single chat in its info.')),
      ]);
}

class _ContactsPage extends StatefulWidget {
  const _ContactsPage(this.account);
  final AccountService account;
  @override
  State<_ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends State<_ContactsPage> with _Work {
  Future<void> _copy() => run(() async {
        if (!await Device.instance.askContacts()) return say(tr('Please allow access to your contacts.'));
        final list = await widget.account.contacts.direct(refresh: true);
        final n = await Device.instance.syncContacts(addressBook(list, widget.account.store.personOf));
        say(tr('{0} contacts are now in your address book.', [n]));
      });

  @override
  Widget build(BuildContext context) => _Sub(title: tr('Contacts'), busy: busy, children: [
        _Hint(tr('Everyone you have a chat with, with name and number where the network knows them. They are kept separately, your own contacts stay unchanged. If you saved someone under another name, that name is used. Merged chats become one contact. Copy again to update them.')),
        ListTile(
            leading: const Icon(Icons.person_add_alt),
            title: Text(tr('Copy contacts to the address book')),
            onTap: busy ? null : _copy),
        ListTile(
            leading: const Icon(Icons.person_remove_outlined),
            title: Text(tr('Remove copied contacts')),
            onTap: busy
                ? null
                : () => run(() async {
                      if (!await Device.instance.askContacts()) return;
                      await Device.instance.removeContacts();
                      say(tr('The copied contacts have been removed.'));
                    })),
      ]);
}

class _Keys extends StatefulWidget {
  const _Keys(this.account);
  final AccountService account;
  @override
  State<_Keys> createState() => _KeysState();
}

class _KeysState extends State<_Keys> with _Work {
  Future<void> _secret(String title, String hint, String value, Future<void> Function(String) save) async {
    final input = TextEditingController(text: value);
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(title),
              content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(hint),
                const SizedBox(height: 16),
                TextField(
                    controller: input,
                    obscureText: true,
                    autocorrect: false,
                    decoration: InputDecoration(labelText: tr('Key'))),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Save'))),
              ],
            ));
    if (ok == true) await run(() => save(input.text));
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.account.store;
    return ListenableBuilder(
        listenable: store,
        builder: (context, _) => _Sub(title: tr('AI and stickers'), busy: busy, children: [
              ListTile(
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: Text(tr('Groq key')),
                  subtitle: Text(store.groqKey.isEmpty
                      ? tr('For voice messages as text, summaries, translations and suggested replies')
                      : tr('Saved')),
                  onTap: () => _secret(
                      tr('Groq key'),
                      tr('Audio and text are only sent to Groq when you tap for it or turn it on for a chat. Check in your Groq account under “Data Controls” that storage is turned off.'),
                      store.groqKey,
                      store.setGroqKey)),
              ListTile(
                  leading: const Icon(Icons.gif_box_outlined),
                  title: Text(tr('Giphy key')),
                  subtitle: Text(store.giphyKey.isEmpty ? tr('For GIF search, optional') : tr('Saved')),
                  onTap: () => _secret(tr('Giphy key'), tr('Your search terms are sent to Giphy when you search.'),
                      store.giphyKey, store.setGiphyKey)),
            ]));
  }
}

class _Rules extends StatefulWidget {
  const _Rules(this.account);
  final AccountService account;
  @override
  State<_Rules> createState() => _RulesState();
}

class _RulesState extends State<_Rules> with _Work {
  Store get _store => widget.account.store;

  String _describe(Rule r) {
    final who = r.network.isEmpty ? tr('Any message') : tr('Messages from {0}', [networkStyles[r.network]?.name]);
    final what = r.text.isEmpty ? who : tr('{0} containing “{1}”', [who, r.text]);
    final then = switch (r.action) {
      'archive' => tr('Archive chat'),
      'mute' => tr('Mute chat'),
      _ => tr('Add label “{0}”', [r.label]),
    };
    return '$what: $then';
  }

  Future<void> _addRule() async {
    final r = await showDialog<Rule>(context: context, builder: (_) => const _RuleDialog());
    if (r != null) await run(() => _store.addRule(r));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: _store,
      builder: (context, _) => _Sub(title: tr('Automatic rules'), busy: busy, children: [
            _Hint(tr('What A11Chats does by itself when a message arrives.')),
            for (final r in _store.rules)
              ListTile(
                  title: Text(_describe(r)),
                  trailing: IconButton(
                      tooltip: tr('Delete rule'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => run(() => _store.removeRule(r)))),
            ListTile(leading: const Icon(Icons.add), title: Text(tr('Add rule')), onTap: _addRule),
          ]));
}

class _Appearance extends StatelessWidget {
  const _Appearance(this.theme);
  final ThemeSettings theme;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: theme, builder: (c, _) => _page(c));

  Widget _page(BuildContext context) {
    final t = Theme.of(context);
    Widget chips(String label, List<Widget> children) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: t.textTheme.titleMediumEmphasized ?? t.textTheme.bodyLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: children),
        ]));
    Widget chip(String label, bool on, VoidCallback tap, [Color? color]) => ChoiceChip(
        avatar: color == null ? null : CircleAvatar(backgroundColor: color),
        showCheckmark: false,
        label: Text(label),
        selected: on,
        onSelected: (_) => tap());
    final dark = t.brightness == Brightness.dark;
    return _Sub(title: tr('Appearance'), children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
            Text(tr('Theme'), style: t.textTheme.titleMediumEmphasized ?? t.textTheme.bodyLarge),
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (final id in designs.keys)
                _ThemeCard(theme: theme, id: id, brightness: t.brightness, onTap: () => theme.update(design: id)),
            ]),
          ])),
      chips(tr('Mode'), [
        for (final (look, label) in [
          (Look.system, tr('Same as device')),
          (Look.light, tr('Light')),
          (Look.dark, tr('Dark')),
          (Look.black, tr('Black')),
        ])
          chip(label, theme.look == look, () => theme.update(look: look)),
      ]),
      chips(tr('Accent color'), [
        for (final MapEntry(key: name, value: color) in accents.entries)
          // Schwarz wird im Dunkeln zu Weiß, als Akzent und hier im Punkt.
          chip(tr(name), theme.accent == name, () => theme.update(accent: name),
              color == Colors.black && dark ? Colors.white : color),
      ]),
      if (!theme.stream) chips(tr('Your message bubbles'), [
        for (final MapEntry(key: name, value: c) in bubbleColors.entries)
          chip(tr(name), theme.bubble == name, () => theme.update(bubble: name),
              c == null ? accents[theme.accent]! : (dark ? c.$2 : c.$1)),
      ]),
      if (!theme.stream) chips(tr('Bubble shape'), [
        for (final (shape, label) in [
          (BubbleShape.round, tr('Round')),
          (BubbleShape.soft, tr('Soft')),
          (BubbleShape.square, tr('Square')),
        ])
          chip(label, theme.shape == shape, () => theme.update(shape: shape)),
      ]),
      chips(tr('Chat background'), [
        for (final MapEntry(key: name, value: c) in backgrounds.entries)
          chip(tr(name), theme.background == name, () => theme.update(background: name),
              c == null ? accents[theme.accent]! : (dark ? c.$2 : c.$1)),
      ]),
      if (!theme.stream) SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: Text(tr('Background pattern')),
          value: theme.pattern,
          onChanged: (v) => theme.update(pattern: v)),
      SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: Text(tr('Compact chat list')),
          value: theme.dense,
          onChanged: (v) => theme.update(dense: v)),
      // Auf breiten Bildschirmen steht die Navigation immer an der Seite.
      if (MediaQuery.sizeOf(context).width < 760) chips(tr('Navigation'), [
        chip(tr('Bar at the bottom'), !theme.menu, () => theme.update(menu: false)),
        chip(tr('Menu at the top right'), theme.menu, () => theme.update(menu: true)),
      ]),
      Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(tr('Text size'), style: t.textTheme.titleMediumEmphasized ?? t.textTheme.bodyLarge)),
      Slider(
          value: theme.textScale,
          min: 0.8,
          max: 1.6,
          divisions: 8,
          label: '${(theme.textScale * 100).round()} %',
          onChanged: (v) => theme.update(textScale: v)),
    ]);
  }
}

/// Ein Theme zur Auswahl, gezeigt an einem kleinen Chat in seinen eigenen Farben und Formen.
class _ThemeCard extends StatelessWidget {
  const _ThemeCard({required this.theme, required this.id, required this.brightness, required this.onTap});
  final ThemeSettings theme;
  final String id;
  final Brightness brightness;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final design = designs[id]!, on = theme.design == id;
    final s = theme.theme(brightness, id).colorScheme;
    final accent = accents[theme.accent]!;
    final big = Radius.circular(design.radius(theme.shape) * 0.6);
    final small = design.joined ? const Radius.circular(3) : big;
    final radius = BorderRadius.circular(design.joined ? 24 : design.floating ? 20 : design.stream ? 6 : 12);
    Widget bubble(bool own, double width, {bool first = true, bool last = true}) => Align(
        alignment: own ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
            width: width,
            height: 20,
            decoration: BoxDecoration(
                color: own ? design.ownBubble(s, accent) : design.otherBubble(s),
                borderRadius: BorderRadius.only(
                    topLeft: own || first ? big : small,
                    bottomLeft: own || last ? big : small,
                    topRight: !own || first ? big : small,
                    bottomRight: !own || last ? big : small))));
    return Semantics(
        button: true,
        selected: on,
        child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: SizedBox(
                width: 150,
                child: Column(spacing: 6, children: [
                  Container(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                      decoration: BoxDecoration(
                          color: design.chatBackground(s, accent), borderRadius: radius),
                      foregroundDecoration: BoxDecoration(
                          borderRadius: radius,
                          border: Border.all(color: on ? t.colorScheme.primary : t.colorScheme.outlineVariant, width: on ? 3 : 1)),
                      child: design.stream ? _lines(s) : design.floating ? _hovers(s, bubble) : Column(spacing: 3, children: [
                        bubble(false, 82, last: false),
                        bubble(false, 58, first: false),
                        bubble(true, 74),
                        const SizedBox(height: 3),
                        Row(spacing: 6, children: [
                          Expanded(
                              child: Container(
                                  height: 22,
                                  decoration: BoxDecoration(color: s.surface, borderRadius: BorderRadius.circular(11)))),
                          Container(width: 22, height: 22, decoration: BoxDecoration(color: s.primary, shape: BoxShape.circle)),
                        ]),
                      ])),
                  Text(design.name, textAlign: TextAlign.center, style: t.textTheme.labelLargeStrong),
                ]))));
  }

  static Widget _bar(Color c, double width, double height, [double radius = 2]) => Container(
      width: width, height: height, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(radius)));

  /// So hoch wie die Vorschau mit Blasen.
  static const _height = 94.0;

  /// Text ohne Blasen, links die eckigen Bilder.
  Widget _lines(ColorScheme s) {
    final text = s.onSurface.withValues(alpha: 0.3);
    Widget post(Color face, Color name, List<double> widths) => Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 7, children: [
          _bar(face, 16, 16, 4),
          Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
            _bar(name, 34, 5),
            for (final w in widths) _bar(text, w, 4),
          ]),
        ]);
    return SizedBox(
        height: _height,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          post(s.secondaryContainer, s.onSurface, const [96, 72, 88]),
          const SizedBox(height: 7),
          Container(height: 1, color: s.outlineVariant),
          const SizedBox(height: 7),
          post(s.primary, s.primary, const [64]),
          const Spacer(),
          Container(
              height: 18,
              decoration: BoxDecoration(border: Border.all(color: s.outline), borderRadius: BorderRadius.circular(4))),
        ]));
  }

  /// Blasen, die hinter schwebenden Leisten verschwinden.
  Widget _hovers(ColorScheme s, Widget Function(bool own, double width) bubble) {
    Widget hover(double? width, Color color) => Container(
        width: width,
        height: 20,
        decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(10),
            boxShadow: const [BoxShadow(color: DesignParts.shadow, offset: Offset(0, 2), blurRadius: 5)]));
    return SizedBox(
        height: _height,
        child: Stack(children: [
          Positioned(left: 0, right: 0, top: 11, child: Column(spacing: 5, children: [bubble(false, 82), bubble(true, 74), bubble(false, 58)])),
          Positioned(left: 0, right: 0, top: 0, child: hover(null, s.surface)),
          Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Row(spacing: 6, children: [Expanded(child: hover(null, s.surface)), hover(20, s.primary)])),
        ]));
  }
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog();
  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  final _text = TextEditingController(), _label = TextEditingController();
  String _network = '', _action = 'label';

  @override
  void dispose() {
    _text.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ok = _action != 'label' || _label.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(tr('New rule')),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, spacing: 16, children: [
        TextField(controller: _text, decoration: InputDecoration(labelText: tr('Message contains (empty: any)'))),
        DropdownMenu<String>(
            label: Text(tr('Network')),
            expandedInsets: EdgeInsets.zero,
            initialSelection: _network,
            onSelected: (v) => setState(() => _network = v ?? ''),
            dropdownMenuEntries: [
              DropdownMenuEntry(value: '', label: tr('All')),
              for (final n in networkStyles.values) DropdownMenuEntry(value: n.id, label: n.name),
            ]),
        DropdownMenu<String>(
            label: Text(tr('Then')),
            expandedInsets: EdgeInsets.zero,
            initialSelection: _action,
            onSelected: (v) => setState(() => _action = v ?? 'label'),
            dropdownMenuEntries: [
              DropdownMenuEntry(value: 'label', label: tr('Add label')),
              DropdownMenuEntry(value: 'archive', label: tr('Archive chat')),
              DropdownMenuEntry(value: 'mute', label: tr('Mute chat')),
            ]),
        if (_action == 'label')
          TextField(
              controller: _label,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tr('Label'))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        TextButton(
            onPressed: ok
                ? () => Navigator.pop(context,
                    Rule(text: _text.text.trim(), network: _network, action: _action, label: _label.text.trim()))
                : null,
            child: Text(tr('Save'))),
      ],
    );
  }
}
