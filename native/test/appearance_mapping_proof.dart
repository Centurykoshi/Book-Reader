import '../lib/core/sync/appearance_mapping.dart';
import '../lib/core/sync/wire.dart';

const _id = 'custom-1234567890abcdef';
void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  print('PASS $label');
}

Map<String, dynamic> base() => {
  'theme': 'light',
  'background': 0xfffffef9,
  'foreground': 0xff202927,
  'fontFamily': '',
  'fontSize': 18.0,
  'lineHeight': 1.65,
  'measure': 68.0,
  'margin': null,
  'letterSpacing': null,
  'wordSpacing': null,
  'paragraphSpacing': null,
  'alignment': 'bookDefault',
  'highlight': 0xfff5b8ce,
  'customHighlight': 0xffd8b6ee,
  'primary': 0xffabcdef,
  'pdfZoom': 2.0,
  'originalPdf': true,
  'pdfMode': 'original',
};
Map<String, dynamic> custom() => {
  ...base(),
  'theme': 'custom',
  'background': 0xff5a3030,
  'foreground': 0xfff5e5e0,
  'fontFamily': 'Aptos Display',
  'fontSize': 23.0,
  'lineHeight': 1.9,
  'measure': 75.0,
  'margin': 21.0,
  'letterSpacing': .02,
  'wordSpacing': .15,
  'paragraphSpacing': 1.2,
  'alignment': 'justify',
};
void main() {
  final b = planAppearanceSync(base(), at: 1, customPresetId: _id);
  check(
    b.record!.wire['selected'] == 'light' &&
        b.record!.wire['preset'] == null &&
        b.record!.wire['highlightColor'] == '#f5b8ce',
    'built-in exact selected + highlight only',
  );
  check(
    b.localOnlyFields.containsAll([
      'primary',
      'pdfZoom',
      'originalPdf',
      'pdfMode',
    ]),
    'device fields explicitly local only',
  );
  final builtLocal = {...base(), 'fontSize': 28.0};
  final builtPlan = planAppearanceSync(builtLocal, at: 2, customPresetId: _id);
  check(
    builtPlan.localOnlyFields.contains('fontSize') &&
        builtPlan.record!.wire['preset'] == null,
    'built-in layout stays local, no invented preset',
  );
  final c = planAppearanceSync(
    custom(),
    at: 3,
    customPresetId: _id,
    customBase: 'sepia',
    customName: 'Study',
  );
  final preset = c.record!.wire['preset'] as Map;
  check(
    preset['id'] == _id &&
        preset['name'] == 'Study' &&
        preset['base'] == 'sepia',
    'stable custom identity and metadata',
  );
  check(
    preset['paper'] == '#5a3030' &&
        preset['text'] == '#f5e5e0' &&
        preset['fontFamily'] == 'Aptos Display' &&
        preset['size'] == 23 &&
        preset['margin'] == 21,
    'custom color typography exact canonical wire',
  );
  check(
    preset['size'] is int &&
        preset['margin'] is int &&
        preset['measure'] is int,
    'wire integer settings exact conversion without rounding',
  );
  final remote = NativeSyncRecord.fromJson(c.record!.toJson());
  final applied = applyAppearanceProjection(base(), remote);
  check(
    applied['theme'] == 'custom' &&
        applied['background'] == 0xff5a3030 &&
        applied['foreground'] == 0xfff5e5e0 &&
        applied['fontSize'] == 23 &&
        applied['alignment'] == 'justify',
    'incoming proper owner custom selected projection',
  );
  check(
    applied['pdfZoom'] == 2.0 &&
        applied['originalPdf'] == true &&
        applied['primary'] == 0xffabcdef &&
        applied['pdfMode'] == 'original',
    'owner device-only PDF and accent fields retained',
  );
  final edited =
      planAppearanceSync(
            {...applied, 'size': 22},
            at: 4,
            customPresetId: _id,
            previousRemote: remote,
            customName: 'Native custom',
            customBase: 'light',
          ).record!.wire['preset']
          as Map;
  check(
    edited['name'] == 'Study' &&
        edited['base'] == 'sepia' &&
        edited['id'] == _id,
    'existing remote selected preset name/base retained',
  );
  final mappedRemote = NativeSyncRecord.appearance({
    'at': 5,
    'selected': _id,
    'preset': {...preset, 'font': 'mono', 'fontFamily': 'Aptos Display'},
  });
  final round =
      planAppearanceSync(
            applyAppearanceProjection(base(), mappedRemote),
            at: 6,
            customPresetId: _id,
            previousRemote: mappedRemote,
          ).record!.wire['preset']
          as Map;
  check(
    round['font'] == 'mono' && round['fontFamily'] == 'Aptos Display',
    'web named family fallback font preserved on same identity',
  );
  final outOfRange = {
    ...custom(),
    'fontSize': 48.0,
    'margin': 70.0,
    'highlight': 0xffa7e4e0,
  };
  final defer = planAppearanceSync(
    outOfRange,
    at: 7,
    customPresetId: _id,
    previousRemote: remote,
  );
  check(
    defer.selectionDeferred &&
        defer.localOnlyFields.containsAll(['fontSize', 'margin']) &&
        defer.record!.wire['preset'] == null &&
        defer.record!.wire['highlightColor'] == '#a7e4e0',
    'out-of-range custom defers preset, only changed highlight on previous selection',
  );
  check(
    planAppearanceSync(outOfRange, at: 8, customPresetId: _id).record == null,
    'no known previous selection means defer rather than invent remote choice',
  );
  final echoed = applyAppearanceProjection(
    outOfRange,
    remote,
    preserveLocalSelection: true,
  );
  check(
    echoed['fontSize'] == 48.0 &&
        echoed['margin'] == 70.0 &&
        echoed['background'] == outOfRange['background'],
    'deferred echo cannot degrade local custom',
  );
  final realPull = applyAppearanceProjection(outOfRange, remote);
  check(
    realPull['fontSize'] == 48.0 &&
        realPull['margin'] == 70.0 &&
        realPull['theme'] == 'custom',
    'actual remote pull preserves native-only layout overlay',
  );
  final malformed = planAppearanceSync(
    {...custom(), 'fontSize': 20.5},
    at: 9,
    customPresetId: _id,
    previousRemote: remote,
  );
  check(
    malformed.selectionDeferred && malformed.record == null,
    'fractional integer setting held without fake rounding or unchanged highlight write',
  );
  final nativeBuilt = applyAppearanceProjection(
    builtLocal,
    b.record!,
    preserveLocalFields: {'fontSize'},
  );
  check(
    nativeBuilt['fontSize'] == 28.0 && nativeBuilt['theme'] == 'light',
    'explicit owner built-in typography overlay retained',
  );
  final cleared = NativeSyncRecord.appearance({
    'at': 10,
    'selected': _id,
    'preset': {
      'id': _id,
      'name': 'Study',
      'base': 'sepia',
      'paper': '#123456',
      'text': '#ffffff',
      'font': 'georgia',
      'size': 19,
      'spacing': 1.64,
      'measure': 67,
    },
  });
  final reset = applyAppearanceProjection(custom(), cleared);
  check(
    reset['margin'] == null &&
        reset['letterSpacing'] == null &&
        reset['wordSpacing'] == null &&
        reset['paragraphSpacing'] == null &&
        reset['alignment'] == 'bookDefault',
    'absent web optional fields reset to Book default, device fields retained',
  );
  check(
    reset['fontFamily'] == 'Georgia',
    'legacy web Georgia enum maps actual native family',
  );
  final mismatched = planAppearanceSync(
    {...base(), 'background': 0xff112233},
    at: 11,
    customPresetId: _id,
  );
  check(
    mismatched.selectionDeferred && mismatched.record == null,
    'mislabeled built-in paper cannot replace remote selection',
  );
  final translucent = planAppearanceSync(
    {...custom(), 'background': 0x775a3030},
    at: 12,
    customPresetId: _id,
  );
  check(
    translucent.selectionDeferred &&
        translucent.localOnlyFields.contains('background'),
    'alpha cannot silently disappear from custom paper',
  );
  final owner = base();
  final noPrefs = NativeSyncRecord.appearance({'at': 13, 'selected': 'dark'});
  final dark = applyAppearanceProjection(owner, noPrefs);
  check(
    dark['highlight'] == owner['highlight'] &&
        dark['theme'] == 'dark' &&
        owner['theme'] == 'light',
    'absent remote highlight preserves preference and source owner map immutable',
  );
  var missing = false;
  try {
    applyAppearanceProjection(
      owner,
      NativeSyncRecord.appearance({'at': 14, 'selected': _id}),
    );
  } on FormatException {
    missing = true;
  }
  check(
    missing,
    'custom projection requires actual selected preset, never fake',
  );
  final id = newNativeAppearancePresetId();
  check(
    RegExp(r'^custom-[a-f0-9]{32}$').hasMatch(id) &&
        id != newNativeAppearancePresetId(),
    'new per-owner stable ID token shape; controller persists',
  );
}
