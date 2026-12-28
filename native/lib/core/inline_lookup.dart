import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../marks/local_marks.dart';
import 'dictionary_meaning.dart';
import 'reader_session.dart';

typedef InlineMeaningLookup = Future<List<DictionaryMeaning>> Function(String);

/// Display-only state. The saved vocabulary service receives a dictionary
/// meaning, never this selected text, book identity or annotation range.
class InlineLookupSnapshot {
  final String selection, title;
  final String? subtitle, message;
  final bool started, loading, saving;
  final int generation;
  final List<DictionaryMeaning> meanings;
  const InlineLookupSnapshot({
    this.selection = '',
    this.title = '',
    this.subtitle,
    this.message,
    this.started = false,
    this.loading = false,
    this.saving = false,
    this.generation = 0,
    this.meanings = const [],
  });
  bool get visible => started;
}

String _compact(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

class _Pick {
  final String text;
  final MarkTarget? target;
  final bool truncated;
  final int revision;
  const _Pick(this.text, this.target, this.truncated, this.revision);
  bool same(_Pick? other) =>
      other != null && text == other.text &&
      truncated == other.truncated &&
      (target != null && other.target != null
          ? target!.matches(other.target!)
          : target == null && other.target == null && revision == other.revision);
}

class _Query {
  final String? word, phrase;
  final List<String> terms;
  const _Query({this.word, this.phrase, this.terms = const []});
}

const _commonWords =
    'about above across after again against all am an and any are as at back be because been before being below between both but by can could did do does doing down during each even few first for from further get go had has have having he her here hers him his how i if in into is it its just last let like made make many may me might more most much must my near next no nor not now of off on once one only or other ought our out over own said same say see she should so some still such take than that the their them then there these they this those through to too under until up upon us use very was we were what when where which while who whom why will with would you your';
final _common = _commonWords.split(' ').toSet();

/// Match the web's bounded word/phrase/glossary selection classification.
/// Only a local dictionary key or exact short phrase is searched; a selected
/// passage is never sent to an external provider.
_Query _classify(String selected, bool truncated) {
  final limited = selected.length > 600 ? selected.substring(0, 600) : selected;
  truncated = truncated || selected.length > 600;
  final plain = unorm.nfkc(limited).replaceAll('’', "'").toLowerCase();
  final normalized = plain.replaceAll(
    RegExp(r'''^["'‘“(\[]+|["'’”\)\].,;:!?]+$'''),
    '',
  ).trim();
  if (!truncated && RegExp(r"^[a-z][a-z'-]{0,44}$").hasMatch(normalized))
    return _Query(word: normalized);
  final tokens = RegExp(r"[a-z]+(?:['-][a-z]+)*")
      .allMatches(plain).take(48).map((m) => m.group(0)!).toList();
  final candidate = _compact(plain.replaceAll(
    RegExp(r'''^[‘“"(\[]+|[’”"\)\].,;:!?]+$'''), '',
  ));
  final phrase = !truncated && tokens.length >= 2 &&
          tokens.length <= 5 && candidate == tokens.join(' ')
      ? candidate : null;
  final first = <String, int>{};
  for (final token in tokens) {
    if (token.length >= 3 && !_common.contains(token)) {
      first.putIfAbsent(token, () => first.length);
    }
  }
  final ranked = first.keys.toList()..sort((a,b) {
    final length = b.length.compareTo(a.length);
    return length == 0 ? first[a]!.compareTo(first[b]!) : length;
  });
  return _Query(phrase: phrase, terms: ranked.take(5).toList());
}

String _partOfSpeech(String pos) => const {
  'adj': 'adjective', 'adv': 'adverb', 'noun': 'noun', 'verb': 'verb',
}[pos.toLowerCase()] ?? pos.toLowerCase();

/// One controller per installed reading session. Selection and mark listeners
/// cooperate because renderer text and exact CFI/rectangles arrive separately.
/// A generation check gates every asynchronous result and every explicit Save.
class InlineLookupController extends ChangeNotifier {
  final ReaderSession session;
  final InlineMeaningLookup lookup;
  final InlineMeaningLookup lookupPhrase;
  final bool Function(DictionaryMeaning) _contains;
  final Future<void> Function(DictionaryMeaning) _saveMeaning;
  final bool Function() current;
  final Listenable? scopeChanges;
  final Duration delay;
  InlineLookupController({
    required this.session,
    required this.lookup,
    required this.lookupPhrase,
    required bool Function(DictionaryMeaning) contains,
    required Future<void> Function(DictionaryMeaning) saveMeaning,
    required this.current,
    this.scopeChanges,
    this.delay = const Duration(seconds: 1),
  }) : _contains = contains, _saveMeaning = saveMeaning {
    session.addListener(_observe);
    session.marks?.addListener(_observe);
    scopeChanges?.addListener(_scopeChanged);
    _observe();
  }

  Timer? _timer;
  bool _disposed = false;
  int _generation = 0;
  _Pick? _picked;
  InlineLookupSnapshot _snapshot = const InlineLookupSnapshot();
  InlineLookupSnapshot get snapshot => _snapshot;

  _Pick? _capture() {
    if (_disposed || !current() || !session.canNavigate) return null;
    final marks = session.marks, target = marks?.selected;
    if (marks?.isActive != true) return null;
    final realText = _compact(session.selection);
    // PDFium may provide a validated mark excerpt for a passage exceeding
    // its short selection-text limit. Never guess an EPUB annotation range.
    final fromPdfExcerpt = realText.isEmpty && target?.anchor['kind'] == 'pdf';
    final text = fromPdfExcerpt ? target!.excerpt : realText;
    if (text.isEmpty) return null;
    final excerpt = text.substring(0, text.length > 420 ? 420 : text.length);
    final exact = target?.excerpt == excerpt ? target : null;
    // The trusted renderer may provide visible selected text without a
    // constructible CFI (e.g. zoomed text). Keep this dictionary-only use:
    // session event revision scopes it, and marks remain independently gated.
    if (realText.isEmpty && exact == null) return null;
    return _Pick(text, exact,
      fromPdfExcerpt && text.length >= 420, session.selectionRevision);
  }

  bool _valid(_Pick picked, int generation) =>
      !_disposed && generation == _generation && picked.same(_capture());

  void _publish(InlineLookupSnapshot next) {
    if (_disposed) return;
    _snapshot = next;
    notifyListeners();
  }

  void _observe() {
    if (_disposed) return;
    final picked = _capture();
    if (picked == null) {
      if (_picked != null || _snapshot.started) {
        _timer?.cancel();
        _timer = null;
        _picked = null;
        _publish(InlineLookupSnapshot(generation: ++_generation));
      }
      return;
    }
    if (picked.same(_picked)) return;
    _timer?.cancel();
    _picked = picked;
    final generation = ++_generation;
    _publish(InlineLookupSnapshot(selection: picked.text, generation: generation));
    if (!_valid(picked, generation)) return;
    _timer = Timer(delay, () => unawaited(_run(picked, generation)));
  }

  void _scopeChanged() {
    if (_disposed) return;
    final generation = _generation;
    _observe();
    // Same active selection: saved-meaning status may have changed in the
    // owner journal. Do not restart a stable dictionary request.
    if (!_disposed && generation == _generation && _snapshot.started)
      notifyListeners();
  }

  Future<void> _run(_Pick picked, int generation) async {
    if (!_valid(picked, generation)) return;
    final query = _classify(picked.text, picked.truncated);
    final word = query.word;
    String title = word != null ? picked.text : 'Passage help';
    String? subtitle;
    _publish(InlineLookupSnapshot(
      selection: picked.text, generation: generation,
      title: title, started: true, loading: true,
      message: word != null ? 'Looking up this word…' : 'Checking the selection…',
    ));
    if (!_valid(picked, generation)) return;
    final meanings = <DictionaryMeaning>[];
    String? message;
    try {
      if (word != null) {
        meanings.addAll((await lookup(word)).take(20));
        if (!_valid(picked, generation)) return;
        subtitle = meanings.isEmpty ? null : _partOfSpeech(meanings.first.pos);
        if (meanings.isEmpty) message = 'No English entry for this word.';
      } else {
        final phrase = query.phrase;
        if (phrase != null) {
          final exact = await lookupPhrase(phrase);
          if (!_valid(picked, generation)) return;
          meanings.addAll(exact.where((m) => m.source == 'WordNet 3.0').take(20));
          if (meanings.isNotEmpty) {
            title = meanings.first.term;
            subtitle = 'Dictionary phrase';
          }
        }
        if (meanings.isEmpty) {
          for (final term in query.terms) {
            if (!_valid(picked, generation)) return;
            final found = await lookup(term);
            if (!_valid(picked, generation)) return;
            final english = found.where((m) => m.source == 'WordNet 3.0');
            if (english.isNotEmpty) meanings.add(english.first);
            if (meanings.length == 3) break;
          }
          subtitle = 'Vocabulary from this selection';
          if (meanings.isNotEmpty) title = meanings.first.term;
          else message = 'No English glossary entries were found for this selection.';
        }
      }
    } catch (_) {
      if (!_valid(picked, generation)) return;
      meanings.clear();
      message = word != null
          ? 'The word lookup could not be completed.'
          : 'Local passage help could not be completed.';
    }
    if (!_valid(picked, generation)) return;
    _publish(InlineLookupSnapshot(
      selection: picked.text, generation: generation, title: title,
      subtitle: subtitle, message: message, started: true,
      meanings: List.unmodifiable(meanings),
    ));
  }

  DictionaryMeaning? _currentMeaning(DictionaryMeaning meaning) {
    for (final entry in _snapshot.meanings) {
      if (entry.key == meaning.key) return entry;
    }
    return null;
  }

  bool contains(DictionaryMeaning meaning) {
    final picked = _picked;
    final entry = _currentMeaning(meaning);
    if (picked == null || entry == null || !_valid(picked, _generation)) return false;
    try { return _contains(entry); } catch (_) { return false; }
  }

  Future<bool> save(DictionaryMeaning meaning, {
    required InlineLookupSnapshot expected,
  }) async {
    final picked = _picked, generation = _generation;
    final entry = _currentMeaning(meaning);
    if (picked == null || entry == null ||
        expected.generation != generation ||
        expected.selection != _snapshot.selection ||
        _snapshot.loading || _snapshot.saving ||
        !_snapshot.started || !_valid(picked, generation)) return false;
    if (contains(entry)) return true;
    final previous = _snapshot;
    _publish(InlineLookupSnapshot(
      selection: previous.selection, generation: generation, title: previous.title,
      subtitle: previous.subtitle, message: previous.message,
      started: true, saving: true, meanings: previous.meanings,
    ));
    // Listeners can synchronously change the selection or owner; check again
    // immediately before invoking the existing scoped vocabulary writer.
    if (!_valid(picked, generation)) return false;
    var success = false;
    try {
      await _saveMeaning(entry);
      success = true;
    } catch (_) {}
    if (!_valid(picked, generation)) return false;
    _publish(InlineLookupSnapshot(
      selection: previous.selection, generation: generation, title: previous.title,
      subtitle: previous.subtitle, message: success ? null : 'Could not save this meaning.',
      started: true, meanings: previous.meanings,
    ));
    return success;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    session.removeListener(_observe);
    session.marks?.removeListener(_observe);
    scopeChanges?.removeListener(_scopeChanged);
    super.dispose();
  }
}
