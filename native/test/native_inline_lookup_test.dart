import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/book.dart';
import '../lib/core/dictionary_meaning.dart';
import '../lib/core/inline_lookup.dart';
import '../lib/core/reader_session.dart';
import '../lib/marks/local_marks.dart';
import '../lib/marks/mark_session.dart';

class _Nav implements ReaderSelectionNavigation {
  int clears = 0;
  @override
  Future<void> clearSelection() async { clears++; }
  @override
  Future<void> next() async {}
  @override
  Future<void> previous() async {}
  @override
  Future<void> seek(double fraction) async {}
}

DictionaryMeaning meaning(String term, [String definition = 'A real bundled sense']) =>
    DictionaryMeaning(term: term, pos: 'noun', definition: definition, source: 'WordNet 3.0');

class _Harness {
  final Directory root = Directory.systemTemp.createTempSync('inline-lookup-fixture-');
  final scope = ValueNotifier<int>(1);
  final nav = _Nav();
  late final ReaderSession reader;
  late final MarkSession marks;
  late final InlineLookupController inline;
  final queries = <String>[], phrases = <String>[], saves = <String>[];
  final saved = <String>{};
  int writes = 0;
  bool active = true;
  Future<List<DictionaryMeaning>> Function(String)? lookup;
  Future<List<DictionaryMeaning>> Function(String)? phrase;
  Future<void> Function(DictionaryMeaning)? persist;
  _Harness() {
    final id = List.filled(64,'a').join();
    marks = MarkSession(LocalMarks(root, null, id), 'epub');
    reader = ReaderSession(
      NativeBook(
        id: id, name: 'fixture.epub', title: 'Synthetic book',
        localPath: '${root.path}/fixture.epub', format: BookFormat.epub,
        bytes: 1, addedAt: DateTime(2026),
      ),
      marks: marks, onPosition: (_) async { writes++; },
    );
    reader.attach(nav);
    inline = InlineLookupController(
      session: reader,
      lookup: (term) {
        queries.add(term);
        return lookup?.call(term) ?? Future.value([meaning(term)]);
      },
      lookupPhrase: (term) {
        phrases.add(term);
        return phrase?.call(term) ?? Future.value(const <DictionaryMeaning>[]);
      },
      contains: (m) => saved.contains(m.key),
      saveMeaning: (m) async {
        saves.add(m.key);
        if (persist != null) await persist!(m);
        saved.add(m.key);
      },
      current: () => active && scope.value == 1,
      scopeChanges: scope,
    );
  }
  void select(String text, int offset) {
    marks.select(MarkTarget.parse('epub', {
      'kind': 'epub', 'cfi': 'epubcfi(/6/2!/4/2/1:$offset)',
    }, text));
    reader.setSelection(text, anchor: Rect.fromLTWH(20 + offset.toDouble(),30,75,20), source: nav);
  }
  void dispose() {
    inline.dispose();
    reader.dispose();
    scope.dispose();
    root.deleteSync(recursive:true);
  }
}

Future<void> settle(WidgetTester t) async {
  await t.pump(const Duration(seconds:1));
  await t.pump();
}

void main() {
  testWidgets('stable exact CFI waits one second; geometry and mark paint refresh do not restart', (t) async {
    final h = _Harness(); addTearDown(h.dispose);
    h.select('“Morning!”', 0);
    await t.pump(const Duration(milliseconds: 500));
    h.reader.setSelection('“Morning!”', anchor: const Rect.fromLTWH(40,50,75,20), source: h.nav);
    await t.pump(const Duration(milliseconds: 499));
    expect(h.queries, isEmpty);
    expect(h.inline.snapshot.started, isFalse);
    await t.pump(const Duration(milliseconds:1)); await t.pump();
    expect(h.queries, ['morning']);
    expect(h.inline.snapshot.title, '“Morning!”');
    expect(h.inline.snapshot.subtitle, 'noun');
    expect(h.inline.snapshot.meanings.single.term, 'morning');
  });

  testWidgets('same text at a new CFI discards stale response and stale captured Save', (t) async {
    final h = _Harness(); addTearDown(h.dispose);
    final pending = <Completer<List<DictionaryMeaning>>>[];
    h.lookup = (_) { final c=Completer<List<DictionaryMeaning>>(); pending.add(c); return c.future; };
    h.select('morning', 1);
    await settle(t);
    pending[0].complete([meaning('morning','Old sense')]); await t.pump();
    final old = h.inline.snapshot;
    h.select('morning', 9);
    expect(h.inline.snapshot.started, isFalse);
    await settle(t);
    expect(h.queries, ['morning','morning']);
    expect(await h.inline.save(old.meanings.first, expected: old), isFalse);
    pending[1].complete([meaning('morning','New sense')]); await t.pump();
    final now = h.inline.snapshot;
    expect(now.meanings.single.definition, 'New sense');
    expect(await h.inline.save(now.meanings.single, expected: now), isTrue);
    expect(h.inline.contains(now.meanings.single), isTrue);
    expect(await h.inline.save(now.meanings.single, expected: now), isTrue);
    expect(h.saves, [now.meanings.single.key]);
  });

  testWidgets('slow lookup cannot overwrite newer selected word or survive deselection', (t) async {
    final h = _Harness(); addTearDown(h.dispose);
    final old = Completer<List<DictionaryMeaning>>();
    h.lookup = (term) => term == 'morning' ? old.future : Future.value([meaning(term)]);
    h.select('morning', 0); await settle(t);
    h.select('lamp', 2); await settle(t);
    expect(h.inline.snapshot.meanings.single.term, 'lamp');
    old.complete([meaning('morning')]); await t.pump();
    expect(h.inline.snapshot.meanings.single.term, 'lamp');
    final stale = h.inline.snapshot;
    await h.reader.dismissSelection();
    expect(h.inline.snapshot.started,isFalse);
    expect(await h.inline.save(stale.meanings.single,expected:stale),isFalse);
    expect(h.saves,isEmpty);
  });

  testWidgets('real CFI-less visible text still gets local dictionary, no invented mark', (t) async {
    final h = _Harness(); addTearDown(h.dispose);
    h.reader.setSelection('lamp', anchor: const Rect.fromLTWH(8,20,50,17), source:h.nav);
    await settle(t);
    expect(h.inline.snapshot.meanings.single.term,'lamp');
    expect(h.marks.selected,isNull);
    final old = h.inline.snapshot;
    h.reader.setSelection('lamp', anchor: const Rect.fromLTWH(80,20,50,17),source:h.nav);
    expect(h.inline.snapshot.started,isFalse);
    expect(await h.inline.save(old.meanings.single,expected:old),isFalse);
    await settle(t);
    expect(h.queries,['lamp','lamp']);
    expect(h.marks.selected,isNull);
  });

  testWidgets('short exact phrase precedes bounded local glossary with stopwords filtered', (t) async {
    final h = _Harness(); addTearDown(h.dispose);
    h.phrase = (term) async => term == 'morning light' ? [meaning(term)] : [];
    h.select('morning light', 1); await settle(t);
    expect(h.phrases,['morning light']);
    expect(h.queries,isEmpty);
    expect(h.inline.snapshot.subtitle,'Dictionary phrase');
    expect(h.inline.snapshot.meanings.single.term,'morning light');
    h.select('the extraordinarily curious morning and delicate garden was quiet.', 2);
    await settle(t);
    expect(h.phrases,['morning light']);
    expect(h.queries,['extraordinarily','delicate','curious']);
    expect(h.inline.snapshot.subtitle,'Vocabulary from this selection');
    expect(h.inline.snapshot.meanings.map((m)=>m.term),h.queries);
  });

  testWidgets('a failed meaning Save remains retryable; successful retry clears its old error', (t) async {
    final h = _Harness(); addTearDown(h.dispose);
    h.select('morning', 1); await settle(t);
    h.persist = (_) async => throw StateError('fixture write failed');
    final first = h.inline.snapshot;
    expect(await h.inline.save(first.meanings.single, expected: first), isFalse);
    final failed = h.inline.snapshot;
    expect(failed.message, 'Could not save this meaning.');
    expect(failed.saving, isFalse);
    expect(h.inline.contains(failed.meanings.single), isFalse);
    h.persist = (_) async {};
    expect(await h.inline.save(failed.meanings.single, expected: failed), isTrue);
    expect(h.inline.snapshot.message, isNull);
    expect(h.inline.contains(failed.meanings.single), isTrue);
    expect(h.saves.length, 2);
  });

  testWidgets('genuine movement and owner replacement cancel pending lookup/save; passive relocation does not', (t) async {
    final h = _Harness(); addTearDown(h.dispose);
    final slow = Completer<List<DictionaryMeaning>>();
    h.lookup = (_) => slow.future;
    h.select('morning', 1); await settle(t);
    expect(h.inline.snapshot.loading,isTrue);
    await h.reader.setPosition(const ReaderPosition(cfi:'epubcfi(/6/2!/4/2)'),persist:false);
    expect(h.inline.snapshot.loading,isTrue);
    await h.reader.setPosition(const ReaderPosition(cfi:'epubcfi(/6/4!/4/2)'),persist:true);
    expect(h.inline.snapshot.started,isFalse);
    expect(h.reader.selection,isEmpty);
    expect(h.marks.selected,isNull);
    expect(h.writes,1);
    slow.complete([meaning('morning')]); await t.pump();
    expect(h.inline.snapshot.started,isFalse);
    h.lookup = (term) async => [meaning(term)];
    h.select('lamp',3); await settle(t);
    final captured = h.inline.snapshot;
    final savePending = Completer<void>();
    h.persist = (_) => savePending.future;
    final started = h.inline.save(captured.meanings.single,expected:captured);
    expect(h.inline.snapshot.saving,isTrue);
    // No later explicit Save can start in the wrong owner generation.
    h.active = false; h.scope.value++;
    expect(h.inline.snapshot.started,isFalse);
    savePending.complete();
    expect(await started,isFalse);
    expect(await h.inline.save(captured.meanings.single,expected:captured),isFalse);
    expect(h.saves.length,1);
  });
}
