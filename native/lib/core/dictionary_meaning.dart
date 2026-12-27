import 'dart:convert';

import 'package:crypto/crypto.dart';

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
