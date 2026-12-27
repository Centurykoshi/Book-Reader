import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'local_json.dart';

class DictionaryMeaning {
  final String term, pos, definition, source;
  final List<String> synonyms, hindi;
  const DictionaryMeaning({
    required this.term,
    required this.pos,
    required this.definition,
    required this.source,
    this.synonyms = const [],
    this.hindi = const [],
  });
  String get key => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            term.toLowerCase(),
            pos,
            definition,
            synonyms,
            hindi,
            source,
          ]),
        ),
      )
      .toString();
  Map<String, dynamic> toJson() => {
    'term': term,
    'pos': pos,
    'definition': definition,
    'source': source,
    'synonyms': synonyms,
    'hindi': hindi,
  };
  factory DictionaryMeaning.fromJson(Map<String, dynamic> x) =>
      DictionaryMeaning(
        term: x['term'] as String,
        pos: x['pos'] as String,
        definition: x['definition'] as String,
        source: x['source'] as String,
        synonyms: List<String>.from(x['synonyms'] ?? []),
        hindi: List<String>.from(x['hindi'] ?? []),
      );
}

/// Original licensed offline WordNet and FreeDict packs from the approved web reader.
/// No selected passage, source file, or network request is ever sent.
class NativeDictionary {
  final LocalJson storage;
  NativeDictionary(this.storage);
  final Map<String, Map<String, dynamic>> _cache = {};
  final Map<String, DictionaryMeaning> _saved = {};
  Future<void> _tail = Future.value();
  Future<void> _serial(Future<void> Function() action) {
    final task = _tail.then((_) => action());
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }

  List<DictionaryMeaning> get saved => List.unmodifiable(_saved.values);
  Future<void> initialize() async {
    final x = await storage.read();
    for (final entry in x['meanings'] as List? ?? const []) {
      final m = DictionaryMeaning.fromJson(Map<String, dynamic>.from(entry));
      _saved[m.key] = m;
    }
  }

  Future<void> save(DictionaryMeaning m) => _serial(() async {
    final next = {..._saved, m.key: m};
    await storage.write({
      'version': 1,
      'meanings': next.values.map((e) => e.toJson()).toList(),
    });
    _saved
      ..clear()
      ..addAll(next);
  });
  Future<void> remove(String key) => _serial(() async {
    final next = Map<String, DictionaryMeaning>.from(_saved)..remove(key);
    await storage.write({
      'version': 1,
      'meanings': next.values.map((e) => e.toJson()).toList(),
    });
    _saved
      ..clear()
      ..addAll(next);
  });
  Future<Map<String, dynamic>> _pack(String language, String char) async {
    final key = '$language/$char';
    if (_cache.containsKey(key)) return _cache[key]!;
    final raw = await rootBundle.load('assets/dictionary/$key.json.gz');
    final value = Map<String, dynamic>.from(
      jsonDecode(
        utf8.decode(
          gzip.decode(
            raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
          ),
        ),
      ),
    );
    // Bound decoded shard cache. Dictionary files remain packaged locally.
    if (_cache.length >= 6) _cache.remove(_cache.keys.first);
    return _cache[key] = value;
  }

  Future<List<DictionaryMeaning>> lookup(String input) async {
    final word = input
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^[^a-z]+|[^a-z]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (word.isEmpty || word.length > 100) return [];
    final first = word[0];
    if (!RegExp(r'^[a-z]$').hasMatch(first)) return [];
    final en = await _pack('english', first);
    final hi = await _pack('hindi', first);
    final entries = Map<String, dynamic>.from(en['e'] as Map),
        exceptions = Map<String, dynamic>.from(en['x'] as Map);
    final ids = <int>{};
    for (final candidate in [
      word,
      ...(exceptions[word] as List? ?? const []).whereType<String>(),
    ]) {
      ids.addAll((entries[candidate] as List? ?? const []).whereType<int>());
    }
    final out = <DictionaryMeaning>[];
    final senses = en['s'] as List;
    final hindi = (hi[word] as List? ?? const []).whereType<String>().toList();
    for (final id in ids.take(24)) {
      if (id < 0 || id >= senses.length) continue;
      final s = senses[id];
      if (s is List &&
          s.length >= 3 &&
          s[0] is String &&
          s[1] is String &&
          s[2] is List) {
        out.add(
          DictionaryMeaning(
            term: word,
            pos: s[0],
            definition: s[1],
            source: 'WordNet 3.0',
            synonyms: (s[2] as List).whereType<String>().toList(),
            hindi: hindi,
          ),
        );
      }
    }
    if (out.isEmpty && hindi.isNotEmpty)
      out.add(
        DictionaryMeaning(
          term: word,
          pos: '',
          definition: hindi.join(', '),
          source: 'FreeDict',
          hindi: hindi,
        ),
      );
    return out;
  }
}
