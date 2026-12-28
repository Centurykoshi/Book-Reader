import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/application_controller.dart';
import 'core/book.dart';
import 'core/vocabulary.dart';
import 'renderers/pdf_surface.dart';
import 'renderers/pdf_conversion_view.dart';
import 'reader/converted_pdf_surface.dart';
import 'reader/progressive_pdf_v6_surface.dart';
import 'reader/epub_surface.dart';
import 'ui/luma_shell.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final base = await getApplicationSupportDirectory();
  final controller = NativeReaderController(
    Directory(p.join(base.path, 'luma-native-v1')),
  );
  runApp(LumaNativeApp(controller: controller));
  unawaited(
    controller.initialize().then((_) => controller.importArguments(arguments)),
  );
}

class LumaNativeApp extends StatefulWidget {
  final NativeReaderController controller;
  const LumaNativeApp({super.key, required this.controller});
  @override
  State<LumaNativeApp> createState() => _LumaNativeAppState();
}

class _LumaNativeAppState extends State<LumaNativeApp>
    with WidgetsBindingObserver {
  final navigator = GlobalKey<NavigatorState>();
  Timer? _poll;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground(true);
  }

  void _foreground(bool active) {
    _poll?.cancel();
    _poll = null;
    if (active) {
      widget.controller.account.wake();
      _poll = Timer.periodic(
        const Duration(seconds: 90),
        (_) => widget.controller.account.wake(),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _foreground(state == AppLifecycleState.resumed);
  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.dispose();
    super.dispose();
  }

  Future<void> _linkExisting(NativeReaderController c) async {
    final scope = c.account.scope;
    final result = await showDialog<String>(
      context: navigator.currentContext!,
      builder: (context) => AlertDialog(
        title: const Text('Link local data'),
        content: const Text(
          'Choose which existing local data to copy to this account. Book files and annotations stay on this device. Saved words already deleted from the account stay deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'words'),
            child: const Text('Link saved words'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'books'),
            child: const Text('Link local books'),
          ),
        ],
      ),
    );
    if (result == null || c.account.scope != scope || !mounted) return;
    String detail;
    try {
      final count = result == 'words'
          ? await c.account.linkGuestWords()
          : await c.linkLocalBooks();
      detail = result == 'words'
          ? '$count saved meanings linked.'
          : '$count local books linked; original files remain on this device.';
    } catch (_) {
      detail = 'Link could not finish. Your original files and saved words are unchanged; try again.';
    }
    if (mounted && c.account.scope == scope) {
      final context = navigator.currentContext;
      if (context != null)
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Link local data'),
            content: Text(detail),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) => MaterialApp(
        navigatorKey: navigator,
        title: 'Luma Book Reader',
        theme: lumaTheme(c.visual),
        debugShowCheckedModeBanner: false,
        home: LumaShell(
          changes: c,
          read: c.snapshot,
          actions: LumaUiActions(
            importBook: c.importBook,
            openBook: c.openBook,
            deleteBook: c.deleteBook,
            previous: () => unawaited(c.previous()),
            next: () => unawaited(c.next()),
            seek: (f) => unawaited(c.seek(f)),
            setAppearance: c.setAppearance,
            setPdfMode: c.setPdfMode,
            retry: c.initialize,
            signIn: () => unawaited(c.account.signIn()),
            signOut: () => unawaited(c.account.signOut()),
            retrySync: () => unawaited(c.account.retry()),
            account: () => showDialog<void>(
              context: navigator.currentContext!,
              builder: (_) => AlertDialog(
                title: const Text('Account'),
                content: Text(c.snapshot().accountView.statusMessage),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(navigator.currentContext!),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
            linkExistingLocal: () => _linkExisting(c),
            dictionary: () => showDialog<void>(
              context: navigator.currentContext!,
              builder: (_) => _DictionaryDialog(
                controller: c,
                selected: c.session?.selection ?? '',
              ),
            ),
          ),
          readerBuilder: (context, state) {
            final book = c.book, session = c.session;
            if (book == null || session == null) return const SizedBox.shrink();
            final variant = c.activeVariant;
            if (book.format == BookFormat.epub) {
              return KeyedSubtree(
                key: ObjectKey(session),
                child: NativeEpubSurface(
                  book: book,
                  appearance: c.appearance,
                  session: session,
                  initialPosition: session.position,
                  onPosition: (pos, moved) =>
                      c.reportRendererPosition(session, 'epub', pos, moved),
                ),
              );
            }
            if (variant == 'pdf') {
              return KeyedSubtree(
                key: ObjectKey(session),
                child: NativePdfSurface(
                  book: book,
                  appearance: c.appearance,
                  session: session,
                ),
              );
            }
            if (variant == nativePdfV6Variant) {
              final scope = c.account.scope;
              return KeyedSubtree(
                key: ObjectKey(session),
                child: NativeProgressivePdfV6Surface(
                  book: book,
                  session: session,
                  appearance: c.appearance,
                  cacheRoot: c.conversionCacheRoot,
                  ownerScope: c.v6OwnerScope,
                  isCurrentOwner: () => c.v6SessionCurrent(session, scope),
                  onPosition: (pos, moved) =>
                      c.reportV6Position(session, scope, pos, moved),
                  onDisplayed: (ready, total) =>
                      c.reportV6Displayed(session, scope, ready, total),
                  onNavigationAvailability: (prev, next) =>
                      c.reportV6Navigation(session, scope, prev, next),
                  onOriginal: (reason, anchor) =>
                      c.v6Fallback(session, scope, reason, anchor),
                ),
              );
            }
            final converted = c.convertedPdf;
            if (converted != null) {
              return KeyedSubtree(
                key: ObjectKey(session),
                child: NativeConvertedPdfSurface(
                  book: book,
                  epubFile: converted.file,
                  epubBytes: converted.bytes,
                  sourceId: converted.sourceId,
                  revision: converted.revision,
                  appearance: c.appearance,
                  session: session,
                  initialPosition: session.position,
                  onPosition: (pos, moved) => c.reportRendererPosition(
                    session,
                    nativePdfEpubVariant,
                    pos,
                    moved,
                  ),
                ),
              );
            }
            return KeyedSubtree(
              key: ObjectKey(session),
              child: NativePdfConversionView(
                book: book,
                appearance: c.appearance,
                cacheRoot: c.conversionCacheRoot,
                onConverted: (artifact) => c.acceptConverted(session, artifact),
                onFallback: (reason) => c.conversionFallback(session, reason),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DictionaryDialog extends StatefulWidget {
  final NativeReaderController controller;
  final String selected;
  const _DictionaryDialog({required this.controller, required this.selected});
  @override
  State<_DictionaryDialog> createState() => _DictionaryDialogState();
}

class _DictionaryDialogState extends State<_DictionaryDialog> {
  late final TextEditingController _query = TextEditingController(
    text: widget.selected,
  );
  late final String _scope = widget.controller.account.scope;
  List<DictionaryMeaning> _meanings = [];
  bool _saved = false, _loading = false;
  String _message = 'Enter a word to look up its offline meaning.';
  @override
  void initState() {
    super.initState();
    widget.controller.account.addListener(_accountChanged);
    // Capture the account once the dialog opens; reject stale edits after
    // logout or account switch, including a return to the same account.
    _scope;
    if (widget.selected.trim().isNotEmpty)
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
  }

  void _accountChanged() {
    if (!mounted) return;
    if (widget.controller.account.scope != _scope) {
      Navigator.maybePop(context);
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.controller.account.removeListener(_accountChanged);
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _saved = false;
    });
    try {
      final result = await widget.controller.dictionary.lookup(_query.text);
      if (mounted)
        setState(() {
          _meanings = result;
          _message = result.isEmpty
              ? 'No matching offline definition found.'
              : '';
        });
    } catch (_) {
      if (mounted)
        setState(
          () => _message = 'Could not load the bundled offline dictionary.',
        );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.controller.account;
    final items = _saved
        ? (account.scope == _scope ? account.saved : <DictionaryMeaning>[])
        : _meanings;
    return AlertDialog(
      title: const Text('Dictionary'),
      content: SizedBox(
        width: 480,
        height: 400,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _query,
                    autofocus: widget.selected.isEmpty,
                    onSubmitted: (_) => _search(),
                    decoration: const InputDecoration(
                      hintText: 'Look up a word',
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _loading ? null : _search,
                  icon: const Icon(Icons.search),
                  tooltip: 'Look up',
                ),
              ],
            ),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() => _saved = false),
                  child: const Text('Meanings'),
                ),
                TextButton(
                  onPressed: () => setState(() => _saved = true),
                  child: const Text('Saved words'),
                ),
              ],
            ),
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(_saved ? 'No saved meanings yet.' : _message),
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(),
                      itemBuilder: (context, index) {
                        final m = items[index];
                        final exists =
                            account.scope == _scope && account.contains(m);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${m.term} · ${m.pos}'),
                          subtitle: Text(
                            [
                              m.definition,
                              if (m.synonyms.isNotEmpty)
                                'Synonyms: ${m.synonyms.join(', ')}',
                              if (m.hindi.isNotEmpty)
                                'Hindi: ${m.hindi.join(', ')}',
                              m.source,
                            ].join('\n'),
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              exists ? Icons.bookmark : Icons.bookmark_border,
                            ),
                            tooltip: exists
                                ? 'Remove saved meaning'
                                : 'Save meaning',
                            onPressed: () async {
                              try {
                                if (account.scope != _scope) return;
                                if (exists) {
                                  await account.remove(m);
                                } else {
                                  await account.save(m);
                                }
                                if (mounted) setState(() {});
                              } catch (_) {
                                if (mounted)
                                  setState(
                                    () => _message =
                                        'Could not save the meaning.',
                                  );
                              }
                            },
                          ),
                        );
                      },
                    ),
            ),
            Text(
              account.signedIn
                  ? 'Account meanings sync · Hindi-only definitions stay local'
                  : 'Saved only on this device · Offline dictionary',
              style: const TextStyle(fontSize: 11),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
