import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/application_controller.dart';
import 'core/book.dart';
import 'core/vocabulary.dart';
import 'renderers/pdf_reflow_surface.dart';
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

class _LumaNativeAppState extends State<LumaNativeApp> {
  final navigator = GlobalKey<NavigatorState>();
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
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
            dictionary: () => showDialog<void>(
              context: navigator.currentContext!,
              builder: (_) => _DictionaryDialog(
                dictionary: c.dictionary,
                selected: c.session?.selection ?? '',
              ),
            ),
          ),
          readerBuilder: (context, state) {
            final book = c.book, session = c.session;
            if (book == null || session == null) return const SizedBox.shrink();
            return KeyedSubtree(
              key: ValueKey(book.id),
              child: book.format == BookFormat.pdf
                  ? NativePdfReadingSurface(
                      book: book,
                      appearance: c.appearance,
                      session: session,
                      readingMode: c.pdfMode == LumaPdfMode.original
                          ? PdfReadingMode.original
                          : PdfReadingMode.auto,
                    )
                  : NativeEpubSurface(
                      book: book,
                      appearance: c.appearance,
                      session: session,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _DictionaryDialog extends StatefulWidget {
  final NativeDictionary dictionary;
  final String selected;
  const _DictionaryDialog({required this.dictionary, required this.selected});
  @override
  State<_DictionaryDialog> createState() => _DictionaryDialogState();
}

class _DictionaryDialogState extends State<_DictionaryDialog> {
  late final TextEditingController _query = TextEditingController(
    text: widget.selected,
  );
  List<DictionaryMeaning> _meanings = [];
  bool _saved = false, _loading = false;
  String _message = 'Enter a word to look up its offline meaning.';
  @override
  void initState() {
    super.initState();
    if (widget.selected.trim().isNotEmpty)
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
  }

  @override
  void dispose() {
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
      final result = await widget.dictionary.lookup(_query.text);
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
    final items = _saved ? widget.dictionary.saved : _meanings;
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
                        final exists = widget.dictionary.saved.any(
                          (i) => i.key == m.key,
                        );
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
                                if (exists) {
                                  await widget.dictionary.remove(m.key);
                                } else {
                                  await widget.dictionary.save(m);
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
            const Text(
              'Saved only on this device · Offline dictionary',
              style: TextStyle(fontSize: 11),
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
