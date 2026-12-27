import 'dart:math';

import 'wire.dart';

/// Pure bridge for the existing Web AppearanceProfile v1 selected projection.
/// Callers supply *owner-scoped* Native ReaderAppearance.toJson() maps and
/// persist the stable custom ID + local-only field set in that same owner's
/// local state. Never applies to the guest or another owner.
const _themes = <String, (int, int)>{
  'light': (0xfffffef9, 0xff202927),
  'dark': (0xff20282e, 0xffeaf2ef),
  'sepia': (0xfff3e5c8, 0xff38291d),
  'rose': (0xfffaeaf0, 0xff3c2833),
  'slate': (0xffe3edf5, 0xff203547),
};
const _layoutDefaults = <String, Object?>{
  'fontFamily': '',
  'fontSize': 18.0,
  'lineHeight': 1.65,
  'measure': 68.0,
  'margin': null,
  'letterSpacing': null,
  'wordSpacing': null,
  'paragraphSpacing': null,
  'alignment': 'bookDefault',
};
const _perDevice = {
  'pageTurnSound',
  'primary',
  'selection',
  'pdfZoom',
  'originalPdf',
  'pdfMode',
};
final _id = RegExp(r'^custom-[a-f0-9-]{10,36}$');
final _font = RegExp(r'^[\p{L}\p{M}\p{N} ._-]{1,80}$', unicode: true);

/// Create ONCE per native custom slot, then persist with the owner. Editing a
/// remotely selected existing preset uses its actual ID instead.
String newNativeAppearancePresetId() {
  final random = Random.secure();
  return 'custom-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

String? _hex(Object? value) =>
    value is int && value >= 0xff000000 && value <= 0xffffffff
    ? '#${(value & 0xffffff).toRadixString(16).padLeft(6, '0')}'
    : null;
int _argb(Object? hex) =>
    0xff000000 | int.parse((hex as String).substring(1), radix: 16);
bool _range(Object? v, double lo, double hi, {bool integer = false}) =>
    v is num &&
    v.isFinite &&
    v >= lo &&
    v <= hi &&
    (!integer || v == v.toInt());
Object? _read(Map<String, dynamic> v, String key) =>
    v.containsKey(key) ? v[key] : _layoutDefaults[key];
Map<String, dynamic>? _appearance(NativeSyncRecord? remote) {
  if (remote == null) return null;
  if (remote.kind != SyncKind.appearance)
    throw const FormatException('Not an appearance projection');
  return remote.wire;
}

String _remoteFamily(Map<dynamic, dynamic> p) => p['fontFamily'] is String
    ? p['fontFamily'] as String
    : switch (p['font']) {
        'georgia' => 'Georgia',
        'sans' => 'System',
        'mono' => 'Monospace',
        _ => '',
      };
Set<String> _unrepresentableCustom(Map<String, dynamic> native) {
  final bad = <String>{};
  for (final k in ['background', 'foreground']) {
    if (_hex(native[k]) == null) bad.add(k);
  }
  if (!_range(_read(native, 'fontSize'), 14, 32, integer: true))
    bad.add('fontSize');
  if (!_range(_read(native, 'lineHeight'), 1.3, 2.4)) bad.add('lineHeight');
  if (!_range(_read(native, 'measure'), 38, 90, integer: true))
    bad.add('measure');
  final font = _read(native, 'fontFamily');
  if (font is! String ||
      (font.isNotEmpty && (!(_font.hasMatch(font)) || jsTrim(font) != font)))
    bad.add('fontFamily');
  void optional(String k, double a, double b, {bool integer = false}) {
    final v = _read(native, k);
    if (v != null && !_range(v, a, b, integer: integer)) bad.add(k);
  }

  optional('margin', 0, 48, integer: true);
  optional('letterSpacing', -.03, .16);
  optional('wordSpacing', 0, .4);
  optional('paragraphSpacing', 0, 2);
  if (!{
    'bookDefault',
    'start',
    'center',
    'justify',
  }.contains(_read(native, 'alignment')))
    bad.add('alignment');
  return bad;
}

class AppearanceSyncPlan {
  const AppearanceSyncPlan({
    this.record,
    required this.localOnlyFields,
    required this.selectionDeferred,
  });
  final NativeSyncRecord? record;

  /// Explicitly tell the owner-controller which native values cannot be
  /// encoded; never claim these values are synced or round them.
  final Set<String> localOnlyFields;
  final bool selectionDeferred;
}

/// Build one exact patch. Web supports typography only via selected custom
/// preset. Built-in layout edits stay on this device; custom out-of-range
/// values defer the entire preset change so no absent optional field
/// inadvertently deletes an existing remote value. If a prior remote
/// selected projection exists, valid highlight changes can still sync.
AppearanceSyncPlan planAppearanceSync(
  Map<String, dynamic> native, {
  required int at,
  required String customPresetId,
  NativeSyncRecord? previousRemote,
  String customBase = 'light',
  String customName = 'Native custom',
}) {
  final prior = _appearance(previousRemote);
  final local = <String>{};
  // Device-only controls are not part of the account appearance profile.
  local.addAll(_perDevice.where(native.containsKey));
  final highlights = <String, dynamic>{};
  for (final pair in [
    ('highlight', 'highlightColor'),
    ('customHighlight', 'customHighlightColor'),
  ]) {
    if (!native.containsKey(pair.$1)) continue;
    final color = _hex(native[pair.$1]);
    if (color == null) {
      local.add(pair.$1);
    } else {
      highlights[pair.$2] = color;
    }
  }
  AppearanceSyncPlan deferred() {
    final selected = prior?['selected'];
    final changed = Map<String, dynamic>.fromEntries(
      highlights.entries.where((e) => prior?[e.key] != e.value),
    );
    final canHighlight = selected is String && changed.isNotEmpty;
    return AppearanceSyncPlan(
      record: canHighlight
          ? NativeSyncRecord.appearance({
              'at': at,
              'selected': selected,
              ...changed,
            })
          : null,
      localOnlyFields: Set.unmodifiable(local),
      selectionDeferred: true,
    );
  }

  final theme = native['theme'];
  if (theme is String && _themes.containsKey(theme)) {
    final colors = _themes[theme]!;
    if (native['background'] != colors.$1) local.add('background');
    if (native['foreground'] != colors.$2) local.add('foreground');
    if (local.contains('background') || local.contains('foreground'))
      return deferred();
    for (final e in _layoutDefaults.entries) {
      if (_read(native, e.key) != e.value) local.add(e.key);
    }
    return AppearanceSyncPlan(
      record: NativeSyncRecord.appearance({
        'at': at,
        'selected': theme,
        ...highlights,
      }),
      localOnlyFields: Set.unmodifiable(local),
      selectionDeferred: false,
    );
  }
  if (theme != 'custom') {
    local.add('theme');
    return deferred();
  }
  if (!_id.hasMatch(customPresetId))
    throw const FormatException('Stable custom preset ID required');
  final invalid = _unrepresentableCustom(native);
  if (invalid.isNotEmpty) {
    local.addAll(invalid);
    return deferred();
  }
  final priorPreset = prior?['preset'];
  final samePrior = priorPreset is Map && priorPreset['id'] == customPresetId;
  // Retain actual selected remote preset name/base and fallback font if
  // editing the same preset, not an unrelated saved web theme.
  final old = samePrior ? priorPreset : <String, Object?>{};
  final base = old['base'] is String ? old['base'] as String : customBase;
  final name = old['name'] is String ? old['name'] as String : customName;
  if (!_themes.containsKey(base) || jsTrim(name).isEmpty || name.length > 40)
    throw const FormatException('Invalid custom preset metadata');
  final family = _read(native, 'fontFamily') as String;
  String font = 'default';
  String? named;
  if (samePrior && _remoteFamily(old) == family) {
    font = old['font'] as String;
    named = old['fontFamily'] as String?;
  } else {
    switch (family) {
      case '':
        break;
      case 'Georgia':
        font = 'georgia';
        break;
      case 'System':
      case 'Sans Serif':
      case 'sans-serif':
        font = 'sans';
        break;
      case 'Monospace':
        font = 'mono';
        break;
      default:
        named = family;
    }
  }
  final preset = <String, dynamic>{
    'id': customPresetId,
    'name': name,
    'base': base,
    'paper': _hex(native['background']),
    'text': _hex(native['foreground']),
    'font': font,
    'size': (_read(native, 'fontSize') as num).toInt(),
    'spacing': _read(native, 'lineHeight'),
    'measure': (_read(native, 'measure') as num).toInt(),
    if (named != null) 'fontFamily': named,
    if (_read(native, 'margin') != null)
      'margin': (_read(native, 'margin') as num).toInt(),
    for (final k in ['letterSpacing', 'wordSpacing', 'paragraphSpacing'])
      if (_read(native, k) != null) k: _read(native, k),
    if (_read(native, 'alignment') != 'bookDefault')
      'alignment': _read(native, 'alignment'),
  };
  return AppearanceSyncPlan(
    record: NativeSyncRecord.appearance({
      'at': at,
      'selected': customPresetId,
      'preset': preset,
      ...highlights,
    }),
    localOnlyFields: Set.unmodifiable(local),
    selectionDeferred: false,
  );
}

/// Return a new owner's native map; caller must not pass a guest/other owner.
/// A separate explicit local overlay field set may be persisted by the caller
/// for native-only typography on built-in selections. Existing unsupported
/// native settings are preserved; no remote omission erases device-only data.
Map<String, dynamic> applyAppearanceProjection(
  Map<String, dynamic> currentOwner,
  NativeSyncRecord remote, {
  Set<String> preserveLocalFields = const {},
  bool preserveLocalSelection = false,
}) {
  final wire = _appearance(remote)!;
  final selected = wire['selected'] as String;
  final result = <String, dynamic>{...currentOwner};
  final preset = wire['preset'];
  if (!preserveLocalSelection && _themes.containsKey(selected)) {
    final (paper, ink) = _themes[selected]!;
    result.addAll({
      ..._layoutDefaults,
      'theme': selected,
      'background': paper,
      'foreground': ink,
    });
  } else if (!preserveLocalSelection) {
    if (preset is! Map || preset['id'] != selected)
      throw const FormatException('Selected custom preset absent');
    result.addAll({
      'theme': 'custom',
      'background': _argb(preset['paper']),
      'foreground': _argb(preset['text']),
      'fontFamily': _remoteFamily(preset),
      'fontSize': preset['size'],
      'lineHeight': preset['spacing'],
      'measure': preset['measure'],
      for (final k in [
        'margin',
        'letterSpacing',
        'wordSpacing',
        'paragraphSpacing',
      ])
        k: preset[k],
      'alignment': preset['alignment'] ?? 'bookDefault',
    });
  }
  // Only layout overlay fields are allowed to override a remote selected
  // preset. Remote theme/paper/text and valid highlights truly apply.
  final nativeOnly = {
    if (_themes.containsKey(selected)) ...preserveLocalFields,
    ..._unrepresentableCustom(currentOwner),
  };
  for (final key in _layoutDefaults.keys) {
    if (nativeOnly.contains(key) && currentOwner.containsKey(key))
      result[key] = currentOwner[key];
  }
  if (wire['highlightColor'] != null)
    result['highlight'] = _argb(wire['highlightColor']);
  if (wire['customHighlightColor'] != null)
    result['customHighlight'] = _argb(wire['customHighlightColor']);
  return result;
}
