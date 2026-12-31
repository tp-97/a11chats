import 'dart:async';

import 'package:matrix/matrix.dart' show Membership, Room;
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'connect_page.dart';
import 'core/accounts.dart';
import 'core/health.dart';
import 'core/i18n.dart';
import 'core/imports.dart';
import 'core/networks.dart';
import 'motion.dart';
import 'parts.dart';
import 'servers_page.dart';

/// Chats eines Netzwerks, deren Konto nicht mehr verbunden ist. Nennt die Bridge zu einem Chat
/// keines, zählt er erst dazu, wenn gar kein Konto mehr da ist.
int chatsWithout(Iterable<Room> rooms, String network, List<Account> accounts) {
  final logins = {for (final a in accounts) a.id};
  return rooms.where((r) {
    if (r.membership != Membership.join || r.isBridgeControl || r.network?.id != network) return false;
    return logins.isEmpty || !logins.contains(r.login ?? logins.first);
  }).length;
}

class NetworksPage extends StatefulWidget {
  const NetworksPage(
      {super.key, required this.api, required this.onLogout, required this.chatsLeft, required this.changes, this.imports, this.health, this.active = true, this.menu});
  final Api api;
  final VoidCallback onLogout;

  /// Wie viele Chats eines Netzwerks zu keinem dieser Konten gehören, und wann sich das geändert haben kann.
  final int Function(String network, List<Account> accounts) chatsLeft;
  final Stream<void> changes;

  /// Welche Netzwerke gerade alte Nachrichten laden.
  final Imports? imports;

  /// Erfährt den Stand gleich mit, für den Hinweis über der Chatliste.
  final Health? health;

  /// Ist die Seite gerade zu sehen? Sonst reicht seltenes Nachsehen, Ausfälle melden die Bridges selbst.
  final bool active;

  /// Steht oben rechts, wenn es unten keine Leiste gibt.
  final Widget? menu;
  @override
  State<NetworksPage> createState() => _NetworksPageState();
}

class _NetworksPageState extends State<NetworksPage> with WidgetsBindingObserver {
  final _accounts = <String, List<Account>>{};
  final _errors = <String, String>{};

  /// Netzwerke, die der Server noch nicht kennt oder nicht eingeschaltet hat, mit dem, was zu tun ist.
  final _off = <String, String>{};

  /// Übrige Chats getrennter Konten. Wer zu früh neu verbindet, bekommt für diese Chats
  /// keinen alten Verlauf. Geht es zwei Minuten nicht voran, ist das Verbinden trotzdem möglich.
  final _left = <String, int>{};
  final _stalled = <String>{};
  final _timers = <String, Timer>{};

  /// Gerade verbunden. Dann steht kurz ein Haken am Logo.
  final _joined = <String, Timer>{};
  late final StreamSubscription<void> _changes;

  @override
  void initState() {
    super.initState();
    widget.imports?.addListener(_imported);
    _changes = widget.changes.listen((_) => _count());
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  Timer? _again;

  /// So oft wurde schon in kurzem Abstand gefragt.
  int _quick = 0;

  void _restart() {
    _quick = 0;
    _refresh();
  }

  @override
  void didUpdateWidget(NetworksPage old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _restart();
  }

  /// Hält den Stand aktuell, solange die App vorn ist. Beim Verbinden ändert er sich schnell.
  Future<void> _refresh() async {
    _again?.cancel();
    await _load();
    if (!mounted) return;
    _again?.cancel();
    if (WidgetsBinding.instance.lifecycleState case final s? when s != AppLifecycleState.resumed) return;
    final soon = _accounts.values.any((l) => l.any((a) => a.waiting));
    // Antwortet etwa das Handy lange nicht, bringt häufiges Fragen nichts mehr.
    final wait = !widget.active ? const Duration(minutes: 10) : Duration(seconds: soon ? (_quick++ < 30 ? 4 : 30) : 60);
    if (!soon) _quick = 0;
    _again = Timer(wait, _refresh);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _restart();
  }

  @override
  void dispose() {
    widget.imports?.removeListener(_imported);
    WidgetsBinding.instance.removeObserver(this);
    _again?.cancel();
    _changes.cancel();
    for (final t in [..._timers.values, ..._joined.values]) {
      t.cancel();
    }
    super.dispose();
  }

  void _imported() => mounted ? setState(() {}) : null;

  void _count() {
    if (!mounted) return;
    for (final id in networkStyles.keys) {
      final accounts = _accounts[id];
      if (accounts == null) continue;
      final left = widget.chatsLeft(id, accounts);
      if (left == (_left[id] ?? 0)) continue;
      _timers.remove(id)?.cancel();
      setState(() {
        _left[id] = left;
        _stalled.remove(id);
      });
      if (left > 0) {
        _timers[id] = Timer(const Duration(minutes: 2), () => setState(() => _stalled.add(id)));
      }
    }
  }

  Future<void> _load() => Future.wait(networkStyles.values.map((n) async {
        try {
          final a = await widget.api.accounts(n.id);
          if (!mounted) return;
          final before = _accounts[n.id];
          setState(() {
            if (before != null && _ready(a).difference(_ready(before)).isNotEmpty) {
              _joined[n.id]?.cancel();
              _joined[n.id] = Timer(const Duration(milliseconds: 1800), () => setState(() => _joined.remove(n.id)));
            }
            _accounts[n.id] = a;
            _errors.remove(n.id);
            _off.remove(n.id);
          });
          _count();
          await widget.health?.report(n.id, a);
        } on ApiException catch (e) {
          if (!mounted) return;
          if (e.status == 401) return widget.onLogout();
          final off = switch (e.status) {
            404 => tr('Your server doesn\'t know this network yet. Update it first.'),
            // Eine laufende Bridge mit Chats ist eher ausgefallen als ausgeschaltet.
            502 when n.optional && widget.chatsLeft(n.id, const []) == 0 =>
              tr('Turned off. To turn it on, run this on the server: {0}', ['scripts/network.sh on ${n.id}']),
            _ => null,
          };
          setState(() {
            _accounts.remove(n.id);
            _errors.remove(n.id);
            _off.remove(n.id);
            off == null ? _errors[n.id] = e.message : _off[n.id] = off;
          });
        }
      }));

  /// Ohne getrennte Chats landeten gemeinsame Gruppen beider Konten in einem Chat, und Antworten
  /// gingen von einem beliebigen Konto aus.
  Future<void> _add(NetworkStyle n) async {
    if (widget.imports?.separate != false) return _connect(n);
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Your server can\'t separate several accounts yet. Update it first.'))));
  }

  Future<void> _connect(NetworkStyle n) async {
    final done = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => ConnectPage(api: widget.api, network: n)));
    if (done == true) widget.imports?.soon();
    if (done == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{0} is connected.', [n.name]))));
    }
    _quick = 0;
    await _refresh();
  }

  static Set<String> _ready(List<Account> accounts) => {for (final a in accounts) if (a.ok && !a.waiting) a.id};

  bool _several(NetworkStyle n) => (_accounts[n.id]?.length ?? 0) > 1;

  Future<void> _disconnect(NetworkStyle n, Account a) async {
    final several = _several(n);
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(tr('Disconnect {0}?', [withAccount(n.name, several ? a.label : null)])),
              content: Text(tr(several
                  ? 'New messages to this account will no longer arrive in A11Chats. Its chats are removed here. They stay on your phone.'
                  : 'New messages will no longer arrive in A11Chats. Chats from this network are removed here. They stay on your phone.')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
                TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Disconnect'))),
              ],
            ));
    if (yes != true) return;
    try {
      await widget.api.disconnect(n.id, a);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
    await _refresh();
  }

  String _status(NetworkStyle n, Account a) {
    final blocked = a.blocked;
    if (a.ok && !a.waiting) return a.name.isEmpty ? tr('Connected') : tr('Connected as {0}', [a.name]);
    final text = a.phoneSilent
        ? tr('Your phone isn\'t responding. Is it on and online?')
        : a.waiting
            ? tr('Connecting …')
            : blocked != null
                ? n.todo(blocked)
                : tr('Connection lost. Please connect again.');
    return _several(n) ? '${a.label}: $text' : text;
  }

  Widget _tile(NetworkStyle n) {
    final t = Theme.of(context), quiet = t.colorScheme.onSurfaceVariant;
    final accounts = _accounts[n.id];
    final error = _errors[n.id];
    final left = _stalled.contains(n.id) ? 0 : _left[n.id] ?? 0;
    final removing = tr('Removing old chats, {0} left. You can connect again after that.', [left]);
    final anyOk = accounts?.any((a) => a.ok) ?? false;
    final loading = anyOk ? widget.imports?.active[n.id] : null;

    // Ein Eintrag je Konto, ohne Konto einer für das Netzwerk.
    Widget entry(Account? a, {required bool first}) {
      final status = a != null
          ? _status(n, a)
          : error ?? _off[n.id] ?? (accounts == null ? tr('Checking …') : left > 0 ? removing : n.hint);
      final bad = a != null ? !a.ok : error != null;
      return Padding(
        // Der erste Eintrag bleibt derselbe, auch wenn sich das Konto darin ändert.
        key: ValueKey(first ? '' : a!.id),
        padding: EdgeInsets.only(top: first ? 0 : 8),
        child: Row(children: [
          if (first)
            Stack(clipBehavior: Clip.none, children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: t.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(DesignParts.of(context).expressive ? 16 : 12),
                    border: Border.all(color: t.colorScheme.outlineVariant)),
                child: NetworkLogo(n, size: 26)),
              PositionedDirectional(
                  end: -5,
                  bottom: -5,
                  // Der Text daneben sagt es schon.
                  child: ExcludeSemantics(
                      child: Swap(
                          scale: 0.3,
                          child: !_joined.containsKey(n.id)
                              ? const SizedBox.square(dimension: 20)
                              : DecoratedBox(
                                  decoration: BoxDecoration(color: t.colorScheme.primary, shape: BoxShape.circle),
                                  child: SizedBox.square(
                                      dimension: 20,
                                      child: Icon(Icons.check_rounded, size: 15, color: t.colorScheme.onPrimary)))))),
            ])
          else
            const SizedBox(width: 44),
          const SizedBox(width: 16),
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (first) Text(n.name, style: t.textTheme.titleMediumStrong),
            Resize(
                child: Swap(
                    alignment: AlignmentDirectional.topStart,
                    fill: true,
                    // Zählt nur eine Zahl weiter, ist es noch derselbe Text.
                    child: Text(
                        key: ValueKey((bad, status.replaceAll(RegExp(r'\d+'), '0'))),
                        status,
                        style: t.textTheme.bodyMedium?.copyWith(color: bad ? t.colorScheme.error : quiet)))),
            if (n.id == 'discord')
              Unfold(
                  child: a == null || !a.ok || a.waiting
                      ? null
                      : _link(Icons.dns_outlined, tr('Choose servers'), () => Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => ServersPage(api: widget.api, login: a.id))))),
          ])),
          const SizedBox(width: 12),
          Resize(
              alignment: AlignmentDirectional.centerEnd,
              child: Swap(
                  alignment: AlignmentDirectional.centerEnd,
                  child: accounts != null && (a == null || !a.ok && a.blocked == null)
                      ? FilledButton.tonal(onPressed: left > 0 ? null : () => _connect(n), child: Text(tr('Connect')))
                      : a != null
                          ? TextButton(onPressed: () => _disconnect(n, a), child: Text(tr('Disconnect')))
                          : error != null
                              ? IconButton(tooltip: tr('Retry'), onPressed: _refresh, icon: const Icon(Icons.refresh))
                              : const SizedBox.shrink())),
        ]),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FoldList(
            builder: (list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: list),
            children: accounts == null || accounts.isEmpty
                ? [entry(null, first: true)]
                : [for (final (i, a) in accounts.indexed) entry(a, first: i == 0)]),
        Unfold(
            child: loading == null && !anyOk
                ? null
                : Padding(
                    padding: const EdgeInsetsDirectional.only(start: 60),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Unfold(
                          child: loading == null
                              ? null
                              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  const SizedBox(height: 8),
                                  LinearProgressIndicator(
                                      value: loading.fraction, borderRadius: BorderRadius.circular(4)),
                                  const SizedBox(height: 4),
                                  Text(loading.long, style: t.textTheme.bodySmall?.copyWith(color: quiet)),
                                ])),
                      Resize(
                          child: Swap(
                              alignment: AlignmentDirectional.centerStart,
                              child: left > 0
                                  ? Text(removing, style: t.textTheme.bodyMedium?.copyWith(color: quiet))
                                  : _link(Icons.add, tr('Add another account'), () => _add(n)))),
                    ]))),
      ]),
    );
  }

  Widget _link(IconData icon, String label, VoidCallback tap) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero), onPressed: tap, icon: Icon(icon), label: Text(label)));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Networks')), actions: [?widget.menu]),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(children: section(context, [for (final n in networkStyles.values) _tile(n)])),
            ),
          ),
        ),
      );
}
