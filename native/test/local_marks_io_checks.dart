import 'dart:convert';
import 'dart:io';

import '../lib/marks/local_marks.dart';

void check(bool yes, String label) {
  if (!yes) throw StateError(label);
  print('PASS ' + label);
}

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('luma-mark-checks-');
  try {
    final hash = 'a' * 64,
        g = LocalMarks(dir, null, hash),
        a = LocalMarks(dir, 'account A', hash),
        b = LocalMarks(dir, 'account B', hash);
    MarkTarget epub(int n, [String v = 'epub']) => MarkTarget.parse(v, {
      'kind': 'epub',
      'cfi': 'epubcfi(/6/2!/4/2,/1:$n,/1:${n + 1})',
    }, 'A passage $n');
    final one = epub(1);
    await g.edit(one, highlight: true, selectedColor: '#ADd7F3');
    var all = await g.list('epub');
    check(all.single.color == '#add7f3', 'chosen color saved');
    await g.edit(one, note: 'My local note', selectedColor: '#ffffff');
    all = await LocalMarks(dir, null, hash).list('epub');
    check(
      all.single.note == 'My local note' && all.single.color == '#add7f3',
      'cold reopen retains note and original color',
    );
    check(
      !jsonEncode(all.single.toPaint()).contains('My local note') &&
          !jsonEncode(all.single.toPaint()).contains('A passage'),
      'paint bridge strips note and excerpt',
    );
    await Future.wait([
      for (int i = 2; i <= 20; i++)
        LocalMarks(dir, null, hash).edit(epub(i), note: 'item $i'),
    ]);
    check(
      (await g.list('epub')).length == 20,
      'concurrent writes from independent store instances survive',
    );
    // An edit queued under a previous reading/account session must fail
    // before reading/writing the local mark file after scope invalidation.
    var active = true;
    final stale = g.edit(
      epub(50),
      note: 'stale dialog',
      isCurrent: () => active,
    );
    active = false;
    var staleRejected = false;
    try {
      await stale;
    } on StateError {
      staleRejected = true;
    }
    check(
      staleRejected && (await g.list('epub')).length == 20,
      'queued stale session edit rejected without persisting',
    );
    await a.edit(one, note: 'owner A only');
    check(
      (await b.list('epub')).isEmpty &&
          (await a.list('epub')).length == 1 &&
          (await g.list('epub')).length == 20,
      'separate accounts and guest',
    );
    final d = epub(1, 'reflow-prose-dialogue-v3');
    await g.edit(d, note: 'edition note');
    check(
      (await g.list('reflow-prose-dialogue-v3')).length == 1 &&
          (await g.list('reflow-prose-dialogue-v4')).isEmpty,
      'original and derived edition anchors never collide',
    );
    final rect = {'x': .125, 'y': .25, 'w': .50, 'h': .05};
    final p = MarkTarget.parse('pdf', {
      'kind': 'pdf',
      'page': 3,
      'rects': [rect],
    }, 'PDF selection');
    await g.edit(p, highlight: true, selectedColor: '#ffffff');
    await g.edit(
      MarkTarget.parse('pdf', {
        'kind': 'pdf',
        'page': 3,
        'rects': [
          {...rect, 'x': .126},
        ],
      }, 'PDF selection'),
      note: 'PDF note',
    );
    check(
      (await g.list('pdf')).single.note == 'PDF note',
      'PDF rect anchors retain source page and tolerate subpixel rounding',
    );
    final scopedRows = await LocalMarks(dir, null, hash).listAll();
    check(
      scopedRows.length == 22 &&
          scopedRows
                  .where((r) => r.target.variant == 'pdf')
                  .single
                  .target
                  .anchor['page'] ==
              3 &&
          scopedRows
                  .where((r) => r.target.variant == 'reflow-prose-dialogue-v3')
                  .single
                  .note ==
              'edition note',
      'cross-edition list preserves exact original PDF and EPUB anchors',
    );
    check(
      (await a.listAll()).length == 1 &&
          (await b.listAll()).isEmpty &&
          (await LocalMarks(dir, null, 'b' * 64).listAll()).isEmpty,
      'cross-edition list is owner and raw book private',
    );
    check(
      !d.matches(one) && !p.matches(d) && (await g.list('pdf')).length == 1,
      'same CFI never matches another edition; paint list only active edition',
    );
    for (final test in [
      () => MarkTarget.parse('pdf', {
        'kind': 'pdf',
        'page': 1,
        'rects': [
          {...rect, 'w': 1},
        ],
      }, 'x'),
      () => MarkTarget.parse('epub', {'kind': 'epub', 'cfi': 'invalid'}, 'x'),
      () => MarkTarget.parse('pdf', {
        'kind': 'epub',
        'cfi': one.anchor['cfi'],
      }, 'x'),
      () => LocalMarks(dir, 'x', '../escape'),
    ]) {
      bool fail = false;
      try {
        test();
      } on FormatException {
        fail = true;
      }
      check(fail, 'unsafe or mismatched target rejected');
    }
    await g.edit(one, highlight: false);
    check(
      (await g.list('epub')).firstWhere((e) => e.id == all.single.id).note ==
          'My local note',
      'removing highlight preserves separate note',
    );
    await g.edit(one, note: '');
    check((await g.list('epub')).length == 19, 'empty mark removed on disk');
    check(
      (await LocalMarks(dir, 'account A', 'b' * 64).list('epub')).isEmpty,
      'different book isolated',
    );
  } finally {
    await dir.delete(recursive: true);
  }
}
